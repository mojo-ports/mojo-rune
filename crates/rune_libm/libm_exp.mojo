# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/exp.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exponential functions (`exp`, `exp2`, `expm1`) for `f64` and `f32`."""
from rune_libm.libm_dd import Dd, two_sum, f64_from_bits
from rune_libm.libm_bits import dd_ldexp, fabs, ldexp, rint, is_nan
from rune_libm.libm_roots import inf64
from rune_libm.libm_tables import EXP_TAIL, tbl

comptime TINY_55: Float64 = 2.7755575615628914e-17  # 2^-55
comptime TINY_56: Float64 = 1.3877787807814457e-17  # 2^-56


def ln2_dd() -> Dd:
    return Dd.from_bits(0x3FE6_2E42_FEFA_39EF, 0x3C7A_BC9E_3B39_803F)


def ln2_half() -> Float64:
    return f64_from_bits(0x3FD6_2E42_FEFA_39EF)


def inv_6() -> Dd:
    return Dd.from_bits(0x3FC5_5555_5555_5555, 0x3C65_5555_5555_5555)


def inv_24() -> Dd:
    return Dd.from_bits(0x3FA5_5555_5555_5555, 0x3C45_5555_5555_5555)


def exp_m1_core(r: Dd) -> Dd:
    """`e^r - 1` in double-double precision for `|r| <= ln(2) / 2 + eps`."""
    if fabs(r.hi) < TINY_55:
        return r
    var r2 = r.sqr()
    var r3 = r2.mul(r)
    var r4 = r2.sqr()
    var z = r.hi
    var p: Float64 = 0.0
    for i in range(12, -1, -1):
        p = p * z + tbl(EXP_TAIL, i)
    var tail = (r4.hi * z) * p
    return (
        r.add(Dd(0.5 * r2.hi, 0.5 * r2.lo))
        .add(r3.mul(inv_6()))
        .add(r4.mul(inv_24()))
        .add_f64(tail)
    )


def exp_reduce(x: Float64) -> Tuple[Int, Dd]:
    var ln2_1 = f64_from_bits(0x3FE6_2E42_FEF0_0000)
    var ln2_2 = f64_from_bits(0x3DD4_73DE_6AF0_0000)
    var ln2_3 = f64_from_bits(0x3BA3_C767_3007_E5ED)
    var log2e_hi = f64_from_bits(0x3FF7_1547_652B_82FE)
    var k = rint(x * log2e_hi)
    var r = two_sum(x, -(k * ln2_1))
    r = r.add_f64(-(k * ln2_2))
    r = r.add_f64(-(k * ln2_3))
    return (Int(k), r)


def exp_half(x: Float64) -> Float64:
    """`0.5 * e^x` without overflowing prematurely in `(709.78, 710.47]`."""
    if x > 710.5:
        return inf64()
    if x < -746.0:
        return 0.0
    var t = exp_reduce(x)
    var y = exp_m1_core(t[1]).add_f64(1.0)
    return dd_ldexp(y.hi, y.lo, t[0] - 1)


def exp_dd_small(x: Float64) -> Dd:
    """`e^x` in double-double precision for moderate `|x| < 40`."""
    var t = exp_reduce(x)
    var y = exp_m1_core(t[1]).add_f64(1.0)
    return Dd(ldexp(y.hi, t[0]), ldexp(y.lo, t[0]))


def expm1_dd(x: Float64) -> Dd:
    """`e^x - 1` in double-double precision for finite `x` with `|x| < 60`."""
    var ax = fabs(x)
    if ax < TINY_55:
        return Dd.from_f64(x)
    if ax < ln2_half():
        return exp_m1_core(Dd.from_f64(x))
    if x < -60.0:
        return Dd.from_f64(-1.0)
    var t = exp_reduce(x)
    var y = exp_m1_core(t[1]).add_f64(1.0)
    var scaled = Dd(ldexp(y.hi, t[0]), ldexp(y.lo, t[0]))
    return scaled.add_f64(-1.0)


def exp2_dd_to_f64(t: Dd) -> Float64:
    """`2^t` from a double-double exponent with single subnormal rounding."""
    if t.hi > 1025.0:
        return inf64()
    if t.hi < -1076.0:
        return 0.0
    var k = rint(t.hi)
    var f = t.add_f64(-k)
    var r = f.mul(ln2_dd())
    var y = exp_m1_core(r).add_f64(1.0)
    return dd_ldexp(y.hi, y.lo, Int(k))


def exp(x: Float64) -> Float64:
    if is_nan(x):
        return x
    if x == 0.0:
        return 1.0
    if x > 710.0:
        return inf64()
    if x < -746.0:
        return 0.0
    if fabs(x) < TINY_56:
        return 1.0
    var t = exp_reduce(x)
    var y = exp_m1_core(t[1]).add_f64(1.0)
    return dd_ldexp(y.hi, y.lo, t[0])


def expm1(x: Float64) -> Float64:
    if is_nan(x) or x == 0.0:
        return x
    if x > 710.0:
        return inf64()
    if x < -38.0:
        return -1.0
    if fabs(x) < TINY_55:
        return x
    if x > 60.0:
        return exp(x)
    return expm1_dd(x).to_f64()


def exp2(x: Float64) -> Float64:
    if is_nan(x):
        return x
    if x >= 1024.0:
        return inf64()
    if x <= -1075.0:
        return 0.0
    if fabs(x) < TINY_55:
        return 1.0
    var k = rint(x)
    var f = x - k
    if f == 0.0:
        return ldexp(1.0, Int(k))
    var r = ln2_dd().mul_f64(f)
    var y = exp_m1_core(r).add_f64(1.0)
    return dd_ldexp(y.hi, y.lo, Int(k))


def expf(x: Float32) -> Float32:
    return Float32(exp(Float64(x)))


def exp2f(x: Float32) -> Float32:
    return Float32(exp2(Float64(x)))


def expm1f(x: Float32) -> Float32:
    return Float32(expm1(Float64(x)))
