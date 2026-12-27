from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import inf, nan
from rune_motion.easing import Easing
from rune_motion.spring import Spring
from rune_motion.curve import Curve
from rune_motion.layer import Eps
from rune_motion.keyframes import Keyframe, Keyframes, sample_plan, MAX_SCHEDULED_KEYFRAMES

comptime EPS = Eps(1e-4, 1e-3)


def test_duration_sums_finite_positive() raises:
    var kf = Keyframes().linear(1.0, 0.5).cubic(2.0, 0.25).move_to(3.0).spring(4.0, Spring(0.3, 0.0))
    assert_almost_equal(kf.duration(), 1.05, atol=1e-6)
    var bad = Keyframes().linear(1.0, inf[DType.float32]()).cubic(1.0, nan[DType.float32]()).cubic(1.0, 1e-16)
    assert_true(abs(bad.duration() - 1e-16) < 1e-20)
    assert_equal(Keyframe.Linear(0.0, inf[DType.float32](), Easing.Linear()).duration(), 0.0)
    assert_true(Keyframes().is_empty())
    assert_equal(len(Keyframes().plan(0.0, 0.0)), 0)


def test_infinite_and_nan_durations_finish_immediately() raises:
    var kf = (
        Keyframes().with_delay(inf[DType.float32]())
        .linear(0.5, inf[DType.float32]()).cubic(0.75, nan[DType.float32]()).cubic(1.0, 1e-16)
    )
    var plan = kf.plan(0.0, 0.0)
    var r = sample_plan(plan, 0.0, 0.016, EPS)
    assert_equal(r[0], 1.0)
    assert_equal(r[1], 0.0)


def test_cubic_continuity_and_endpoints() raises:
    var kf = Keyframes().cubic(1.0, 0.4).cubic(0.3, 0.4).cubic(0.8, 0.4)
    var plan = kf.plan(0.0, 0.0)
    assert_equal(len(plan), 3)
    var prev = sample_plan(plan, 0.0, 0.0, EPS)
    assert_equal(prev[0], 0.0)
    # Position and velocity are continuous across the interior joins.
    for join in [Float64(0.4), Float64(0.8)]:
        var a = sample_plan(plan, 0.0, join - 1e-5, EPS)
        var b = sample_plan(plan, 0.0, join + 1e-5, EPS)
        assert_almost_equal(a[0], b[0], atol=1e-3)
        assert_almost_equal(a[1], b[1], atol=2e-2)
    var end = sample_plan(plan, 0.0, 5.0, EPS)
    assert_equal(end[0], 0.8)
    assert_equal(end[1], 0.0)
    var mid = sample_plan(plan, 0.0, 0.4, EPS)
    assert_almost_equal(mid[0], 1.0, atol=1e-5)


def test_repeat_wraps_cubic_only_between_passes() raises:
    var kf = Keyframes().with_repeat(2).cubic(1.0, 0.2).cubic(0.0, 0.2).cubic(2.0, 0.2)
    var plan = kf.plan(0.0, 0.0)
    assert_equal(len(plan), 6)
    # The final pass ends at velocity 0: its last hermite end velocity is 0.
    match plan[5].curve:
        case Curve.Hermite(_, ev):
            assert_equal(ev, 0.0)
        case _:
            assert_true(False)
    # Intermediate joins wrap: segment 2 (last of pass 0) has a non-zero end tangent.
    match plan[2].curve:
        case Curve.Hermite(_, ev):
            assert_true(ev != 0.0)
        case _:
            assert_true(False)


def test_repeat_and_length_caps() raises:
    var kf = Keyframes().with_repeat(UInt32(1_000_000)).linear(1.0, 0.1).linear(0.0, 0.1)
    assert_equal(len(kf.plan(0.0, 0.0)), MAX_SCHEDULED_KEYFRAMES)
    var long = Keyframes()
    for _ in range(MAX_SCHEDULED_KEYFRAMES + 10):
        long = long^.linear(1.0, 0.0)
    assert_equal(len(long.plan(0.0, 0.0)), MAX_SCHEDULED_KEYFRAMES)
    assert_equal(Keyframes().with_repeat(0).repeat, 1)


def test_linear_spring_move_mix() raises:
    var kf = Keyframes().linear(1.0, 0.5).move_to(0.0).spring(2.0, Spring(0.3, 0.0))
    var plan = kf.plan(0.0, 10.0)
    assert_equal(plan[0].at, 10.0)
    assert_almost_equal(plan[1].at, 10.5)
    assert_equal(sample_plan(plan, 0.0, 10.5, EPS)[0], 0.0)  # move: instant
    assert_equal(sample_plan(plan, 0.0, 10.25, EPS)[0], 0.5)  # linear halfway
    assert_equal(sample_plan(plan, 0.0, 99.0, EPS)[0], 2.0)  # spring settled


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
