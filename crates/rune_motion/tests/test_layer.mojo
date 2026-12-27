from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from std.math import inf, nan, isfinite
from std.utils.numerics import max_finite
from rune_motion.easing import Easing
from rune_motion.spring import Spring
from rune_motion.layer import Layer, Kind, Eps, proportional_tween
from rune_motion.curve import Decay
from rune_motion.math import sin_cos

comptime INF = inf[DType.float32]()
comptime NAN = nan[DType.float32]()
comptime DINF = inf[DType.float64]()
comptime DNAN = nan[DType.float64]()


def is_rest(l: Layer) -> Bool:
    match l.kind:
        case Kind.Rest:
            return True
        case _:
            return False


def is_kind_tween(l: Layer) -> Bool:
    match l.kind:
        case Kind.Tween:
            return True
        case _:
            return False


def is_kind_poly(l: Layer) -> Bool:
    match l.kind:
        case Kind.Poly:
            return True
        case _:
            return False


def test_degenerate_tween_hermite_decay_spring() raises:
    var eps = Eps(1e-3, 1e-2)
    var bad_durs: List[Float32] = [0.0, -0.0, -1.0, NAN, INF, -INF]
    for i in range(len(bad_durs)):
        var d = bad_durs[i]
        var pt = proportional_tween(d, True, 0.0, 1.0, 0.5, 0.0)
        assert_equal(pt[0], 0.0)
        assert_equal(pt[1], 0.0)
        assert_true(is_rest(Layer.tween(d, Easing.Linear(), 0.0, -1.0, 0.0)))
        assert_true(is_rest(Layer.hermite(d, 0.0, -1.0, 0.0, 0.0)))
    assert_true(is_rest(Layer.tween(0.5, Easing.Linear(), DNAN, -1.0, 0.0)))
    assert_true(is_rest(Layer.tween(0.5, Easing.Linear(), 0.0, INF, 0.0)))
    assert_true(is_rest(Layer.tween(0.5, Easing.Linear(), 0.0, -1.0, NAN)))
    assert_true(is_rest(Layer.tween(0.5, Easing.Linear(), 0.0, 0.0, 0.0)))
    var tiny_subnormal = Float32(1e-45)
    assert_true(is_rest(Layer.tween(tiny_subnormal, Easing.Linear(), 0.0, -1.0, 0.0)))

    var capped_tween = Layer.tween(1e12, Easing.Linear(), 10.0, -1.0, 0.0)
    assert_true(is_kind_tween(capped_tween))
    assert_equal(capped_tween.end, 130.0)

    assert_true(is_rest(Layer.hermite(1e-16, 0.0, 1.0, 0.0, 0.0)))
    assert_true(is_rest(Layer.hermite(0.5, 0.0, 0.0, 0.0, 0.0)))
    assert_true(is_rest(Layer.hermite(0.5, DINF, 1.0, 0.0, 0.0)))
    assert_true(is_rest(Layer.hermite(0.5, 0.0, 1.0, NAN, 0.0)))
    assert_true(is_rest(Layer.hermite(0.5, 0.0, 1.0, 0.0, -INF)))
    var capped_hermite = Layer.hermite(1e12, 5.0, 1.0, 0.0, 0.0)
    assert_true(is_kind_poly(capped_hermite))
    assert_equal(capped_hermite.end, 125.0)

    assert_equal(Decay(INF).k(), Decay.IOS_NORMAL().rate)
    assert_equal(Decay(-INF).k(), Decay.IOS_NORMAL().rate)
    assert_equal(Decay(NAN).k(), Decay.IOS_NORMAL().rate)
    assert_true(is_rest(Layer.decay(INF, 0.0, 100.0, eps)))
    assert_true(is_rest(Layer.decay(NAN, 0.0, 100.0, eps)))
    assert_true(is_rest(Layer.decay(0.0, 0.0, 100.0, eps)))
    assert_true(is_rest(Layer.decay(-1.0, 0.0, 100.0, eps)))
    assert_true(is_rest(Layer.decay(2.0, DNAN, 100.0, eps)))
    assert_true(is_rest(Layer.decay(2.0, 0.0, INF, eps)))
    assert_true(is_rest(Layer.decay(1e-3, 0.0, max_finite[DType.float32](), eps)))

    var ok = Spring(0.3, 0.2)
    var w = ok.omega()
    var z = ok.zeta()
    assert_true(is_rest(Layer.spring_unbounded(w, z, DNAN, 1.0, 0.0)))
    assert_true(is_rest(Layer.spring_unbounded(w, z, 0.0, NAN, 0.0)))
    assert_true(is_rest(Layer.spring_unbounded(w, z, 0.0, 1.0, INF)))
    assert_true(is_rest(Layer.spring_unbounded(w, z, 0.0, 0.0, 0.0)))
    # Degenerate struct literals (bypassing Spring's validation): omega/zeta computed by hand.
    assert_true(is_rest(Layer.spring_unbounded(INF, 1.0, 0.0, 1.0, 0.0)))  # duration 0 -> omega inf
    assert_true(is_rest(Layer.spring_unbounded(6.2831855e18, 1.0, 0.0, 10.0, 0.0)))
    assert_true(is_rest(Layer.spring_unbounded(12.566371, 0.0, 0.0, 1.0, 0.0)))  # bounce 1.0 -> zeta 0
    assert_true(is_rest(Layer.spring_unbounded(12.566371, INF, 0.0, 1.0, 0.0)))  # bounce -1.0 -> zeta inf
    assert_true(is_rest(Layer.spring_unbounded(NAN, 1.0, 0.0, 1.0, 0.0)))


def test_proportional_tween() raises:
    # Not in flight: unchanged.
    var r = proportional_tween(1.0, False, 0.0, 1.0, 0.5, 0.0)
    assert_equal(r[0], 1.0)
    assert_equal(r[1], 0.5)
    # Reversing half way back: duration halves, origin flips to old target.
    r = proportional_tween(1.0, True, 0.0, 1.0, 0.5, 0.0)
    assert_equal(r[0], 0.5)
    assert_equal(r[1], 1.0)
    # Same direction: restart from x.
    r = proportional_tween(1.0, True, 0.0, 1.0, 0.25, 2.0)
    assert_equal(r[0], 1.0)
    assert_equal(r[1], 0.25)
    # Exactly back to origin from an overshoot: full duration.
    r = proportional_tween(1.0, True, 0.0, 1.0, 1.0, 0.0)
    assert_equal(r[0], 1.0)
    assert_equal(r[1], 1.0)


def test_tween_layer_end_state() raises:
    var l = Layer.tween(0.5, Easing.Linear(), 1.0, -2.0, 0.0)
    var s0 = l.sample(1.0)
    assert_almost_equal(s0[0], -2.0)
    var s1 = l.sample(1.5)
    assert_almost_equal(s1[0], 0.0, atol=1e-6)
    var s2 = l.sample(99.0)  # timed layers hold their end state
    assert_almost_equal(s2[0], 0.0, atol=1e-6)
    var mid = l.sample(1.25)
    assert_almost_equal(mid[0], -1.0, atol=1e-6)
    assert_almost_equal(mid[1], 4.0, atol=1e-5)  # d/dt of -2*(1-t/0.5) = 4


def test_hermite_endpoints() raises:
    var l = Layer.hermite(0.5, 2.0, 3.0, -1.0, 0.7)
    var a = l.sample(2.0)
    assert_almost_equal(a[0], 3.0, atol=1e-6)
    assert_almost_equal(a[1], -1.0, atol=1e-6)
    var b = l.sample(2.5)
    assert_almost_equal(b[0], 0.0, atol=1e-4)
    assert_almost_equal(b[1], 0.7, atol=1e-4)
    var c = l.sample(50.0)  # holds the end state
    assert_almost_equal(c[0], 0.0, atol=1e-4)
    assert_almost_equal(c[1], 0.7, atol=1e-4)


def test_decay_layer() raises:
    var l = Layer.decay(2.0, 0.0, 100.0, Eps(1e-3, 1e-2))
    var a = l.sample(0.0)
    assert_almost_equal(a[0], -50.0)
    assert_almost_equal(a[1], 100.0)
    var m = l.sample(0.5)
    assert_almost_equal(m[0], Float32(-50.0 * 0.36787945), atol=1e-4)
    var e = l.sample(l.end + 1.0)
    assert_equal(e[0], 0.0)
    assert_equal(e[1], 0.0)
    assert_true(l.end > 0.0 and l.end <= 120.0)


def test_spring_layers_continuity_and_rest() raises:
    for b in [Float32(-0.5), 0.0, 0.3]:
        var s = Spring(0.4, b)
        var l = Layer.spring(s.omega(), s.zeta(), 1.0, 5.0, -3.0, Eps(1e-3, 1e-2))
        var p = l.sample(1.0)
        assert_almost_equal(p[0], 5.0, atol=1e-5)
        assert_almost_equal(p[1], -3.0, atol=1e-4)
        var q = l.sample(l.end + 0.01)
        assert_equal(q[0], 0.0)
        assert_equal(q[1], 0.0)
        assert_true(is_rest(Layer()))


def test_pos_only_eps_settles_earlier() raises:
    var s = Spring(0.5, 0.3)
    var both = Layer.spring(s.omega(), s.zeta(), 0.0, 1.0, 0.0, Eps(1e-3, 1e-2))
    var pos = Layer.spring(s.omega(), s.zeta(), 0.0, 1.0, 0.0, Eps.from_pos(1e-3))
    assert_true(pos.end <= both.end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
