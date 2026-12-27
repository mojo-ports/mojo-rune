# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/stream.rs (io adapters)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Decoder` / `Encoder` adapters over explicit `Reader` / `Writer` traits (replacing std::io).

I/O errors are raised as `Error("IO:<ErrorKind>")` (WouldBlock, Interrupted, BrokenPipe, ...);
stream errors as `Error("<DeflateError variant>")`. `error_kind` maps both to an `io::ErrorKind` name.
Deviation: no `Drop`-time finish (Mojo `Encoder` does not flush on destruction; call `finish`).
"""

from rune_deflate.checksum import Adler32, Crc32
from rune_deflate.container import (
    DEFAULT_MAX_CONSECUTIVE_EMPTY_MEMBERS,
    FLG_FCOMMENT,
    FLG_FEXTRA,
    FLG_FHCRC,
    FLG_FNAME,
    FLG_RESERVED,
    write_gzip_header,
    write_zlib_header,
)
from rune_deflate.deflate import Deflater, compress_raw_blocks
from rune_deflate.inflate_stream import ZlibInflater
from rune_deflate.tables import INT_MAX

comptime DECODER_IN_BUF_CAP: Int = 8192
comptime MAX_GZIP_HEADER_BYTES: Int = 1048576

comptime FORMAT_RAW: Int = 0
comptime FORMAT_ZLIB: Int = 1
comptime FORMAT_GZIP: Int = 2

comptime P_GZIP_HEADER: Int = 0
comptime P_EXTRA_LEN: Int = 1
comptime P_SKIP_EXTRA: Int = 2
comptime P_SKIP_NUL: Int = 3
comptime P_HCRC: Int = 4
comptime P_INFLATE: Int = 5
comptime P_TRAILER: Int = 6
comptime P_CHECK_EOF: Int = 7
comptime P_DONE: Int = 8
comptime P_FAILED: Int = 9
comptime P_FAILED_IO: Int = 10


def error_kind(msg: String) -> String:
    """Maps an error message to the `std::io::ErrorKind` name upstream would report."""
    if msg.startswith("IO:"):
        return String(msg[byte=3:])
    if msg == "UnexpectedEof" or msg == "OutOfMemory":
        return msg
    return "InvalidData"


trait Reader(Movable, Deinitable):
    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        """Fills `buf[:n]` (`len(buf)` is the requested size) and returns `n`; `0` is EOF."""
        ...


trait Writer(Movable, Deinitable):
    def write(mut self, buf: List[UInt8], pos: Int) raises -> Int:
        """Accepts bytes from `buf[pos:]` and returns the number accepted."""
        ...

    def flush(mut self) raises:
        ...


struct DecoderCore(Copyable):
    var format: Int
    var inflater: ZlibInflater
    var in_buf: List[UInt8]
    var in_pos: Int
    var in_len: Int
    var eof: Bool
    var empty_members: Int
    var header_seen: Int
    var phase: Int
    var ph_buf: List[UInt8]
    var ph_len: Int
    var ph_first: Bool
    var ph_flg: Int
    var ph_remaining: Int
    var has_hcrc: Bool
    var hcrc: Crc32
    var crc: Crc32
    var member_bytes: Int
    var fail_msg: String

    def __init__(out self, format: Int, max_output_bytes: Int):
        self.format = format
        self.in_buf = List[UInt8]()
        self.in_pos = 0
        self.in_len = 0
        self.eof = False
        self.empty_members = 0
        self.header_seen = 0
        self.ph_buf = List[UInt8](length=10, fill=0)
        self.ph_len = 0
        self.ph_first = True
        self.ph_flg = 0
        self.ph_remaining = 0
        self.has_hcrc = False
        self.hcrc = Crc32()
        self.crc = Crc32()
        self.member_bytes = 0
        self.fail_msg = String()
        if format == FORMAT_ZLIB:
            self.inflater = ZlibInflater(max_output_bytes)
            self.phase = P_INFLATE
        elif format == FORMAT_RAW:
            self.inflater = ZlibInflater.new_raw_with_limit(max_output_bytes)
            self.phase = P_INFLATE
        else:
            self.inflater = ZlibInflater.new_raw_with_limit(max_output_bytes)
            self.phase = P_GZIP_HEADER

    def fail(mut self, msg: String) -> Error:
        self.phase = P_FAILED
        self.fail_msg = msg
        return Error(msg)

    def fail_io(mut self, kind: String) -> Error:
        self.phase = P_FAILED_IO
        self.fail_msg = "IO:" + kind
        return Error(self.fail_msg)

    def count_header(mut self, n: Int) raises:
        self.header_seen += n
        if self.header_seen > MAX_GZIP_HEADER_BYTES:
            raise self.fail("InvalidHeader")

    def copy_header_bytes(mut self, want: Int) raises:
        var take = min(want - self.ph_len, self.in_len - self.in_pos)
        if take > 0:
            self.count_header(take)
            for i in range(take):
                self.ph_buf[self.ph_len + i] = self.in_buf[self.in_pos + i]
            self.in_pos += take
            self.ph_len += take

    def fill_input[R: Reader](mut self, mut reader: R) raises -> Bool:
        if self.in_pos < self.in_len:
            return True
        if self.eof:
            return False
        if len(self.in_buf) == 0:
            self.in_buf = List[UInt8](length=DECODER_IN_BUF_CAP, fill=0)
        self.in_pos = 0
        self.in_len = 0
        var requested = len(self.in_buf)
        while True:
            var n: Int
            try:
                n = reader.read(self.in_buf)
            except e:
                var msg = String(e)
                if msg == "IO:Interrupted":
                    continue
                if msg == "IO:WouldBlock":
                    raise e^
                raise self.fail_io(error_kind(msg))
            if n == 0:
                self.eof = True
                return False
            if n > requested:
                raise self.fail_io("InvalidData")
            self.in_len = n
            return True

    def pull_or_eof[R: Reader](mut self, mut reader: R, total_written: Int) raises -> Int:
        """Returns `total_written` when it is positive (caller returns), else pulls input; `-1` = continue."""
        if total_written > 0:
            return total_written
        if not self.fill_input(reader):
            raise self.fail("UnexpectedEof")
        return -1

    def next_gzip_phase(mut self):
        var flg = self.ph_flg
        if flg & FLG_FEXTRA != 0:
            self.ph_flg = flg & ~FLG_FEXTRA
            self.ph_len = 0
            self.phase = P_EXTRA_LEN
        elif flg & FLG_FNAME != 0:
            self.ph_flg = flg & ~FLG_FNAME
            self.phase = P_SKIP_NUL
        elif flg & FLG_FCOMMENT != 0:
            self.ph_flg = flg & ~FLG_FCOMMENT
            self.phase = P_SKIP_NUL
        elif self.has_hcrc:
            self.ph_len = 0
            self.phase = P_HCRC
        else:
            self.crc = Crc32()
            self.member_bytes = 0
            self.phase = P_INFLATE

    def read_dyn[R: Reader](mut self, mut reader: R, mut out: List[UInt8]) raises -> Int:
        if self.phase == P_FAILED:
            raise Error(self.fail_msg)
        if self.phase == P_FAILED_IO:
            raise Error(self.fail_msg)
        if len(out) == 0:
            return 0
        var total_written = 0
        while True:
            var ph = self.phase
            if ph == P_GZIP_HEADER:
                self.copy_header_bytes(10)
                if not self.ph_first and (
                    (self.ph_len >= 1 and self.ph_buf[0] != 0x1F)
                    or (self.ph_len >= 2 and self.ph_buf[1] != 0x8B)
                ):
                    raise self.fail("TrailingData")
                if self.ph_len < 10:
                    if total_written > 0:
                        return total_written
                    if not self.fill_input(reader):
                        if not self.ph_first and self.ph_len == 0:
                            self.phase = P_DONE
                            return 0
                        if not self.ph_first and self.ph_len == 1:
                            raise self.fail("TrailingData")
                        raise self.fail("UnexpectedEof")
                    continue
                if (
                    self.ph_buf[0] != 0x1F
                    or self.ph_buf[1] != 0x8B
                    or self.ph_buf[2] != 8
                    or (Int(self.ph_buf[3]) & FLG_RESERVED) != 0
                ):
                    raise self.fail("InvalidHeader")
                if not self.ph_first:
                    self.inflater.reset_raw_member()
                var flg = Int(self.ph_buf[3])
                self.has_hcrc = (flg & FLG_FHCRC) != 0
                if self.has_hcrc:
                    self.hcrc = Crc32()
                    self.hcrc.update(self.ph_buf, 0, 10)
                self.ph_flg = flg
                self.next_gzip_phase()
            elif ph == P_EXTRA_LEN:
                self.copy_header_bytes(2)
                if self.ph_len < 2:
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
                    continue
                if self.has_hcrc:
                    self.hcrc.update(self.ph_buf, 0, 2)
                var xlen = Int(self.ph_buf[0]) | (Int(self.ph_buf[1]) << 8)
                if xlen > 0:
                    self.ph_remaining = xlen
                    self.phase = P_SKIP_EXTRA
                else:
                    self.next_gzip_phase()
            elif ph == P_SKIP_EXTRA:
                var take = min(self.ph_remaining, self.in_len - self.in_pos)
                if take > 0:
                    self.count_header(take)
                    if self.has_hcrc:
                        self.hcrc.update(self.in_buf, self.in_pos, self.in_pos + take)
                    self.in_pos += take
                    self.ph_remaining -= take
                if self.ph_remaining > 0:
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
                else:
                    self.next_gzip_phase()
            elif ph == P_SKIP_NUL:
                var avail_len = self.in_len - self.in_pos
                var rel = -1
                for i in range(self.in_pos, self.in_len):
                    if self.in_buf[i] == 0:
                        rel = i - self.in_pos
                        break
                if rel >= 0:
                    var take = rel + 1
                    self.count_header(take)
                    if self.has_hcrc:
                        self.hcrc.update(self.in_buf, self.in_pos, self.in_pos + take)
                    self.in_pos += take
                    self.next_gzip_phase()
                else:
                    if avail_len > 0:
                        self.count_header(avail_len)
                        if self.has_hcrc:
                            self.hcrc.update(self.in_buf, self.in_pos, self.in_len)
                        self.in_pos = self.in_len
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
            elif ph == P_HCRC:
                self.copy_header_bytes(2)
                if self.ph_len < 2:
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
                    continue
                var want = Int(self.ph_buf[0]) | (Int(self.ph_buf[1]) << 8)
                if Int(self.hcrc.checksum() & 0xFFFF) != want:
                    raise self.fail("InvalidHeader")
                self.crc = Crc32()
                self.member_bytes = 0
                self.phase = P_INFLATE
            elif ph == P_INFLATE:
                var p_consumed: Int
                var p_written: Int
                var p_done: Bool
                try:
                    var p = self.inflater.decompress(
                        self.in_buf, self.in_pos, self.in_len, out, total_written, len(out)
                    )
                    p_consumed = p.consumed
                    p_written = p.written
                    p_done = p.done
                except e:
                    raise self.fail(String(e))
                self.in_pos += p_consumed
                if p_written > 0:
                    if self.format == FORMAT_GZIP:
                        self.crc.update(out, total_written, total_written + p_written)
                        self.member_bytes += p_written
                    total_written += p_written
                if p_done:
                    if self.format == FORMAT_GZIP:
                        self.ph_len = 0
                        self.phase = P_TRAILER
                    else:
                        self.phase = P_CHECK_EOF
                elif total_written == len(out):
                    return total_written
                elif p_consumed == 0 and p_written == 0:
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
            elif ph == P_TRAILER:
                while self.ph_len < 8:
                    var byte: UInt8
                    var pb = self.inflater.pop_buffered_byte()
                    if pb >= 0:
                        byte = UInt8(pb)
                    elif self.in_pos < self.in_len:
                        byte = self.in_buf[self.in_pos]
                        self.in_pos += 1
                    else:
                        break
                    self.ph_buf[self.ph_len] = byte
                    self.ph_len += 1
                if self.ph_len < 8:
                    var r = self.pull_or_eof(reader, total_written)
                    if r >= 0:
                        return r
                    continue
                var b = self.ph_buf.copy()
                var expected_crc = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
                var expected_size = UInt32(b[4]) | (UInt32(b[5]) << 8) | (UInt32(b[6]) << 16) | (UInt32(b[7]) << 24)
                if self.crc.checksum() != expected_crc:
                    raise self.fail("ChecksumMismatch")
                if UInt32(self.member_bytes & 0xFFFFFFFF) != expected_size:
                    raise self.fail("LengthMismatch")
                if self.member_bytes == 0:
                    self.empty_members += 1
                    if self.empty_members > DEFAULT_MAX_CONSECUTIVE_EMPTY_MEMBERS:
                        raise self.fail("TooManyBlocks")
                else:
                    self.empty_members = 0
                self.header_seen = 0
                self.ph_len = 0
                self.ph_first = False
                self.phase = P_GZIP_HEADER
            elif ph == P_CHECK_EOF:
                if self.inflater.buffered_input() > 0 or self.in_pos < self.in_len:
                    raise self.fail("TrailingData")
                if total_written > 0:
                    return total_written
                if not self.fill_input(reader):
                    self.phase = P_DONE
                    return 0
                raise self.fail("TrailingData")
            elif ph == P_DONE:
                return total_written
            else:
                raise Error(self.fail_msg)


struct Decoder[R: Reader]:
    """Incremental `Read` adapter with a bounded 8 KiB input buffer and output byte cap."""

    var reader: Self.R
    var core: DecoderCore

    def __init__(out self, var reader: Self.R, format: Int, max_output_bytes: Int = INT_MAX):
        self.reader = reader^
        self.core = DecoderCore(format, max_output_bytes)

    def read(mut self, mut out: List[UInt8]) raises -> Int:
        return self.core.read_dyn(self.reader, out)

    def read_to_end(mut self, mut dst: List[UInt8]) raises:
        var buf = List[UInt8](length=4096, fill=0)
        while True:
            var n = self.read(buf)
            if n == 0:
                return
            for i in range(n):
                dst.append(buf[i])


struct Encoder[W: Writer]:
    """`Write` adapter: buffers input; `flush` emits a sync flush, `finish` the final block + trailer."""

    var writer: Self.W
    var format: Int
    var level: Int
    var buf: List[UInt8]
    var pending: List[UInt8]
    var pending_pos: Int
    var header_written: Bool
    var adler: Adler32
    var crc: Crc32
    var crc_len: Int
    var finished: Bool

    def __init__(out self, var writer: Self.W, format: Int, level: Int):
        self.writer = writer^
        self.format = format
        self.level = min(max(level, 0), 9)
        self.buf = List[UInt8]()
        self.pending = List[UInt8]()
        self.pending_pos = 0
        self.header_written = False
        self.adler = Adler32()
        self.crc = Crc32()
        self.crc_len = 0
        self.finished = False

    def write(mut self, data: List[UInt8], start: Int, end: Int) raises:
        if self.finished:
            raise Error("IO:BrokenPipe")
        for i in range(start, end):
            self.buf.append(data[i])

    def _write_header(mut self):
        if not self.header_written:
            if self.format == FORMAT_ZLIB:
                write_zlib_header(self.level, self.pending)
            elif self.format == FORMAT_GZIP:
                write_gzip_header(self.level, self.pending)
            self.header_written = True

    def _update_checksum(mut self):
        if self.format == FORMAT_ZLIB:
            self.adler.update(self.buf)
        elif self.format == FORMAT_GZIP:
            self.crc.update(self.buf)
            self.crc_len = (self.crc_len + len(self.buf)) & 0xFFFFFFFF

    def _drain(mut self) raises:
        while self.pending_pos < len(self.pending):
            var n: Int
            try:
                n = self.writer.write(self.pending, self.pending_pos)
            except e:
                if String(e) == "IO:Interrupted":
                    continue
                raise e^
            if n == 0:
                raise Error("IO:WriteZero")
            self.pending_pos += n
        self.pending.clear()
        self.pending_pos = 0

    def flush(mut self) raises:
        if self.finished:
            raise Error("IO:BrokenPipe")
        if len(self.buf) > 0:
            self._write_header()
            self._update_checksum()
            var d = Deflater()
            compress_raw_blocks(d, self.buf, self.level, False)
            self.pending.extend(d.out.copy())
            self.buf.clear()
        self._drain()
        self.writer.flush()

    def finish(mut self) raises:
        if self.finished:
            raise Error("IO:BrokenPipe")
        self.finished = True
        self._write_header()
        self._update_checksum()
        var d = Deflater()
        compress_raw_blocks(d, self.buf, self.level, True)
        self.pending.extend(d.out.copy())
        if self.format == FORMAT_ZLIB:
            var a = self.adler.finalize()
            self.pending.append(UInt8((a >> 24) & 0xFF))
            self.pending.append(UInt8((a >> 16) & 0xFF))
            self.pending.append(UInt8((a >> 8) & 0xFF))
            self.pending.append(UInt8(a & 0xFF))
        elif self.format == FORMAT_GZIP:
            var c = self.crc.finalize()
            for i in range(4):
                self.pending.append(UInt8((c >> UInt32(8 * i)) & 0xFF))
            for i in range(4):
                self.pending.append(UInt8((self.crc_len >> (8 * i)) & 0xFF))
        self._drain()
        self.writer.flush()
