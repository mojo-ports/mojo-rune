from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import nan
from rune_motion.easing import Easing, StepPosition, CubicBezier, _coeffs, _bezier_solve_t


def test_linear() raises:
    var r = Easing.Linear().eval_with_slope(0.3)
    assert_almost_equal(r[0], 0.3)
    assert_almost_equal(r[1], 1.0)


def test_bezier_endpoints_and_monotonic() raises:
    var e = Easing.ease_in_out()
    assert_equal(e.eval(0.0), 0.0)
    assert_equal(e.eval(1.0), 1.0)
    assert_almost_equal(e.eval(0.5), 0.5, atol=1e-4)  # symmetric curve
    assert_true(e.is_monotonic_unit())
    assert_true(not Easing.overshoot().is_monotonic_unit())
    var prev = Float32(-1.0)
    for i in range(101):
        var y = Easing.ease().eval(Float32(i) / 100.0)
        assert_true(y >= prev)
        prev = y


def test_steps() raises:
    assert_almost_equal(Easing.Steps(4, StepPosition.End).eval(0.6), 0.5)
    assert_almost_equal(Easing.Steps(4, StepPosition.Start).eval(0.0), 0.25)
    assert_equal(Easing.Steps(4, StepPosition.End).eval(1.0), 1.0)


def test_piecewise() raises:
    var stops: List[Float32] = [0.0, 0.0, 0.5, 0.25, 1.0, 1.0]
    var e = Easing.Piecewise(stops.copy())
    assert_almost_equal(e.eval(0.25), 0.125)
    assert_almost_equal(e.eval(0.75), 0.625)
    assert_true(e.is_monotonic_unit())


def test_nonfinite() raises:
    assert_equal(Easing.Linear().eval(Float32(0.0) / 0.0), 0.0)
    assert_equal(Easing.ease().eval(Float32(1.0) / 0.0), 1.0)


def pw(var l: List[Float32]) -> Easing:
    return Easing.Piecewise(l^)


def f64of(x: Float32) -> Float64:
    return Float64(x)


def test_piecewise_flat_segment_end_cases() raises:
    var lead = pw([0.0, 0.0, 0.20, 0.0, 1.0, 1.0])
    assert_equal(lead.flat_segment_end(0.0).value(), f64of(0.20))
    assert_equal(lead.flat_segment_end(0.10).value(), f64of(0.20))
    assert_true(not lead.flat_segment_end(f64of(0.20)))
    assert_true(not lead.flat_segment_end(0.5))
    assert_true(not lead.flat_segment_end(1.0))
    assert_true(not lead.flat_segment_end(-0.1))
    assert_true(not lead.flat_segment_end(nan[DType.float64]()))
    var mid = pw([0.0, 0.0, 0.4, 0.5, 0.5, 0.5, 0.6, 0.5, 1.0, 1.0])
    assert_true(not mid.flat_segment_end(0.2))
    assert_equal(mid.flat_segment_end(f64of(0.4)).value(), f64of(0.6))
    assert_equal(mid.flat_segment_end(0.55).value(), f64of(0.6))
    assert_true(not mid.flat_segment_end(f64of(0.6)))
    var jump = pw([0.0, 0.0, 0.2, 0.0, 0.2, 0.5, 0.5, 0.5, 1.0, 1.0])
    assert_equal(jump.flat_segment_end(0.0).value(), f64of(0.2))
    assert_equal(jump.flat_segment_end(f64of(0.2)).value(), f64of(0.5))
    var clamped = pw([0.1, 0.0, 0.8, 1.0])
    assert_equal(clamped.flat_segment_end(0.0).value(), f64of(0.1))
    assert_true(not clamped.flat_segment_end(0.5))
    assert_equal(clamped.flat_segment_end(f64of(0.8)).value(), 1.0)
    assert_equal(clamped.flat_segment_end(0.95).value(), 1.0)
    assert_equal(pw([0.5, 0.3]).flat_segment_end(0.1).value(), 1.0)
    assert_true(not pw(List[Float32]()).flat_segment_end(0.1))
    assert_true(not pw([0.5, 0.0, 0.2, 0.0]).flat_segment_end(0.1))
    assert_true(not pw([0.0, nan[DType.float32](), 1.0, 0.0]).flat_segment_end(0.1))
    assert_true(not Easing.Linear().flat_segment_end(0.0))
    assert_true(not Easing.ease_in_out().flat_segment_end(0.0))


def test_css_bezier_known_values() raises:
    # Chrome: getComputedTiming for `ease` at 50 % progress is ~0.8024.
    assert_almost_equal(Easing.ease().eval(0.5), 0.8024, atol=1e-3)
    assert_almost_equal(Easing.ease_in_out().eval(0.5), 0.5, atol=1e-5)
    assert_equal(Easing.ease_out().eval(0.0), 0.0)
    assert_equal(Easing.ease_out().eval(1.0), 1.0)
    var overshoots = False
    for i in range(100):
        if Easing.overshoot().eval(Float32(i) / 100.0) > 1.05:
            overshoots = True
    assert_true(overshoots)


def test_bezier_is_monotone_in_x_and_solves_exactly() raises:
    var b = CubicBezier.make(0.2, 0.8, 0.2, 1.0)
    var c = _coeffs(b.x1, b.x2)
    for i in range(1, 1000):
        var x = Float32(i) / 1000.0
        var t = _bezier_solve_t(b, x)
        var back = ((c[0] * t + c[1]) * t + c[2]) * t
        assert_almost_equal(back, x, atol=1e-5)


def _check_slope_free_half(e: Easing) raises:
    for i in range(101):
        var x = Float32(i) / 100.0
        assert_equal(e.eval(x), e.eval_with_slope(x)[0])


def test_eval_is_the_slope_free_half_of_eval_with_slope() raises:
    _check_slope_free_half(Easing.cubic(0.2, 0.8, 0.2, 1.0))
    _check_slope_free_half(Easing.cubic(0.34, 1.45, 0.64, 1.0))
    # A control polygon on the diagonal eases linearly, as SVG's spline key times expect.
    var linear = Easing.cubic(0.25, 0.25, 0.75, 0.75)
    for i in range(11):
        var x = Float32(i) / 10.0
        assert_almost_equal(linear.eval(x), x, atol=1e-6)


def test_steps_follow_css() raises:
    assert_equal(Easing.Steps(4, StepPosition.End).eval(0.0), 0.0)
    assert_almost_equal(Easing.Steps(4, StepPosition.End).eval(0.3), 0.25)
    assert_almost_equal(Easing.Steps(4, StepPosition.Start).eval(0.3), 0.5)
    assert_almost_equal(Easing.Steps(2, StepPosition.NoJump).eval(0.5), 1.0)
    assert_almost_equal(Easing.Steps(2, StepPosition.Both).eval(0.4), 1.0 / 3.0)
    assert_almost_equal(Easing.Steps(3, StepPosition.Both).eval(1.0), 1.0)


def test_piecewise_linear() raises:
    var e = pw([0.0, 0.0, 0.5, 0.8, 1.0, 1.0])
    assert_almost_equal(e.eval(0.25), 0.4, atol=1e-6)
    assert_almost_equal(e.eval(0.75), 0.9, atol=1e-6)
    assert_equal(e.eval_with_slope(0.25)[1], 1.6)


def _assert_pair(got: Tuple[Float32, Float32], want_y: Float32, want_slope: Float32) raises:
    assert_equal(got[0], want_y)
    assert_equal(got[1], want_slope)


def test_piecewise_clamped_regions_have_zero_slope() raises:
    var pinf = Float32(1.0) / Float32(0.0)
    var easing = pw([0.25, 0.0, 0.75, 1.0])
    _assert_pair(easing.eval_with_slope(0.0), 0.0, 0.0)
    _assert_pair(easing.eval_with_slope(0.125), 0.0, 0.0)
    _assert_pair(easing.eval_with_slope(0.25), 0.0, 2.0)
    _assert_pair(easing.eval_with_slope(0.5), 0.5, 2.0)
    _assert_pair(easing.eval_with_slope(0.75), 1.0, 2.0)
    _assert_pair(easing.eval_with_slope(0.875), 1.0, 0.0)
    _assert_pair(easing.eval_with_slope(1.0), 1.0, 0.0)
    _assert_pair(easing.eval_with_slope(-0.5), 0.0, 0.0)
    _assert_pair(easing.eval_with_slope(1.5), 1.0, 0.0)
    _assert_pair(easing.eval_with_slope(-pinf), 0.0, 0.0)
    _assert_pair(easing.eval_with_slope(pinf), 1.0, 0.0)
    _assert_pair(easing.eval_with_slope(nan[DType.float32]()), 0.0, 0.0)

    # Multi-segment curve with clamped leading and trailing regions.
    var multi = pw([0.25, 0.125, 0.5, 0.625, 0.75, 0.875])
    _assert_pair(multi.eval_with_slope(0.125), 0.125, 0.0)
    _assert_pair(multi.eval_with_slope(0.25), 0.125, 2.0)
    _assert_pair(multi.eval_with_slope(0.375), 0.375, 2.0)
    _assert_pair(multi.eval_with_slope(0.5), 0.625, 1.0)
    _assert_pair(multi.eval_with_slope(0.625), 0.75, 1.0)
    _assert_pair(multi.eval_with_slope(0.75), 0.875, 1.0)
    _assert_pair(multi.eval_with_slope(0.875), 0.875, 0.0)

    # Full-range endpoints keep one-sided slopes; strictly out-of-range inputs clamp flat.
    var unit = pw([0.0, 0.0, 1.0, 1.0])
    _assert_pair(unit.eval_with_slope(-0.5), 0.0, 0.0)
    _assert_pair(unit.eval_with_slope(0.0), 0.0, 1.0)
    _assert_pair(unit.eval_with_slope(1.0), 1.0, 1.0)
    _assert_pair(unit.eval_with_slope(1.5), 1.0, 0.0)

    # Single-stop stays flat; empty list remains the identity-linear fallback.
    var single = pw([0.5, 0.7])
    _assert_pair(single.eval_with_slope(0.125), 0.7, 0.0)
    _assert_pair(single.eval_with_slope(0.5), 0.7, 0.0)
    _assert_pair(single.eval_with_slope(0.875), 0.7, 0.0)
    var empty = pw(List[Float32]())
    _assert_pair(empty.eval_with_slope(0.0), 0.0, 1.0)
    _assert_pair(empty.eval_with_slope(0.5), 0.5, 1.0)
    _assert_pair(empty.eval_with_slope(1.0), 1.0, 1.0)

    # Duplicate-x vertical jumps never emit NaN and hold endpoint values outside the range.
    var jump_only = pw([0.5, 0.25, 0.5, 0.75])
    _assert_pair(jump_only.eval_with_slope(0.25), 0.25, 0.0)
    _assert_pair(jump_only.eval_with_slope(0.5), 0.75, 0.0)
    _assert_pair(jump_only.eval_with_slope(0.75), 0.75, 0.0)

    var lead_jump = pw([0.25, 0.0, 0.25, 0.5, 0.75, 1.0])
    _assert_pair(lead_jump.eval_with_slope(0.125), 0.0, 0.0)
    _assert_pair(lead_jump.eval_with_slope(0.25), 0.5, 1.0)
    _assert_pair(lead_jump.eval_with_slope(0.875), 1.0, 0.0)

    var trail_jump = pw([0.25, 0.0, 0.75, 0.5, 0.75, 1.0])
    _assert_pair(trail_jump.eval_with_slope(0.125), 0.0, 0.0)
    _assert_pair(trail_jump.eval_with_slope(0.75), 1.0, 0.0)
    _assert_pair(trail_jump.eval_with_slope(0.875), 1.0, 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
