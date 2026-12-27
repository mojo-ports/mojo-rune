# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/writer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming Zstandard encoder with bounded sliding history and retry-safe pending-output draining.

Rust's `Encoder<W: Write>` wraps a writer through `dyn Write`. Here the inner writer is modelled
explicitly: compressed bytes that the "writer" has accepted accumulate in `Encoder.output`; bytes not yet
accepted wait in `pending`. `sink_budget` is how many bytes the writer accepts before it would block
(-1 = unlimited); call `set_sink_budget(n)` to let the writer accept more (a WouldBlock simulation).
`write` returns -1 where Rust returns `Err(WouldBlock)`, `try_finish`/`flush` return False.
Deviation: no Drop; call `finish()`/`try_finish()` explicitly. Errors: `Error("InvalidParameter")`,
`Error("BrokenPipe <msg>")`.
"""

from rune_zstd.zstd_encode import (
    DEFAULT_WINDOW_LOG,
    ENC_WINDOW,
    ENC_WINDOW_MASK,
    EncodeOptions,
    EncodeScratch,
    encode_block,
    write_frame_header,
)
from rune_zstd.zstd_error import MAX_BLOCK_SIZE, MAX_WINDOW_LOG, MIN_WINDOW_LOG
from rune_zstd.zstd_xxhash64 import XxHash64

comptime ST_OPEN: Int = 0
comptime ST_CLOSING: Int = 1
comptime ST_CLOSED: Int = 2
comptime ST_TAKEN: Int = 3


struct Encoder(Movable):
    var options: EncodeOptions
    var state: Int
    # Open state.
    var header_written: Bool
    var effective_window: Int
    var max_block_size: Int
    var history: List[UInt8]
    var committed: Int
    var pending: List[UInt8]
    var pending_pos: Int
    var rep: List[Int]
    var has_hasher: Bool
    var hasher: XxHash64
    var scratch: EncodeScratch
    # The explicit inner writer.
    var output: List[UInt8]
    var sink_budget: Int

    def __init__(out self, level: Int) raises:
        self = Self(EncodeOptions.new(level))

    def __init__(out self, options: EncodeOptions, fast: Bool = True) raises:
        self.options = options
        self.state = ST_OPEN
        self.header_written = False
        self.effective_window = 0
        self.max_block_size = 0
        self.history = List[UInt8]()
        self.committed = 0
        self.pending = List[UInt8]()
        self.pending_pos = 0
        self.rep = [1, 4, 8]
        self.has_hasher = False
        self.hasher = XxHash64(0)
        self.scratch = EncodeScratch(fast)
        self.output = List[UInt8]()
        self.sink_budget = -1

    def set_sink_budget(mut self, n: Int):
        self.sink_budget = n

    def window_log(mut self, window_log: Int) raises:
        if self.state != ST_OPEN or self.header_written or len(self.history) > 0:
            raise Error("InvalidParameter")
        if window_log == 0:
            self.options.window_log = DEFAULT_WINDOW_LOG
        elif window_log < MIN_WINDOW_LOG or window_log > MAX_WINDOW_LOG:
            raise Error("InvalidParameter")
        else:
            self.options.window_log = window_log

    def include_checksum(mut self, enabled: Bool) raises:
        if self.state != ST_OPEN or self.header_written:
            raise Error("InvalidParameter")
        self.options.checksum = enabled

    def _max_chunk_size(self) -> Int:
        var wlog = self.options.window_log
        if wlog < MIN_WINDOW_LOG:
            wlog = MIN_WINDOW_LOG
        if wlog > MAX_WINDOW_LOG:
            wlog = MAX_WINDOW_LOG
        return min(MAX_BLOCK_SIZE, 1 << min(wlog, 20))

    def _drain_pending(mut self) -> Bool:
        """Moves pending bytes into `output` within the sink budget; True when fully drained."""
        while self.pending_pos < len(self.pending):
            if self.sink_budget == 0:
                return False
            var take = len(self.pending) - self.pending_pos
            if self.sink_budget > 0:
                take = min(take, self.sink_budget)
                self.sink_budget -= take
            for i in range(take):
                self.output.append(self.pending[self.pending_pos + i])
            self.pending_pos += take
        self.pending.clear()
        self.pending_pos = 0
        return True

    def _emit_next_block(mut self, count: Int, last: Bool):
        if not self.header_written:
            var info = write_frame_header(
                self.pending,
                last,
                len(self.history) - self.committed if last else 0,
                self.options.window_log,
                self.options.checksum,
            )
            self.header_written = True
            self.effective_window = info.effective_window
            self.max_block_size = info.max_block_size
            if self.options.checksum and not self.has_hasher:
                self.hasher = XxHash64(0)
                self.has_hasher = True
        var end = self.committed + count
        if self.has_hasher:
            self.hasher.update(self.history, self.committed, end)
        encode_block(
            self.history,
            0,
            self.committed,
            end,
            last,
            self.options.level,
            self.effective_window,
            self.rep,
            self.scratch,
            self.pending,
        )
        self.committed = end
        if not last and self.committed >= ENC_WINDOW * 2:
            var drop_n = (self.committed - ENC_WINDOW) & ~ENC_WINDOW_MASK
            if drop_n > 0:
                var n = len(self.history)
                for i in range(drop_n, n):
                    self.history[i - drop_n] = self.history[i]
                for _ in range(drop_n):
                    _ = self.history.pop()
                self.committed -= drop_n
                self.scratch.slide(drop_n)

    def write(mut self, data: List[UInt8], start: Int = 0, end: Int = -1) raises -> Int:
        """Buffers up to one block of `data[start:end]`; returns bytes taken, or -1 (would block)."""
        var stop = len(data) if end < 0 else end
        var max_blk = self._max_chunk_size()
        if self.state != ST_OPEN:
            raise Error("BrokenPipe write to finished encoder")
        if not self._drain_pending():
            return -1
        if stop - start <= 0:
            return 0
        while len(self.history) - self.committed >= max_blk:
            self._emit_next_block(max_blk, False)
            if not self._drain_pending():
                return -1
        var space = max_blk - (len(self.history) - self.committed)
        var take = min(stop - start, space)
        for i in range(take):
            self.history.append(data[start + i])
        return take

    def write_all(mut self, data: List[UInt8], start: Int = 0, end: Int = -1) raises:
        """Loops `write` until all of `data[start:end]` is taken (the sink must not block)."""
        var stop = len(data) if end < 0 else end
        var p = start
        while p < stop:
            var n = self.write(data, p, stop)
            if n < 0:
                raise Error("WouldBlock")
            p += n

    def flush(mut self) raises -> Bool:
        """Emits all buffered input as blocks and drains; False when the sink would block."""
        if self.state == ST_CLOSING:
            return self.try_finish()
        if self.state != ST_OPEN:
            raise Error("BrokenPipe flush on finished encoder")
        var max_blk = self._max_chunk_size()
        while len(self.history) > self.committed:
            var take = min(len(self.history) - self.committed, max_blk)
            self._emit_next_block(take, False)
        return self._drain_pending()

    def try_finish(mut self) raises -> Bool:
        """Emits the final block and checksum once, drains; False when the sink would block."""
        if self.state == ST_OPEN:
            var max_chunk = self._max_chunk_size()
            var max_blk = max_chunk if not self.header_written else self.max_block_size
            while len(self.history) - self.committed > max_blk and max_blk > 0:
                self._emit_next_block(max_blk, False)
            var rem = len(self.history) - self.committed
            self._emit_next_block(rem, True)
            if self.has_hasher:
                var cs = Int(self.hasher.checksum())
                for i in range(4):
                    self.pending.append(UInt8((cs >> (8 * i)) & 0xFF))
                self.has_hasher = False
            self.state = ST_CLOSING
        if self.state == ST_CLOSING:
            if not self._drain_pending():
                return False
            self.state = ST_CLOSED
            return True
        if self.state == ST_CLOSED:
            return True
        raise Error("BrokenPipe encoder already finished")

    def finish(mut self) raises -> List[UInt8]:
        """Finalizes the frame (sink must not block) and returns the written bytes."""
        if not self.try_finish():
            raise Error("WouldBlock")
        self.state = ST_TAKEN
        return self.output.copy()
