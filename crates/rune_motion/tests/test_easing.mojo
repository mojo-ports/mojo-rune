from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import nan
from rune_motion.easing import Easing, StepPosition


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
