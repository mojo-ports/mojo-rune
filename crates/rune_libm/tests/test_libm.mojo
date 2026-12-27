# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/tests/accuracy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""IEEE-754 special-value and reference ULP accuracy tests (reference bits from upstream, mpmath).

Run with: uv run mojo run --Werror --fp-mode contract=off -I libm libm/test_libm.mojo
(`pow` needs `contract=off`: fused multiply-add changes its double-double steps).
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.memory import bitcast
from std.math import (
    sin as std_sin, cos as std_cos, tan as std_tan, atan as std_atan, asin as std_asin,
    acos as std_acos, atan2 as std_atan2, sinh as std_sinh, cosh as std_cosh, tanh as std_tanh,
    exp as std_exp, exp2 as std_exp2, expm1 as std_expm1, log as std_log, log2 as std_log2,
    log10 as std_log10, log1p as std_log1p, cbrt as std_cbrt, hypot as std_hypot, erf as std_erf,
)
from std.math import pow as std_pow
from rune_libm.libm_bits import *
from rune_libm.libm_bits import round
from rune_libm.libm_dd import f64_from_bits, f64_to_bits, f32_from_bits, f32_to_bits
from rune_libm.libm_fma import fma, fmaf
from rune_libm.libm_roots import *
from rune_libm.libm_exp import *
from rune_libm.libm_log import *
from rune_libm.libm_pow import pow, powf
from rune_libm.libm_trig import *
from rune_libm.libm_invtrig import *
from rune_libm.libm_hyper import *
from rune_libm.libm_erf import *


def ordered_u64(b: UInt64) -> UInt64:
    if (b & (UInt64(1) << 63)) != 0:
        return ~b
    return b | (UInt64(1) << 63)


def ordered_u32(b: UInt32) -> UInt32:
    if (b & (UInt32(1) << 31)) != 0:
        return ~b
    return b | (UInt32(1) << 31)


def absdiff64(a: UInt64, b: UInt64) -> UInt64:
    return a - b if a >= b else b - a


def absdiff32(a: UInt32, b: UInt32) -> UInt32:
    return a - b if a >= b else b - a


def ulp_f64(got: Float64, expected: Float64) raises -> UInt64:
    if is_nan(got) and is_nan(expected):
        return 0
    assert_true(not is_nan(got) and not is_nan(expected), "NaN mismatch")
    if got == 0.0 and expected == 0.0:
        return 0
    return absdiff64(ordered_u64(f64_to_bits(got)), ordered_u64(f64_to_bits(expected)))


def ulp_f32(got: Float32, expected: Float32) raises -> UInt32:
    if got != got and expected != expected:
        return 0
    assert_true(got == got and expected == expected, "NaN mismatch")
    if got == 0.0 and expected == 0.0:
        return 0
    return absdiff32(ordered_u32(f32_to_bits(got)), ordered_u32(f32_to_bits(expected)))


def assert_bits_f64(label: String, got: Float64, expected: Float64) raises:
    assert_equal(f64_to_bits(got), f64_to_bits(expected), label)


def assert_bits_f32(label: String, got: Float32, expected: Float32) raises:
    assert_equal(f32_to_bits(got), f32_to_bits(expected), label)


def fb(b: UInt64) -> Float64:
    return f64_from_bits(b)


def fb32(b: UInt32) -> Float32:
    return f32_from_bits(b)


def nan() -> Float64:
    return nan64()


def check_unary1(name: String, got: Float64, xb: UInt64, rb: UInt64) raises:
    var d = ulp_f64(got, fb(rb))
    assert_true(d <= 1, name + "(" + hex(xb) + "): got " + hex(f64_to_bits(got)) + " expected " + hex(rb))


def check_binary1(name: String, got: Float64, ab: UInt64, bb: UInt64, rb: UInt64) raises:
    var d = ulp_f64(got, fb(rb))
    assert_true(d <= 1, name + "(" + hex(ab) + ", " + hex(bb) + "): got " + hex(f64_to_bits(got)) + " expected " + hex(rb))

def test_special_values_unary() raises:
    var nanv = nan()
    var inf = inf64()
    var ninf = -inf64()
    assert_bits_f64("odd(+0)", sin(0.0), 0.0)
    assert_bits_f64("odd(-0)", sin(-0.0), -0.0)
    assert_true(is_nan(sin(nanv)))
    assert_bits_f64("odd(+0)", tan(0.0), 0.0)
    assert_bits_f64("odd(-0)", tan(-0.0), -0.0)
    assert_true(is_nan(tan(nanv)))
    assert_bits_f64("odd(+0)", asin(0.0), 0.0)
    assert_bits_f64("odd(-0)", asin(-0.0), -0.0)
    assert_true(is_nan(asin(nanv)))
    assert_bits_f64("odd(+0)", atan(0.0), 0.0)
    assert_bits_f64("odd(-0)", atan(-0.0), -0.0)
    assert_true(is_nan(atan(nanv)))
    assert_bits_f64("odd(+0)", sinh(0.0), 0.0)
    assert_bits_f64("odd(-0)", sinh(-0.0), -0.0)
    assert_true(is_nan(sinh(nanv)))
    assert_bits_f64("odd(+0)", tanh(0.0), 0.0)
    assert_bits_f64("odd(-0)", tanh(-0.0), -0.0)
    assert_true(is_nan(tanh(nanv)))
    assert_bits_f64("odd(+0)", erf(0.0), 0.0)
    assert_bits_f64("odd(-0)", erf(-0.0), -0.0)
    assert_true(is_nan(erf(nanv)))
    assert_bits_f64("odd(+0)", expm1(0.0), 0.0)
    assert_bits_f64("odd(-0)", expm1(-0.0), -0.0)
    assert_true(is_nan(expm1(nanv)))
    assert_bits_f64("odd(+0)", log1p(0.0), 0.0)
    assert_bits_f64("odd(-0)", log1p(-0.0), -0.0)
    assert_true(is_nan(log1p(nanv)))
    assert_bits_f64("cos(+0)", cos(0.0), 1.0)
    assert_bits_f64("cos(-0)", cos(-0.0), 1.0)
    assert_true(is_nan(sin(inf)) and is_nan(sin(ninf)))
    assert_true(is_nan(cos(inf)) and is_nan(cos(ninf)))
    assert_true(is_nan(tan(inf)) and is_nan(tan(ninf)))
    var sc = sincos(inf)
    assert_true(is_nan(sc[0]) and is_nan(sc[1]))
    var sc0 = sincos(-0.0)
    assert_bits_f64("sincos(-0).0", sc0[0], -0.0)
    assert_bits_f64("sincos(-0).1", sc0[1], 1.0)

    assert_bits_f64("exp(0)", exp(0.0), 1.0)
    assert_bits_f64("exp(-0)", exp(-0.0), 1.0)
    assert_bits_f64("exp(-inf)", exp(ninf), 0.0)
    assert_bits_f64("exp(+inf)", exp(inf), inf)
    assert_true(is_nan(exp(nanv)))

    assert_bits_f64("exp2(0)", exp2(0.0), 1.0)
    assert_bits_f64("exp2(-inf)", exp2(ninf), 0.0)
    assert_bits_f64("exp2(+inf)", exp2(inf), inf)
    assert_bits_f64("exp2(1024)", exp2(1024.0), inf)
    assert_bits_f64("exp2(-1075)", exp2(-1075.0), 0.0)
    assert_true(is_nan(exp2(nanv)))

    assert_bits_f64("expm1(-inf)", expm1(ninf), -1.0)
    assert_bits_f64("expm1(+inf)", expm1(inf), inf)

    assert_bits_f64("ln(+0)", ln(0.0), ninf)
    assert_bits_f64("ln(-0)", ln(-0.0), ninf)
    assert_bits_f64("ln(1)", ln(1.0), 0.0)
    assert_bits_f64("ln(+inf)", ln(inf), inf)
    assert_true(is_nan(ln(-1.0)) and is_nan(ln(ninf)) and is_nan(ln(nanv)))
    assert_bits_f64("log(+0)", log(0.0), ninf)
    assert_bits_f64("log(-0)", log(-0.0), ninf)
    assert_bits_f64("log(1)", log(1.0), 0.0)
    assert_bits_f64("log(+inf)", log(inf), inf)
    assert_true(is_nan(log(-1.0)) and is_nan(log(ninf)) and is_nan(log(nanv)))
    assert_bits_f64("log2(+0)", log2(0.0), ninf)
    assert_bits_f64("log2(-0)", log2(-0.0), ninf)
    assert_bits_f64("log2(1)", log2(1.0), 0.0)
    assert_bits_f64("log2(+inf)", log2(inf), inf)
    assert_true(is_nan(log2(-1.0)) and is_nan(log2(ninf)) and is_nan(log2(nanv)))
    assert_bits_f64("log10(+0)", log10(0.0), ninf)
    assert_bits_f64("log10(-0)", log10(-0.0), ninf)
    assert_bits_f64("log10(1)", log10(1.0), 0.0)
    assert_bits_f64("log10(+inf)", log10(inf), inf)
    assert_true(is_nan(log10(-1.0)) and is_nan(log10(ninf)) and is_nan(log10(nanv)))
    assert_bits_f64("log1p(-1)", log1p(-1.0), ninf)
    assert_bits_f64("log1p(+inf)", log1p(inf), inf)
    assert_true(is_nan(log1p(-1.5)) and is_nan(log1p(ninf)))

    assert_true(is_nan(asin(1.0001)) and is_nan(asin(-1.0001)))
    assert_true(is_nan(acos(1.0001)) and is_nan(acos(-1.0001)))
    assert_bits_f64("acos(1)", acos(1.0), 0.0)
    assert_true(is_nan(acos(nanv)))

    assert_bits_f64("sqrt(+0)", sqrt(0.0), 0.0)
    assert_bits_f64("sqrt(-0)", sqrt(-0.0), -0.0)
    assert_bits_f64("sqrt(+inf)", sqrt(inf), inf)
    assert_true(is_nan(sqrt(-1.0)) and is_nan(sqrt(ninf)) and is_nan(sqrt(nanv)))
    assert_bits_f32("sqrtf(-0)", sqrtf(-0.0), -0.0)

    assert_bits_f64("cbrt(-0)", cbrt(-0.0), -0.0)
    assert_bits_f64("cbrt(-inf)", cbrt(ninf), ninf)
    assert_bits_f64("cbrt(+inf)", cbrt(inf), inf)
    assert_true(is_nan(cbrt(nanv)))

    assert_bits_f64("cosh(+0)", cosh(0.0), 1.0)
    assert_bits_f64("cosh(-inf)", cosh(ninf), inf)
    assert_bits_f64("sinh(-inf)", sinh(ninf), ninf)
    assert_bits_f64("tanh(+inf)", tanh(inf), 1.0)
    assert_bits_f64("tanh(-inf)", tanh(ninf), -1.0)
    assert_bits_f64("erf(+inf)", erf(inf), 1.0)
    assert_bits_f64("erf(-inf)", erf(ninf), -1.0)


def test_special_values_binary() raises:
    var nanv = nan()
    var inf = inf64()
    var ninf = -inf64()
    assert_bits_f64("pow(nan, 0)", pow(nanv, 0.0), 1.0)
    assert_bits_f64("pow(nan, -0)", pow(nanv, -0.0), 1.0)
    assert_bits_f64("pow(1, nan)", pow(1.0, nanv), 1.0)
    assert_bits_f64("pow(1, inf)", pow(1.0, inf), 1.0)
    assert_bits_f64("pow(-1, inf)", pow(-1.0, inf), 1.0)
    assert_bits_f64("pow(-1, -inf)", pow(-1.0, ninf), 1.0)
    assert_true(is_nan(pow(-1.0, nanv)))
    assert_bits_f64("pow(-0, 3)", pow(-0.0, 3.0), -0.0)
    assert_bits_f64("pow(-0, 2)", pow(-0.0, 2.0), 0.0)
    assert_bits_f64("pow(-0, -3)", pow(-0.0, -3.0), ninf)
    assert_bits_f64("pow(-0, -2)", pow(-0.0, -2.0), inf)
    assert_bits_f64("pow(-0, -1.5)", pow(-0.0, -1.5), inf)
    assert_bits_f64("pow(-inf, -3)", pow(ninf, -3.0), -0.0)
    assert_bits_f64("pow(-inf, -2)", pow(ninf, -2.0), 0.0)
    assert_bits_f64("pow(-inf, 3)", pow(ninf, 3.0), ninf)
    assert_bits_f64("pow(-inf, 2)", pow(ninf, 2.0), inf)
    assert_true(is_nan(pow(-2.0, 0.5)))
    assert_bits_f64("pow(2, inf)", pow(2.0, inf), inf)
    assert_bits_f64("pow(2, -inf)", pow(2.0, ninf), 0.0)
    assert_bits_f64("pow(0.5, inf)", pow(0.5, inf), 0.0)
    assert_bits_f64("pow(0.5, -inf)", pow(0.5, ninf), inf)

    assert_bits_f64("hypot(inf, nan)", hypot(inf, nanv), inf)
    assert_bits_f64("hypot(-inf, nan)", hypot(ninf, nanv), inf)
    assert_bits_f64("hypot(nan, inf)", hypot(nanv, inf), inf)
    assert_bits_f64("hypot(nan, -inf)", hypot(nanv, ninf), inf)
    assert_bits_f64("hypot(-0, -0)", hypot(-0.0, -0.0), 0.0)
    assert_true(is_nan(hypot(nanv, 1.0)))

    var pi = fb(0x4009_21fb_5444_2d18)
    var pio2 = fb(0x3ff9_21fb_5444_2d18)
    var pio4 = fb(0x3fe9_21fb_5444_2d18)
    assert_bits_f64("atan2(+0, +0)", atan2(0.0, 0.0), 0.0)
    assert_bits_f64("atan2(-0, +0)", atan2(-0.0, 0.0), -0.0)
    assert_bits_f64("atan2(+0, -0)", atan2(0.0, -0.0), pi)
    assert_bits_f64("atan2(-0, -0)", atan2(-0.0, -0.0), -pi)
    assert_bits_f64("atan2(1, 0)", atan2(1.0, 0.0), pio2)
    assert_bits_f64("atan2(-1, 0)", atan2(-1.0, 0.0), -pio2)
    assert_bits_f64("atan2(inf, inf)", atan2(inf, inf), pio4)
    assert_bits_f64("atan2(inf, -inf)", atan2(inf, ninf), 3.0 * pio4)
    assert_bits_f64("atan2(-inf, -inf)", atan2(ninf, ninf), -3.0 * pio4)
    assert_true(is_nan(atan2(nanv, 1.0)) and is_nan(atan2(1.0, nanv)))


def test_rounding_and_scaling_exact() raises:
    var min_sub = fb(1)
    var neg_min_sub = fb((UInt64(1) << 63) | 1)
    var half_minus = fb(0x3fdf_ffff_ffff_ffff)
    var two52 = fb(0x4330_0000_0000_0000)
    var vals: List[Float64] = [
        0.0, -0.0, inf64(), -inf64(), min_sub, neg_min_sub,
        0.5, -0.5, 1.5, -1.5, 2.5, -2.5, half_minus, -half_minus, two52, two52 - 0.5,
        -1.999_999_999_999_999_8, 3.25, -3.75, 12345.5,
    ]
    # Expected values from the host (std.math) where Mojo has an equivalent; round-half-away and
    # round-half-even are computed with exact arithmetic on the non-huge values.
    for i in range(len(vals)):
        var x = vals[i]
        assert_bits_f64("floor", floor(x), ref_floor(x))
        assert_bits_f64("ceil", ceil(x), ref_ceil(x))
        assert_bits_f64("trunc", trunc(x), ref_trunc(x))
        assert_bits_f64("round", round(x), ref_round(x))
        assert_bits_f64("rint", rint(x), ref_rint(x))
        assert_bits_f64("roundeven", roundeven(x), ref_rint(x))
        assert_bits_f64("fabs", fabs(x), abs(x))
        assert_bits_f64("copysign", copysign(x, -1.0), -abs(x))
    var vals32: List[Float32] = [
        0.0, -0.0, Float32(inf64()), Float32(-inf64()), 0.5, -0.5, 1.5, -1.5, 2.5, -2.5,
        fb32(1), fb32(0x3eff_ffff), fb32(0x4b00_0000),
    ]
    for i in range(len(vals32)):
        var x = vals32[i]
        var xd = Float64(x)
        assert_bits_f32("floorf", floorf(x), Float32(ref_floor(xd)))
        assert_bits_f32("ceilf", ceilf(x), Float32(ref_ceil(xd)))
        assert_bits_f32("truncf", truncf(x), Float32(ref_trunc(xd)))
        assert_bits_f32("roundf", roundf(x), Float32(ref_round(xd)))
        assert_bits_f32("rintf", rintf(x), Float32(ref_rint(xd)))
        assert_bits_f32("roundevenf", roundevenf(x), Float32(ref_rint(xd)))
        assert_bits_f32("fabsf", fabsf(x), abs(x))
        assert_bits_f32("copysignf", copysignf(x, -1.0), -abs(x))

    assert_equal(frexp(0.0)[1], 0)
    assert_bits_f64("frexp(-0)", frexp(-0.0)[0], -0.0)
    var fr = frexp(min_sub)
    assert_bits_f64("frexp(min_sub)", fr[0], 0.5)
    assert_equal(fr[1], -1073)
    assert_bits_f64("ldexp(roundtrip)", ldexp(fr[0], fr[1]), min_sub)
    assert_bits_f64("ldexp(ovf)", ldexp(1.0, 1024), inf64())
    assert_bits_f64("ldexp(unf)", ldexp(-1.0, -1075), -0.0)
    assert_bits_f64("scalbn", scalbn(1.5, 3), 12.0)
    assert_bits_f32("ldexpf(sub)", ldexpf(1.0, -149), fb32(1))
    assert_bits_f32("scalbnf", scalbnf(1.5, 3), 12.0)
    var f8 = frexpf(8.0)
    assert_bits_f32("frexpf(8).0", f8[0], 0.5)
    assert_equal(f8[1], 4)


# Reference rounding built from exact integer-valued arithmetic (independent of libm_bits).
def ref_trunc(x: Float64) -> Float64:
    if x != x or abs(x) >= 4503599627370496.0:
        return x
    var t = Float64(Int64(x))
    if t == 0.0 and (f64_to_bits(x) >> 63) != 0:
        return -0.0
    return t


def ref_floor(x: Float64) -> Float64:
    var t = ref_trunc(x)
    if x == x and t > x:
        return t - 1.0
    return t


def ref_ceil(x: Float64) -> Float64:
    var t = ref_trunc(x)
    if x == x and t < x:
        return t + 1.0
    if t == 0.0 and (f64_to_bits(x) >> 63) != 0:
        return -0.0
    return t


def ref_round(x: Float64) -> Float64:
    if x != x or abs(x) >= 4503599627370496.0:
        return x
    var a = abs(x)
    var t = Float64(Int64(a))
    if a - t >= 0.5:
        t += 1.0
    return -t if (f64_to_bits(x) >> 63) != 0 else t


def ref_rint(x: Float64) -> Float64:
    if x != x or abs(x) >= 4503599627370496.0:
        return x
    var a = abs(x)
    var t = Float64(Int64(a))
    var d = a - t
    if d > 0.5 or (d == 0.5 and Int64(t) % 2 == 1):
        t += 1.0
    return -t if (f64_to_bits(x) >> 63) != 0 else t


def test_fma_exact() raises:
    var triples: List[UInt64] = [
        0x3ff0000000000001, 0x3feffffffffffffe, 0xbff0000000000000, 0xb970000000000000,
        0x3ff0000000000001, 0x3ff0000000000001, 0xbff0000000000002, 0x3970000000000000,
        0x7fe1ccf385ebc8a0, 0x4000000000000000, 0xffe1ccf385ebc8a0, 0x7fe1ccf385ebc8a0,
        0x7fe1ccf385ebc8a0, 0xc000000000000000, 0x7fe1ccf385ebc8a0, 0xffe1ccf385ebc8a0,
        0x730d67819e8d2, 0x730d67819e8d2, 0x3ff0000000000000, 0x3ff0000000000000,
        0x7fefffffffffffff, 0x4000000000000000, 0xffefffffffffffff, 0x7fefffffffffffff,
        0x1, 0x3fe0000000000000, 0x0, 0x0,
        0x1, 0x3ff8000000000000, 0x0, 0x2,
        0x1, 0x3ff0000000000000, 0x1, 0x2,
        0x10000000000000, 0x3cb0000000000000, 0x1, 0x2,
        0x3ff8000000000000, 0x4004000000000000, 0xc00e000000000000, 0x0,
        0x3ff4cccccccccccd, 0x400599999999999a, 0xc00c147ae147ae14, 0x3cc451eb851eb852,
    ]
    for i in range(len(triples) // 4):
        var a = fb(triples[4 * i])
        var b = fb(triples[4 * i + 1])
        var c = fb(triples[4 * i + 2])
        var r = fb(triples[4 * i + 3])
        assert_bits_f64("fma", fma(a, b, c), r)
    var inf = inf64()
    var fmax = fb(0x7fef_ffff_ffff_ffff)
    assert_bits_f64("fma(-0,0,-0)", fma(-0.0, 0.0, -0.0), -0.0)
    assert_bits_f64("fma(1,-1,1)", fma(1.0, -1.0, 1.0), 0.0)
    assert_bits_f64("fma(max,2,-inf)", fma(fmax, 2.0, -inf), -inf)
    assert_bits_f64("fma(max,-2,inf)", fma(fmax, -2.0, inf), inf)
    assert_bits_f64("fma(max,max,-inf)", fma(fmax, fmax, -inf), -inf)
    assert_bits_f64("fma(inf,1,inf)", fma(inf, 1.0, inf), inf)
    assert_true(is_nan(fma(inf, 0.0, 1.0)))
    assert_true(is_nan(fma(0.0, inf, inf)))
    assert_true(is_nan(fma(inf, 0.0, -inf)))
    assert_true(is_nan(fma(inf, 1.0, -inf)))
    assert_true(is_nan(fma(1.0, inf, -inf)))
    assert_true(is_nan(fma(fmax, 2.0, nan())))

    var f32max = fb32(0x7f7f_ffff)
    var f32inf = fb32(0x7f80_0000)
    assert_bits_f32("fmaf(dr-trap)", fmaf(fb32(0x3f80_0001), fb32(0x3fc0_0000), fb32(0xa180_0000)), fb32(0x3fc0_0001))
    assert_bits_f32("fmaf(-0,0,-0)", fmaf(-0.0, 0.0, -0.0), -0.0)
    assert_bits_f32("fmaf(ovf-cancel)", fmaf(f32max, 2.0, -f32max), f32max)
    assert_bits_f32("fmaf(max,2,-inf)", fmaf(f32max, 2.0, -f32inf), -f32inf)
    assert_bits_f32("fmaf(max,max,-inf)", fmaf(f32max, f32max, -f32inf), -f32inf)
    assert_true(fmaf(0.0, f32inf, f32inf) != fmaf(0.0, f32inf, f32inf))
    assert_true(fmaf(f32inf, 0.0, -f32inf) != fmaf(f32inf, 0.0, -f32inf))
    assert_true(fmaf(f32inf, 1.0, -f32inf) != fmaf(f32inf, 1.0, -f32inf))
    assert_true(fmaf(1.0, f32inf, -f32inf) != fmaf(1.0, f32inf, -f32inf))


def test_transcendentals_ulp() raises:
    var t_sin: List[UInt64] = [
        0x3d719799812dea11, 0x3d719799812dea11,
        0x3e45798ee2308c3a, 0x3e45798ee2308c3a,
        0x3fd0000000000000, 0x3fcfaaeed4f31577,
        0x3fe0000000000000, 0x3fdeaee8744b05f0,
        0x3fe921fb54442d18, 0x3fe6a09e667f3bcc,
        0x3ff0000000000000, 0x3feaed548f090cee,
        0x3ff921fb54442d18, 0x3ff0000000000000,
        0x4004000000000000, 0x3fe326af0dcfcab1,
        0x400921fb54442d18, 0x3ca1a62633145c07,
        0x4012d97c7f3321d2, 0xbff0000000000000,
        0x401921fb54442d18, 0xbcb1a62633145c07,
        0xbff3c0ca428c59fb, 0xbfee354b7e89cc4b,
        0xc059000000000000, 0x3fe03425b78c4db8,
        0x412e848000000000, 0xbfd6664b2568d867,
        0x413921fc00000000, 0x3fe3e479a61836eb,
        0x426d1a94a2000000, 0xbfe38f4477984352,
        0x54b249ad2594c37d, 0xbfd85c5e5b929359,
        0x7e37e43c8800759c, 0xbfea2c16b010e385,
        0x7506ac5b262ca1ff, 0x3ff0000000000000,
        0xf506ac5b262ca1ff, 0xbff0000000000000,
        0x7fefffffffffffff, 0x3f7452fc98b34e97,
        0x1, 0x1,
    ]
    for i in range(len(t_sin) // 2):
        check_unary1("sin", sin(fb(t_sin[2 * i])), t_sin[2 * i], t_sin[2 * i + 1])
    var t_cos: List[UInt64] = [
        0x3d719799812dea11, 0x3ff0000000000000,
        0x3e45798ee2308c3a, 0x3ff0000000000000,
        0x3fd0000000000000, 0x3fef01549f7deea1,
        0x3fe0000000000000, 0x3fec1528065b7d50,
        0x3fe921fb54442d18, 0x3fe6a09e667f3bcd,
        0x3ff0000000000000, 0x3fe14a280fb5068c,
        0x3ff921fb54442d18, 0x3c91a62633145c07,
        0x4004000000000000, 0xbfe9a2f7ef858b7d,
        0x400921fb54442d18, 0xbff0000000000000,
        0x4012d97c7f3321d2, 0xbcaa79394c9e8a0a,
        0x401921fb54442d18, 0x3ff0000000000000,
        0xbff3c0ca428c59fb, 0x3fd51d8ed12b6275,
        0xc059000000000000, 0x3feb981dbf665fdf,
        0x412e848000000000, 0x3fedf9df9906d32c,
        0x413921fc00000000, 0x3fe910d18d26c0d4,
        0x426d1a94a2000000, 0x3fe9538731dff223,
        0x54b249ad2594c37d, 0x3fed9757496841f5,
        0x7e37e43c8800759c, 0xbfe2699022adc4c1,
        0x7506ac5b262ca1ff, 0xbc214ae72e6ba22f,
        0xf506ac5b262ca1ff, 0xbc214ae72e6ba22f,
        0x7fefffffffffffff, 0xbfefffe62ecfab75,
        0x1, 0x3ff0000000000000,
    ]
    for i in range(len(t_cos) // 2):
        check_unary1("cos", cos(fb(t_cos[2 * i])), t_cos[2 * i], t_cos[2 * i + 1])
    var t_tan: List[UInt64] = [
        0x3d719799812dea11, 0x3d719799812dea11,
        0x3e45798ee2308c3a, 0x3e45798ee2308c3a,
        0x3fd0000000000000, 0x3fd05785a43c4c56,
        0x3fe0000000000000, 0x3fe17b4f5bf3474a,
        0x3fe921fb54442d18, 0x3fefffffffffffff,
        0x3ff0000000000000, 0x3ff8eb245cbee3a6,
        0x3ff921fb54442d18, 0x434d02967c31cdb5,
        0x4004000000000000, 0xbfe7e79b4e00bb15,
        0x400921fb54442d18, 0xbca1a62633145c07,
        0x4012d97c7f3321d2, 0x4333570efd768923,
        0x401921fb54442d18, 0xbcb1a62633145c07,
        0xbff3c0ca428c59fb, 0xc006e3d0f5db3ba8,
        0xc059000000000000, 0x3fe2ca74d62b5d38,
        0x412e848000000000, 0xbfd7e9768ab734c0,
        0x413921fc00000000, 0x3fe9654894d5652a,
        0x426d1a94a2000000, 0xbfe8b6bb0174398f,
        0x54b249ad2594c37d, 0xbfda5807d6f76f7d,
        0x7e37e43c8800759c, 0x3ff6be411f37ac77,
        0x7506ac5b262ca1ff, 0xc3bd9ba9a7975636,
        0xf506ac5b262ca1ff, 0x43bd9ba9a7975636,
        0x7fefffffffffffff, 0xbf74530cfe729484,
        0x1, 0x1,
    ]
    for i in range(len(t_tan) // 2):
        check_unary1("tan", tan(fb(t_tan[2 * i])), t_tan[2 * i], t_tan[2 * i + 1])
    var t_exp: List[UInt64] = [
        0xc0874910d52d3052, 0x0,
        0xc087480000000000, 0x1,
        0xc086280000000000, 0x8bfe55de02338,
        0xc086245fa428eaea, 0xdc477e33fec39,
        0xc086232bdd7abcd2, 0x1000000000007c,
        0xc059000000000000, 0x36ea8c1f14e2af5d,
        0xbff0000000000000, 0x3fd78b56362cef38,
        0xbfd62e42fefa39ef, 0x3fe6a09e667f3bcd,
        0xbd719799812dea11, 0x3fefffffffffdcd1,
        0xbe4bbefcba83d431, 0x3feffffff91040d2,
        0x3d719799812dea11, 0x3ff0000000001198,
        0x3fe0000000000000, 0x3ffa61298e1e069c,
        0x3ff0000000000000, 0x4005bf0a8b145769,
        0x403689a787812fe0, 0x41f6dd58dca12d61,
        0x4059000000000000, 0x48f3494a9b171bf5,
        0x40862e42fefa39ee, 0x7feffffffffffb2a,
    ]
    for i in range(len(t_exp) // 2):
        check_unary1("exp", exp(fb(t_exp[2 * i])), t_exp[2 * i], t_exp[2 * i + 1])
    var t_expm1: List[UInt64] = [
        0xc049000000000000, 0xbff0000000000000,
        0xc042800000000000, 0xbfefffffffffffff,
        0xbff0000000000000, 0xbfe43a54e4e98864,
        0xbfd3333333333333, 0xbfd0966f2c7907f6,
        0xbeb0c6f7a0b5ed8d, 0xbeb0c6f713f92497,
        0xbcd203af9ee75616, 0xbcd203af9ee75613,
        0x8000000000000001, 0x8000000000000001,
        0x3cd203af9ee75616, 0x3cd203af9ee75619,
        0x3eb8ed94d353e648, 0x3eb8ed960a0822a1,
        0x3fd3333333333333, 0x3fd6641632306a56,
        0x3ff0000000000000, 0x3ffb7e151628aed3,
        0x4024000000000000, 0x40d5825dcf950560,
        0x4086280000000000, 0x7fdd422d2be5dc9b,
    ]
    for i in range(len(t_expm1) // 2):
        check_unary1("expm1", expm1(fb(t_expm1[2 * i])), t_expm1[2 * i], t_expm1[2 * i + 1])
    var t_exp2: List[UInt64] = [
        0xc090ca0000000000, 0x1,
        0xc090c80000000000, 0x1,
        0xc08ff196e7a003db, 0xdf1077f0b1a99,
        0xc08ff00000000000, 0x10000000000000,
        0xc080e8d4b7fb4c33, 0x1e1dc6f2e010ad1b,
        0xbfe0000000000000, 0x3fe6a09e667f3bcd,
        0x0, 0x3ff0000000000000,
        0x3fd0000000000000, 0x3ff306fe0a31b715,
        0x3fe0000000000000, 0x3ff6a09e667f3bcd,
        0x3ff0000000000000, 0x4000000000000000,
        0x4024000000000000, 0x4090000000000000,
        0x408ff80000000000, 0x7fe0000000000000,
        0x408fffffffffffff, 0x7feffffffffffd3a,
    ]
    for i in range(len(t_exp2) // 2):
        check_unary1("exp2", exp2(fb(t_exp2[2 * i])), t_exp2[2 * i], t_exp2[2 * i + 1])
    var t_ln: List[UInt64] = [
        0x1, 0xc0874385446d71c3,
        0xfffffffffffff, 0xc086232bdd7abcd2,
        0x10000000000000, 0xc086232bdd7abcd2,
        0x2b2bff2ee48e0530, 0xc06cc845b54b54f2,
        0x3fe0000000000000, 0xbfe62e42fefa39ef,
        0x3fe6a09e667f3bcc, 0xbfd62e42fefa39f1,
        0x3fefffffffffffff, 0xbca0000000000000,
        0x3ff0000000000000, 0x0,
        0x3ff0000000000001, 0x3cafffffffffffff,
        0x3ff6a09e667f3bcd, 0x3fd62e42fefa39f0,
        0x4000000000000000, 0x3fe62e42fefa39ef,
        0x4005bf0a8b145769, 0x3ff0000000000000,
        0x4024000000000000, 0x40026bb1bbb55516,
        0x408f400000000000, 0x401ba18a998fffa0,
        0x4480f0cf064dd592, 0x40495414621954fe,
        0x7fefffffffffffff, 0x40862e42fefa39ef,
    ]
    for i in range(len(t_ln) // 2):
        check_unary1("ln", ln(fb(t_ln[2 * i])), t_ln[2 * i], t_ln[2 * i + 1])
    var t_log2: List[UInt64] = [
        0x1, 0xc090c80000000000,
        0xfffffffffffff, 0xc08ff00000000000,
        0x10000000000000, 0xc08ff00000000000,
        0x2b2bff2ee48e0530, 0xc074c315bf6707b1,
        0x3fe0000000000000, 0xbff0000000000000,
        0x3fe6a09e667f3bcc, 0xbfe0000000000001,
        0x3fefffffffffffff, 0xbca71547652b82fe,
        0x3ff0000000000000, 0x0,
        0x3ff0000000000001, 0x3cb71547652b82fd,
        0x3ff6a09e667f3bcd, 0x3fe0000000000001,
        0x4000000000000000, 0x3ff0000000000000,
        0x4005bf0a8b145769, 0x3ff71547652b82fe,
        0x4024000000000000, 0x400a934f0979a371,
        0x408f400000000000, 0x4023ee7b471b3a95,
        0x4480f0cf064dd592, 0x405245465683a05e,
        0x7fefffffffffffff, 0x4090000000000000,
    ]
    for i in range(len(t_log2) // 2):
        check_unary1("log2", log2(fb(t_log2[2 * i])), t_log2[2 * i], t_log2[2 * i + 1])
    var t_log10: List[UInt64] = [
        0x1, 0xc07434e6420f4374,
        0xfffffffffffff, 0xc0733a7146f72a42,
        0x10000000000000, 0xc0733a7146f72a42,
        0x2b2bff2ee48e0530, 0xc059000000000000,
        0x3fe0000000000000, 0xbfd34413509f79ff,
        0x3fe6a09e667f3bcc, 0xbfc34413509f7a00,
        0x3fefffffffffffff, 0xbc8bcb7b1526e50f,
        0x3ff0000000000000, 0x0,
        0x3ff0000000000001, 0x3c9bcb7b1526e50d,
        0x3ff6a09e667f3bcd, 0x3fc34413509f7a00,
        0x4000000000000000, 0x3fd34413509f79ff,
        0x4005bf0a8b145769, 0x3fdbcb7b1526e50e,
        0x4024000000000000, 0x3ff0000000000000,
        0x408f400000000000, 0x4008000000000000,
        0x4480f0cf064dd592, 0x4036000000000000,
        0x7fefffffffffffff, 0x40734413509f79ff,
    ]
    for i in range(len(t_log10) // 2):
        check_unary1("log10", log10(fb(t_log10[2 * i])), t_log10[2 * i], t_log10[2 * i + 1])
    var t_log1p: List[UInt64] = [
        0xbfefffffffffffff, 0xc0425e4f7b2737fa,
        0xbfe0000000000000, 0xbfe62e42fefa39ef,
        0xbfd2bec333018867, 0xbfd62e42fefa39ef,
        0xbd719799812dea11, 0xbd719799812df3bd,
        0x3d719799812dea11, 0x3d719799812de065,
        0x3fda827999fcef32, 0x3fd62e42fefa39ef,
        0x3ff0000000000000, 0x3fe62e42fefa39ef,
        0x4059000000000000, 0x401275e2271bba31,
        0x4341c37937e08000, 0x40426bb1bbb55516,
        0x7e37e43c8800759c, 0x4085963447f87fb5,
    ]
    for i in range(len(t_log1p) // 2):
        check_unary1("log1p", log1p(fb(t_log1p[2 * i])), t_log1p[2 * i], t_log1p[2 * i + 1])
    var t_atan: List[UInt64] = [
        0xc341c37937e08000, 0xbff921fb54442d18,
        0xc024000000000000, 0xbff789bd2c160054,
        0xc018000000000000, 0xbff67d8863bc99bd,
        0xc008000000000000, 0xbff3fc176b7a8560,
        0xbff0000000000000, 0xbfe921fb54442d18,
        0xbfe0000000000000, 0xbfddac670561bb4f,
        0xbfc0000000000000, 0xbfbfd5ba9aac2f6e,
        0xbddb7cdfd9d7bdbb, 0xbddb7cdfd9d7bdbb,
        0x3ddb7cdfd9d7bdbb, 0x3ddb7cdfd9d7bdbb,
        0x3fc0000000000000, 0x3fbfd5ba9aac2f6e,
        0x3fd8000000000000, 0x3fd6f61941e4def1,
        0x3fe4000000000000, 0x3fe1e00babdefeb4,
        0x3fec000000000000, 0x3fe700a7c5784634,
        0x3ff0000000000000, 0x3fe921fb54442d18,
        0x3ff4000000000000, 0x3fecac7c57846f9e,
        0x3ffc000000000000, 0x3ff0d38f2c5ba09f,
        0x4004000000000000, 0x3ff30b6d796a4da8,
        0x4010000000000000, 0x3ff5368c951e9cfd,
        0x4020000000000000, 0x3ff7249faa996a21,
        0x4341c37937e08000, 0x3ff921fb54442d18,
    ]
    for i in range(len(t_atan) // 2):
        check_unary1("atan", atan(fb(t_atan[2 * i])), t_atan[2 * i], t_atan[2 * i + 1])
    var t_asin: List[UInt64] = [
        0xbff0000000000000, 0xbff921fb54442d18,
        0xbfefffffffffffff, 0xbff921fb50442d18,
        0xbfeccccccccccccd, 0xbff1ea93705fa172,
        0xbfe6a09e667f3bcd, 0xbfe921fb54442d19,
        0xbfe0000000000000, 0xbfe0c152382d7366,
        0xbc8f7ec596b8b50c, 0xbc8f7ec596b8b50c,
        0xbddb7cdfd9d7bdbb, 0xbddb7cdfd9d7bdbb,
        0x3ddb7cdfd9d7bdbb, 0x3ddb7cdfd9d7bdbb,
        0x3c8f7ec596b8b50c, 0x3c8f7ec596b8b50c,
        0x3fe0000000000000, 0x3fe0c152382d7366,
        0x3fe6a09e667f3bcd, 0x3fe921fb54442d19,
        0x3feccccccccccccd, 0x3ff1ea93705fa172,
        0x3fefffffffffffff, 0x3ff921fb50442d18,
        0x3ff0000000000000, 0x3ff921fb54442d18,
    ]
    for i in range(len(t_asin) // 2):
        check_unary1("asin", asin(fb(t_asin[2 * i])), t_asin[2 * i], t_asin[2 * i + 1])
    var t_acos: List[UInt64] = [
        0xbff0000000000000, 0x400921fb54442d18,
        0xbfefffffffffffff, 0x400921fb52442d18,
        0xbfeccccccccccccd, 0x400586476251e745,
        0xbfe6a09e667f3bcd, 0x4002d97c7f3321d2,
        0xbfe0000000000000, 0x4000c152382d7366,
        0xbc8f7ec596b8b50c, 0x3ff921fb54442d19,
        0xbddb7cdfd9d7bdbb, 0x3ff921fb544b0c50,
        0x3ddb7cdfd9d7bdbb, 0x3ff921fb543d4de0,
        0x3c8f7ec596b8b50c, 0x3ff921fb54442d18,
        0x3fe0000000000000, 0x3ff0c152382d7366,
        0x3fe6a09e667f3bcd, 0x3fe921fb54442d18,
        0x3feccccccccccccd, 0x3fdcdd9f8f922e98,
        0x3fefffffffffffff, 0x3e50000000000000,
        0x3ff0000000000000, 0x0,
    ]
    for i in range(len(t_acos) // 2):
        check_unary1("acos", acos(fb(t_acos[2 * i])), t_acos[2 * i], t_acos[2 * i + 1])
    var t_cbrt: List[UInt64] = [
        0xffefffffffffffff, 0xd54428a2f98d728b,
        0xc08f400000000000, 0xc024000000000000,
        0xc050000000000000, 0xc010000000000000,
        0xc000000000000000, 0xbff428a2f98d728b,
        0x8000000000000001, 0xa990000000000000,
        0x1, 0x2990000000000000,
        0x3fc0000000000000, 0x3fe0000000000000,
        0x3ff0000000000000, 0x3ff0000000000000,
        0x4000000000000000, 0x3ff428a2f98d728b,
        0x4020000000000000, 0x4000000000000000,
        0x403b000000000000, 0x4008000000000000,
        0x408f400000000000, 0x4024000000000000,
        0x7fefffffffffffff, 0x554428a2f98d728b,
    ]
    for i in range(len(t_cbrt) // 2):
        check_unary1("cbrt", cbrt(fb(t_cbrt[2 * i])), t_cbrt[2 * i], t_cbrt[2 * i + 1])
    var t_sinh: List[UInt64] = [
        0xc08633ce8fb9f87d, 0xffeffffffffffd3b,
        0xc0862e3d70a3d70a, 0xffdfe9ce5c4c52b4,
        0xc03c000000000000, 0xc2650bba3796379a,
        0xc03be66666666666, 0xc2630b0471a9dc37,
        0xbff0000000000000, 0xbff2cd9fc44eb982,
        0xbddb7cdfd9d7bdbb, 0xbddb7cdfd9d7bdbb,
        0x3ddb7cdfd9d7bdbb, 0x3ddb7cdfd9d7bdbb,
        0x3fe0000000000000, 0x3fe0acd00fe63b97,
        0x3ff0000000000000, 0x3ff2cd9fc44eb982,
        0x4024000000000000, 0x40c5829dced69992,
        0x403be66666666666, 0x42630b0471a9dc37,
        0x403c000000000000, 0x42650bba3796379a,
        0x40862e3d70a3d70a, 0x7fdfe9ce5c4c52b4,
        0x408633ce8fb9f87d, 0x7feffffffffffd3b,
    ]
    for i in range(len(t_sinh) // 2):
        check_unary1("sinh", sinh(fb(t_sinh[2 * i])), t_sinh[2 * i], t_sinh[2 * i + 1])
    var t_cosh: List[UInt64] = [
        0xc08633ce8fb9f87d, 0x7feffffffffffd3b,
        0xc0862e3d70a3d70a, 0x7fdfe9ce5c4c52b4,
        0xc03c000000000000, 0x42650bba3796379a,
        0xc03be66666666666, 0x42630b0471a9dc37,
        0xbff0000000000000, 0x3ff8b07551d9f550,
        0xbddb7cdfd9d7bdbb, 0x3ff0000000000000,
        0x3ddb7cdfd9d7bdbb, 0x3ff0000000000000,
        0x3fe0000000000000, 0x3ff20ac1862ae8d0,
        0x3ff0000000000000, 0x3ff8b07551d9f550,
        0x4024000000000000, 0x40c5829dd053712d,
        0x403be66666666666, 0x42630b0471a9dc37,
        0x403c000000000000, 0x42650bba3796379a,
        0x40862e3d70a3d70a, 0x7fdfe9ce5c4c52b4,
        0x408633ce8fb9f87d, 0x7feffffffffffd3b,
    ]
    for i in range(len(t_cosh) // 2):
        check_unary1("cosh", cosh(fb(t_cosh[2 * i])), t_cosh[2 * i], t_cosh[2 * i + 1])
    var t_tanh: List[UInt64] = [
        0xc034000000000000, 0xbff0000000000000,
        0xc033800000000000, 0xbff0000000000000,
        0xc024000000000000, 0xbfeffffffdc96f35,
        0xbff0000000000000, 0xbfe85efab514f394,
        0xbddb7cdfd9d7bdbb, 0xbddb7cdfd9d7bdbb,
        0x3ddb7cdfd9d7bdbb, 0x3ddb7cdfd9d7bdbb,
        0x3fe0000000000000, 0x3fdd9353d7568af3,
        0x3ff0000000000000, 0x3fe85efab514f394,
        0x4014000000000000, 0x3fefff419668df11,
        0x4033000000000000, 0x3fefffffffffffff,
        0x4033800000000000, 0x3ff0000000000000,
        0x4034000000000000, 0x3ff0000000000000,
    ]
    for i in range(len(t_tanh) // 2):
        check_unary1("tanh", tanh(fb(t_tanh[2 * i])), t_tanh[2 * i], t_tanh[2 * i + 1])
    var t_erf: List[UInt64] = [
        0xc018000000000000, 0xbff0000000000000,
        0xc01799999999999a, 0xbfefffffffffffff,
        0xc00c000000000000, 0xbfeffffe710d565e,
        0xc000000000000000, 0xbfefd9ae142795e3,
        0xbff0000000000000, 0xbfeaf767a741088b,
        0xbfe0000000000000, 0xbfe0a7ef5c18edd2,
        0xbddb7cdfd9d7bdbb, 0xbddf044332d68161,
        0x8000000000000001, 0x8000000000000001,
        0x1, 0x1,
        0x10000000000000, 0x120dd750429b6d,
        0x2b2bff2ee48e0530, 0x2b2f974cd8b00f7e,
        0x3ddb7cdfd9d7bdbb, 0x3ddf044332d68161,
        0x3fd0000000000000, 0x3fd1af54e232d609,
        0x3fdfffffffffffff, 0x3fe0a7ef5c18edd2,
        0x3fe0000000000000, 0x3fe0a7ef5c18edd2,
        0x3fe8000000000000, 0x3fe6c1c9759d0e5f,
        0x3fefffffffffffff, 0x3feaf767a741088a,
        0x3ff0000000000000, 0x3feaf767a741088b,
        0x3ff4000000000000, 0x3fed8865d98abe01,
        0x3ff8000000000000, 0x3feeea5557137ae0,
        0x3ffc000000000000, 0x3fef92d077f8d56d,
        0x3ffe9e2b72c93d90, 0x3fefc841d3125962,
        0x4000000000000000, 0x3fefd9ae142795e3,
        0x4004000000000000, 0x3feffcaa8f4c9bea,
        0x4008000000000000, 0x3fefffd1ac4135f9,
        0x400c000000000000, 0x3feffffe710d565e,
        0x4010000000000000, 0x3feffffff7b91176,
        0x4014000000000000, 0x3fefffffffffc9e8,
        0x4017333333333333, 0x3feffffffffffffe,
        0x4017cccccccccccd, 0x3ff0000000000000,
        0x4018000000000000, 0x3ff0000000000000,
    ]
    for i in range(len(t_erf) // 2):
        check_unary1("erf", erf(fb(t_erf[2 * i])), t_erf[2 * i], t_erf[2 * i + 1])
    var t_pow: List[UInt64] = [
        0x4000000000000000, 0x4024000000000000, 0x4090000000000000,
        0x4000000000000000, 0xc090c80000000000, 0x1,
        0x4000000000000000, 0x408ff80000000000, 0x7fe0000000000000,
        0x4008000000000000, 0x4034000000000000, 0x41e9fa8372200000,
        0x4024000000000000, 0x4036000000000000, 0x4480f0cf064dd592,
        0x3fe0000000000000, 0x4090c80000000000, 0x1,
        0x3fdaaaaaaaaaaaab, 0x4003333333333333, 0x3fbf5048058737b2,
        0x3fe0000000000000, 0x3fdaaaaaaaaaaaab, 0x3fe7f910d768cfb0,
        0x3ff0000000000001, 0x4341c37937e08000, 0x40226c41b1a61c92,
        0x3fefffffffffffff, 0xc341c37937e08000, 0x400847c089d2b399,
        0x3ff0000000000001, 0x432ff973cafa8000, 0x4005ba97e5c5ee1c,
        0x1, 0x3fe0000000000000, 0x1e60000000000000,
        0xc008000000000000, 0x4008000000000000, 0xc03b000000000000,
        0xc008000000000000, 0x4010000000000000, 0x4054400000000000,
        0xc000000000000000, 0xc008000000000000, 0xbfc0000000000000,
        0x405edd2f1a9fbe77, 0x3fe93f7ced916873, 0x404658398ca9d814,
        0x3f5426fe718a86d7, 0xc046cccccccccccd, 0x5b7c43d644aef709,
    ]
    for i in range(len(t_pow) // 3):
        check_binary1("pow", pow(fb(t_pow[3 * i]), fb(t_pow[3 * i + 1])), t_pow[3 * i], t_pow[3 * i + 1], t_pow[3 * i + 2])
    var t_atan2: List[UInt64] = [
        0x3ff0000000000000, 0x3ff0000000000000, 0x3fe921fb54442d18,
        0x3ff0000000000000, 0xbff0000000000000, 0x4002d97c7f3321d2,
        0xbff0000000000000, 0x3ff0000000000000, 0xbfe921fb54442d18,
        0xbff0000000000000, 0xbff0000000000000, 0xc002d97c7f3321d2,
        0x4008000000000000, 0x4010000000000000, 0x3fe4978fa3269ee1,
        0xc010000000000000, 0x4008000000000000, 0xbfedac670561bb4f,
        0x7e8, 0x7e8, 0x3fe921fb54442d18,
        0x7fe1ccf385ebc8a0, 0x7fe1ccf385ebc8a0, 0x3fe921fb54442d18,
        0x1a56e1fc2f8f359, 0xfe37e43c8800759c, 0x400921fb54442d18,
        0x7e37e43c8800759c, 0x81a56e1fc2f8f359, 0x3ff921fb54442d18,
        0x1, 0x3ff0000000000000, 0x1,
        0x1, 0xbff0000000000000, 0x400921fb54442d18,
    ]
    for i in range(len(t_atan2) // 3):
        check_binary1("atan2", atan2(fb(t_atan2[3 * i]), fb(t_atan2[3 * i + 1])), t_atan2[3 * i], t_atan2[3 * i + 1], t_atan2[3 * i + 2])
    var t_hypot: List[UInt64] = [
        0x4008000000000000, 0x4010000000000000, 0x4014000000000000,
        0xc008000000000000, 0x4010000000000000, 0x4014000000000000,
        0x3ff0000000000000, 0x3ff0000000000000, 0x3ff6a09e667f3bcd,
        0x7fe1ccf385ebc8a0, 0x7fe1ccf385ebc8a0, 0x7fe92c80954c51f5,
        0x730d67819e8d2, 0x730d67819e8d2, 0xa2b56762b0afd,
        0x1, 0x1, 0x1,
        0xfffffffffffff, 0xfffffffffffff, 0x16a09e667f3bcb,
        0x3ff0000000000000, 0x3ddb7cdfd9d7bdbb, 0x3ff0000000000000,
        0x5fe7dddf6b095ff1, 0x5fe7dddf6b095ff1, 0x5ff0e0551a9edea1,
        0x16687e92154ef7ac, 0x16687e92154ef7ac, 0x167151f68876f410,
    ]
    for i in range(len(t_hypot) // 3):
        check_binary1("hypot", hypot(fb(t_hypot[3 * i]), fb(t_hypot[3 * i + 1])), t_hypot[3 * i], t_hypot[3 * i + 1], t_hypot[3 * i + 2])


def le2(got: Float32, expected: Float64) raises:
    """Within 2 ULP of the f64 reference rounded to f32 (host f32 libms differ by 1-2 ULP)."""
    assert_true(ulp_f32(got, Float32(expected)) <= 2)


def test_f32_wrappers_and_sqrt_exact() raises:
    var xs: List[Float64] = [1.0, 2.0, 3.0, 4.0, fb(1), fb(0x0010_0000_0000_0000), fb(0x7fef_ffff_ffff_ffff)]
    for i in range(len(xs)):
        assert_bits_f64("sqrt", sqrt(xs[i]), std_sqrt64(xs[i]))
    for i in range(-200, 201):
        var x = Float32(i) * 0.137
        var xd = Float64(x)
        le2(sinf(x), std_sin(xd))
        le2(cosf(x), std_cos(xd))
        le2(tanf(x), std_tan(xd))
        var sc = sincosf(x)
        assert_bits_f32("sincosf.0", sc[0], sinf(x))
        assert_bits_f32("sincosf.1", sc[1], cosf(x))
        le2(atanf(x), std_atan(xd))
        le2(cbrtf(x), std_cbrt(xd))
        var x2 = Float64(x * 0.2)
        le2(tanhf(x * 0.2), std_tanh(x2))
        var x5 = Float64(x * 0.5)
        le2(sinhf(x * 0.5), std_sinh(x5))
        le2(coshf(x * 0.5), std_cosh(x5))
        le2(expf(x), std_exp(xd))
        le2(exp2f(x), std_exp2(xd))
        var x1 = Float64(x * 0.1)
        le2(expm1f(x * 0.1), std_expm1(x1))
    for i in range(1, 201):
        var x = Float32(i) * 0.05
        var xd = Float64(x)
        le2(lnf(x), std_log(xd))
        le2(logf(x), std_log(xd))
        le2(log2f(x), std_log2(xd))
        le2(log10f(x), std_log10(xd))
        var xm = Float64(x - 0.99)
        le2(log1pf(x - 0.99), std_log1p(xm))
        le2(powf(x, Float32(1.0) / Float32(2.4)), std_pow(xd, Float64(Float32(1.0) / Float32(2.4))))
        var nx = Float64(-x * 0.7)
        le2(atan2f(x, -x * 0.7), std_atan2(xd, nx))
        var a = Float64(x * 1.0e20)
        var b = Float64(x * 2.0e20)
        le2(hypotf(x * 1.0e20, x * 2.0e20), std_hypot(a, b))
    for i in range(-100, 101):
        var x = Float32(i) * 0.01
        var xd = Float64(x)
        le2(asinf(x), std_asin(xd))
        le2(acosf(x), std_acos(xd))
    assert_bits_f64("erf(2^-28-1ulp)", erf(fb(0x3e2f_ffff_ffff_ffff)), fb(0x3e32_0dd7_5042_9b6c))
    assert_bits_f64("erf(2^-34-1ulp)", erf(fb(0x3dcf_ffff_ffff_ffff)), fb(0x3dd2_0dd7_5042_9b6d))
    assert_equal(ulp_f32(erff(1.0), Float32(erf(1.0))), 0)
    assert_equal(ulp_f32(erff(-2.5), Float32(erf(-2.5))), 0)
    assert_equal(ulp_f32(erff(fb32(0x31ff_ffff)), Float32(erf(Float64(fb32(0x31ff_ffff))))), 0)
    assert_equal(ulp_f32(erff(fb32(0x2eff_ffff)), Float32(erf(Float64(fb32(0x2eff_ffff))))), 0)


def std_sqrt64(x: Float64) -> Float64:
    from std.math import sqrt as s
    return s(x)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
