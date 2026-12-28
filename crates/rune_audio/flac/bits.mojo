# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/flac/bits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MSB-first bit reader, RFC 9639 UTF-8 coded integers, and FLAC CRC-8/CRC-16 checksums.

The reader is bit-at-a-time with the same observable results as the Rust reservoir reader:
same values, same error variants, same `byte_pos()` (floor of the consumed bit count), and the
same end-of-input state after an `UnexpectedEof`. The Rust slicing-by-8 table and the
`read_rice_partition_fast` path are not ported; `read_rice_partition` below is the per-value
loop that the fast path is specified to match.

`read_bits` covers 0..=63 bits. Rust also allows 64; no decoder call site in this port reaches 64,
so 64 is rejected with `InvalidData` here.
Errors are raised as `Error(<Rust Debug text of AudioError>)`.
"""


def crc8(data: List[UInt8], start: Int, end: Int) -> Int:
    """FLAC CRC-8 (polynomial 0x07, init 0, unreflected) over `data[start:end]`."""
    var crc = 0
    for i in range(start, end):
        crc = crc ^ Int(data[i])
        for _ in range(8):
            if (crc & 0x80) != 0:
                crc = ((crc << 1) ^ 0x07) & 0xFF
            else:
                crc = (crc << 1) & 0xFF
    return crc


def crc16(data: List[UInt8], start: Int, end: Int) -> Int:
    """FLAC CRC-16 (polynomial 0x8005, init 0, unreflected) over `data[start:end]`."""
    var crc = 0
    for i in range(start, end):
        crc = crc ^ (Int(data[i]) << 8)
        for _ in range(8):
            if (crc & 0x8000) != 0:
                crc = ((crc << 1) ^ 0x8005) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def zigzag_i64(folded: Int) -> Int:
    """Unfolds a zigzag-encoded unsigned Rice residual to a signed value."""
    return (folded >> 1) ^ -(folded & 1)


def sample_bounds(bits: Int) -> Tuple[Int, Int]:
    """Inclusive `(min, max)` of a two's-complement `bits`-wide value (`1 <= bits <= 63`)."""
    var half = 1 << (bits - 1)
    return (-half, half - 1)


struct BitReader(Copyable):
    """MSB-first reader over an owned copy of the stream bytes."""

    var data: List[UInt8]
    var bit_pos: Int
    var total_bits: Int

    def __init__(out self, var data: List[UInt8], byte_pos: Int):
        self.total_bits = 8 * len(data)
        self.data = data^
        self.bit_pos = 8 * byte_pos

    def byte_pos(self) -> Int:
        return self.bit_pos // 8

    def is_at_end(self) -> Bool:
        return self.bit_pos >= self.total_bits

    def remaining_bits(self) -> Int:
        if self.bit_pos >= self.total_bits:
            return 0
        return self.total_bits - self.bit_pos

    def _eof(mut self) raises:
        # Rust drops the cache and moves to the end of the input before reporting EOF.
        if self.bit_pos < self.total_bits:
            self.bit_pos = self.total_bits
        raise Error("UnexpectedEof")

    def _bit(mut self) -> Int:
        var b = Int(self.data[self.bit_pos >> 3])
        var v = (b >> (7 - (self.bit_pos & 7))) & 1
        self.bit_pos += 1
        return v

    def read_byte(mut self) raises -> Int:
        return self.read_bits(8)

    def read_u16_be(mut self) raises -> Int:
        return self.read_bits(16)

    def read_bits(mut self, bits: Int) raises -> Int:
        """Reads `bits` (`0..=63`) unsigned bits MSB first."""
        if bits == 0:
            return 0
        if bits < 0 or bits > 63:
            raise Error("InvalidData")
        if self.remaining_bits() < bits:
            self._eof()
        var v = 0
        for _ in range(bits):
            v = (v << 1) | self._bit()
        return v

    def read_signed(mut self, bits: Int) raises -> Int:
        """Two's-complement signed `bits` (`1..=63`) bits."""
        if bits == 0 or bits > 63:
            raise Error("InvalidData")
        var raw = self.read_bits(bits)
        if raw >= (1 << (bits - 1)):
            raw = raw - (1 << bits)
        return raw

    def read_unary_bounded(mut self, max_zeros: Int) raises -> Int:
        """Counts zero bits up to and consuming the terminating 1; InvalidData past `max_zeros`."""
        var count = 0
        while True:
            if self.bit_pos >= self.total_bits:
                raise Error("UnexpectedEof")
            if self._bit() == 1:
                return count
            count += 1
            if count > max_zeros:
                raise Error("InvalidData")

    def read_rice(mut self, param: Int, max_zeros: Int) raises -> Int:
        """One Rice-coded unsigned value `(quotient << param) | remainder` (`param <= 31`)."""
        var quotient = self.read_unary_bounded(max_zeros)
        var rem = self.read_bits(param)
        return (quotient << param) | rem

    def read_rice_partition(
        mut self, param: Int, max_folded: Int, count: Int
    ) raises -> List[Int]:
        """Decodes `count` Rice/Rice2 residuals with the Rust slack and bound rules."""
        if param > 31:
            raise Error("InvalidData")
        var min_step = 1 + param
        var total_min = count * min_step
        var rem_bits = self.remaining_bits()
        if rem_bits < total_min:
            raise Error("UnexpectedEof")
        var slack = rem_bits - total_min
        var q_cap = max_folded >> param
        if q_cap > 0xFFFF_FFFF:
            q_cap = 0xFFFF_FFFF
        var out = List[Int]()
        for _ in range(count):
            var max_q = q_cap if q_cap < slack else slack
            var folded = self.read_rice(param, max_q)
            slack -= folded >> param
            if folded > max_folded:
                raise Error("InvalidData")
            out.append(zigzag_i64(folded))
        return out^

    def align_to_byte_zero(mut self) raises:
        """Advances to the next byte boundary; non-zero padding bits are InvalidData."""
        var rem = (8 - self.bit_pos % 8) % 8
        if rem == 0:
            return
        var pad = self.read_bits(rem)
        if pad != 0:
            raise Error("InvalidData")

    def read_utf8(mut self, max_bytes: Int) raises -> Int:
        """RFC 9639 UTF-8-like coded frame number (up to 6 bytes) or sample number (up to 7)."""
        var first = self.read_byte()
        var length: Int
        var min_value: Int
        var value: Int
        if first <= 0x7F:
            return first
        elif first >= 0xC0 and first <= 0xDF:
            length = 2
            min_value = 0x80
            value = first & 0x1F
        elif first >= 0xE0 and first <= 0xEF:
            length = 3
            min_value = 0x800
            value = first & 0x0F
        elif first >= 0xF0 and first <= 0xF7:
            length = 4
            min_value = 0x1_0000
            value = first & 0x07
        elif first >= 0xF8 and first <= 0xFB:
            length = 5
            min_value = 0x20_0000
            value = first & 0x03
        elif first == 0xFC or first == 0xFD:
            length = 6
            min_value = 0x400_0000
            value = first & 0x01
        elif first == 0xFE:
            length = 7
            min_value = 0x8000_0000
            value = 0
        else:
            raise Error("InvalidHeader")
        if length > max_bytes:
            raise Error("InvalidHeader")
        for _ in range(1, length):
            var cont = self.read_byte()
            if (cont & 0xC0) != 0x80:
                raise Error("InvalidHeader")
            value = (value << 6) | (cont & 0x3F)
        if value < min_value:
            raise Error("InvalidHeader")
        return value
