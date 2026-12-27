# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/transition_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.transition import *
from rune_motion.value import Vec2


def win(w0: Float32, w1: Float32) -> W2:
    var e = Effect()
    e.opacity = 0.0
    e.opacity_window = W2(w0, w1)
    return e.kit_rules(False).opacity_window


def same(a: W2, lo: Float32, hi: Float32) -> Bool:
    return a[0] == lo and a[1] == hi


def test_kit_rules_repairs_an_invalid_opacity_window() raises:
    var nanf = nan[DType.float32]()
    var inff = inf[DType.float32]()
    assert_true(same(win(nanf, 1.0), 0.0, 1.0))
    assert_true(same(win(0.2, inff), 0.0, 1.0))
    assert_true(same(win(-0.5, 1.5), 0.0, 1.0))
    assert_true(same(win(0.8, 0.2), 0.0, 1.0))
    assert_true(same(win(0.5, 0.5), 0.0, 1.0))
    assert_true(same(win(0.3, 0.9), 0.3, 0.9))


def test_a_fade_window_without_a_fade_shows_nothing() raises:
    var a = Effect()
    a.opacity_window = W2(0.45, 1.0)
    assert_true(a.shows_nothing())
    a.opacity = 0.0
    assert_true(not a.shows_nothing())


def test_fade_last_sets_removal_window_and_clamps_edge_inputs() raises:
    var t = Transition.move_edge(Edge.Leading).fade_last(0.01)
    assert_true(same(t.insertion.opacity_window, 0.0, 1.0))
    assert_true(same(t.removal.opacity_window, 0.0, 0.01))
    var rem = t.removal.kit_rules(True)
    assert_equal(rem.opacity, 0.0)
    assert_true(same(rem.opacity_window, 0.0, 0.01))
    var ins: List[Float32] = [0.0, -0.5, -inf[DType.float32](), 1e-6, 0.25, 1.0, 2.5, inf[DType.float32](), nan[DType.float32]()]
    var outs: List[Float32] = [MIN_OPACITY_WINDOW, MIN_OPACITY_WINDOW, MIN_OPACITY_WINDOW, MIN_OPACITY_WINDOW, 0.25, 1.0, 1.0, 1.0, 1.0]
    for i in range(len(ins)):
        var built = Transition.move_edge(Edge.Leading).fade_last(ins[i])
        assert_true(same(built.removal.opacity_window, 0.0, outs[i]))
        var ruled = built.removal.kit_rules(True)
        assert_true(same(ruled.opacity_window, 0.0, outs[i]))
        assert_equal(ruled.opacity, 0.0)
    var combined = Transition.move_edge(Edge.Leading).fade_last(0.01).combined(Transition.offset(8.0, 0.0))
    assert_true(same(combined.removal.opacity_window, 0.0, 0.01))
    var asym = Transition.asymmetric(Transition.opacity(), Transition.slide().fade_last(0.02))
    assert_true(same(asym.removal.opacity_window, 0.0, 0.02))


def test_kit_rules_normalizes_non_finite_fields_before_clamping() raises:
    var bads: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for i in range(3):
        var bad = bads[i]
        var raw = Effect()
        raw.opacity = bad
        raw.scale = bad
        raw.anchor = Vec2(bad, bad)
        raw.offset = Vec2(bad, 0.0)
        raw.offset_fraction = Vec2(0.0, bad)
        raw.blur = 2.0
        raw.reveal = Optional[Reveal](Reveal(Edge.Top, bad))
        raw.draw = bad
        raw.opacity_window = W2(bad, bad)
        var ruled = raw.kit_rules(False)
        assert_equal(ruled.opacity, 1.0)
        assert_equal(ruled.scale, 1.0)
        assert_true(ruled.anchor == Vec2(0.5, 0.5))
        assert_true(ruled.offset == Vec2(0.0, 0.0))
        assert_true(ruled.offset_fraction == Vec2(0.0, 0.0))
        assert_equal(ruled.blur, 2.0)
        assert_equal(ruled.draw, 1.0)
        assert_equal(ruled.reveal.value().feather, 0.0)
        assert_true(same(ruled.opacity_window, 0.0, 1.0))
        var b = Effect()
        b.blur = bad
        assert_equal(b.kit_rules(False).blur, 0.0)
        var o = Effect()
        o.opacity = bad
        assert_equal(o.kit_rules(True).opacity, 0.0)
    var s = Effect()
    s.scale = 0.2
    s.small_scale = True
    assert_equal(s.kit_rules(False).scale, SMALL_SCALE_FLOOR)


def test_combined_guards_zero_times_non_finite_against_nan() raises:
    var zero = Effect()
    zero.opacity = 0.0
    zero.scale = 0.0
    zero.draw = 0.0
    var bads: List[Float32] = [inf[DType.float32](), -inf[DType.float32](), nan[DType.float32]()]
    for i in range(3):
        var other = Effect()
        other.opacity = bads[i]
        other.scale = bads[i]
        other.draw = bads[i]
        var cs = [zero.combined(other), other.combined(zero)]
        for j in range(2):
            var c = cs[j]
            assert_equal(c.opacity, 0.0)
            assert_equal(c.scale, 0.0)
            assert_equal(c.draw, 0.0)
            var ruled = c.kit_rules(False)
            assert_equal(ruled.opacity, 0.0)
            assert_equal(ruled.scale, 0.9)
            assert_equal(ruled.draw, 0.0)
    assert_equal(Effect.with_opacity(0.5).combined(Effect.with_opacity(inf[DType.float32]())).opacity, 0.5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
