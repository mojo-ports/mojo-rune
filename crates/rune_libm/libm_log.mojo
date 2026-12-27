# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/log.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Logarithmic functions (`ln`, `log`, `log2`, `log10`, `log1p`) for `f64` and `f32`."""
from rune_libm.libm_dd import Dd, two_sum, f64_from_bits, f64_to_bits
from rune_libm.libm_bits import FRAC_MASK64, fabs, normalize_f64, is_nan, is_infinite
from rune_libm.libm_roots import inf64, nan64
from rune_libm.libm_exp import ln2_dd
from rune_libm.libm_tables import LOG_TAIL, tbl

comptime TINY_55: Float64 = 2.7755575615628914e-17  # 2^-55
comptime TWO_54: Float64 = 18014398509481984.0  # 2^54


def log2e_dd() -> Dd:
    return Dd.from_bits(0x3FF7_1547_652B_82FE, 0x3C77_77D0_FFDA_0D24)


def log10e_dd() -> Dd:
    return Dd.from_bits(0x3FDB_CB7B_1526_E50E, 0x3C69_5355_BAAA_FAD3)


def sqrt2() -> Float64:
    return f64_from_bits(0x3FF6_A09E_667F_3BCD)


def log1p_lo() -> Float64:
    return f64_from_bits(0xBFD2_BEC3_3301_8867)


def log1p_hi() -> Float64:
    return f64_from_bits(0x3FDA_8279_99FC_EF32)


def inv_3() -> Dd:
    return Dd.from_bits(0x3FD5_5555_5555_5555, 0x3C75_5555_5555_5555)


def inv_5() -> Dd:
    return Dd.from_bits(0x3FC9_9999_9999_999A, 0xBC69_9999_9999_999A)


def inv_7() -> Dd:
    return Dd.from_bits(0x3FC2_4924_9249_2492, 0x3C62_4924_9249_2492)


def ln_1p_core(f: Dd) -> Dd:
    """`ln(1 + f)` in double-double precision for `f` in `[-0.3, 0.42]`."""
    if fabs(f.hi) < TINY_55:
        return f
    var s = f.div(f.add_f64(2.0))
    var s2 = s.sqr()
    var s4 = s2.sqr()
    var s6 = s4.mul(s2)
    var z = s2.hi
    var p: Float64 = 0.0
    for i in range(10, -1, -1):
        p = p * z + tbl(LOG_TAIL, i)
    var tail = (s6.hi * z) * p
    var acc = (
        s2.mul(inv_3())
        .add_f64(1.0)
        .add(s4.mul(inv_5()))
        .add(s6.mul(inv_7()))
        .add_f64(tail)
    )
    var res = s.mul(acc)
    return Dd(2.0 * res.hi, 2.0 * res.lo)


def ln_split(x: Float64) -> Tuple[Int, Dd]:
    var t = normalize_f64(f64_to_bits(x))
    var k = t[1]
    var m = f64_from_bits((UInt64(1023) << 52) | (t[0] & FRAC_MASK64))
    if m >= sqrt2():
        m *= 0.5
        k += 1
    return (k, ln_1p_core(Dd.from_f64(m - 1.0)))


def ln_dd(x: Float64) -> Dd:
    var t = ln_split(x)
    if t[0] == 0:
        return t[1]
    return ln2_dd().mul_f64(Float64(t[0])).add(t[1])


def log2_dd(x: Float64) -> Dd:
    """`log2(x)` in double-double precision for positive finite `x`."""
    var t = ln_split(x)
    var k = t[0]
    var lnm = t[1]
    if lnm.hi == 0.0:
        return Dd.from_f64(Float64(k))
    return lnm.mul(log2e_dd()).add_f64(Float64(k))


def ln(x: Float64) -> Float64:
    if is_nan(x):
        return x
    if x < 0.0:
        return nan64()
    if x == 0.0:
        return -inf64()
    if is_infinite(x):
        return x
    if x == 1.0:
        return 0.0
    return ln_dd(x).to_f64()


def log(x: Float64) -> Float64:
    return ln(x)


def log2(x: Float64) -> Float64:
    if is_nan(x):
        return x
    if x < 0.0:
        return nan64()
    if x == 0.0:
        return -inf64()
    if is_infinite(x):
        return x
    if x == 1.0:
        return 0.0
    return log2_dd(x).to_f64()


def log10(x: Float64) -> Float64:
    if is_nan(x):
        return x
    if x < 0.0:
        return nan64()
    if x == 0.0:
        return -inf64()
    if is_infinite(x):
        return x
    if x == 1.0:
        return 0.0
    return ln_dd(x).mul(log10e_dd()).to_f64()


def log1p(x: Float64) -> Float64:
    if is_nan(x) or x == 0.0:
        return x
    if x < -1.0:
        return nan64()
    if x == -1.0:
        return -inf64()
    if is_infinite(x):
        return x
    if fabs(x) < TINY_55:
        return x
    if x >= log1p_lo() and x <= log1p_hi():
        return ln_1p_core(Dd.from_f64(x)).to_f64()
    if x > TWO_54:
        return ln_dd(x).to_f64()
    var u = two_sum(1.0, x)
    return ln_dd(u.hi).add_f64(u.lo / u.hi).to_f64()


def lnf(x: Float32) -> Float32:
    return Float32(ln(Float64(x)))


def logf(x: Float32) -> Float32:
    return Float32(ln(Float64(x)))


def log2f(x: Float32) -> Float32:
    return Float32(log2(Float64(x)))


def log10f(x: Float32) -> Float32:
    return Float32(log10(Float64(x)))


def log1pf(x: Float32) -> Float32:
    return Float32(log1p(Float64(x)))
