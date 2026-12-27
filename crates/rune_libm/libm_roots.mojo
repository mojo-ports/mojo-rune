# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/roots.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Square root, cube root, and overflow-safe Euclidean hypotenuse."""
from rune_libm.libm_dd import Dd, quick_two_sum, two_prod, f64_from_bits, f64_to_bits
from rune_libm.libm_bits import EXP_MASK64, FRAC_MASK64, SIGN64, dd_ldexp, ldexp, normalize_f64, is_nan

comptime TWO_NEG52: Float64 = 2.220446049250313e-16
comptime TWO_53: Float64 = 9007199254740992.0


def nan64() -> Float64:
    return f64_from_bits(0x7FF8_0000_0000_0000)


def inf64() -> Float64:
    return f64_from_bits(EXP_MASK64)


def sqrt(x: Float64) -> Float64:
    """Correctly rounded IEEE-754 square root (Newton seed plus exact integer root)."""
    if is_nan(x):
        return x
    var b = f64_to_bits(x)
    if (b & ~SIGN64) == 0:
        return x
    if (b & SIGN64) != 0:
        return nan64()
    if (b & EXP_MASK64) == EXP_MASK64:
        return x
    var t = normalize_f64(b)
    var m = t[0]
    var e = t[1]
    if (e & 1) != 0:
        m <<= 1
        e -= 1
    var k = e >> 1
    var g = Float64(m) * TWO_NEG52
    var y = 0.5 * (1.0 + g)
    for _ in range(6):
        y = 0.5 * (y + g / y)
    var n = UInt128(m) << 54
    var s = UInt128(y * TWO_53)
    while s * s > n:
        s -= 1
    while (s + 1) * (s + 1) <= n:
        s += 1
    var q = ((s >> 1) + (s & 1)).cast[DType.uint64]()
    return f64_from_bits((UInt64(k + 1023) << 52) | (q & FRAC_MASK64))


def sqrtf(x: Float32) -> Float32:
    return Float32(sqrt(Float64(x)))


def dd_sqrt(a: Dd) -> Dd:
    """Double-double square root of a non-negative `Dd`."""
    var r = sqrt(a.hi)
    if r == 0.0:
        return Dd.from_f64(0.0)
    var r2 = two_prod(r, r)
    var diff = (a.hi - r2.hi) + (a.lo - r2.lo)
    return quick_two_sum(r, diff / (2.0 * r))


def cbrt(x: Float64) -> Float64:
    """Real cube root (sign of `x` preserved, including `-0.0`)."""
    if is_nan(x):
        return x
    var b = f64_to_bits(x)
    var sign = b & SIGN64
    var abits = b & ~SIGN64
    if abits == 0 or (abits & EXP_MASK64) == EXP_MASK64:
        return x
    var t = normalize_f64(abits)
    var m = t[0]
    var e = t[1]
    var rem = e % 3  # Mojo Int `%` is floor-modulo, matching rem_euclid for a positive divisor
    var k = e // 3  # floor division, matching div_euclid
    var scale = f64_from_bits(UInt64(1023 - 52 + rem) << 52)
    var g = Float64(m) * scale
    var y: Float64
    if g < 2.0:
        y = 0.45 + 0.55 * g
    elif g < 4.5:
        y = 0.85 + 0.2 * g
    else:
        y = 1.2 + 0.1 * g
    for _ in range(4):
        var y3 = y * y * y
        y = y * (y3 + 2.0 * g) / (2.0 * y3 + g)
    var y2 = two_prod(y, y)
    var y3 = y2.mul_f64(y)
    var num = y3.add_f64(-g)
    var y_dd = quick_two_sum(y, -(num.hi / (3.0 * y2.hi)))
    var res = ldexp(y_dd.to_f64(), k)
    return f64_from_bits(f64_to_bits(res) | sign)


def cbrtf(x: Float32) -> Float32:
    return Float32(cbrt(Float64(x)))


def hypot(x: Float64, y: Float64) -> Float64:
    """`sqrt(x^2 + y^2)` without intermediate overflow or underflow."""
    var xb = f64_to_bits(x) & ~SIGN64
    var yb = f64_to_bits(y) & ~SIGN64
    if xb == EXP_MASK64 or yb == EXP_MASK64:
        return inf64()
    if xb > EXP_MASK64 or yb > EXP_MASK64:
        return nan64()
    if xb < yb:
        var tmp = xb
        xb = yb
        yb = tmp
    if yb == 0:
        return f64_from_bits(xb)
    var e = normalize_f64(xb)[1]
    var a = ldexp(f64_from_bits(xb), -e)
    var bb = ldexp(f64_from_bits(yb), -e)
    var s = two_prod(a, a).add(two_prod(bb, bb))
    var r = dd_sqrt(s)
    return dd_ldexp(r.hi, r.lo, e)


def hypotf(x: Float32, y: Float32) -> Float32:
    return Float32(hypot(Float64(x), Float64(y)))
