# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/reduced_easing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on Reduce Motion easing, ported from tests/integration/reduced_easing.rs (10 upstream tests).

Under Reduce Motion, opacity-only entrances keep an opted-in monotonic easing (capped at 0.18 s),
everything else falls back to EASE_IN_OUT or jumps, and the scene and store agree with that.
Ported as value-only checks: every upstream assertion (curve classification, monotonic unit
curves, the scene's sampled opacity, phases and the store's colour lane) is kept.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `Curve` and `Anim` have no `__eq__`, so `assert_eq!` on curves is `curve_eq`
(variant plus fields, easing compared by sampling); Rust `Easing::Piecewise(&[[x, y], ..])` is the
flat list `piecewise([x0, y0, x1, y1, ..])`; `Option` asserts are `.value()` reads; `Curve::tween`
(a Curve) is wrapped as `Anim.from_curve` where the Rust code passes an `Anim`.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim, Blend, Curve, Decay, Velocity
from rune_motion.easing import CubicBezier, Easing, StepPosition
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Effect, Transition, Edge
from rune_motion.value import Color, F32, Rect, Vec2, linear_to_oklab, srgb_decode




def box_spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def near(actual: Float32, expected: Float32, tol: Float32, msg: String) raises:
    assert_true(abs(actual - expected) <= tol, msg + ": actual=" + String(actual) + ", expected=" + String(expected))


def piecewise(flat: List[Float32]) -> Easing:
    var stops = List[Float32]()
    for v in flat:
        stops.append(v)
    return Easing.Piecewise(stops^)


def ease_out_anim(d: Float32) -> Anim:
    """`Curve::tween(d, EASE_OUT).preserve_reduced_easing()`."""
    return Anim.from_curve(Curve.tween(d, Easing.ease_out())).with_preserve_reduced_easing()


def easing_same(a: Easing, b: Easing) -> Bool:
    """Two easings agree if they sample to the same values on a grid."""
    for i in range(33):
        var x = Float32(i) / 32.0
        if a.eval(x) != b.eval(x):
            return False
    return True


def curve_kind(c: Curve) -> Int:
    match c:
        case Curve.Instant():
            return 0
        case Curve.Spring(_):
            return 1
        case Curve.Tween(_, _):
            return 2
        case Curve.Decay(_):
            return 3
        case _:
            return 4


def curve_eq(a: Curve, b: Curve) -> Bool:
    if curve_kind(a) != curve_kind(b):
        return False
    match a:
        case Curve.Tween(da, ea):
            match b:
                case Curve.Tween(db, eb):
                    return da == db and easing_same(ea, eb)
                case _:
                    return False
        case Curve.Spring(sa):
            match b:
                case Curve.Spring(sb):
                    return sa == sb
                case _:
                    return False
        case Curve.Decay(da):
            match b:
                case Curve.Decay(db):
                    return da.rate == db.rate
                case _:
                    return False
        case Curve.Hermite(da, va):
            match b:
                case Curve.Hermite(db, vb):
                    return da == db and va == vb
                case _:
                    return False
        case _:
            return True


def is_auto(b: Blend) -> Bool:
    return b == Blend.Auto


def test_anim_defaults_do_not_preserve_reduced_easing() raises:
    assert_true(not Anim.INSTANT().preserve_reduced_easing, "INSTANT does not preserve")
    assert_true(not Anim.from_curve(Curve.tween(0.18, Easing.ease_out())).preserve_reduced_easing, "default does not preserve")
    assert_true(not Curve.tween_proportional(0.12, Easing.ease_out()).preserve_reduced_easing, "proportional does not preserve")
    var opted = Anim.from_curve(Curve.tween(0.18, Easing.ease_out())).with_preserve_reduced_easing()
    assert_true(opted.preserve_reduced_easing, "opted in")
    assert_true(curve_eq(opted.curve, Curve.tween(0.18, Easing.ease_out())), "curve unchanged")
    assert_equal(opted.delay, 0.0)
    assert_true(is_auto(opted.blend), "blend is auto")


def test_default_prop_class_reduce_is_unchanged() raises:
    var cls_quiet = List[PropClass]()
    cls_quiet.append(PropClass.Opacity)
    cls_quiet.append(PropClass.Color)
    cls_quiet.append(PropClass.Presence)
    for c in cls_quiet:
        assert_true(curve_eq(c.reduce(Curve.Instant()), Curve.Instant()), "instant stays instant")
        assert_true(curve_eq(c.reduce(Curve.tween(0.0, Easing.ease_out())), Curve.Instant()), "zero duration")
        assert_true(curve_eq(c.reduce(Curve.tween(-0.1, Easing.ease_out())), Curve.Instant()), "negative duration")
        assert_true(curve_eq(c.reduce(Curve.tween(nan_f32(), Easing.ease_out())), Curve.Instant()), "NaN duration")
        assert_true(curve_eq(c.reduce(Curve.Spring(Spring.NONE())), Curve.Instant()), "no spring")
        assert_true(curve_eq(c.reduce(Curve.Spring(SMOOTH())), REDUCED_FADE()), "smooth spring fades")
        assert_true(curve_eq(c.reduce(Curve.tween(0.08, Easing.ease_out())), Curve.ease_in_out(0.08)), "short tween")
        assert_true(curve_eq(c.reduce(Curve.tween(0.18, Easing.ease_out())), REDUCED_FADE()), "0.18 s fades")
        assert_true(curve_eq(c.reduce(Curve.tween(0.50, Easing.ease_out())), REDUCED_FADE()), "long fades")
        assert_true(curve_eq(c.reduce(Curve.tween(inf_f32(), Easing.Linear())), REDUCED_FADE()), "infinite fades")
        assert_true(curve_eq(c.reduce(Curve.Hermite(0.1, 2.0)), Curve.ease_in_out(0.1)), "short hermite")
        assert_true(curve_eq(c.reduce(Curve.Hermite(0.4, 2.0)), REDUCED_FADE()), "long hermite fades")
        assert_true(curve_eq(c.reduce(Curve.Decay(Decay.IOS_NORMAL())), Curve.Decay(Decay.IOS_NORMAL())), "decay untouched")
    var cls_jump = List[PropClass]()
    cls_jump.append(PropClass.Spatial)
    cls_jump.append(PropClass.Scale)
    cls_jump.append(PropClass.Rotation)
    cls_jump.append(PropClass.Shape)
    cls_jump.append(PropClass.Blur)
    for c in cls_jump:
        assert_true(curve_eq(c.reduce(Curve.tween(0.18, Easing.ease_out())), Curve.Instant()), "motion jumps")
        assert_true(curve_eq(c.reduce(Curve.Spring(SMOOTH())), Curve.Instant()), "spring jumps")
    var cls_pass = List[PropClass]()
    cls_pass.append(PropClass.Gesture)
    cls_pass.append(PropClass.Other)
    for c in cls_pass:
        var curve = Curve.tween(0.4, Easing.ease_out())
        assert_true(curve_eq(c.reduce(curve.copy()), curve), "passes through")


def nan_f32() -> Float32:
    from std.math import nan
    return nan[DType.float32]()


def inf_f32() -> Float32:
    from std.math import inf
    return inf[DType.float32]()


def test_easing_is_monotonic_unit_accepts_smooth_unit_curves_and_rejects_overshoot_steps_and_dips() raises:
    var monotonic = List[Easing]()
    monotonic.append(Easing.Linear())
    monotonic.append(Easing.ease())
    monotonic.append(Easing.ease_in())
    monotonic.append(Easing.ease_out())
    monotonic.append(Easing.ease_in_out())
    monotonic.append(Easing.enter())
    monotonic.append(Easing.exit())
    monotonic.append(Easing.draw_on())
    monotonic.append(Easing.cubic(0.16, 1.0, 0.3, 1.0))
    # Exact tangent y'(0.5) == 0: monotonic on [0, 1].
    monotonic.append(Easing.cubic(0.2, 1.0, 0.8, 0.0))
    # Control point y1 > 1 that still has strictly positive derivative y'(t) > 0 everywhere.
    monotonic.append(Easing.cubic(0.2, 1.05, 0.4, 0.6))
    monotonic.append(piecewise(List[Float32]()))
    monotonic.append(piecewise([0.0, 0.0, 0.25, 0.6, 1.0, 1.0]))
    monotonic.append(piecewise([0.0, 0.0, 0.5, 0.5, 0.5, 0.5, 1.0, 1.0]))
    monotonic.append(piecewise([0.2, 0.0, 0.8, 1.0]))
    for e in monotonic:
        assert_true(e.is_monotonic_unit(), "expected monotonic")
        var prev = e.eval(0.0)
        near(prev, 0.0, 1e-6, "starts at 0")
        for i in range(1, 201):
            var x = Float32(i) / 200.0
            var y = e.eval(x)
            assert_true(y >= prev - 1e-5, "non-monotonic sample")
            assert_true(y >= -1e-5 and y <= 1.0 + 1e-5, "out of [0, 1]")
            prev = y
        near(prev, 1.0, 1e-6, "ends at 1")

    var rejected = List[Easing]()
    rejected.append(Easing.overshoot())
    rejected.append(Easing.cubic(0.2, 1.01, 0.8, 1.0))
    rejected.append(Easing.cubic(0.6, -0.28, 0.735, 0.045))
    rejected.append(Easing.cubic(0.2, 0.0, 0.4, 1.2))
    rejected.append(Easing.cubic(0.2, 1.2, 0.8, 0.0))
    rejected.append(Easing.cubic(0.2, 1.5, 0.8, -0.5))
    rejected.append(Easing.Bezier(CubicBezier(-0.1, 0.0, 0.5, 1.0)))
    rejected.append(Easing.Bezier(CubicBezier(0.2, 0.0, 1.1, 1.0)))
    rejected.append(Easing.Bezier(CubicBezier(nan_f32(), 0.0, 0.5, 1.0)))
    rejected.append(Easing.Bezier(CubicBezier(0.2, inf_f32(), 0.5, 1.0)))
    rejected.append(Easing.Steps(4, StepPosition.Start))
    rejected.append(Easing.Steps(4, StepPosition.End))
    rejected.append(Easing.Steps(4, StepPosition.NoJump))
    rejected.append(Easing.Steps(4, StepPosition.Both))
    rejected.append(piecewise([0.0, 0.0]))
    rejected.append(piecewise([0.0, 0.0, 0.5, 1.2, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 0.5, -0.1, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 0.3, 0.7, 0.6, 0.5, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 0.5, 0.0, 0.5, 1.0, 1.0, 1.0]))
    rejected.append(piecewise([0.5, 0.0, 0.5, 1.0]))
    rejected.append(piecewise([0.0, 0.2, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 1.0, 0.8]))
    rejected.append(piecewise([-0.2, 0.0, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 1.2, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 0.7, 0.5, 0.4, 0.8, 1.0, 1.0]))
    rejected.append(piecewise([0.0, 0.0, 0.5, nan_f32(), 1.0, 1.0]))
    for e in rejected:
        assert_true(not e.is_monotonic_unit(), "expected rejection")


def test_reduce_preserving_easing_caps_duration_guards_easing_and_reduces_other_classes() raises:
    var quiet = List[PropClass]()
    quiet.append(PropClass.Opacity)
    quiet.append(PropClass.Presence)
    for c in quiet:
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.Instant()), Curve.Instant()), "instant")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.0, Easing.ease_out())), Curve.Instant()), "zero")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(-0.2, Easing.ease_out())), Curve.Instant()), "negative")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(nan_f32(), Easing.ease_out())), Curve.Instant()), "NaN")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.Spring(Spring.NONE())), Curve.Instant()), "no spring")

        # Monotonic tweens keep their easing and cap duration at 0.18 s.
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.10, Easing.ease_out())), Curve.tween(0.10, Easing.ease_out())), "short kept")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.18, Easing.ease_out())), Curve.tween(0.18, Easing.ease_out())), "0.18 kept")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.50, Easing.ease_out())), Curve.tween(0.18, Easing.ease_out())), "long capped")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(inf_f32(), Easing.Linear())), Curve.tween(0.18, Easing.Linear())), "infinite capped")

        # Non-monotonic / stepped easings fall back to EASE_IN_OUT (still capping duration).
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.12, Easing.overshoot())), Curve.ease_in_out(0.12)), "overshoot falls back")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.50, Easing.overshoot())), REDUCED_FADE()), "long overshoot fades")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.14, Easing.Steps(4, StepPosition.End))), Curve.ease_in_out(0.14)), "steps fall back")

        # Non-tween curves match default `reduce`.
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.Spring(SMOOTH())), REDUCED_FADE()), "spring fades")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.Hermite(0.1, 1.0)), Curve.ease_in_out(0.1)), "hermite falls back")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.Decay(Decay.IOS_FAST())), Curve.Decay(Decay.IOS_FAST())), "decay kept")

    # Color still rewrites to EASE_IN_OUT.
    assert_true(curve_eq(PropClass.Color.reduce_preserving_easing(Curve.tween(0.12, Easing.ease_out())), Curve.ease_in_out(0.12)), "color falls back")
    assert_true(curve_eq(PropClass.Color.reduce_preserving_easing(Curve.tween(0.40, Easing.ease_out())), REDUCED_FADE()), "color long fades")

    # Spatial / transform / shape / blur still jump immediately.
    var jump = List[PropClass]()
    jump.append(PropClass.Spatial)
    jump.append(PropClass.Scale)
    jump.append(PropClass.Rotation)
    jump.append(PropClass.Shape)
    jump.append(PropClass.Blur)
    for c in jump:
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.tween(0.18, Easing.ease_out())), Curve.Instant()), "jumps")
        assert_true(curve_eq(c.reduce_preserving_easing(Curve.linear(0.10)), Curve.Instant()), "linear jumps")

    # Gesture / Other pass through untouched.
    var pass_through = List[PropClass]()
    pass_through.append(PropClass.Gesture)
    pass_through.append(PropClass.Other)
    for c in pass_through:
        var curve = Curve.tween(0.45, Easing.overshoot())
        assert_true(curve_eq(c.reduce_preserving_easing(curve.copy()), curve), "passes through")


def test_effect_is_opacity_only_classification() raises:
    assert_true(Effect.with_opacity(0.0).is_opacity_only(), "opacity 0")
    assert_true(Effect.with_opacity(0.4).is_opacity_only(), "opacity 0.4")
    var anchored = Effect.IDENTITY()
    anchored.opacity = 0.0
    anchored.anchor = Vec2(0.0, 1.0)
    anchored.small_scale = True
    assert_true(anchored.is_opacity_only(), "anchor and small scale do not count")
    assert_true(not Effect.IDENTITY().is_opacity_only(), "identity is not opacity-only")
    var nan_opacity = Effect.IDENTITY()
    nan_opacity.opacity = nan_f32()
    assert_true(not nan_opacity.is_opacity_only(), "NaN opacity is not opacity-only")
    assert_true(not Transition.scale(0.96).insertion.kit_rules(False).is_opacity_only(), "scale")
    assert_true(not Transition.offset(0.0, 8.0).combined(Transition.opacity()).insertion.kit_rules(False).is_opacity_only(), "offset")
    assert_true(not Transition.move_edge(Edge.Top).insertion.kit_rules(False).is_opacity_only(), "move edge")
    assert_true(not Transition.push(Edge.Bottom).insertion.kit_rules(False).is_opacity_only(), "push")
    assert_true(not Transition.roll(Edge.Top).insertion.kit_rules(False).is_opacity_only(), "roll")
    assert_true(not Transition.slide().insertion.kit_rules(False).is_opacity_only(), "slide")
    assert_true(not Transition.blur(2.0).insertion.kit_rules(False).is_opacity_only(), "blur")
    assert_true(not Transition.blur_replace().insertion.kit_rules(False).is_opacity_only(), "blur replace")
    assert_true(not Transition.reveal(Edge.Leading).insertion.kit_rules(False).is_opacity_only(), "reveal")
    assert_true(not Transition.draw().insertion.kit_rules(False).is_opacity_only(), "draw")


def test_issue_3912_opacity_only_entrance_keeps_opt_in_easing_under_reduce_motion() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    _ = s.frame_at(0.0)

    var default_id = NodeId(1)
    var opt_in_id = NodeId(2)
    var sibling_spatial_id = NodeId(3)

    s.insert(sibling_spatial_id, box_spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    _ = s.frame_at(0.0)

    # Default behavior (no opt-in): 180 ms EASE_OUT rewrites to 180 ms EASE_IN_OUT.
    s.set_transition_motion(default_id, Anim.from_curve(Curve.tween(0.18, Easing.ease_out())), Anim.INSTANT())
    s.insert(default_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    # Opt-in behavior: 180 ms EASE_OUT stays 180 ms EASE_OUT for opacity-only entrance.
    s.set_transition_motion(opt_in_id, ease_out_anim(0.18), Anim.INSTANT())
    s.insert(opt_in_id, box_spec(50.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    # Sibling spatial/transform animation in the same commit still snaps instantly even with opt-in.
    s.set_frame(sibling_spatial_id, Rect(120.0, 40.0, 80.0, 40.0), LayoutAnim.new(ease_out_anim(0.18)))
    s.animate(sibling_spatial_id, prop_SCALE(), F32(1.25), ease_out_anim(0.18))
    s.animate(sibling_spatial_id, prop_ROTATION(), F32(0.5), ease_out_anim(0.18))

    _ = s.frame_at(0.0)
    var sib = s.presented(sibling_spatial_id).value()
    assert_true(sib.rect == Rect(120.0, 40.0, 80.0, 40.0), "sibling rect snaps")
    near(sib.transform.scale.x, 1.25, 1e-6, "sibling scale.x snaps under reduce motion")
    near(sib.transform.scale.y, 1.25, 1e-6, "sibling scale.y snaps under reduce motion")
    near(sib.transform.rotate, 0.5, 1e-6, "sibling rotation snaps under reduce motion")

    # Quarter-way (45 ms): EASE_OUT (~0.409) vs EASE_IN_OUT (~0.129).
    _ = s.frame_at(0.045)
    near(s.presented(default_id).value().opacity, Easing.ease_in_out().eval(0.25), 1e-3, "default 25%")
    near(s.presented(opt_in_id).value().opacity, Easing.ease_out().eval(0.25), 1e-3, "opt-in 25%")

    # Halfway (90 ms): EASE_OUT (~0.684) vs EASE_IN_OUT (0.500).
    _ = s.frame_at(0.09)
    near(s.presented(default_id).value().opacity, Easing.ease_in_out().eval(0.5), 1e-3, "default 50%")
    near(s.presented(opt_in_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "opt-in 50%")

    # Settled by 180 ms.
    _ = s.frame_at(0.181)
    near(s.presented(default_id).value().opacity, 1.0, 1e-4, "default settled")
    near(s.presented(opt_in_id).value().opacity, 1.0, 1e-4, "opt-in settled")
    assert_true(s.phase(opt_in_id).value() == Phase.Present(), "opt-in present")

    # Exit stays instant as requested.
    s.remove(opt_in_id)
    _ = s.frame_at(0.182)
    assert_true(not s.contains(opt_in_id), "exit is instant")


def test_scene_caps_long_duration_keeps_short_duration_and_supports_delay_and_partial_opacity() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    _ = s.frame_at(0.0)

    var long_id = NodeId(10)
    s.set_transition_motion(long_id, ease_out_anim(0.60), Anim.INSTANT())
    s.insert(long_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    var short_id = NodeId(11)
    s.set_transition_motion(short_id, ease_out_anim(0.10), Anim.INSTANT())
    s.insert(short_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    var partial_id = NodeId(12)
    var partial_tr = Transition.opacity()
    partial_tr.insertion = Effect.with_opacity(0.2)
    s.set_transition_motion(partial_id, ease_out_anim(0.18), Anim.INSTANT())
    s.insert(partial_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(partial_tr), Mount.Animated)

    var delayed_id = NodeId(13)
    s.set_transition_motion(delayed_id, ease_out_anim(0.10), Anim.INSTANT())
    s.insert_delayed(delayed_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated, 0.05)

    _ = s.frame_at(0.05)
    near(s.presented(short_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "short 50% at 50 ms")
    near(s.presented(delayed_id).value().opacity, 0.0, 1e-4, "delayed still waiting at 50 ms")

    _ = s.frame_at(0.09)
    near(s.presented(long_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "long capped to 180 ms")
    var expected_partial = 0.2 + 0.8 * Easing.ease_out().eval(0.5)
    near(s.presented(partial_id).value().opacity, expected_partial, 1e-3, "partial fade uses EASE_OUT")

    _ = s.frame_at(0.10)
    near(s.presented(short_id).value().opacity, 1.0, 1e-4, "short settled at 100 ms")
    near(s.presented(delayed_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "delayed 50% at 100 ms")

    _ = s.frame_at(0.181)
    assert_true(s.phase(long_id).value() == Phase.Present(), "long present")
    assert_true(s.phase(delayed_id).value() == Phase.Present(), "delayed present")


def test_scene_rejects_opt_in_easing_for_non_opacity_transitions_exits_overshoot_and_match_geometry() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    _ = s.frame_at(0.0)

    # Non-opacity-only entrances fall back to EASE_IN_OUT (and strip non-opacity fx).
    var ids = List[NodeId]()
    var trs = List[Transition]()
    ids.append(NodeId(20))
    trs.append(Transition.scale(0.95))
    ids.append(NodeId(21))
    trs.append(Transition.offset(0.0, 12.0).combined(Transition.opacity()))
    ids.append(NodeId(22))
    trs.append(Transition.blur(2.0))
    ids.append(NodeId(23))
    trs.append(Transition.blur_replace())
    ids.append(NodeId(24))
    trs.append(Transition.push(Edge.Bottom))
    ids.append(NodeId(25))
    trs.append(Transition.reveal(Edge.Top).combined(Transition.opacity()))
    ids.append(NodeId(26))
    trs.append(Transition.draw().combined(Transition.opacity()))
    for k in range(len(ids)):
        s.set_transition_motion(ids[k], ease_out_anim(0.18), Anim.INSTANT())
        s.insert(ids[k], box_spec(0.0, 0.0, 40.0, 40.0).with_transition(trs[k]), Mount.Animated)

    # Non-monotonic and stepped easings on opacity-only entrances fall back to EASE_IN_OUT.
    var overshoot_id = NodeId(27)
    s.set_transition_motion(overshoot_id, Anim.from_curve(Curve.tween(0.18, Easing.overshoot())).with_preserve_reduced_easing(), Anim.INSTANT())
    s.insert(overshoot_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    var steps_id = NodeId(28)
    s.set_transition_motion(steps_id, Anim.from_curve(Curve.tween(0.18, Easing.Steps(4, StepPosition.End))).with_preserve_reduced_easing(), Anim.INSTANT())
    s.insert(steps_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)

    # Exits always use EASE_IN_OUT even when opt-in is set on the exit anim.
    var exit_id = NodeId(29)
    s.insert(exit_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    s.set_transition_motion(exit_id, Anim.INSTANT(), ease_out_anim(0.18))
    s.remove(exit_id)

    # Matched-geometry fallback crossfade always uses EASE_IN_OUT.
    var match_from = NodeId(30)
    var match_to = NodeId(31)
    s.insert(match_from, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    s.set_transition_motion(match_to, ease_out_anim(0.18), Anim.INSTANT())
    s.insert(match_to, box_spec(100.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    _ = s.frame_at(0.0)
    s.match_geometry(match_from, match_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.3, Easing.ease_out()))))

    _ = s.frame_at(0.045)
    var expected_in_out_25 = Easing.ease_in_out().eval(0.25)
    for k in range(len(ids)):
        var p = s.presented(ids[k]).value()
        near(p.opacity, expected_in_out_25, 1e-3, "non-opacity entrance uses EASE_IN_OUT")
        near(p.transform.scale.x, 1.0, 1e-6, "non-opacity scale.x stripped")
        near(p.transform.scale.y, 1.0, 1e-6, "non-opacity scale.y stripped")
        assert_true(p.rect == Rect(0.0, 0.0, 40.0, 40.0), "non-opacity offset stripped")
        near(p.blur, 0.0, 1e-6, "non-opacity blur stripped")
    near(s.presented(overshoot_id).value().opacity, expected_in_out_25, 1e-3, "overshoot falls back")
    near(s.presented(steps_id).value().opacity, expected_in_out_25, 1e-3, "steps falls back")
    near(s.presented(exit_id).value().opacity, 1.0 - expected_in_out_25, 1e-3, "exit uses EASE_IN_OUT")
    near(s.presented(match_to).value().opacity, expected_in_out_25, 1e-3, "match fallback uses EASE_IN_OUT")


def test_scene_asymmetric_reenter_revive_and_normal_mode() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    _ = s.frame_at(0.0)

    # Asymmetric: opacity-only insertion + spatial removal -> enter preserves easing, exit uses EASE_IN_OUT.
    var asym_id = NodeId(40)
    var asym = Transition.asymmetric(Transition.opacity(), Transition.slide())
    s.set_transition_motion(asym_id, ease_out_anim(0.18), ease_out_anim(0.18))
    s.insert(asym_id, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(asym), Mount.Animated)
    _ = s.frame_at(0.09)
    near(s.presented(asym_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "asym enter uses EASE_OUT")
    _ = s.frame_at(0.20)
    assert_true(s.phase(asym_id).value() == Phase.Present(), "asym present")

    # Reenter on opacity-only insertion also preserves easing.
    s.reenter(asym_id)
    _ = s.frame_at(0.29)
    near(s.presented(asym_id).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "reenter uses EASE_OUT")
    _ = s.frame_at(0.40)

    # Exit uses EASE_IN_OUT.
    s.remove(asym_id)
    _ = s.frame_at(0.445)
    near(s.presented(asym_id).value().opacity, 1.0 - Easing.ease_in_out().eval(0.25), 1e-3, "asym exit uses EASE_IN_OUT")

    # Revive mid-exit: opacity-only preserves EASE_OUT while non-opacity falls back to EASE_IN_OUT.
    var spatial_revive = NodeId(41)
    var opacity_revive = NodeId(43)
    s.insert(spatial_revive, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.scale(0.95)), Mount.Initial)
    s.insert(opacity_revive, box_spec(50.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    s.set_transition_motion(
        spatial_revive,
        ease_out_anim(0.18).merge().with_velocity(Velocity.Zero()),
        Anim.from_curve(Curve.tween(0.18, Easing.ease_in_out())),
    )
    s.set_transition_motion(
        opacity_revive,
        ease_out_anim(0.18).merge().with_velocity(Velocity.Zero()),
        Anim.from_curve(Curve.tween(0.18, Easing.ease_in_out())),
    )
    _ = s.frame_at(0.50)
    s.remove(spatial_revive)
    s.remove(opacity_revive)
    _ = s.frame_at(0.59)  # halfway out -> opacity 0.5
    near(s.presented(spatial_revive).value().opacity, 0.5, 1e-3, "spatial halfway exiting")
    near(s.presented(opacity_revive).value().opacity, 0.5, 1e-3, "opacity halfway exiting")
    s.insert(spatial_revive, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.scale(0.95)), Mount.Animated)
    s.insert(opacity_revive, box_spec(50.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)
    _ = s.frame_at(0.68)  # +0.09 s = 50% of 0.18 s merged revive from 0.5 -> 1.0
    near(
        s.presented(spatial_revive).value().opacity,
        0.5 + 0.5 * Easing.ease_in_out().eval(0.5),
        1e-3,
        "spatial revive uses EASE_IN_OUT",
    )
    near(
        s.presented(opacity_revive).value().opacity,
        0.5 + 0.5 * Easing.ease_out().eval(0.5),
        1e-3,
        "opacity-only revive preserves EASE_OUT",
    )

    # Normal mode (reduced_motion = false): opt-in flag is a no-op; duration & overshoot stay intact.
    var normal = Scene()
    _ = normal.frame_at(0.0)
    var nid = NodeId(42)
    normal.set_transition_motion(nid, ease_out_anim(0.50), Anim.INSTANT())
    normal.insert(nid, box_spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)
    _ = normal.frame_at(0.25)
    assert_true(normal.phase(nid).value() == Phase.Entering(), "normal mode still entering")
    near(normal.presented(nid).value().opacity, Easing.ease_out().eval(0.5), 1e-3, "normal mode un-capped")


def test_store_opacity_preserves_monotonic_easing_and_piecewise_while_leaving_defaults_intact() raises:
    var store = AnimationStore()
    store.set_reduced_motion(True)

    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    var d = NodeId(4)
    _ = store.set(a, prop_OPACITY(), F32(0.0))
    _ = store.set(b, prop_OPACITY(), F32(0.0))
    _ = store.set(c, prop_OPACITY(), F32(0.0))
    _ = store.set(d, prop_FILL(), Color.hex(0x000000))

    # Default opacity tween -> EASE_IN_OUT.
    _ = store.animate(a, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.tween(0.18, Easing.ease_out())))
    # Opt-in opacity tween with monotonic proportional easing -> keeps EASE_OUT, capped at 0.18 s.
    var id_b = store.animate(
        b,
        prop_OPACITY(),
        F32(1.0),
        Curve.tween_proportional(0.40, Easing.ease_out()).with_preserve_reduced_easing(),
    )
    near(Float32(store.logical_end(id_b).value()), 0.18, 1e-4, "store caps duration at 0.18 s")
    # Opt-in monotonic piecewise easing -> preserved.
    var pw = piecewise([0.0, 0.0, 0.25, 0.7, 1.0, 1.0])
    _ = store.animate(c, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.tween(0.16, pw)).with_preserve_reduced_easing())
    # Color with opt-in -> still rewritten to EASE_IN_OUT.
    _ = store.animate(d, prop_FILL(), Color.hex(0xFFFFFF), ease_out_anim(0.18))

    store.tick_at(0.04)
    near(store.get(c, prop_OPACITY()).value().v, 0.7, 1e-3, "monotonic piecewise preserved at 25%")

    store.tick_at(0.045)
    near(store.get(a, prop_OPACITY()).value().v, Easing.ease_in_out().eval(0.25), 1e-3, "default opacity")
    near(store.get(b, prop_OPACITY()).value().v, Easing.ease_out().eval(0.25), 1e-3, "opt-in opacity")

    # Color lane blends in OKLab using EASE_IN_OUT(0.25) (~0.129), not EASE_OUT(0.25) (~0.409).
    var fill = store.get(d, prop_FILL()).value()
    var expected_l = Easing.ease_in_out().eval(0.25)
    var lab = linear_to_oklab(srgb_decode(fill.r), srgb_decode(fill.g), srgb_decode(fill.b))
    near(lab[0], expected_l, 2e-2, "color still uses EASE_IN_OUT")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
