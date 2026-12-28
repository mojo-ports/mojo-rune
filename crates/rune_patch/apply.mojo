# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""bipatch 1.0.0 application: slice API with output limits, and the incremental SliceReader."""
from rune_patch.error import (
    MSG_OLD_OUT_OF_BOUNDS, MSG_READER_FAILED, MSG_SEEK_OUT_OF_BOUNDS, MSG_UNEXPECTED_EOF,
    msg_output_exceeded, msg_output_overflow, msg_wrong_magic, msg_wrong_version,
)
from rune_patch.varint import decode_u64_at, zigzag_decode

comptime MAGIC: UInt32 = 0xB1DF
comptime VERSION: UInt32 = 0x1000
comptime HEADER_LEN = 8
comptime NO_LIMIT: UInt64 = ~UInt64(0)

comptime STATE_READ_ADD_LEN = 0
comptime STATE_ADD = 1
comptime STATE_COPY = 2
comptime STATE_DONE = 3
comptime STATE_PENDING = 4
comptime STATE_FAILED = 5


def _read_u32(data: List[UInt8], start: Int) -> UInt32:
    return UInt32(data[start]) | (UInt32(data[start + 1]) << 8) | (
        UInt32(data[start + 2]) << 16
    ) | (UInt32(data[start + 3]) << 24)


def _wrapping_add(a: UInt8, b: UInt8) -> UInt8:
    return UInt8((Int(a) + Int(b)) % 256)


def parse_header(data: List[UInt8]) raises:
    if len(data) < HEADER_LEN:
        raise Error(MSG_UNEXPECTED_EOF)
    var magic = _read_u32(data, 0)
    if magic != MAGIC:
        raise Error(msg_wrong_magic(MAGIC, magic))
    var version = _read_u32(data, 4)
    if version != VERSION:
        raise Error(msg_wrong_version(VERSION, version))


def check_output_limit(written: UInt64, delta: UInt64, max_out: UInt64) raises:
    if delta > UInt64(0xFFFF_FFFF_FFFF_FFFF) - written:
        raise Error(msg_output_overflow(max_out))
    var next = written + delta
    if next > max_out:
        raise Error(msg_output_exceeded(next, max_out))


def check_slice_len(written: UInt64, raw: UInt64, max_out: UInt64) raises -> UInt64:
    """Output-limit check only. Returns the raw u64 length: it must not be converted to Int
    before the base/patch bounds checks, since values above Int.MAX wrap to negative."""
    check_output_limit(written, raw, max_out)
    return raw


def checked_advance_old(pos: Int, delta: Int64, length: Int) raises -> Int:
    if delta >= 0:
        if UInt64(delta) > UInt64(length - pos):
            raise Error(MSG_SEEK_OUT_OF_BOUNDS)
        return pos + Int(delta)
    if delta < -Int64(pos):
        raise Error(MSG_SEEK_OUT_OF_BOUNDS)
    return pos + Int(delta)


def _patch_into(
    old: List[UInt8], data: List[UInt8], mut out: List[UInt8], max_out: UInt64
) raises -> UInt64:
    """Appends the patch output and returns the number of bytes appended (no rollback here)."""
    parse_header(data)
    var pos = HEADER_LEN
    var old_pos = 0
    var written: UInt64 = 0
    while pos < len(data):
        var add = decode_u64_at(data, pos)
        pos += add[1]
        var add_len = check_slice_len(written, add[0], max_out)
        if add_len > UInt64(len(old) - old_pos):
            raise Error(MSG_OLD_OUT_OF_BOUNDS)
        if add_len > UInt64(len(data) - pos):
            raise Error(MSG_UNEXPECTED_EOF)
        var add_n = Int(add_len)
        for i in range(add_n):
            out.append(_wrapping_add(old[old_pos + i], data[pos + i]))
        old_pos += add_n
        pos += add_n
        written += add_len

        var copy = decode_u64_at(data, pos)
        pos += copy[1]
        var copy_len = check_slice_len(written, copy[0], max_out)
        if copy_len > UInt64(len(data) - pos):
            raise Error(MSG_UNEXPECTED_EOF)
        var copy_n = Int(copy_len)
        for i in range(copy_n):
            out.append(data[pos + i])
        pos += copy_n
        written += copy_len

        var seek_rec = decode_u64_at(data, pos)
        pos += seek_rec[1]
        old_pos = checked_advance_old(old_pos, zigzag_decode(seek_rec[0]), len(old))
    return written


def patch_into_with_limit(
    old: List[UInt8], data: List[UInt8], mut out: List[UInt8], limit: UInt64
) raises -> Int:
    """Appends at most limit bytes and restores the original length on error."""
    var start = len(out)
    try:
        var written = _patch_into(old, data, out, limit)
        return Int(written)
    except err:
        while len(out) > start:
            _ = out.pop()
        raise err^


def patch_into(old: List[UInt8], data: List[UInt8], mut out: List[UInt8]) raises -> Int:
    return patch_into_with_limit(old, data, out, NO_LIMIT)


def patch_with_limit(old: List[UInt8], data: List[UInt8], limit: UInt64) raises -> List[UInt8]:
    """Applies a complete patch with a cap on the reconstructed byte count."""
    var out = List[UInt8]()
    _ = patch_into_with_limit(old, data, out, limit)
    return out^


def patch(old: List[UInt8], data: List[UInt8]) raises -> List[UInt8]:
    return patch_with_limit(old, data, NO_LIMIT)


struct SliceReader(Movable):
    """Incremental reader: read(buf) fills buf (its length) with reconstructed bytes.

    If bytes were already produced before a later record fails, read returns them first and the
    error is raised by the following call (Rust PendingError).
    """

    var patch: List[UInt8]
    var old: List[UInt8]
    var patch_pos: Int
    var old_pos: Int
    var written: UInt64
    var max_out: UInt64
    var state: Int
    var remaining: Int
    var pending: String
    var acc: Int

    def __init__(out self, var patch: List[UInt8], var old: List[UInt8], max_out: UInt64) raises:
        parse_header(patch)
        self.patch = patch^
        self.old = old^
        self.patch_pos = HEADER_LEN
        self.old_pos = 0
        self.written = 0
        self.max_out = max_out
        self.state = STATE_READ_ADD_LEN
        self.remaining = 0
        self.pending = ""
        self.acc = 0

    def bytes_written(self) -> UInt64:
        return self.written

    def patch_remaining(self) -> Int:
        return len(self.patch) - self.patch_pos

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        if self.state == STATE_FAILED:
            raise Error(MSG_READER_FAILED)
        if self.state == STATE_DONE:
            return 0
        if self.state == STATE_PENDING:
            if len(buf) == 0:
                return 0
            self.state = STATE_FAILED
            raise Error(self.pending)
        if len(buf) == 0:
            return 0
        self.acc = 0
        try:
            self._read_inner(buf)
            return self.acc
        except err:
            if self.acc > 0:
                self.state = STATE_PENDING
                self.pending = String(err)
                return self.acc
            self.state = STATE_FAILED
            raise err^

    def _read_inner(mut self, mut buf: List[UInt8]) raises:
        var bpos = 0
        var blen = len(buf)
        while bpos < blen:
            if self.state == STATE_READ_ADD_LEN:
                if self.patch_pos == len(self.patch):
                    self.state = STATE_DONE
                    break
                var add = decode_u64_at(self.patch, self.patch_pos)
                self.patch_pos += add[1]
                var add_len = check_slice_len(self.written, add[0], self.max_out)
                if add_len > UInt64(len(self.old) - self.old_pos):
                    raise Error(MSG_OLD_OUT_OF_BOUNDS)
                if add_len > UInt64(len(self.patch) - self.patch_pos):
                    raise Error(MSG_UNEXPECTED_EOF)
                self.state = STATE_ADD
                self.remaining = Int(add_len)
            elif self.state == STATE_ADD:
                var n = min(self.remaining, blen - bpos)
                for i in range(n):
                    buf[bpos + i] = _wrapping_add(
                        self.old[self.old_pos + i], self.patch[self.patch_pos + i]
                    )
                self.old_pos += n
                self.patch_pos += n
                self.written += UInt64(n)
                self.acc += n
                bpos += n
                var rem = self.remaining - n
                if rem == 0:
                    var copy = decode_u64_at(self.patch, self.patch_pos)
                    self.patch_pos += copy[1]
                    var copy_len = check_slice_len(self.written, copy[0], self.max_out)
                    if copy_len > UInt64(len(self.patch) - self.patch_pos):
                        raise Error(MSG_UNEXPECTED_EOF)
                    self.state = STATE_COPY
                    self.remaining = Int(copy_len)
                else:
                    self.remaining = rem
            elif self.state == STATE_COPY:
                var n = min(self.remaining, blen - bpos)
                for i in range(n):
                    buf[bpos + i] = self.patch[self.patch_pos + i]
                self.patch_pos += n
                self.written += UInt64(n)
                self.acc += n
                bpos += n
                var rem = self.remaining - n
                if rem == 0:
                    var seek_rec = decode_u64_at(self.patch, self.patch_pos)
                    self.patch_pos += seek_rec[1]
                    self.old_pos = checked_advance_old(
                        self.old_pos, zigzag_decode(seek_rec[0]), len(self.old)
                    )
                    self.state = STATE_READ_ADD_LEN
                else:
                    self.remaining = rem
            elif self.state == STATE_DONE:
                break
            elif self.state == STATE_PENDING:
                raise Error(self.pending)
            else:
                raise Error(MSG_READER_FAILED)
