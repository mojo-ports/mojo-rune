from std.testing import assert_true, assert_equal, TestSuite
from std.math import exp as sexp, sin as ssin, cos as scos, inf, nan, isfinite
from std.memory import bitcast
from std.utils.numerics import max_finite
from rune_motion.math import exp, sin_cos


def test_exp_matches_std() raises:
    var x = Float32(-87.0)
    while x < 88.0:
        var ours = Float64(exp(x))
        var theirs = sexp(Float64(x))
        assert_true(abs((ours - theirs) / theirs) < 4e-7)
        x += 0.0137
    assert_equal(exp(0.0), 1.0)
    assert_equal(exp(-100.0), 0.0)
    assert_equal(exp(100.0), inf[DType.float32]())


def test_sin_cos_match_std() raises:
    var x = Float32(-2000.0)
    while x < 2000.0:
        var sc = sin_cos(x)
        var xd = Float64(x)
        assert_true(abs(Float64(sc[0]) - ssin(xd)) < 4e-7)
        assert_true(abs(Float64(sc[1]) - scos(xd)) < 4e-7)
        x += 0.0731


def test_sin_cos_wide() raises:
    # Payne-Hanek branch: compare with f64 stdlib (accurate for these magnitudes).
    var x = Float32(1.0e5)
    while x < 3.0e38:
        var sc = sin_cos(x)
        var xd = Float64(x)
        assert_true(abs(Float64(sc[0]) - ssin(xd)) < 4e-7)
        assert_true(abs(Float64(sc[1]) - scos(xd)) < 4e-7)
        assert_true(abs(Float64(sc[0]) ** 2 + Float64(sc[1]) ** 2 - 1.0) < 1e-6)
        x = x * 1.37 + 12345.0
        sc = sin_cos(-x)
        assert_true(abs(Float64(sc[0]) - ssin(-Float64(x))) < 4e-7)


def test_sin_cos_wide_angles_bounded() raises:
    var nan = nan[DType.float32]()
    var r = sin_cos(nan)
    assert_equal(r[0], 0.0)
    assert_equal(r[1], 1.0)
    r = sin_cos(inf[DType.float32]())
    assert_equal(r[0], 0.0)
    assert_equal(r[1], 1.0)
    r = sin_cos(-inf[DType.float32]())
    assert_equal(r[0], 0.0)
    assert_equal(r[1], 1.0)
    var just_over = bitcast[DType.float32](bitcast[DType.uint32](Float32(1e5)) + 1)
    var pow2_89 = bitcast[DType.float32](UInt32(0x6C000000))
    var mx = max_finite[DType.float32]()
    var angles: List[Float32] = [
        1e5, -1e5, just_over, -just_over, 2e5, -2e5, 1e6, -1e6, 1e7, -1e7, 33554432.0, -33554432.0,
        1e9, -1e9, 1e12, -1e12, 1e13, -1e13, 1e20, -1e20, pow2_89, -pow2_89, 1e30, -1e30, mx, -mx,
    ]
    for i in range(len(angles)):
        var x = angles[i]
        var sc = sin_cos(x)
        assert_true(isfinite(sc[0]) and isfinite(sc[1]))
        assert_true(abs(sc[0]) <= 1.0 + 1e-6 and abs(sc[1]) <= 1.0 + 1e-6)
        assert_true(abs(sc[0] * sc[0] + sc[1] * sc[1] - 1.0) < 1e-5)
        assert_true(abs(Float64(sc[0]) - ssin(Float64(x))) < 1e-6)
        assert_true(abs(Float64(sc[1]) - scos(Float64(x))) < 1e-6)
    # Reference values from upstream numerical_tests.rs.
    var xs: List[Float32] = [1e20, -1e20, 1e30, -1e30, mx, -mx, 33554432.0, pow2_89]
    var rs: List[Float32] = [0.65657668, -0.65657668, -0.79116344, 0.79116344, -0.52187652, 0.52187652, -0.97651729, -0.53543468]
    var rc: List[Float32] = [0.75425928, 0.75425928, -0.61160479, -0.61160479, 0.85302104, 0.85302104, -0.21543904, 0.84457664]
    for i in range(len(xs)):
        var sc = sin_cos(xs[i])
        assert_true(abs(sc[0] - rs[i]) < 1e-5)
        assert_true(abs(sc[1] - rc[i]) < 1e-5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
