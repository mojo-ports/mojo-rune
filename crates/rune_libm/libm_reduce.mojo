# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/reduce.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Argument reduction modulo `pi / 2` for trigonometric functions.

Four-part Cody-Waite reduction for `|x| <= 2^20 * pi/2` and an exact Payne-Hanek reduction over
1,344 precomputed bits of `2 / pi` for larger finite arguments.
"""
from std.bit import count_leading_zeros
from rune_libm.libm_dd import Dd, two_sum, f64_from_bits, f64_to_bits
from rune_libm.libm_bits import FRAC_MASK64, SIGN64, fabs, ldexp, rint
from rune_libm.libm_tables import INV_PI2

comptime CODY_WAITE_LIMIT: Float64 = 1647099.0


def pi_dd() -> Dd:
    return Dd.from_bits(0x4009_21FB_5444_2D18, 0x3CA1_A626_3314_5C07)


def pio2_dd() -> Dd:
    return Dd.from_bits(0x3FF9_21FB_5444_2D18, 0x3C91_A626_3314_5C07)


def pio4_hi() -> Float64:
    return f64_from_bits(0x3FE9_21FB_5444_2D18)


def rem_pio2(x: Float64) -> Tuple[Int, Dd]:
    """`x = k * (pi / 2) + r`, `|r| <= pi / 4`; returns `(k & 3, r)`."""
    if fabs(x) <= CODY_WAITE_LIMIT:
        var frac_2_pi = f64_from_bits(0x3FE4_5F30_6DC9_C883)
        var pio2_1 = f64_from_bits(0x3FF9_21FB_5440_0000)
        var pio2_2 = f64_from_bits(0x3DD0_B461_1A60_0000)
        var pio2_3 = f64_from_bits(0x3BA3_198A_2E03_7073)
        var pio2_4 = f64_from_bits(0x3841_2902_4E08_8A68)
        var k = rint(x * frac_2_pi)
        var r = two_sum(x, -(k * pio2_1))
        r = r.add_f64(-(k * pio2_2))
        r = r.add_f64(-(k * pio2_3))
        r = r.add_f64(-(k * pio2_4))
        return (Int(k) & 3, r)
    return payne_hanek(x)


def get_u64_at(acc: List[UInt64], lo_bit: Int) -> UInt64:
    var word_from_lsb = lo_bit // 64
    var rem = lo_bit % 64
    if word_from_lsb >= 6:
        return 0
    var idx = 5 - word_from_lsb
    var low = acc[idx]
    if rem == 0:
        return low
    var high = acc[idx - 1] if idx > 0 else UInt64(0)
    return (high << UInt64(64 - rem)) | (low >> UInt64(rem))


def payne_hanek(x: Float64) -> Tuple[Int, Dd]:
    var b = f64_to_bits(x)
    var neg = (b & SIGN64) != 0
    var abits = b & ~SIGN64
    var m = UInt128((UInt64(1) << 52) | (abits & FRAC_MASK64))
    var e = Int(abits >> 52) - 1023
    var p = e - 52
    var k0 = 0
    if p >= 66:
        k0 = (p - 2) // 64

    var acc = List[UInt64](length=6, fill=UInt64(0))
    var carry = UInt128(0)
    var j = 4
    while True:
        var prod = m * UInt128(INV_PI2[k0 + j]) + carry
        acc[j + 1] = prod.cast[DType.uint64]()
        carry = prod >> 64
        if j == 0:
            break
        j -= 1
    acc[0] = carry.cast[DType.uint64]()

    var rshift = 64 * (k0 + 5) - p
    var q = Int(get_u64_at(acc, rshift) & 3)
    var w0 = get_u64_at(acc, rshift - 64)
    var w1 = get_u64_at(acc, rshift - 128)
    var w2 = get_u64_at(acc, rshift - 192)

    var fneg = (w0 & SIGN64) != 0
    if fneg:
        q = (q + 1) & 3
        var c1 = UInt64(1) if w2 == 0 else UInt64(0)
        var nw2 = ~w2 + 1
        var c0 = UInt64(1) if (c1 == 1 and w1 == 0) else UInt64(0)
        var nw1 = ~w1 + c1
        w0 = ~w0 + c0
        w1 = nw1
        w2 = nw2

    var t0: UInt64
    var t1: UInt64
    var lz: Int
    if w0 != 0:
        var l0 = Int(count_leading_zeros(w0))
        if l0 == 0:
            t0 = w0
            t1 = w1
            lz = 0
        else:
            t0 = (w0 << UInt64(l0)) | (w1 >> UInt64(64 - l0))
            t1 = (w1 << UInt64(l0)) | (w2 >> UInt64(64 - l0))
            lz = l0
    elif w1 != 0:
        var l1 = Int(count_leading_zeros(w1))
        if l1 == 0:
            t0 = w1
            t1 = w2
            lz = 64
        else:
            t0 = (w1 << UInt64(l1)) | (w2 >> UInt64(64 - l1))
            t1 = w2 << UInt64(l1)
            lz = 64 + l1
    elif w2 != 0:
        var l2 = Int(count_leading_zeros(w2))
        t0 = w2 << UInt64(l2)
        t1 = 0
        lz = 128 + l2
    else:
        var rq = ((4 - q) & 3) if neg else q
        return (rq, Dd.from_f64(0.0))

    var two_neg32 = f64_from_bits(0x3DF0_0000_0000_0000)
    var two_neg64 = f64_from_bits(0x3BF0_0000_0000_0000)
    var f0 = Float64(t0 >> 32)
    var f1 = Float64(t0 & 0xFFFF_FFFF)
    var f2 = Float64(t1 >> 32)
    var f3 = Float64(t1 & 0xFFFF_FFFF)
    var f_dd = two_sum(ldexp(f0, 32), f1).add_f64(f2 * two_neg32).add_f64(f3 * two_neg64)
    var scale = -(64 + lz)
    var f_scaled = Dd(ldexp(f_dd.hi, scale), ldexp(f_dd.lo, scale))
    if fneg:
        f_scaled = f_scaled.neg()
    var r = f_scaled.mul(pio2_dd())
    if neg:
        q = (4 - q) & 3
        r = r.neg()
    return (q, r)
