# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic `exp`, `sin` and `cos` built from IEEE-754 operations and fused multiply-add.

The fused path (aarch64, x86-64 with FMA) is what upstream selects on Apple silicon; `FUSED` can
be set to False to get the non-fused path. Estrin polynomials, Cody-Waite reduction and an exact
Payne-Hanek reduction for |x| > 1e5 are ported one to one.
"""
from std.math import fma as _fma, floor, isfinite, inf
from std.memory import bitcast

comptime FUSED = True

comptime LOG2_E: Float32 = 1.4426950408889634
comptime LN2_HI: Float32 = 6.9314575e-1
comptime LN2_LO: Float32 = 1.4286068e-6
comptime ONE_SIXTH: Float32 = Float32(1.0) / Float32(6.0)
comptime ONE_120: Float32 = Float32(1.0) / Float32(120.0)
comptime ONE_24: Float32 = Float32(1.0) / Float32(24.0)
comptime ONE_720: Float32 = Float32(1.0) / Float32(720.0)
comptime ONE_5040: Float32 = Float32(1.0) / Float32(5040.0)
comptime ONE_362880: Float32 = Float32(1.0) / Float32(362880.0)
comptime ONE_40320: Float32 = Float32(1.0) / Float32(40320.0)
comptime ONE_3628800: Float32 = Float32(1.0) / Float32(3628800.0)
comptime FRAC_2_PI_F32: Float32 = 0.6366197723675814
comptime FRAC_2_PI_F64: Float64 = 0.6366197723675814
comptime FRAC_PI_2_F64: Float64 = 1.5707963267948966


@always_inline
def fma(a: Float32, b: Float32, c: Float32) -> Float32:
    """`a*b + c`, fused (one rounding) when FUSED."""
    comptime if FUSED:
        return _fma(a, b, c)
    else:
        return a * b + c


@always_inline
def round_away(x: Float32) -> Float32:
    """Rust `f32::round`: half away from zero (Mojo's `round` is half-to-even)."""
    var a = abs(x)
    var f = floor(a)
    var r = f + Float32(1.0) if a - f >= 0.5 else f
    return -r if x < 0.0 else r


@always_inline
def _from_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


@always_inline
def _to_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def exp(x: Float32) -> Float32:
    """e^x with relative error under 3e-7 for x in [-87, 88]. Below that 0; above, inf."""
    var xc = min(max(x, Float32(-87.0)), Float32(88.0))
    var k = round_away(xc * LOG2_E)
    var r = fma(-k, LN2_LO, fma(-k, LN2_HI, xc))
    var r2 = r * r
    var a = Float32(1.0) + r
    var b = fma(r, ONE_SIXTH, 0.5)
    var c = fma(r, ONE_120, ONE_24)
    var p = fma(r2, fma(r2, fma(r2, ONE_720, c), b), a)
    var bits = (k.cast[DType.int32]() + 127).cast[DType.uint32]() << 23
    var y = p * _from_bits(bits)
    if x < -87.0:
        return 0.0
    if x > 88.0:
        return inf[DType.float32]()
    return y


def sin_cos(x: Float32) -> Tuple[Float32, Float32]:
    """(sin x, cos x) with absolute error under 3e-7 for |x| < 1e5 (and exact reduction beyond)."""
    var qr = reduce_pio2(x)
    var q = qr[0]
    var r = qr[1]
    var z = r * r
    var z2 = z * z
    var s_hi = fma(z, ONE_120, -ONE_SIXTH)
    var s_lo = fma(z, ONE_362880, -ONE_5040)
    var s = fma(r * z, fma(z2, s_lo, s_hi), r)
    var c_hi = fma(z, ONE_24, -0.5)
    var c_mid = fma(z, -ONE_3628800, ONE_40320)
    var c_lo = fma(z, c_mid, -ONE_720)
    var c = fma(z, fma(z2, c_lo, c_hi), 1.0)
    var swap = (q & 1) != 0
    var sb = c if swap else s
    var cb = s if swap else c
    var sin_sign = (q & 2) << 30
    var cos_sign = ((q + 1) & 2) << 30
    return (_from_bits(_to_bits(sb) ^ sin_sign), _from_bits(_to_bits(cb) ^ cos_sign))


def reduce_pio2(x: Float32) -> Tuple[UInt32, Float32]:
    """x = q*pi/2 + r with |r| <= pi/4; returns the low bits of q and r."""
    if not isfinite(x):
        return (UInt32(0), Float32(0.0))
    if abs(x) > 1e5:
        return reduce_pio2_wide(x)
    comptime if FUSED:
        comptime HI: Float32 = 1.5707964
        comptime LO: Float32 = -4.371139e-8
        var q = round_away(x * FRAC_2_PI_F32)
        var r = fma(-q, LO, fma(-q, HI, x))
        return (q.cast[DType.int32]().cast[DType.uint32](), r)
    else:
        comptime PIO2_HI: Float64 = 1.5707963267341256
        comptime PIO2_LO: Float64 = 6.077100506506192e-11
        var xd = Float64(x)
        var t = xd * FRAC_2_PI_F64
        var a = abs(t)
        var f = floor(a)
        var qa = f + 1.0 if a - f >= 0.5 else f
        var q = -qa if t < 0.0 else qa
        var r = ((xd - q * PIO2_HI) - q * PIO2_LO).cast[DType.float32]()
        return (q.cast[DType.int64]().cast[DType.uint32](), r)


def reduce_pio2_wide(x: Float32) -> Tuple[UInt32, Float32]:
    """Exact Payne-Hanek reduction for finite |x| > 1e5."""
    var inv: InlineTwoOverPi = InlineTwoOverPi()
    var bits = _to_bits(x)
    var neg = (bits >> 31) != 0
    var e = Int((bits >> 23) & 0xFF) - 127
    var mant = UInt128((bits & 0x007FFFFF) | 0x00800000)
    var scale = e - 23
    var prod = List[UInt64](length=6, fill=UInt64(0))
    var carry = UInt128(0)
    for j in range(4):
        var i = 3 - j
        var acc = mant * UInt128(inv.get(i)) + carry
        prod[i + 2] = UInt64(acc & UInt128(0xFFFFFFFFFFFFFFFF))
        carry = acc >> 64
    prod[1] = UInt64(carry & UInt128(0xFFFFFFFFFFFFFFFF))
    var rshift = 130 - scale
    var idx = 5 - rshift // 64
    var bit_shift = rshift % 64
    var low = (UInt128(prod[idx - 1]) << 64) | UInt128(prod[idx])
    var hi = (UInt128(prod[idx - 3]) << 64) | UInt128(prod[idx - 2])
    var window = low
    if bit_shift != 0:
        window = (low >> UInt128(bit_shift)) | (hi << UInt128(128 - bit_shift))
    var one125 = UInt128(1) << 125
    var q_abs = UInt32((window + one125) >> 126)
    var rem = (window << 2).cast[DType.int128]() >> 2
    var scale_f = FRAC_PI_2_F64 * bitcast[DType.float64](UInt64(1023 - 126) << 52)
    var r_abs = (rem.cast[DType.float64]() * scale_f).cast[DType.float32]()
    if neg:
        return ((UInt32(0) - q_abs) & 3, -r_abs)
    return (q_abs & 3, r_abs)


struct InlineTwoOverPi:
    """First 256 fractional bits of 2/pi (big-endian), as four u64 words."""

    def __init__(out self):
        pass

    def get(self, i: Int) -> UInt64:
        if i == 0:
            return 0xA2F9836E4E441529
        elif i == 1:
            return 0xFC2757D1F534DDC0
        elif i == 2:
            return 0xDB6295993C439041
        return 0xFE5163ABDEBBC561
