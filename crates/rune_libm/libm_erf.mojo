# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/erf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Gauss error function (`erf`, `erff`) via piecewise Chebyshev minimax polynomials."""
from rune_libm.libm_dd import Dd, eval_mixed_poly, two_prod, f64_from_bits
from rune_libm.libm_bits import copysign, dd_ldexp, fabs, ldexp, is_nan
from rune_libm.libm_tables import (
    tbl,
    ERF0_DD_HI,
    ERF0_DD_LO,
    ERF0_TAIL,
    ERF1_DD_HI,
    ERF1_DD_LO,
    ERF1_TAIL,
    ERF2_DD_HI,
    ERF2_DD_LO,
    ERF2_TAIL,
    ERF3_DD_HI,
    ERF3_DD_LO,
    ERF3_TAIL,
    ERFC4_DD_HI,
    ERFC4_DD_LO,
    ERFC4_TAIL,
    ERFC5_DD_HI,
    ERFC5_DD_LO,
    ERFC5_TAIL,
    ERFC6_DD_HI,
    ERFC6_DD_LO,
    ERFC6_TAIL,
)

comptime TINY_34: Float64 = 5.820766091346741e-11  # 2^-34


def subnorm_guard() -> Float64:
    return f64_from_bits(0x07B0_0000_0000_0000)  # 2^-900


def two_over_sqrtpi() -> Dd:
    return Dd.from_bits(0x3FF2_0DD7_5042_9B6D, 0x3C71_AE3A_914F_ED80)


def erf(x: Float64) -> Float64:
    if is_nan(x) or x == 0.0:
        return x
    var ax = fabs(x)
    if ax < TINY_34:
        if ax < subnorm_guard():
            var scaled = two_over_sqrtpi().mul_f64(ldexp(ax, 300))
            return copysign(dd_ldexp(scaled.hi, scaled.lo, -300), x)
        return copysign(two_over_sqrtpi().mul_f64(ax).to_f64(), x)
    if ax < 0.5:
        var u = ax * ax
        var u_dd = two_prod(ax, ax)
        var p: Float64 = 0.0
        for i in range(8, -1, -1):
            p = p * u + tbl(ERF0_TAIL, i)
        var acc = Dd.from_f64(p)
        for i in range(6, -1, -1):
            acc = acc.mul(u_dd).add(Dd(tbl(ERF0_DD_HI, i), tbl(ERF0_DD_LO, i)))
        return copysign(acc.mul_f64(ax).to_f64(), x)
    var mag: Float64
    if ax < 1.0:
        mag = eval_mixed_poly((ax - 0.75) * 4.0, ERF1_DD_HI, ERF1_DD_LO, 9, ERF1_TAIL, 10).to_f64()
    elif ax < 1.5:
        mag = eval_mixed_poly((ax - 1.25) * 4.0, ERF2_DD_HI, ERF2_DD_LO, 9, ERF2_TAIL, 10).to_f64()
    elif ax < 2.0:
        mag = eval_mixed_poly((ax - 1.75) * 4.0, ERF3_DD_HI, ERF3_DD_LO, 9, ERF3_TAIL, 10).to_f64()
    elif ax < 3.0:
        var ec = eval_mixed_poly((ax - 2.5) * 2.0, ERFC4_DD_HI, ERFC4_DD_LO, 8, ERFC4_TAIL, 15)
        mag = Dd.from_f64(1.0).sub(ec).to_f64()
    elif ax < 4.0:
        var ec = eval_mixed_poly((ax - 3.5) * 2.0, ERFC5_DD_HI, ERFC5_DD_LO, 6, ERFC5_TAIL, 17)
        mag = Dd.from_f64(1.0).sub(ec).to_f64()
    elif ax < 6.0:
        var ec = eval_mixed_poly(ax - 5.0, ERFC6_DD_HI, ERFC6_DD_LO, 4, ERFC6_TAIL, 21)
        mag = Dd.from_f64(1.0).sub(ec).to_f64()
    else:
        mag = 1.0
    return copysign(mag, x)


def erff(x: Float32) -> Float32:
    return Float32(erf(Float64(x)))
