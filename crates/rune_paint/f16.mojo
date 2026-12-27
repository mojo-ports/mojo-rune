# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/f16.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact IEEE-754 binary16 <-> binary32 bit conversion (round-to-nearest-even, NaN payload kept)."""
from std.memory import bitcast
from std.bit import count_leading_zeros


def f32_to_f16_bits(v: Float32) -> UInt16:
    var bits = bitcast[DType.uint32](v)
    var sign = UInt32((bits >> 16) & 0x8000)
    var exp = Int((bits >> 23) & 0xFF)
    var mant = bits & 0x007FFFFF
    if exp == 0xFF:
        if mant == 0:
            return UInt16(sign | 0x7C00)
        return UInt16(sign | 0x7E00 | (mant >> 13))
    var h_exp = exp - 112
    if h_exp >= 31:
        return UInt16(sign | 0x7C00)
    if h_exp <= 0:
        if h_exp < -10:
            return UInt16(sign)
        var sig = mant | 0x00800000
        var shift = UInt32(14 - h_exp)
        var q = sig >> shift
        var rem = sig & ((UInt32(1) << shift) - 1)
        var half = UInt32(1) << (shift - 1)
        var round_up = UInt32(0)
        if rem > half or (rem == half and (q & 1) != 0):
            round_up = 1
        return UInt16(sign | ((q + round_up) & 0xFFFF))
    var q = mant >> 13
    var rem = mant & 0x1FFF
    var round_up = UInt32(0)
    if rem > 0x1000 or (rem == 0x1000 and (q & 1) != 0):
        round_up = 1
    var rounded_mant = q + round_up
    var out_exp = UInt32(h_exp)
    if rounded_mant == 0x0400:
        rounded_mant = 0
        out_exp += 1
        if out_exp >= 31:
            return UInt16(sign | 0x7C00)
    return UInt16(sign | (out_exp << 10) | rounded_mant)


def f16_bits_to_f32(h: UInt16) -> Float32:
    var bits = UInt32(h)
    var sign = (bits & 0x8000) << 16
    var exp = (bits >> 10) & 0x1F
    var mant = bits & 0x03FF
    var out: UInt32
    if exp == 0:
        if mant == 0:
            out = sign
        else:
            var shift = UInt32(count_leading_zeros(mant)) - 21
            out = sign | ((113 - shift) << 23) | (((mant << shift) & 0x03FF) << 13)
    elif exp == 31:
        if mant == 0:
            out = sign | 0x7F800000
        else:
            out = sign | 0x7FC00000 | (mant << 13)
    else:
        out = sign | ((exp + 112) << 23) | (mant << 13)
    return bitcast[DType.float32](out)
