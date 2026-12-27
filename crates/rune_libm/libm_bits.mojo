# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/bits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""IEEE-754 bit manipulation, rounding, and binary-exponent scaling."""
from std.bit import count_leading_zeros
from rune_libm.libm_dd import Dd, quick_two_sum, f64_from_bits, f64_to_bits, f32_from_bits, f32_to_bits

comptime SIGN64: UInt64 = UInt64(1) << 63
comptime SIGN32: UInt32 = UInt32(1) << 31
comptime EXP_MASK64: UInt64 = 0x7FF0_0000_0000_0000
comptime FRAC_MASK64: UInt64 = 0x000F_FFFF_FFFF_FFFF
comptime ONE_BITS64: UInt64 = 0x3FF0_0000_0000_0000
comptime ONE_BITS32: UInt32 = 0x3F80_0000
comptime TWO52: Float64 = 4503599627370496.0
comptime TWO23: Float32 = 8388608.0


@always_inline
def is_nan(x: Float64) -> Bool:
    return x != x


@always_inline
def is_infinite(x: Float64) -> Bool:
    return (f64_to_bits(x) & ~SIGN64) == EXP_MASK64


@always_inline
def is_finite(x: Float64) -> Bool:
    return (f64_to_bits(x) & EXP_MASK64) != EXP_MASK64


@always_inline
def fabs(x: Float64) -> Float64:
    return f64_from_bits(f64_to_bits(x) & ~SIGN64)


@always_inline
def fabsf(x: Float32) -> Float32:
    return f32_from_bits(f32_to_bits(x) & ~SIGN32)


@always_inline
def copysign(x: Float64, y: Float64) -> Float64:
    return f64_from_bits((f64_to_bits(x) & ~SIGN64) | (f64_to_bits(y) & SIGN64))


@always_inline
def copysignf(x: Float32, y: Float32) -> Float32:
    return f32_from_bits((f32_to_bits(x) & ~SIGN32) | (f32_to_bits(y) & SIGN32))


def trunc(x: Float64) -> Float64:
    """Truncates `x` toward zero, preserving `-0.0`, infinities, and NaN."""
    var b = f64_to_bits(x)
    var e = Int((b >> 52) & 0x7FF) - 1023
    if e >= 52:
        return x
    if e < 0:
        return f64_from_bits(b & SIGN64)
    var mask = (UInt64(1) << UInt64(52 - e)) - 1
    return f64_from_bits(b & ~mask)


def truncf(x: Float32) -> Float32:
    var b = f32_to_bits(x)
    var e = Int((b >> 23) & 0xFF) - 127
    if e >= 23:
        return x
    if e < 0:
        return f32_from_bits(b & SIGN32)
    var mask = (UInt32(1) << UInt32(23 - e)) - 1
    return f32_from_bits(b & ~mask)


def floor(x: Float64) -> Float64:
    var b = f64_to_bits(x)
    var e = Int((b >> 52) & 0x7FF) - 1023
    if e >= 52:
        return x
    if e < 0:
        if (b & ~SIGN64) == 0:
            return x
        return Float64(-1.0) if (b & SIGN64) != 0 else Float64(0.0)
    var mask = (UInt64(1) << UInt64(52 - e)) - 1
    if (b & mask) == 0:
        return x
    if (b & SIGN64) != 0:
        b = b + (mask + 1)
    return f64_from_bits(b & ~mask)


def floorf(x: Float32) -> Float32:
    var b = f32_to_bits(x)
    var e = Int((b >> 23) & 0xFF) - 127
    if e >= 23:
        return x
    if e < 0:
        if (b & ~SIGN32) == 0:
            return x
        return Float32(-1.0) if (b & SIGN32) != 0 else Float32(0.0)
    var mask = (UInt32(1) << UInt32(23 - e)) - 1
    if (b & mask) == 0:
        return x
    if (b & SIGN32) != 0:
        b = b + (mask + 1)
    return f32_from_bits(b & ~mask)


def ceil(x: Float64) -> Float64:
    if is_nan(x):
        return x
    return -floor(-x)


def ceilf(x: Float32) -> Float32:
    if x != x:
        return x
    return -floorf(-x)


def round(x: Float64) -> Float64:
    """Rounds to nearest, half-way cases away from zero."""
    var b = f64_to_bits(x)
    var e = Int((b >> 52) & 0x7FF) - 1023
    if e >= 52:
        return x
    if e < -1:
        return f64_from_bits(b & SIGN64)
    if e == -1:
        return f64_from_bits((b & SIGN64) | ONE_BITS64)
    var half = UInt64(1) << UInt64(51 - e)
    var mask = (UInt64(1) << UInt64(52 - e)) - 1
    return f64_from_bits((b + half) & ~mask)


def roundf(x: Float32) -> Float32:
    var b = f32_to_bits(x)
    var e = Int((b >> 23) & 0xFF) - 127
    if e >= 23:
        return x
    if e < -1:
        return f32_from_bits(b & SIGN32)
    if e == -1:
        return f32_from_bits((b & SIGN32) | ONE_BITS32)
    var half = UInt32(1) << UInt32(22 - e)
    var mask = (UInt32(1) << UInt32(23 - e)) - 1
    return f32_from_bits((b + half) & ~mask)


def rint(x: Float64) -> Float64:
    """Rounds to nearest integer, half-way cases to even."""
    var b = f64_to_bits(x)
    var sign = b & SIGN64
    var ax = f64_from_bits(b & ~SIGN64)
    if is_nan(ax) or ax >= TWO52:
        return x
    var y = (ax + TWO52) - TWO52
    return f64_from_bits((f64_to_bits(y) & ~SIGN64) | sign)


def rintf(x: Float32) -> Float32:
    var b = f32_to_bits(x)
    var sign = b & SIGN32
    var ax = f32_from_bits(b & ~SIGN32)
    if ax != ax or ax >= TWO23:
        return x
    var y = (ax + TWO23) - TWO23
    return f32_from_bits((f32_to_bits(y) & ~SIGN32) | sign)


def roundeven(x: Float64) -> Float64:
    return rint(x)


def roundevenf(x: Float32) -> Float32:
    return rintf(x)


def normalize_f64(abits: UInt64) -> Tuple[UInt64, Int]:
    """Positive finite nonzero bit pattern -> `(mantissa in [2^52, 2^53), exponent)`."""
    var exp = Int(abits >> 52)
    var frac = abits & FRAC_MASK64
    if exp == 0:
        var shift = Int(count_leading_zeros(frac)) - 11
        return (frac << UInt64(shift), -1022 - shift)
    return ((UInt64(1) << 52) | frac, exp - 1023)


def ldexp(x: Float64, n: Int) -> Float64:
    """`x * 2^n` with exact IEEE-754 rounding for normals, subnormals, and overflow."""
    var b = f64_to_bits(x)
    var sign = b & SIGN64
    var abits = b & ~SIGN64
    if abits == 0 or (abits & EXP_MASK64) == EXP_MASK64:
        return x
    if n > 2098:
        return f64_from_bits(sign | EXP_MASK64)
    if n < -2098:
        return f64_from_bits(sign)
    var t = normalize_f64(abits)
    var m = t[0]
    var ne = t[1] + n
    if ne > 1023:
        return f64_from_bits(sign | EXP_MASK64)
    if ne >= -1022:
        return f64_from_bits(sign | (UInt64(ne + 1023) << 52) | (m & FRAC_MASK64))
    var shift = -1022 - ne
    if shift > 54:
        return f64_from_bits(sign)
    var q = m >> UInt64(shift)
    var rem = m & ((UInt64(1) << UInt64(shift)) - 1)
    var half = UInt64(1) << UInt64(shift - 1)
    if rem > half or (rem == half and (q & 1) == 1):
        q += 1
    return f64_from_bits(sign | q)


def ldexpf(x: Float32, n: Int) -> Float32:
    return Float32(ldexp(Float64(x), min(max(n, -300), 300)))


def scalbn(x: Float64, n: Int) -> Float64:
    return ldexp(x, n)


def scalbnf(x: Float32, n: Int) -> Float32:
    return ldexpf(x, n)


def frexp(x: Float64) -> Tuple[Float64, Int]:
    """`x == m * 2^e` with `|m|` in `[0.5, 1.0)`; `(x, 0)` for zero, infinity, and NaN."""
    var b = f64_to_bits(x)
    var sign = b & SIGN64
    var abits = b & ~SIGN64
    if abits == 0 or (abits & EXP_MASK64) == EXP_MASK64:
        return (x, 0)
    var t = normalize_f64(abits)
    var frac = f64_from_bits(sign | (UInt64(1022) << 52) | (t[0] & FRAC_MASK64))
    return (frac, t[1] + 1)


def frexpf(x: Float32) -> Tuple[Float32, Int]:
    var t = frexp(Float64(x))
    return (Float32(t[0]), t[1])


def dd_ldexp(hi: Float64, lo: Float64, n: Int) -> Float64:
    """Scales `hi + lo` by `2^n` with a single rounding across the normal/subnormal boundary."""
    var sum = quick_two_sum(hi, lo)
    var s = sum.hi
    var e = sum.lo
    var b = f64_to_bits(s)
    var abits = b & ~SIGN64
    if abits == 0 or (abits & EXP_MASK64) == EXP_MASK64:
        return s
    var t = normalize_f64(abits)
    var m = t[0]
    var exp = t[1]
    if exp + n >= -1022:
        return ldexp(s, n)
    var shift = -1022 - (exp + n)
    if shift == 1:
        var sign = b & SIGN64
        var q = m >> 1
        if (m & 1) == 1:
            if e == 0.0:
                q += q & 1
            elif (e > 0.0) == (s > 0.0):
                q += 1
        return f64_from_bits(sign | q)
    if e != 0.0 and (b & 1) == 0:
        if (e > 0.0) == (s > 0.0):
            s = f64_from_bits(b + 1)
        else:
            s = f64_from_bits(b - 1)
    return ldexp(s, n)
