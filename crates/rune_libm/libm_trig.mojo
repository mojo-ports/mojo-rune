# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/trig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Trigonometric functions (`sin`, `cos`, `tan`, `sincos`) for `f64` and `f32`."""
from rune_libm.libm_dd import Dd
from rune_libm.libm_bits import fabs, is_finite
from rune_libm.libm_roots import nan64
from rune_libm.libm_reduce import rem_pio2
from rune_libm.libm_exp import inv_6, inv_24
from rune_libm.libm_tables import SIN_TAIL, COS_TAIL, tbl

comptime TINY_27: Float64 = 7.450580596923828e-09  # 2^-27
comptime TINY_55: Float64 = 2.7755575615628914e-17  # 2^-55


def inv_120() -> Dd:
    return Dd.from_bits(0x3F81_1111_1111_1111, 0x3C01_1111_1111_1111)


def inv_720() -> Dd:
    return Dd.from_bits(0x3F56_C16C_16C1_6C17, 0xBBEF_49F4_9F49_F49F)


def kernel_sin(r: Dd) -> Dd:
    if fabs(r.hi) < TINY_27:
        return r
    var r2 = r.sqr()
    var r3 = r2.mul(r)
    var r5 = r3.mul(r2)
    var z = r2.hi
    var p: Float64 = 0.0
    for i in range(6, -1, -1):
        p = p * z + tbl(SIN_TAIL, i)
    var tail = (r5.hi * z) * p
    return r.sub(r3.mul(inv_6())).add(r5.mul(inv_120())).add_f64(tail)


def kernel_cos(r: Dd) -> Dd:
    if fabs(r.hi) < TINY_55:
        return Dd.from_f64(1.0)
    var r2 = r.sqr()
    var r4 = r2.sqr()
    var r6 = r4.mul(r2)
    var z = r2.hi
    var p: Float64 = 0.0
    for i in range(5, -1, -1):
        p = p * z + tbl(COS_TAIL, i)
    var tail = (r6.hi * z) * p
    return (
        Dd(-0.5 * r2.hi, -0.5 * r2.lo)
        .add_f64(1.0)
        .add(r4.mul(inv_24()))
        .sub(r6.mul(inv_720()))
        .add_f64(tail)
    )


def sin(x: Float64) -> Float64:
    if not is_finite(x):
        return nan64()
    if fabs(x) < TINY_27:
        return x
    var t = rem_pio2(x)
    var q = t[0]
    var v: Float64
    if (q & 1) == 0:
        v = kernel_sin(t[1]).to_f64()
    else:
        v = kernel_cos(t[1]).to_f64()
    return -v if (q & 2) != 0 else v


def cos(x: Float64) -> Float64:
    if not is_finite(x):
        return nan64()
    if fabs(x) < TINY_27:
        return 1.0
    var t = rem_pio2(x)
    var q = t[0]
    var v: Float64
    if (q & 1) == 0:
        v = kernel_cos(t[1]).to_f64()
    else:
        v = kernel_sin(t[1]).to_f64()
    return -v if (q == 1 or q == 2) else v


def sincos(x: Float64) -> Tuple[Float64, Float64]:
    if not is_finite(x):
        return (nan64(), nan64())
    if fabs(x) < TINY_27:
        return (x, 1.0)
    var t = rem_pio2(x)
    var ks = kernel_sin(t[1]).to_f64()
    var kc = kernel_cos(t[1]).to_f64()
    if t[0] == 0:
        return (ks, kc)
    if t[0] == 1:
        return (kc, -ks)
    if t[0] == 2:
        return (-ks, -kc)
    return (-kc, ks)


def tan(x: Float64) -> Float64:
    if not is_finite(x):
        return nan64()
    if fabs(x) < TINY_27:
        return x
    var t = rem_pio2(x)
    var ks = kernel_sin(t[1])
    var kc = kernel_cos(t[1])
    if (t[0] & 1) == 0:
        return ks.div(kc).to_f64()
    return kc.neg().div(ks).to_f64()


def sinf(x: Float32) -> Float32:
    return Float32(sin(Float64(x)))


def cosf(x: Float32) -> Float32:
    return Float32(cos(Float64(x)))


def tanf(x: Float32) -> Float32:
    return Float32(tan(Float64(x)))


def sincosf(x: Float32) -> Tuple[Float32, Float32]:
    var t = sincos(Float64(x))
    return (Float32(t[0]), Float32(t[1]))
