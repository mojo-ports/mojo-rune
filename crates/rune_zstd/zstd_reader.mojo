# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/reader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming Zstandard decoder: block-by-block with a bounded sliding window, zero read-ahead past
frame boundaries and resumable partial input.

Rust's `Decoder<R: Read>` pulls from a reader through `dyn Read`. Here the input side is explicit: the
caller pushes bytes with `feed(data, start, end)` and signals end of input with `set_eof()`. `read`
appends up to `max_n` decoded bytes to `out` and returns the count; it returns 0 at the end of the
stream and -1 where Rust's reader would return `Err(WouldBlock)` (more input is needed; all state is
kept, feed more and call `read` again). Only the bytes the decoder needs are consumed from the
input; `remaining_input()` gives the unread tail (Rust `finish()` leaves the reader there).
Errors latch: after a non-transient error every later `read` raises the same error.
Deviations: `Interrupted` and the over-read guard do not exist without a reader.
"""

from rune_zstd.zstd_block import BlockHeader, BlockType, FrameState, decode_block
from rune_zstd.zstd_decode import (
    DecodeScratch,
    FrameHeader,
    SKIPPABLE_MAGIC_MAX,
    SKIPPABLE_MAGIC_MIN,
    ZSTD_MAGIC,
    check_frame_counts,
    header_body_len,
    parse_header_body,
    validate_header,
)
from rune_zstd.zstd_error import DecodeLimits, NO_LIMIT
from rune_zstd.zstd_xxhash64 import XxHash64

comptime PH_BETWEEN: Int = 0
comptime PH_SKIP_LEN: Int = 1
comptime PH_SKIP_BODY: Int = 2
comptime PH_FRAME_FHD: Int = 3
comptime PH_HEADER_BODY: Int = 4
comptime PH_BLOCK_HEADER: Int = 5
comptime PH_BLOCK_PAYLOAD: Int = 6
comptime PH_CHECKSUM: Int = 7
comptime PH_DRAINING_FINAL: Int = 8
comptime PH_DONE: Int = 9
comptime PH_FAILED: Int = 10

comptime STEP_CONTINUE: Int = 0
comptime STEP_EOF: Int = 1
comptime STEP_BLOCKED: Int = 2


def _le(b: List[UInt8], n: Int) -> Int:
    var v = 0
    for i in range(n):
        v |= Int(b[i]) << (8 * i)
    return v


struct Decoder(Movable):
    var limits: DecodeLimits
    var single_frame: Bool
    var phase: Int
    var window: List[UInt8]
    var read_pos: Int
    var block_buf: List[UInt8]
    var scratch: DecodeScratch
    # Input side.
    var inbuf: List[UInt8]
    var inpos: Int
    var eof: Bool
    # Phase scratch (partial header reads).
    var tmp: List[UInt8]
    var filled: Int
    var skip_remaining: Int
    var fhd: Int
    var body_len: Int
    # Counts.
    var frames_decoded: Int
    var empty_frames: Int
    var total_emitted: Int
    # Frame context.
    var header: FrameHeader
    var max_block_size: Int
    var frame_state: FrameState
    var frame_emitted: Int
    var has_hasher: Bool
    var hasher: XxHash64
    var bh: BlockHeader
    var actual: Int
    var failed_msg: String

    def __init__(out self, limits: DecodeLimits = DecodeLimits.default(), fast: Bool = True) raises:
        self.limits = limits
        self.single_frame = False
        self.phase = PH_BETWEEN
        self.window = List[UInt8]()
        self.read_pos = 0
        self.block_buf = List[UInt8]()
        self.scratch = DecodeScratch(fast)
        self.inbuf = List[UInt8]()
        self.inpos = 0
        self.eof = False
        self.tmp = List[UInt8](length=13, fill=0)
        self.filled = 0
        self.skip_remaining = 0
        self.fhd = 0
        self.body_len = 0
        self.frames_decoded = 0
        self.empty_frames = 0
        self.total_emitted = 0
        self.header = FrameHeader(0, False, 0, False, False, 0)
        self.max_block_size = 0
        self.frame_state = FrameState(fast)
        self.frame_emitted = 0
        self.has_hasher = False
        self.hasher = XxHash64(0)
        self.bh = BlockHeader(False, BlockType.Raw, 0)
        self.actual = 0
        self.failed_msg = String()

    # ---- configuration -------------------------------------------------
    def set_single_frame(mut self):
        self.single_frame = True

    def window_log_max(mut self, window_log: Int) raises:
        if self.phase != PH_BETWEEN or self.filled != 0:
            raise Error("InvalidParameter")
        self.limits = self.limits.with_window_log_max(window_log)

    # ---- input ---------------------------------------------------------
    def feed(mut self, data: List[UInt8], start: Int = 0, end: Int = -1):
        var stop = len(data) if end < 0 else end
        if self.inpos > 65536 and self.inpos * 2 > len(self.inbuf):
            var n = len(self.inbuf)
            for i in range(self.inpos, n):
                self.inbuf[i - self.inpos] = self.inbuf[i]
            for _ in range(self.inpos):
                _ = self.inbuf.pop()
            self.inpos = 0
        for i in range(start, stop):
            self.inbuf.append(data[i])

    def set_eof(mut self):
        self.eof = True

    def fail_input(mut self, msg: String):
        """The caller's input source failed with a non-transient error: latch it (Rust latches an
        `io::Error` kind from the reader the same way)."""
        self.failed_msg = msg
        self.phase = PH_FAILED
        self.window.clear()
        self.read_pos = 0

    def remaining_input(self) -> List[UInt8]:
        var r = List[UInt8]()
        for i in range(self.inpos, len(self.inbuf)):
            r.append(self.inbuf[i])
        return r^

    def _available(self) -> Int:
        return len(self.inbuf) - self.inpos

    def _fill_tmp(mut self, n: Int) raises -> Bool:
        """Reads up to `n` bytes into tmp; True when complete, False when blocked."""
        while self.filled < n:
            var avail = self._available()
            if avail == 0:
                if self.eof:
                    raise Error("UnexpectedEof")
                return False
            var take = min(avail, n - self.filled)
            for i in range(take):
                self.tmp[self.filled + i] = self.inbuf[self.inpos + i]
            self.inpos += take
            self.filled += take
        return True

    def _compact_window(mut self):
        var keep = self.header.window_size
        if len(self.window) <= keep:
            return
        var slack = max(keep // 2, 256 * 1024)
        if keep == 0 or len(self.window) >= keep + slack:
            var drop_n = len(self.window) - keep
            if keep > 0:
                for i in range(drop_n, len(self.window)):
                    self.window[i - drop_n] = self.window[i]
            for _ in range(drop_n):
                _ = self.window.pop()
            self.read_pos = keep

    def _finish_frame(mut self) raises:
        check_frame_counts(self.frames_decoded, self.empty_frames, self.frame_emitted, self.limits)
        if self.single_frame:
            self.phase = PH_DRAINING_FINAL
        else:
            self.phase = PH_BETWEEN
            self.filled = 0

    def _step(mut self) raises -> Int:
        if self.phase == PH_DONE or self.phase == PH_DRAINING_FINAL:
            self.phase = PH_DONE
            return STEP_EOF
        if self.phase == PH_FAILED:
            raise Error(self.failed_msg)
        if self.phase == PH_BETWEEN:
            self.window.clear()
            self.read_pos = 0
            if self.filled == 0 and self._available() == 0 and self.eof:
                if self.frames_decoded == 0 or self.single_frame:
                    raise Error("UnexpectedEof")
                self.phase = PH_DONE
                return STEP_EOF
            if not self._fill_tmp(4):
                return STEP_BLOCKED
            var val = _le(self.tmp, 4)
            if self.limits.max_frames != NO_LIMIT:
                if self.frames_decoded >= self.limits.max_frames:
                    raise Error("TooManyFrames")
            self.filled = 0
            if val >= SKIPPABLE_MAGIC_MIN and val <= SKIPPABLE_MAGIC_MAX:
                self.phase = PH_SKIP_LEN
            elif val == ZSTD_MAGIC:
                self.phase = PH_FRAME_FHD
            else:
                raise Error("InvalidMagic magic=" + String(val))
            return STEP_CONTINUE
        if self.phase == PH_SKIP_LEN:
            if not self._fill_tmp(4):
                return STEP_BLOCKED
            self.skip_remaining = _le(self.tmp, 4)
            self.filled = 0
            self.phase = PH_SKIP_BODY
            return STEP_CONTINUE
        if self.phase == PH_SKIP_BODY:
            while self.skip_remaining > 0:
                var avail = self._available()
                if avail == 0:
                    if self.eof:
                        raise Error("UnexpectedEof")
                    return STEP_BLOCKED
                var take = min(avail, self.skip_remaining)
                self.inpos += take
                self.skip_remaining -= take
            check_frame_counts(self.frames_decoded, self.empty_frames, 0, self.limits)
            self.phase = PH_BETWEEN
            self.filled = 0
            return STEP_CONTINUE
        if self.phase == PH_FRAME_FHD:
            if not self._fill_tmp(1):
                return STEP_BLOCKED
            self.fhd = Int(self.tmp[0])
            self.filled = 0
            if (self.fhd & 0x08) != 0:
                raise Error("ReservedHeaderBit")
            self.body_len = header_body_len(self.fhd)
            self.phase = PH_HEADER_BODY
            return STEP_CONTINUE
        if self.phase == PH_HEADER_BODY:
            if not self._fill_tmp(self.body_len):
                return STEP_BLOCKED
            var body = List[UInt8]()
            for i in range(self.body_len):
                body.append(self.tmp[i])
            self.filled = 0
            var header = parse_header_body(self.fhd, body)
            var max_block_size = validate_header(header, self.total_emitted, self.limits)
            self.header = header
            self.max_block_size = max_block_size
            self.frame_state = FrameState(self.scratch.fast)
            self.frame_emitted = 0
            self.has_hasher = header.has_checksum
            if self.has_hasher:
                self.hasher = XxHash64(0)
            self.phase = PH_BLOCK_HEADER
            return STEP_CONTINUE
        if self.phase == PH_BLOCK_HEADER:
            self._compact_window()
            if not self._fill_tmp(3):
                return STEP_BLOCKED
            var bh = BlockHeader.parse(self.tmp[0], self.tmp[1], self.tmp[2], self.max_block_size)
            self.filled = 0
            var pay_len = bh.payload_len()
            self.block_buf.clear()
            for _ in range(pay_len):
                self.block_buf.append(0)
            self.bh = bh.copy()
            self.phase = PH_BLOCK_PAYLOAD
            return STEP_CONTINUE
        if self.phase == PH_BLOCK_PAYLOAD:
            var need = len(self.block_buf)
            while self.filled < need:
                var avail = self._available()
                if avail == 0:
                    if self.eof:
                        raise Error("UnexpectedEof")
                    return STEP_BLOCKED
                var take = min(avail, need - self.filled)
                for i in range(take):
                    self.block_buf[self.filled + i] = self.inbuf[self.inpos + i]
                self.inpos += take
                self.filled += take
            self.filled = 0
            var before = len(self.window)
            var emitted = decode_block(
                self.bh,
                self.block_buf,
                self.header.window_size,
                self.max_block_size,
                0,
                self.total_emitted,
                self.limits.max_output_bytes,
                self.frame_state,
                self.scratch.literals,
                self.window,
            )
            if self.has_hasher:
                self.hasher.update(self.window, before, len(self.window))
            self.frame_emitted += emitted
            self.total_emitted += emitted
            if self.header.has_content_size:
                var expected = self.header.content_size
                if self.frame_emitted > expected or (self.bh.last and self.frame_emitted != expected):
                    raise Error(
                        "ContentSizeMismatch expected=" + String(expected) + " actual=" + String(self.frame_emitted)
                    )
            if self.bh.last:
                if self.has_hasher:
                    self.actual = Int(self.hasher.checksum())
                    self.has_hasher = False
                    self.phase = PH_CHECKSUM
                else:
                    self._finish_frame()
            else:
                self.phase = PH_BLOCK_HEADER
            return STEP_CONTINUE
        # PH_CHECKSUM
        if not self._fill_tmp(4):
            return STEP_BLOCKED
        var expected = _le(self.tmp, 4)
        self.filled = 0
        if self.actual != expected:
            raise Error("ChecksumMismatch expected=" + String(expected) + " actual=" + String(self.actual))
        self._finish_frame()
        return STEP_CONTINUE

    def read(mut self, mut out: List[UInt8], max_n: Int) raises -> Int:
        """Appends up to `max_n` decoded bytes; returns the count, 0 at end of stream, -1 if blocked."""
        if max_n <= 0:
            return 0
        while True:
            if self.read_pos < len(self.window) and self.phase != PH_CHECKSUM:
                var n = min(max_n, len(self.window) - self.read_pos)
                for i in range(n):
                    out.append(self.window[self.read_pos + i])
                self.read_pos += n
                return n
            var r: Int
            try:
                r = self._step()
            except e:
                if self.phase != PH_FAILED:
                    self.failed_msg = String(e)
                    self.phase = PH_FAILED
                    self.window.clear()
                    self.read_pos = 0
                raise e^
            if r == STEP_EOF:
                return 0
            if r == STEP_BLOCKED:
                return -1

    def read_to_end(mut self, mut out: List[UInt8]) raises:
        """Reads everything available; raises `WouldBlock` if more input is needed."""
        while True:
            var n = self.read(out, 65536)
            if n == 0:
                return
            if n < 0:
                raise Error("WouldBlock")
