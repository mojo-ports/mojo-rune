# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/f16.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact IEEE 754 binary16 <-> binary32 conversions (bit patterns as Int / Float32)."""

from std.memory import bitcast
from std.bit import count_leading_zeros

comptime F16_ZERO: Int = 0x0000
comptime F16_ONE: Int = 0x3C00
comptime F16_NAN: Int = 0x7E00
comptime F32_CANONICAL_NAN: UInt32 = 0x7FC00000


@always_inline
def f32_from_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


@always_inline
def f32_to_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


@always_inline
def f16_to_f32(bits: Int) -> Float32:
    """Widens a binary16 pattern (low 16 bits of `bits`); any NaN maps to 0x7FC00000.

    Branch-free for finite values: the half magnitude is shifted into f32 position and rescaled by 2^112
    (exact, also for subnormals); infinities and NaNs are selected afterwards.
    """
    var b = UInt32(bits & 0xFFFF)
    var sign = (b & 0x8000) << 16
    var abs_v = b & 0x7FFF
    var scaled = f32_to_bits(f32_from_bits(abs_v << 13) * f32_from_bits(0x77800000))
    var out = sign | (UInt32(0x7F800000) if abs_v == 0x7C00 else scaled)
    return f32_from_bits(F32_CANONICAL_NAN if abs_v > 0x7C00 else out)


def f32_to_f16(value: Float32) -> Int:
    """Narrows to binary16 with round-to-nearest-even; NaN maps to 0x7E00."""
    var bits = f32_to_bits(value)
    var sign = Int((bits >> 16) & 0x8000)
    var exp = Int((bits >> 23) & 0xFF)
    var mant = Int(bits & 0x007FFFFF)
    if exp == 255:
        if mant == 0:
            return sign | 0x7C00
        return F16_NAN
    var unbiased = exp - 127
    if unbiased > 15:
        return sign | 0x7C00
    if unbiased >= -14:
        var h_exp = (unbiased + 15) << 10
        var h_mant = mant >> 13
        var rem = mant & 0x1FFF
        var round_up = rem > 0x1000 or (rem == 0x1000 and (h_mant & 1) != 0)
        return sign | ((h_exp + h_mant + (1 if round_up else 0)) & 0xFFFF)
    if unbiased >= -25:
        var full_mant = mant | 0x00800000
        var shift = -1 - unbiased
        var h_mant = full_mant >> shift
        var half = 1 << (shift - 1)
        var rem = full_mant & ((1 << shift) - 1)
        var round_up = rem > half or (rem == half and (h_mant & 1) != 0)
        return sign | ((h_mant + (1 if round_up else 0)) & 0xFFFF)
    return sign
