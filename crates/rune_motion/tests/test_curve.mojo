from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import inf, nan, exp
from rune_motion.easing import Easing
from rune_motion.spring import Spring
from rune_motion.curve import Curve, Decay, Anim, Blend, Velocity, layer_start
from rune_motion.layer import Eps


def is_blend_additive(b: Blend) -> Bool:
    match b:
        case Blend.Additive:
            return True
        case _:
            return False


def test_decay_helpers() raises:
    var d = Decay.IOS_NORMAL()
    var dur = d.settling_duration(1000.0, 1.0, 120.0)
    assert_true(dur > 3.0 and dur < 4.0)
    assert_equal(d.settling_duration(0.5, 1.0, 120.0), 0.0)
    assert_equal(d.settling_duration(nan[DType.float64](), 1.0, 120.0), 0.0)
    var p0 = d.sample_from(10.0, 500.0, 0.0)
    assert_true(abs(p0[0] - 10.0) < 1e-9 and abs(p0[1] - 500.0) < 1e-9)
    var p1 = d.sample_from(10.0, 500.0, 0.5)
    var k = d.sanitized_rate()
    assert_true(abs(p1[0] - (10.0 + (500.0 / k) * (1.0 - exp(-k * 0.5)))) < 1e-9)
    assert_true(abs(p1[1] - 500.0 * exp(-k * 0.5)) < 1e-9)
    assert_almost_equal(Decay.per_ms(0.998).rate, 2.002002, atol=1e-4)
    assert_almost_equal(Decay.per_ms(0.99).rate, 10.050336, atol=1e-3)


def test_is_instant() raises:
    assert_true(Curve.Instant().is_instant())
    assert_true(Curve.from_spring(Spring.NONE()).is_instant())
    assert_true(Curve.tween(0.0, Easing.ease_out()).is_instant())
    assert_true(Curve.tween(-0.1, Easing.ease_out()).is_instant())
    assert_true(Curve.tween(nan[DType.float32](), Easing.ease_out()).is_instant())
    assert_true(not Curve.Spring(Spring(0.2, 0.0)).is_instant())
    assert_true(not Curve.tween(0.2, Easing.ease_out()).is_instant())

    assert_true(Anim.INSTANT().is_instant())
    assert_true(Anim.from_spring(Spring.NONE()).is_instant())
    assert_true(not Anim.INSTANT().with_delay(0.1).is_instant())
    assert_true(Anim.INSTANT().with_delay(nan[DType.float32]()).is_instant())
    assert_true(not Anim.from_spring(Spring(0.2, 0.0)).is_instant())


def test_non_finite_curve_durations_are_instant() raises:
    var bad: List[Float32] = [0.0, -0.0, -1.0, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for i in range(len(bad)):
        var b = bad[i]
        var curves = List[Curve]()
        curves.append(Curve.linear(b))
        curves.append(Curve.Hermite(b, 0.0))
        for j in range(len(curves)):
            assert_true(curves[j].is_instant())
            assert_equal(curves[j].logical_duration(), 0.0)
    assert_true(not Curve.linear(0.25).is_instant())
    assert_equal(Curve.linear(0.25).logical_duration(), 0.25)
    assert_equal(Curve.Spring(Spring(0.3, 0.0)).logical_duration(), 0.3)
    assert_almost_equal(Curve.Decay(Decay.IOS_NORMAL()).logical_duration(), 1.0 / 2.002002, atol=1e-5)


def test_blend_and_builders() raises:
    var a = Anim.from_curve(Curve.linear(1.0))
    assert_true(is_blend_additive(a.resolved_blend()))
    assert_true(not is_blend_additive(Anim.from_spring(Spring(0.5, 0.0)).resolved_blend()))
    var p = Curve.tween_proportional(0.3, Easing.Linear())
    assert_true(not is_blend_additive(p.blend))
    var b = a.with_delay(0.25).completion(7).with_rest_within(0.5)
    assert_equal(b.delay, 0.25)
    assert_equal(b.token, 7)
    assert_equal(b.rest_within.value(), 0.5)
    assert_true(not b.with_rest_within(0.0).rest_within)
    assert_true(not b.with_rest_within(nan[DType.float32]()).rest_within)
    assert_true(not b.with_rest_within(-1.0).rest_within)
    var e = b.eps_for(Eps(1e-3, 1e-2))
    assert_equal(e.pos, 0.5)
    assert_equal(e.vel, inf[DType.float32]())
    var e2 = a.eps_for(Eps(1e-3, 1e-2))
    assert_equal(e2.pos, 1e-3)


def test_layer_start_dispatch() raises:
    var eps = Eps(1e-3, 1e-2)
    var l = layer_start(Curve.linear(0.5), 1.0, -2.0, 0.0, eps)
    assert_almost_equal(l.sample(1.25)[0], -1.0, atol=1e-6)
    var s = layer_start(Curve.Spring(Spring(0.5, 0.2)), 0.0, 1.0, 0.0, eps)
    assert_almost_equal(s.sample(0.0)[0], 1.0, atol=1e-6)
    var d = layer_start(Curve.Decay(Decay.IOS_NORMAL()), 0.0, 0.0, 100.0, eps)
    assert_almost_equal(d.sample(0.0)[1], 100.0, atol=1e-3)
    var h = layer_start(Curve.Hermite(0.5, 0.0), 0.0, 1.0, 0.0, eps)
    assert_almost_equal(h.sample(0.5)[0], 0.0, atol=1e-5)
    var i = layer_start(Curve.Instant(), 0.0, 1.0, 1.0, eps)
    assert_equal(i.sample(0.0)[0], 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
