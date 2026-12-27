# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/fma.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Correctly rounded (single-rounding) IEEE-754 fused multiply-add for `f64` and `f32`."""
from std.bit import count_leading_zeros
from rune_libm.libm_dd import two_sum, f64_from_bits, f64_to_bits
from rune_libm.libm_bits import EXP_MASK64, FRAC_MASK64, SIGN64, normalize_f64, is_finite, is_infinite


def _lo64(m: UInt128) -> UInt64:
    return m.cast[DType.uint64]()


def pack_u128_f64(neg: Bool, m: UInt128, sticky: Bool, e: Int) -> Float64:
    """Packs `(-1)^neg * (m + sticky_eps) * 2^e` (`m > 0`) with round-to-nearest-even."""
    var sign = SIGN64 if neg else UInt64(0)
    var top = 127 - Int(count_leading_zeros(m))
    var unbiased = e + top
    if unbiased > 1023:
        return f64_from_bits(sign | EXP_MASK64)
    if unbiased >= -1022:
        var q: UInt64
        if top > 52:
            var sh = top - 52
            var hi = _lo64(m >> UInt128(sh))
            var rem = m & ((UInt128(1) << UInt128(sh)) - 1)
            var half = UInt128(1) << UInt128(sh - 1)
            if rem > half or (rem == half and (sticky or (hi & 1) == 1)):
                hi += 1
            q = hi
        elif top < 52:
            q = _lo64(m) << UInt64(52 - top)
        else:
            q = _lo64(m)
        if q == (UInt64(1) << 53):
            q >>= 1
            unbiased += 1
            if unbiased > 1023:
                return f64_from_bits(sign | EXP_MASK64)
        return f64_from_bits(sign | (UInt64(unbiased + 1023) << 52) | (q & FRAC_MASK64))
    var sh = -1074 - e
    if sh > 128:
        return f64_from_bits(sign)
    if sh == 128:
        var half = UInt128(1) << 127
        var bit = UInt64(1) if (m > half or (m == half and sticky)) else UInt64(0)
        return f64_from_bits(sign | bit)
    var q: UInt64
    if sh > 0:
        var hi = _lo64(m >> UInt128(sh))
        var rem = m & ((UInt128(1) << UInt128(sh)) - 1)
        var half = UInt128(1) << UInt128(sh - 1)
        if rem > half or (rem == half and (sticky or (hi & 1) == 1)):
            hi += 1
        q = hi
    else:
        q = _lo64(m) << UInt64(-sh)
    return f64_from_bits(sign | q)


def fma(x: Float64, y: Float64, z: Float64) -> Float64:
    """`(x * y) + z` with a single IEEE-754 round-to-nearest-even rounding."""
    var xb = f64_to_bits(x)
    var yb = f64_to_bits(y)
    var zb = f64_to_bits(z)
    if (xb & EXP_MASK64) == EXP_MASK64 or (yb & EXP_MASK64) == EXP_MASK64 or (zb & EXP_MASK64) == EXP_MASK64:
        if is_finite(x) and is_finite(y) and is_infinite(z):
            return z
        return x * y + z
    var xab = xb & ~SIGN64
    var yab = yb & ~SIGN64
    var zab = zb & ~SIGN64
    if xab == 0 or yab == 0:
        return x * y + z
    if zab == 0:
        return x * y
    var ps = ((xb ^ yb) & SIGN64) != 0
    var zs = (zb & SIGN64) != 0
    var tx = normalize_f64(xab)
    var ty = normalize_f64(yab)
    var tz = normalize_f64(zab)

    var pm = UInt128(tx[0]) * UInt128(ty[0])
    var pe = tx[1] + ty[1] - 104
    if pm < (UInt128(1) << 105):
        pm <<= 1
        pe -= 1
    var p_hi = pm << 20
    pe -= 20
    var z_hi = UInt128(tz[0]) << 73
    var ze = tz[1] - 125

    var big_m: UInt128
    var big_e: Int
    var big_s: Bool
    var sm_m: UInt128
    var sm_e: Int
    var sm_s: Bool
    if pe >= ze:
        big_m = p_hi
        big_e = pe
        big_s = ps
        sm_m = z_hi
        sm_e = ze
        sm_s = zs
    else:
        big_m = z_hi
        big_e = ze
        big_s = zs
        sm_m = p_hi
        sm_e = pe
        sm_s = ps
    var diff = big_e - sm_e
    var sm_sh: UInt128
    var sticky: Bool
    if diff >= 126:
        sm_sh = 0
        sticky = True
    elif diff == 0:
        sm_sh = sm_m
        sticky = False
    else:
        sm_sh = sm_m >> UInt128(diff)
        sticky = (sm_m & ((UInt128(1) << UInt128(diff)) - 1)) != 0

    var res_s: Bool
    var res_m: UInt128
    var res_sticky: Bool
    if big_s == sm_s:
        res_s = big_s
        res_m = big_m + sm_sh
        res_sticky = sticky
    elif big_m > sm_sh:
        res_s = big_s
        res_m = big_m - sm_sh - (UInt128(1) if sticky else UInt128(0))
        res_sticky = sticky
    elif big_m < sm_sh:
        res_s = sm_s
        res_m = sm_sh - big_m
        res_sticky = False
    else:
        return 0.0
    return pack_u128_f64(res_s, res_m, res_sticky, big_e)


def fmaf(a: Float32, b: Float32, c: Float32) -> Float32:
    """`(a * b) + c` (`f32`) via exact f64 product and round-to-odd adjustment."""
    var xy = Float64(a) * Float64(b)
    var z = Float64(c)
    var sum = two_sum(xy, z)
    var s = sum.hi
    var err = sum.lo
    if not is_finite(s):
        return Float32(xy + z)
    var sb = f64_to_bits(s)
    if err != 0.0 and (sb & 1) == 0:
        if (err > 0.0) == (s > 0.0):
            s = f64_from_bits(sb + 1)
        else:
            s = f64_from_bits(sb - 1)
    return Float32(s)
