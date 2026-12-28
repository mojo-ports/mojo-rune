# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scalar math and RFC 6716 bit-exact integer approximations for CELT.

Deviations: the Rust `#[inline]` helpers are plain functions; `sin_cos_f64` returns a tuple
`(sin, cos)` like the Rust function.
"""

from std.math import isfinite
from std.memory import bitcast

comptime FRAC_PI_2_F64: Float64 = 1.5707963267948966
comptime LN_2_F64: Float64 = 0.6931471805599453
comptime SQRT_2_F64: Float64 = 1.4142135623730951
comptime SUBNORMAL_THRESHOLD_F64: Float64 = 2.2250738585072014e-308
comptime TAU_F64: Float64 = 6.283185307179586


def f64_from_bits(b: UInt64) -> Float64:
    return bitcast[DType.float64](b)


def f64_to_bits(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def ilog(x: UInt32) -> Int:
    """`u32::BITS - x.leading_zeros()`: position of the highest set bit (0 for zero)."""
    var n = 0
    var v = x
    while v != 0:
        n += 1
        v >>= 1
    return n


def isqrt32(val_in: UInt32) -> UInt32:
    """`floor(sqrt(val))` by bit-by-bit integer method (libopus `isqrt32`)."""
    var val = val_in
    if val == 0:
        return 0
    var g: UInt32 = 0
    var bshift = (ilog(val) - 1) >> 1
    var b: UInt32 = UInt32(1) << UInt32(bshift)
    while True:
        var t = ((g << 1) + b) << UInt32(bshift)
        if t <= val:
            g += b
            val -= t
        b >>= 1
        if bshift == 0:
            break
        bshift -= 1
    return g


def sqrt_f64(x_in: Float64) -> Float64:
    """`sqrt(x)` in f64 by exponent halving and Newton-Raphson; `0.0` for non-positive/non-finite."""
    if not isfinite(x_in) or x_in <= 0.0:
        return 0.0
    var x = x_in
    var scale: Float64 = 1.0
    if x < SUBNORMAL_THRESHOLD_F64:
        x = x * f64_from_bits(UInt64(1023 + 54) << 52)
        scale = f64_from_bits(UInt64(1023 - 27) << 52)
    var exp = Int((f64_to_bits(x) >> 52) & 0x7FF) - 1023
    var half_exp = (exp >> 1) + 1023
    var y = f64_from_bits(UInt64(half_exp) << 52)
    if (exp & 1) != 0:
        y = y * SQRT_2_F64
    for _ in range(6):
        y = 0.5 * (y + x / y)
    return y * scale


def sqrt_f32(x: Float32) -> Float32:
    return Float32(sqrt_f64(Float64(x)))


def exp2_f32(x: Float32) -> Float32:
    """`2^x` in f32 by integer/fractional split and a degree-9 Taylor polynomial in f64."""
    if not isfinite(x):
        if x > 0.0:
            return Float32(3.4028234663852886e38)
        return 0.0
    if x < -126.0:
        return 0.0
    if x >= 127.0:
        return bitcast[DType.float32](UInt32(0x7F00_0000))
    var xi = Int(x)
    var k = xi - 1 if Float32(xi) > x else xi
    var t = Float64(x - Float32(k)) * LN_2_F64
    var poly = 1.0 + t * (
        1.0
        + t
        * (
            0.5
            + t
            * (
                1.0 / 6.0
                + t
                * (
                    1.0 / 24.0
                    + t
                    * (
                        1.0 / 120.0
                        + t * (1.0 / 720.0 + t * (1.0 / 5040.0 + t * (1.0 / 40320.0 + t / 362880.0)))
                    )
                )
            )
        )
    )
    var scale = f64_from_bits(UInt64(k + 1023) << 52)
    return Float32(poly * scale)


def sin_cos_f64(x: Float64) -> Tuple[Float64, Float64]:
    """`(sin(x), cos(x))` by quadrant reduction and degree-15/16 Taylor polynomials."""
    var scaled = x / FRAC_PI_2_F64
    var quadrant: Int
    if scaled >= 0.0:
        quadrant = Int(scaled + 0.5)
    else:
        quadrant = Int(scaled - 0.5)
    var r = x - Float64(quadrant) * FRAC_PI_2_F64
    var r2 = r * r
    var s = r * (
        1.0
        + r2
        * (
            -1.0 / 6.0
            + r2
            * (
                1.0 / 120.0
                + r2
                * (
                    -1.0 / 5040.0
                    + r2 * (1.0 / 362880.0 + r2 * (-1.0 / 39916800.0 + r2 * (1.0 / 6227020800.0 - r2 / 1307674368000.0)))
                )
            )
        )
    )
    var c = 1.0 + r2 * (
        -0.5
        + r2
        * (
            1.0 / 24.0
            + r2
            * (
                -1.0 / 720.0
                + r2
                * (
                    1.0 / 40320.0
                    + r2
                    * (-1.0 / 3628800.0 + r2 * (1.0 / 479001600.0 + r2 * (-1.0 / 87178291200.0 + r2 / 20922789888000.0)))
                )
            )
        )
    )
    var q = quadrant % 4
    if q < 0:
        q += 4
    if q == 0:
        return (s, c)
    if q == 1:
        return (c, -s)
    if q == 2:
        return (-s, -c)
    return (-c, s)


def celt_lcg_rand(seed: UInt32) -> UInt32:
    return seed * 1664525 + 1013904223


def frac_mul16(a: Int32, b: Int32) -> Int32:
    """Bit-exact Q15 multiply (`FRAC_MUL16`)."""
    return (16384 + Int32(Int16(a)) * Int32(Int16(b))) >> 15


def bitexact_cos(x: Int32) -> Int32:
    if x >= 16384:
        return 0
    var xi = Int32(Int16(x))
    var x2 = (4096 + xi * xi) >> 13
    var r = (32767 - x2) + frac_mul16(x2, -7651 + frac_mul16(x2, 8277 + frac_mul16(-626, x2)))
    return 1 + r


def bitexact_log2tan(isin: Int32, icos: Int32) -> Int32:
    var clamped_cos = icos
    if clamped_cos < 1:
        clamped_cos = 1
    if clamped_cos > 32767:
        clamped_cos = 32767
    var clamped_sin = isin
    if clamped_sin < 1:
        clamped_sin = 1
    if clamped_sin > 32767:
        clamped_sin = 32767
    var lc = ilog(UInt32(clamped_cos))
    var ls = ilog(UInt32(clamped_sin))
    var c = clamped_cos << Int32(15 - lc)
    var s = clamped_sin << Int32(15 - ls)
    return (Int32(ls - lc) * (1 << 11)) + frac_mul16(s, frac_mul16(s, -2597) + 7932) - frac_mul16(
        c, frac_mul16(c, -2597) + 7932
    )
