# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/invtrig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inverse trigonometric functions (`atan`, `atan2`, `asin`, `acos`) for `f64` and `f32`."""
from rune_libm.libm_dd import Dd, two_sum, f64_from_bits, f64_to_bits
from rune_libm.libm_bits import SIGN64, copysign, fabs, ldexp, normalize_f64, is_nan, is_infinite
from rune_libm.libm_roots import dd_sqrt, nan64
from rune_libm.libm_log import inv_3, inv_5, inv_7
from rune_libm.libm_reduce import pi_dd, pio2_dd, pio4_hi
from rune_libm.libm_tables import ATAN_TABLE_HI, ATAN_TABLE_LO, ATAN_TAIL, tbl

comptime TINY_28: Float64 = 3.725290298461914e-09  # 2^-28
comptime TINY_57: Float64 = 6.938893903907228e-18  # 2^-57
comptime HUGE_55: Float64 = 36028797018963968.0  # 2^55


def frac_1_sqrt2() -> Float64:
    return f64_from_bits(0x3FE6_A09E_667F_3BCD)


def atan_entry(i: Int) -> Dd:
    return Dd(tbl(ATAN_TABLE_HI, i), tbl(ATAN_TABLE_LO, i))


def atan_small(t: Dd) -> Dd:
    if fabs(t.hi) < TINY_28:
        return t
    var t2 = t.sqr()
    var t4 = t2.sqr()
    var t6 = t4.mul(t2)
    var z = t2.hi
    var p: Float64 = 0.0
    for i in range(9, -1, -1):
        p = p * z + tbl(ATAN_TAIL, i)
    var tail = (t6.hi * z) * p
    var acc = (
        t2.mul(inv_3())
        .neg()
        .add_f64(1.0)
        .add(t4.mul(inv_5()))
        .sub(t6.mul(inv_7()))
        .add_f64(tail)
    )
    return t.mul(acc)


def atan_pos_dd(z: Dd) -> Dd:
    var x = z.hi
    var c: Float64
    var base: Dd
    if x <= 0.125:
        return atan_small(z)
    elif x <= 0.375:
        c = 0.25
        base = atan_entry(0)
    elif x <= 0.625:
        c = 0.5
        base = atan_entry(1)
    elif x <= 0.875:
        c = 0.75
        base = atan_entry(2)
    elif x <= 1.25:
        c = 1.0
        base = atan_entry(3)
    elif x <= 1.75:
        c = 1.5
        base = atan_entry(4)
    elif x <= 2.5:
        c = 2.0
        base = atan_entry(5)
    elif x <= 4.0:
        c = 3.0
        base = atan_entry(6)
    elif x <= 8.0:
        c = 6.0
        base = atan_entry(7)
    elif x > HUGE_55:
        return pio2_dd()
    else:
        var inv = Dd.from_f64(1.0).div(z)
        return pio2_dd().sub(atan_small(inv))
    var t = z.add_f64(-c).div(z.mul_f64(c).add_f64(1.0))
    return base.add(atan_small(t))


def atan(x: Float64) -> Float64:
    if is_nan(x) or x == 0.0:
        return x
    var ax = fabs(x)
    if ax < TINY_28:
        return x
    if is_infinite(ax) or ax > HUGE_55:
        return copysign(pio2_dd().hi, x)
    return copysign(atan_pos_dd(Dd.from_f64(ax)).to_f64(), x)


def atan2(y: Float64, x: Float64) -> Float64:
    if is_nan(y) or is_nan(x):
        return nan64()
    var xneg = (f64_to_bits(x) & SIGN64) != 0
    var ay = fabs(y)
    var ax = fabs(x)
    if ay == 0.0:
        if xneg:
            return copysign(pi_dd().hi, y)
        return y
    if ax == 0.0:
        return copysign(pio2_dd().hi, y)
    if is_infinite(ay) and is_infinite(ax):
        var mag = 3.0 * pio4_hi() if xneg else pio4_hi()
        return copysign(mag, y)
    if is_infinite(ay):
        return copysign(pio2_dd().hi, y)
    if is_infinite(ax):
        var mag = pi_dd().hi if xneg else Float64(0.0)
        return copysign(mag, y)
    var ey = normalize_f64(f64_to_bits(ay))[1]
    var ex = normalize_f64(f64_to_bits(ax))[1]
    var res: Dd
    if ay <= ax:
        if ex - ey > 60:
            var mag = pi_dd().hi if xneg else ay / ax
            return copysign(mag, y)
        var ratio = Dd.from_f64(ldexp(ay, -ex)).div(Dd.from_f64(ldexp(ax, -ex)))
        var a = atan_pos_dd(ratio)
        res = pi_dd().sub(a) if xneg else a
    else:
        if ey - ex > 60:
            return copysign(pio2_dd().hi, y)
        var ratio = Dd.from_f64(ldexp(ax, -ey)).div(Dd.from_f64(ldexp(ay, -ey)))
        var a = atan_pos_dd(ratio)
        res = pio2_dd().add(a) if xneg else pio2_dd().sub(a)
    return copysign(res.to_f64(), y)


def asin(x: Float64) -> Float64:
    if is_nan(x):
        return x
    var ax = fabs(x)
    if ax > 1.0:
        return nan64()
    if ax < TINY_28:
        return x
    if ax == 1.0:
        return copysign(pio2_dd().hi, x)
    var one_m_x2 = two_sum(1.0, -ax).mul(two_sum(1.0, ax))
    var s = dd_sqrt(one_m_x2)
    var a: Dd
    if ax <= frac_1_sqrt2():
        a = atan_pos_dd(Dd.from_f64(ax).div(s))
    else:
        a = pio2_dd().sub(atan_pos_dd(s.div(Dd.from_f64(ax))))
    return copysign(a.to_f64(), x)


def acos(x: Float64) -> Float64:
    if is_nan(x):
        return x
    var ax = fabs(x)
    if ax > 1.0:
        return nan64()
    if x == 1.0:
        return 0.0
    if x == -1.0:
        return pi_dd().hi
    if ax < TINY_57:
        return pio2_dd().hi
    var one_m_x2 = two_sum(1.0, -ax).mul(two_sum(1.0, ax))
    var s = dd_sqrt(one_m_x2)
    if x >= 0.5:
        return atan_pos_dd(s.div(Dd.from_f64(x))).to_f64()
    if x <= -0.5:
        return pi_dd().sub(atan_pos_dd(s.div(Dd.from_f64(-x)))).to_f64()
    var a = atan_pos_dd(Dd.from_f64(ax).div(s))
    if x < 0.0:
        return pio2_dd().add(a).to_f64()
    return pio2_dd().sub(a).to_f64()


def atanf(x: Float32) -> Float32:
    return Float32(atan(Float64(x)))


def atan2f(y: Float32, x: Float32) -> Float32:
    return Float32(atan2(Float64(y), Float64(x)))


def asinf(x: Float32) -> Float32:
    return Float32(asin(Float64(x)))


def acosf(x: Float32) -> Float32:
    return Float32(acos(Float64(x)))
