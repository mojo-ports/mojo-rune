# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/bits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis LSB-first bit reader and header helpers.

Errors are raised as `Error(<Rust Debug text of VorbisError>)`.

Deviations from upstream `vorbis/bits.rs`:
- The reader is position-based (no 64-bit reservoir). Results and error variants are identical on
  every path: a failed `read_bits` moves the position to the end, as the Rust reservoir drain does.
- `reserve_exact` and `alloc_zeroed` are not modelled (Mojo lists allocate on demand).
"""

from std.memory import bitcast


def is_finite_f32(x: Float32) -> Bool:
    """False for NaN and infinities (x - x is NaN unless x is finite)."""
    return (x - x) == 0.0


def ilog(x: Int) -> Int:
    """Number of bits needed to represent `x` (0 for `x <= 0`)."""
    if x <= 0:
        return 0
    var n = 0
    var v = x
    while v > 0:
        n += 1
        v >>= 1
    return n


def float32_unpack(val: Int) -> Float32:
    """Vorbis float32 (21-bit mantissa, 10-bit biased exponent, sign bit) to `Float32`."""
    var raw_mantissa = val & 0x001F_FFFF
    if raw_mantissa == 0:
        return Float32(0.0)
    var mantissa: Int
    if (val & 0x8000_0000) != 0:
        mantissa = -raw_mantissa
    else:
        mantissa = raw_mantissa
    var exponent = (val & 0x7FE0_0000) >> 21
    var biased = UInt64(exponent - 788 + 1023)
    var scale = bitcast[DType.float64](biased << 52)
    return Float32(Float64(mantissa) * scale)


def checked_pow_le(base: Int, exp: Int, limit: Int) -> Bool:
    """`base ** exp <= limit` without overflow (`exp == 0` gives `1 <= limit`)."""
    if exp == 0:
        return 1 <= limit
    if base <= 1:
        return base <= limit
    var acc = 1
    for _ in range(exp):
        if acc > limit // base:
            return False
        acc = acc * base
        if acc > limit:
            return False
    return True


def lookup1_values(entries: Int, dimensions: Int) -> Int:
    """Largest `r` with `r ** dimensions <= entries` (Vorbis lookup type 1)."""
    if entries == 0 or dimensions == 0:
        return 0
    if dimensions == 1:
        return entries
    var lo = 0
    var hi = entries
    while lo < hi:
        var mid = lo + (hi - lo + 1) // 2
        if checked_pow_le(mid, dimensions, entries):
            lo = mid
        else:
            hi = mid - 1
    return lo


struct BitReader(Copyable):
    """LSB-first reader over `data`, starting at byte `byte_pos`."""

    var data: List[UInt8]
    var pos: Int
    var total: Int

    def __init__(out self, var data: List[UInt8], byte_pos: Int):
        self.total = len(data) * 8
        self.data = data^
        self.pos = byte_pos * 8

    def _bit_at(self, p: Int) -> Int:
        return (Int(self.data[p >> 3]) >> (p & 7)) & 1

    def read_bit_or_eof(mut self) -> Int:
        """Next bit (0 or 1), or -1 at end of data."""
        if self.pos >= self.total:
            return -1
        var b = self._bit_at(self.pos)
        self.pos += 1
        return b

    def read_bit(mut self) raises -> Bool:
        var b = self.read_bit_or_eof()
        if b < 0:
            raise Error("UnexpectedEof")
        return b == 1

    def read_bits(mut self, count: Int) raises -> Int:
        if count == 0:
            return 0
        if count > 32:
            raise Error("InvalidPacket")
        if self.pos + count > self.total:
            # Rust drains the reservoir here: every later read fails too.
            self.pos = self.total
            raise Error("UnexpectedEof")
        var val = 0
        for i in range(count):
            val |= self._bit_at(self.pos + i) << i
        self.pos += count
        return val

    def peek_u10(self) -> Int:
        """The next 10 bits without consuming them, or -1 when fewer than 10 remain."""
        if self.pos + 10 > self.total:
            return -1
        var val = 0
        for i in range(10):
            val |= self._bit_at(self.pos + i) << i
        return val

    def consume(mut self, count: Int):
        self.pos += count


def read_u32_le(data: List[UInt8], mut pos: Int) raises -> Int:
    if pos + 4 > len(data):
        raise Error("UnexpectedEof")
    var v = (
        Int(data[pos])
        | (Int(data[pos + 1]) << 8)
        | (Int(data[pos + 2]) << 16)
        | (Int(data[pos + 3]) << 24)
    )
    pos += 4
    return v


def advance_checked(pos: Int, delta: Int, total: Int) raises -> Int:
    var nxt = pos + delta
    if nxt > total or nxt < pos:
        raise Error("UnexpectedEof")
    return nxt
