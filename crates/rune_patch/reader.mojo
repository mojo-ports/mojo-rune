# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/reader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming bipatch 1.0.0 reader with lossless WouldBlock resumption, Interrupted retries
(including absolute seeks), and deferred error delivery after returning completed bytes.

Deviations (recorded): Mojo has no std::io::Read/Seek. The two streams are the traits
ByteSource and SeekSource below and are passed to each read() call instead of being owned by the
Reader (a generic struct parameter with a trait bound does not compile in Mojo 1.3). The io error
kinds are the messages IO_WOULD_BLOCK and IO_INTERRUPTED. File and OS stream sources are not
ported: a source is any type implementing the trait (the tests use in-memory and scripted ones).
"""
from rune_patch.apply import (
    HEADER_LEN, NO_LIMIT, check_output_limit, checked_advance_old, parse_header,
)
from rune_patch.error import (
    MSG_OLD_OUT_OF_BOUNDS, MSG_READER_FAILED, MSG_UNEXPECTED_EOF,
)
from rune_patch.varint import VarintDecoder, zigzag_decode

comptime IO_WOULD_BLOCK = "io error: WouldBlock"
comptime IO_INTERRUPTED = "io error: Interrupted"

comptime SEEK_START = 0
comptime SEEK_CURRENT = 1
comptime SEEK_END = 2

comptime CHUNK_BUF_LEN = 4096
comptime SCRATCH_LEN = CHUNK_BUF_LEN * 2

comptime ST_READ_ADD_LEN = 0
comptime ST_ADD_READ_DIFF = 1
comptime ST_ADD_READ_OLD = 2
comptime ST_ADD_DRAIN = 3
comptime ST_READ_COPY_LEN = 4
comptime ST_COPY = 5
comptime ST_READ_SEEK = 6
comptime ST_SEEK_OLD = 7
comptime ST_DONE = 8
comptime ST_PENDING = 9
comptime ST_FAILED = 10


trait ByteSource:
    """A `Read`: fills dst[start..start+n] and returns the count; 0 means end of stream.
    Raises IO_WOULD_BLOCK, IO_INTERRUPTED, or another message for a failure."""

    def read_into(mut self, mut dst: List[UInt8], start: Int, n: Int) raises -> Int:
        ...


trait SeekSource(ByteSource):
    """A `Seek`: whence is SEEK_START, SEEK_CURRENT or SEEK_END; returns the new absolute offset."""

    def seek_to(mut self, whence: Int, offset: Int) raises -> Int:
        ...


def _add8(a: UInt8, b: UInt8) -> UInt8:
    return UInt8((Int(a) + Int(b)) % 256)


def _read_some[P: ByteSource](
    mut src: P, mut dst: List[UInt8], start: Int, n: Int, eof_msg: String
) raises -> Int:
    """read_some_retry: Interrupted is retried; a 0-byte read raises eof_msg."""
    while True:
        try:
            var got = src.read_into(dst, start, n)
            if got == 0:
                raise Error(eof_msg)
            return got
        except e:
            if String(e) != IO_INTERRUPTED:
                raise e^


def _read_exact[P: ByteSource](mut src: P, mut dst: List[UInt8], eof_msg: String) raises:
    var filled = 0
    var n = len(dst)
    while filled < n:
        var got = _read_some(src, dst, filled, n - filled, eof_msg)
        filled += got


def _seek_retry[S: SeekSource](mut src: S, whence: Int, offset: Int) raises -> Int:
    while True:
        try:
            return src.seek_to(whence, offset)
        except e:
            if String(e) != IO_INTERRUPTED:
                raise e^


struct Reader(Movable):
    """Streaming reader. The streams are passed to read(); see the module doc for the deviation."""

    var old_pos: Int
    var old_len: Int
    var written: UInt64
    var max_out: UInt64
    var state: Int
    var decoder: VarintDecoder
    var started: Bool
    var remaining: UInt64
    var chunk_len: Int
    var filled: Int
    var drain_pos: Int
    var dest: Int
    var acc: Int
    var pending: String
    var scratch: List[UInt8]

    def __init__(out self, old_len: Int, old_pos: Int, max_out: UInt64):
        self.old_pos = old_pos
        self.old_len = old_len
        self.written = 0
        self.max_out = max_out
        self.state = ST_READ_ADD_LEN
        self.decoder = VarintDecoder()
        self.started = False
        self.remaining = 0
        self.chunk_len = 0
        self.filled = 0
        self.drain_pos = 0
        self.dest = 0
        self.acc = 0
        self.pending = ""
        self.scratch = List[UInt8](length=SCRATCH_LEN, fill=0)

    def bytes_written(self) -> UInt64:
        return self.written

    def _enter_copy_len(mut self):
        self.state = ST_READ_COPY_LEN
        self.decoder = VarintDecoder()

    def _enter_add_len(mut self):
        self.state = ST_READ_ADD_LEN
        self.decoder = VarintDecoder()
        self.started = False

    def _enter_seek(mut self):
        self.state = ST_READ_SEEK
        self.decoder = VarintDecoder()

    def _step_varint[P: ByteSource](mut self, mut patch: P, allow_eof: Bool) raises -> Optional[UInt64]:
        """step_varint: one byte at a time; a clean end (no byte yet, allow_eof) returns None."""
        var byte = List[UInt8](length=1, fill=0)
        while True:
            var got = _read_retry_raw(patch, byte)
            if got == 0:
                if allow_eof and not self.started:
                    return None
                raise Error(MSG_UNEXPECTED_EOF)
            self.started = True
            var value = self.decoder.push(byte[0])
            if value:
                return value

    def _read_inner[P: ByteSource, S: SeekSource](
        mut self, mut patch: P, mut old: S, mut buf: List[UInt8]
    ) raises:
        var blen = len(buf)
        var bpos = 0
        while bpos < blen:
            if self.state == ST_READ_ADD_LEN:
                var add_raw = self._step_varint(patch, True)
                if not add_raw:
                    self.state = ST_DONE
                    break
                var add = add_raw.value()
                check_output_limit(self.written, add, self.max_out)
                if add > UInt64(self.old_len - self.old_pos):
                    raise Error(MSG_OLD_OUT_OF_BOUNDS)
                if add == 0:
                    self._enter_copy_len()
                else:
                    self.state = ST_ADD_READ_DIFF
                    self.remaining = add
                    self.chunk_len = 0
                    self.filled = 0
            elif self.state == ST_ADD_READ_DIFF:
                if self.remaining == 0:
                    self._enter_copy_len()
                    continue
                if self.chunk_len == 0:
                    var cap = min(self.remaining, UInt64(blen - bpos), UInt64(CHUNK_BUF_LEN))
                    self.chunk_len = Int(cap)
                var target = self.chunk_len
                while self.filled < target:
                    var got = _read_some(patch, self.scratch, self.filled, target - self.filled, MSG_UNEXPECTED_EOF)
                    self.filled += got
                self.state = ST_ADD_READ_OLD
                self.filled = 0
            elif self.state == ST_ADD_READ_OLD:
                var target = self.chunk_len
                var direct = False
                var emit: Int
                if self.filled == 0 and blen - bpos >= target:
                    var got = _read_some(old, buf, bpos, target, MSG_OLD_OUT_OF_BOUNDS)
                    self.old_pos += got
                    if got == target:
                        for i in range(target):
                            buf[bpos + i] = _add8(buf[bpos + i], self.scratch[i])
                        direct = True
                    else:
                        for i in range(got):
                            self.scratch[CHUNK_BUF_LEN + i] = buf[bpos + i]
                        self.filled = got
                if direct:
                    emit = target
                else:
                    while self.filled < target:
                        var got = _read_some(
                            old, self.scratch, CHUNK_BUF_LEN + self.filled,
                            target - self.filled, MSG_OLD_OUT_OF_BOUNDS,
                        )
                        self.filled += got
                        self.old_pos += got
                    for i in range(target):
                        self.scratch[CHUNK_BUF_LEN + i] = _add8(
                            self.scratch[CHUNK_BUF_LEN + i], self.scratch[i]
                        )
                    emit = min(target, blen - bpos)
                    for i in range(emit):
                        buf[bpos + i] = self.scratch[CHUNK_BUF_LEN + i]
                self.written += UInt64(emit)
                self.acc += emit
                bpos += emit
                var rem = self.remaining - UInt64(emit)
                if emit < target:
                    self.state = ST_ADD_DRAIN
                    self.remaining = rem
                    self.chunk_len = target
                    self.drain_pos = emit
                elif rem == 0:
                    self._enter_copy_len()
                else:
                    self.state = ST_ADD_READ_DIFF
                    self.remaining = rem
                    self.chunk_len = 0
                    self.filled = 0
            elif self.state == ST_ADD_DRAIN:
                var avail = self.chunk_len - self.drain_pos
                var emit = min(avail, blen - bpos)
                for i in range(emit):
                    buf[bpos + i] = self.scratch[CHUNK_BUF_LEN + self.drain_pos + i]
                self.written += UInt64(emit)
                self.acc += emit
                bpos += emit
                var rem = self.remaining - UInt64(emit)
                var next_pos = self.drain_pos + emit
                if next_pos < self.chunk_len:
                    self.remaining = rem
                    self.drain_pos = next_pos
                elif rem == 0:
                    self._enter_copy_len()
                else:
                    self.state = ST_ADD_READ_DIFF
                    self.remaining = rem
                    self.chunk_len = 0
                    self.filled = 0
            elif self.state == ST_READ_COPY_LEN:
                var copy_raw = self._step_varint(patch, False).value()
                check_output_limit(self.written, copy_raw, self.max_out)
                if copy_raw == 0:
                    self._enter_seek()
                else:
                    self.state = ST_COPY
                    self.remaining = copy_raw
            elif self.state == ST_COPY:
                if self.remaining == 0:
                    self._enter_seek()
                    continue
                var n = Int(min(self.remaining, UInt64(blen - bpos)))
                var got = _read_some(patch, buf, bpos, n, MSG_UNEXPECTED_EOF)
                self.written += UInt64(got)
                self.acc += got
                bpos += got
                self.remaining -= UInt64(got)
                if self.remaining == 0:
                    self._enter_seek()
            elif self.state == ST_READ_SEEK:
                var seek_raw = self._step_varint(patch, False).value()
                var seek = zigzag_decode(seek_raw)
                var dest = checked_advance_old(self.old_pos, seek, self.old_len)
                if dest == self.old_pos:
                    self._enter_add_len()
                else:
                    self.state = ST_SEEK_OLD
                    self.dest = dest
            elif self.state == ST_SEEK_OLD:
                _ = _seek_retry(old, SEEK_START, self.dest)
                self.old_pos = self.dest
                self._enter_add_len()
            elif self.state == ST_DONE:
                break
            else:
                # ST_PENDING and ST_FAILED are handled by read(); reaching here is a bug.
                raise Error(MSG_READER_FAILED)

    def read[P: ByteSource, S: SeekSource](
        mut self, mut patch: P, mut old: S, mut buf: List[UInt8]
    ) raises -> Int:
        """read_dyn: fills buf and returns the count; 0 at a clean end or for an empty buf."""
        if self.state == ST_FAILED:
            raise Error(MSG_READER_FAILED)
        if self.state == ST_DONE:
            return 0
        if self.state == ST_PENDING:
            if len(buf) == 0:
                return 0
            self.state = ST_FAILED
            raise Error(self.pending)
        if len(buf) == 0:
            return 0
        self.acc = 0
        try:
            self._read_inner(patch, old, buf)
            return self.acc
        except e:
            var err = String(e)
            if err == IO_WOULD_BLOCK:
                if self.acc > 0:
                    return self.acc
                raise e^
            if self.acc > 0:
                self.state = ST_PENDING
                self.pending = err
                return self.acc
            self.state = ST_FAILED
            raise e^


def _read_retry_raw[P: ByteSource](mut src: P, mut dst: List[UInt8]) raises -> Int:
    """A single-byte read that retries Interrupted; returns 0 at end of stream."""
    while True:
        try:
            return src.read_into(dst, 0, 1)
        except e:
            if String(e) != IO_INTERRUPTED:
                raise e^


def open_reader[P: ByteSource, S: SeekSource](
    mut patch: P, mut old: S, max_out: UInt64
) raises -> Reader:
    """Reads and validates the 8-byte header, then records the base length and cursor."""
    var header = List[UInt8](length=HEADER_LEN, fill=0)
    _read_exact(patch, header, MSG_UNEXPECTED_EOF)
    parse_header(header)
    var old_pos = _seek_retry(old, SEEK_CURRENT, 0)
    var old_len = _seek_retry(old, SEEK_END, 0)
    _ = _seek_retry(old, SEEK_START, old_pos)
    if old_pos > old_len:
        raise Error(MSG_OLD_OUT_OF_BOUNDS)
    return Reader(old_len, old_pos, max_out)


def open_reader_unlimited[P: ByteSource, S: SeekSource](mut patch: P, mut old: S) raises -> Reader:
    return open_reader(patch, old, NO_LIMIT)
