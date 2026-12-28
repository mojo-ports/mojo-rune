# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/varint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_patch.error import MSG_UNEXPECTED_EOF, MSG_VARINT_OVERFLOW

comptime MAX_VARINT_LEN = 10
comptime CONTINUATION: UInt8 = 0x80
comptime PAYLOAD_MASK: UInt8 = 0x7f


def zigzag_encode(value: Int64) -> UInt64:
    var bits = bitcast[DType.uint64](value)
    var sign = UInt64(0)
    if value < 0:
        sign = ~sign
    return (bits << 1) ^ sign


def zigzag_decode(value: UInt64) -> Int64:
    var sign = UInt64(0)
    if value & 1 != 0:
        sign = ~sign
    return bitcast[DType.int64]((value >> 1) ^ sign)


def encode_u64(value: UInt64, mut dst: List[UInt8]) -> Int:
    var remaining = value
    var count = 1
    while remaining >= 0x80:
        dst.append(UInt8(remaining & 0x7f) | CONTINUATION)
        remaining >>= 7
        count += 1
    dst.append(UInt8(remaining))
    return count


def encode_i64(value: Int64, mut dst: List[UInt8]) -> Int:
    return encode_u64(zigzag_encode(value), dst)


struct VarintDecoder:
    var value: UInt64
    var shift: UInt64

    def __init__(out self):
        self.value = 0
        self.shift = 0

    def push(mut self, byte: UInt8) raises -> Optional[UInt64]:
        if self.shift == 63:
            if byte > 1:
                raise Error(MSG_VARINT_OVERFLOW)
            return self.value | (UInt64(byte) << 63)
        self.value |= UInt64(byte & PAYLOAD_MASK) << self.shift
        self.shift += 7
        if byte & CONTINUATION == 0:
            return self.value
        return None


def decode_u64(src: List[UInt8]) raises -> Tuple[UInt64, Int]:
    return decode_u64_at(src, 0)


def decode_u64_at(src: List[UInt8], start: Int) raises -> Tuple[UInt64, Int]:
    """Decodes the value and returns the byte count relative to start."""
    if start < 0:
        raise Error("negative varint offset")
    var decoder = VarintDecoder()
    for i in range(start, len(src)):
        var result = decoder.push(src[i])
        if result:
            return (result.value(), i - start + 1)
    raise Error(MSG_UNEXPECTED_EOF)
