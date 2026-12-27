# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/pow.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Power functions (`pow`, `powf`) implementing IEEE-754-2008 `pow` special-value rules."""
from rune_libm.libm_dd import two_prod, f64_to_bits
from rune_libm.libm_bits import SIGN64, fabs, ldexp, normalize_f64, trunc, is_nan, is_infinite
from rune_libm.libm_exp import exp2_dd_to_f64
from rune_libm.libm_log import log2_dd
from rune_libm.libm_roots import sqrt, inf64, nan64

comptime TWO_53: Float64 = 9007199254740992.0


enum IntKind(Copyable, ImplicitlyCopyable, Equatable):
    case NotInt
    case Odd
    case Even


def classify_int(y: Float64) -> IntKind:
    var ay = fabs(y)
    if ay >= TWO_53:
        return IntKind.Even
    if trunc(ay) != ay:
        return IntKind.NotInt
    if (UInt64(ay) & 1) == 1:
        return IntKind.Odd
    return IntKind.Even


def pow(x: Float64, y: Float64) -> Float64:
    """`x^y` with IEEE-754-2008 / C99 special cases."""
    if y == 0.0 or x == 1.0:
        return 1.0
    if is_nan(x) or is_nan(y):
        return nan64()
    if y == 1.0:
        return x
    var ax = fabs(x)
    var xneg = (f64_to_bits(x) & SIGN64) != 0
    if is_infinite(y):
        if ax == 1.0:
            return 1.0
        return inf64() if ((ax > 1.0) == (y > 0.0)) else Float64(0.0)
    var ik = classify_int(y)
    if ax == 0.0:
        var mag = inf64() if y < 0.0 else Float64(0.0)
        return -mag if (xneg and ik == IntKind.Odd) else mag
    if is_infinite(x):
        var mag = inf64() if y > 0.0 else Float64(0.0)
        return -mag if (xneg and ik == IntKind.Odd) else mag
    if x == -1.0:
        if ik == IntKind.Even:
            return 1.0
        if ik == IntKind.Odd:
            return -1.0
        return nan64()
    if xneg and ik == IntKind.NotInt:
        return nan64()
    var sign = Float64(-1.0) if (xneg and ik == IntKind.Odd) else Float64(1.0)
    var ay = fabs(y)
    if ay > 1.0e20:
        var ovf = (ax > 1.0) == (y > 0.0)
        return sign * (inf64() if ovf else Float64(0.0))
    if ay < 1.0e-20:
        return sign
    if y == 2.0:
        return ax * ax
    if y == -1.0:
        return 1.0 / x
    if y == 0.5:
        return sign * sqrt(ax)
    var t = normalize_f64(f64_to_bits(ax))
    var m_int = t[0]
    var e = t[1]
    if m_int == (UInt64(1) << 52):
        if ik != IntKind.NotInt:
            var prod = Float64(e) * y
            if prod >= 1024.0:
                return sign * inf64()
            if prod <= -1075.0:
                return sign * 0.0
            return sign * ldexp(1.0, Int(prod))
        return sign * exp2_dd_to_f64(two_prod(Float64(e), y))
    return sign * exp2_dd_to_f64(log2_dd(ax).mul_f64(y))


def powf(x: Float32, y: Float32) -> Float32:
    return Float32(pow(Float64(x), Float64(y)))
