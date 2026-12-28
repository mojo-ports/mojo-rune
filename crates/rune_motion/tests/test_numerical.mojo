# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/numerical_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Regression tests for numerical safety, degenerate durations, wide angles and clock hygiene.

Deviations (behaviour kept, shape changed):
- Rust closure-style choreography steps (`ch.step(cue, |ops| ...)`) are explicit `Ops` values built
  before the call (`ch.step(cue, ops^)`), as in choreo.mojo.
- `Spring` values are passed to the layer constructors as `(omega, zeta)`, taken from the spring
  (`Spring.omega()`, `Spring.zeta()`), because Mojo's `Layer.spring_unbounded` takes those directly.
- Typed numeric values for the generic gesture and store helpers use the Mojo wrappers (`F32`, `Vec2`);
  the results are compared bit for bit through `.v` / `.x` / `.y`.
- The Rust `LoopTrack` / `Keyframes` builder chains use the Mojo `with_*` names (`with_delay`,
  `with_repeat`, `with_easing`, `with_times`).
- `Easing` is a union in Mojo: `Easing.Linear()`, `Easing.Steps(n, pos)`, `Easing.Piecewise(flat_xy)` and
  `Easing.Bezier(b)`; Rust `&[[x, y], ...]` stops are a flat `[x0, y0, x1, y1, ...]` list.
- Not applicable: the `const _` compile-time assertion (no Mojo counterpart; the constructor is the same
  `CubicBezier.make` clamping, covered at runtime below), and `Vec::capacity` / `Clock` vs `Scene` size
  checks, which are not in this file.
- `scene.unmount` / `deep_out.exited` order is checked by the same `exited` list the Rust test reads.
"""
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from std.math import inf, nan, isfinite, sin, cos
from std.memory import bitcast
from rune_motion.clock import Clock, ManualClock
from rune_motion.choreo import Choreography, Cue, Ops, PhaseAnimator
from rune_motion.curve import Anim, Curve, Decay, Blend
from rune_motion.cycle import Cycle
from rune_motion.easing import CubicBezier, Easing, StepPosition
from rune_motion.gesture import DECELERATION_NORMAL, VelocityTracker, project, rubber_band, rubber_band_clamp, rubber_band_with
from rune_motion.keyframes import Keyframe, Keyframes
from rune_motion.layer import Eps, Kind, Layer, proportional_tween
from rune_motion.looping import LoopSpec, LoopTrack, V2
from rune_motion.math import sin_cos
from rune_motion.oklab import oklab_to_linear, srgb_encode, unpremul_oklab_lanes
from rune_motion.play_keyframes import play_keyframes
from rune_motion.props import *
from rune_motion.props import REDUCED_FADE
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.snap import grid
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore, TrackId, Release, release_decay
from rune_motion.math import round_away
from rune_motion.animated import Animated
from rune_motion.tokens import SMOOTH
from rune_motion.value import Color, Corners, F32, Lanes, Rect, Vec2, V3


def _p(a: Float32, b: Float32) -> Tuple[Float32, Float32]:
    return (a, b)


def _t3(a: Float32, b: Float32, c: Float32) -> Tuple[Float32, Float32, Float32]:
    return (a, b, c)


def _f32_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


def TINY_SUBNORMAL() -> Float32:
    return _f32_bits(1)


comptime F_MAX = Float32(3.4028235e38)


def _nan() -> Float32:
    return nan[DType.float32]()


def _inf() -> Float32:
    return inf[DType.float32]()


def _ninf() -> Float32:
    return -inf[DType.float32]()


def _nan64() -> Float64:
    return nan[DType.float64]()


def _inf64() -> Float64:
    return inf[DType.float64]()


def _ninf64() -> Float64:
    return -inf[DType.float64]()


def _pairs(var flat: List[Float32]) -> Easing:
    return Easing.Piecewise(flat^)


def _curve_is(c: Curve, want: Curve) -> Bool:
    if want.is_instant():
        return c.is_instant()
    return c.logical_duration() == want.logical_duration() and c.is_instant() == want.is_instant()


def _kind_is(k: Kind, want: Kind) -> Bool:
    return k == want


def _spring_layer(s: Spring, t0: Float64, offset: Float32, v0: Float32) -> Layer:
    return Layer.spring_unbounded(s.omega(), s.zeta(), t0, offset, v0)


def _eps() -> Eps:
    return Eps(1e-3, 1e-2)


def test_piecewise_and_cubic_easings_never_panic_or_emit_nan_on_malformed_inputs() raises:
    var malformed: List[Easing] = [
        Easing.Linear(),
        Easing.ease_in_out(),
    ]
    malformed.append(Easing.Steps(UInt16(4), StepPosition.Start))
    malformed.append(Easing.Steps(UInt16(4), StepPosition.End))
    malformed.append(Easing.Steps(UInt16(4), StepPosition.NoJump))
    malformed.append(Easing.Steps(UInt16(4), StepPosition.Both))
    malformed.append(Easing.Steps(UInt16(0), StepPosition.End))
    malformed.append(Easing.Piecewise(List[Float32]()))
    malformed.append(_pairs([0.5, 0.25]))
    malformed.append(_pairs([0.5, _nan()]))
    malformed.append(_pairs([0.5, _inf()]))
    malformed.append(_pairs([_nan(), 0.0, 1.0, 1.0]))
    malformed.append(_pairs([0.0, 0.0, _inf(), 1.0]))
    malformed.append(_pairs([0.0, 0.0, 0.5, _nan(), 1.0, 1.0]))
    malformed.append(_pairs([0.8, 0.0, 0.2, 1.0]))
    malformed.append(_pairs([0.0, 0.0, TINY_SUBNORMAL(), 1.0]))
    malformed.append(_pairs([0.0, -F_MAX, TINY_SUBNORMAL(), F_MAX]))
    malformed.append(Easing.Bezier(CubicBezier(_nan(), 0.0, 0.5, 1.0)))
    malformed.append(Easing.Bezier(CubicBezier(0.2, _inf(), 0.5, 1.0)))
    malformed.append(Easing.Bezier(CubicBezier(0.2, 0.0, _ninf(), 1.0)))
    malformed.append(Easing.Bezier(CubicBezier(0.2, F_MAX, 0.8, -F_MAX)))

    var xs: List[Float32] = [_nan(), _ninf(), _inf(), -1.0, 0.0, TINY_SUBNORMAL(), 0.5, 1.0, 2.0]
    for k in range(len(malformed)):
        var e = malformed[k].copy()
        for x in xs:
            var r = e.eval_with_slope(x)
            assert_true(isfinite(r[0]) and isfinite(r[1]), "easing " + String(k) + " x=" + String(x))
        var at_nan = e.eval_with_slope(_nan())
        assert_true(at_nan[0] == 0.0 and at_nan[1] == 0.0)
        var at_inf = e.eval_with_slope(_inf())
        var at_one = e.eval_with_slope(1.0)
        assert_true(at_inf[0] == at_one[0] and at_inf[1] == at_one[1])
        var at_ninf = e.eval_with_slope(_ninf())
        var at_zero = e.eval_with_slope(0.0)
        assert_true(at_ninf[0] == at_zero[0] and at_ninf[1] == at_zero[1])

    # Direct CubicBezier guards match Easing.eval_with_slope.
    var bad_cubic = Easing.Bezier(CubicBezier(_nan(), 0.0, 0.5, 1.0))
    var c0 = bad_cubic.eval_with_slope(_nan())
    assert_true(c0[0] == 0.0 and c0[1] == 0.0)
    var c1 = bad_cubic.eval_with_slope(0.4)
    assert_true(c1[0] == 0.4 and c1[1] == 1.0)
    var c2 = bad_cubic.eval_with_slope(_inf())
    assert_true(c2[0] == 1.0 and c2[1] == 1.0)
    var c3 = bad_cubic.eval_with_slope(_ninf())
    assert_true(c3[0] == 0.0 and c3[1] == 1.0)

    # Unsorted piecewise falls back to clamped linear instead of panicking.
    var unsorted = _pairs([1.0, 0.0, 0.0, 1.0])
    var u1 = unsorted.eval_with_slope(0.3)
    assert_true(u1[0] == 0.3 and u1[1] == 1.0)
    var u2 = unsorted.eval_with_slope(-0.5)
    assert_true(u2[0] == 0.0 and u2[1] == 1.0)
    var u3 = unsorted.eval_with_slope(1.5)
    assert_true(u3[0] == 1.0 and u3[1] == 1.0)

    # Single-stop piecewise preserves a finite value and falls back on a non-finite value.
    var one = _pairs([0.5, 0.25]).eval_with_slope(0.8)
    assert_true(one[0] == 0.25 and one[1] == 0.0)
    var one_nan = _pairs([0.5, _nan()]).eval_with_slope(0.8)
    assert_true(one_nan[0] == 0.8 and one_nan[1] == 1.0)

    # Subnormal dx at x = 0 must not compute 0 * Inf = NaN.
    var s0 = _pairs([0.0, 0.0, TINY_SUBNORMAL(), 1.0]).eval_with_slope(0.0)
    assert_true(s0[0] == 0.0 and isfinite(s0[1]))


def test_infinite_and_degenerate_tweens_hermites_decays_and_springs_settle_cleanly() raises:
    var eps = _eps()
    var bad_durs: List[Float32] = [0.0, -0.0, -1.0, _nan(), _inf(), _ninf()]
    for d in bad_durs:
        var pr = proportional_tween(d, True, 0.0, 1.0, 0.5, 0.0)
        assert_true(pr[0] == 0.0 and pr[1] == 0.0)
        assert_true(_kind_is(Layer.tween(d, Easing.Linear(), 0.0, -1.0, 0.0).kind, Kind.Rest))
        assert_true(_kind_is(Layer.hermite(d, 0.0, -1.0, 0.0, 0.0).kind, Kind.Rest))

    # Non-finite state and sub-picosecond Hermite overflow collapse to Layer.REST.
    assert_true(_kind_is(Layer.tween(0.5, Easing.Linear(), _nan64(), -1.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.tween(0.5, Easing.Linear(), 0.0, _inf(), 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.tween(0.5, Easing.Linear(), 0.0, -1.0, _nan()).kind, Kind.Rest))
    assert_true(_kind_is(Layer.tween(0.5, Easing.Linear(), 0.0, 0.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.tween(TINY_SUBNORMAL(), Easing.Linear(), 0.0, -1.0, 0.0).kind, Kind.Rest))

    var capped_tween = Layer.tween(1e12, Easing.Linear(), 10.0, -1.0, 0.0)
    assert_true(_kind_is(capped_tween.kind, Kind.Tween))
    assert_true(capped_tween.end == 130.0)

    assert_true(_kind_is(Layer.hermite(1e-16, 0.0, 1.0, 0.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.hermite(0.5, 0.0, 0.0, 0.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.hermite(0.5, _inf64(), 1.0, 0.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.hermite(0.5, 0.0, 1.0, _nan(), 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.hermite(0.5, 0.0, 1.0, 0.0, _ninf()).kind, Kind.Rest))
    var capped_hermite = Layer.hermite(1e12, 5.0, 1.0, 0.0, 0.0)
    assert_true(_kind_is(capped_hermite.kind, Kind.Poly))
    assert_true(capped_hermite.end == 125.0)

    # Decay guards.
    assert_true(Decay(_inf()).k() == Decay.IOS_NORMAL().rate)
    assert_true(Decay(_ninf()).k() == Decay.IOS_NORMAL().rate)
    assert_true(Decay(_nan()).k() == Decay.IOS_NORMAL().rate)
    assert_true(_kind_is(Layer.decay(_inf(), 0.0, 100.0, eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(_nan(), 0.0, 100.0, eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(0.0, 0.0, 100.0, eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(-1.0, 0.0, 100.0, eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(2.0, _nan64(), 100.0, eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(2.0, 0.0, _inf(), eps).kind, Kind.Rest))
    assert_true(_kind_is(Layer.decay(1e-3, 0.0, F_MAX, eps).kind, Kind.Rest))

    # Spring guards on non-finite inputs and degenerate values.
    var ok = Spring(0.3, 0.2)
    assert_true(_kind_is(Layer.spring_unbounded(ok.omega(), ok.zeta(), _nan64(), 1.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.spring_unbounded(ok.omega(), ok.zeta(), 0.0, _nan(), 0.0).kind, Kind.Rest))
    assert_true(_kind_is(Layer.spring_unbounded(ok.omega(), ok.zeta(), 0.0, 1.0, _inf()).kind, Kind.Rest))
    assert_true(_kind_is(Layer.spring_unbounded(ok.omega(), ok.zeta(), 0.0, 0.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(_spring_layer(Spring(0.0, 0.0), 0.0, 1.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(_spring_layer(Spring(1e-18, 0.0), 0.0, 10.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(_spring_layer(Spring(0.5, 1.0), 0.0, 1.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(_spring_layer(Spring(0.5, -1.0), 0.0, 1.0, 0.0).kind, Kind.Rest))
    assert_true(_kind_is(_spring_layer(Spring(_nan(), 0.0), 0.0, 1.0, 0.0).kind, Kind.Rest))

    # End-to-end store: infinite tween, proportional tween, Hermite keyframes and +Inf decay settle.
    var store = AnimationStore()
    var n1 = NodeId(1)
    _ = store.set(n1, prop_OPACITY(), F32(0.0))
    _ = store.animate(n1, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(_inf())))
    store.tick_at(0.0)
    assert_false(store.is_animating(n1, prop_OPACITY()))
    assert_true(store.get(n1, prop_OPACITY()).value().v == 1.0)

    _ = store.animate(n1, prop_OPACITY(), F32(0.2), Curve.tween_proportional(_inf(), Easing.Linear()))
    store.tick_at(0.0)
    assert_false(store.is_animating(n1, prop_OPACITY()))
    assert_true(store.get(n1, prop_OPACITY()).value().v == 0.2)

    var kf = Keyframes().with_delay(_inf()).linear(0.5, _inf()).cubic(0.75, _nan()).cubic(1.0, 1e-16)
    var kf_first = Keyframe.Linear(0.0, _inf(), Easing.Linear())
    assert_true(kf_first.duration() == 0.0)
    assert_true(abs(kf.duration() - 1e-16) < 1e-20)
    var n2 = NodeId(2)
    _ = store.set(n2, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(store, n2, prop_OPACITY(), kf)
    store.tick_at(0.016)
    assert_false(store.is_animating(n2, prop_OPACITY()))
    assert_true(store.get(n2, prop_OPACITY()).value().v == 1.0)

    var n3 = NodeId(3)
    _ = store.set(n3, prop_OPACITY(), F32(0.0))
    _ = store.release(n3, prop_OPACITY(), F32(50.0), release_decay_inf())
    store.tick_at(15.0)
    assert_false(store.running())
    assert_true(isfinite(store.get(n3, prop_OPACITY()).value().v))


def release_decay_inf() -> Release:
    return release_decay(Decay(_inf()))


def test_cycle_normalizes_non_finite_fps_and_samples_safely_on_degenerate_periods() raises:
    var stops = List[Tuple[Float32, Float32]]()
    stops.append(_p(0.0, 0.2))
    stops.append(_p(1.0, 0.8))
    var fps_bad: List[Float32] = [0.0, -0.0, -5.0, _nan(), _inf(), _ninf()]
    for raw in fps_bad:
        var c = Cycle(1.0, 0.0, stops.copy(), 0.4, raw)
        assert_false(c.frame_interval())
    var c025 = Cycle(1.0, 0.0, stops.copy(), 0.4, 0.25)
    assert_true(c025.frame_interval().value() == 1.0)
    var c20 = Cycle(1.0, 0.0, stops.copy(), 0.4, 20.0)
    assert_true(c20.frame_interval().value() == 1.0 / 20.0)

    # Degenerate periods, phases, timestamps and non-finite `still` fallback.
    assert_true(Cycle(0.0, 0.0, stops.copy(), 0.4, 0.0).sample(0.5) == 0.4)
    assert_true(Cycle(-2.0, 0.0, stops.copy(), 0.4, 0.0).sample(0.5) == 0.4)
    assert_true(Cycle(_nan(), 0.0, stops.copy(), 0.4, 0.0).sample(0.5) == 0.4)
    assert_true(Cycle(_inf(), 0.0, stops.copy(), 0.4, 0.0).sample(0.5) == 0.4)
    assert_true(Cycle(1.0, _nan(), stops.copy(), 0.4, 0.0).sample(0.5) == 0.4)
    var base = Cycle(1.0, 0.0, stops.copy(), 0.4, 0.0)
    assert_true(base.sample(_nan64()) == 0.4)
    assert_true(base.sample(_inf64()) == 0.4)
    assert_true(Cycle(0.0, 0.0, stops.copy(), _nan(), 0.0).sample(0.5) == 1.0)
    assert_true(Cycle(0.0, 0.0, stops.copy(), _inf(), 0.0).sample(0.5) == 1.0)
    assert_true(Cycle(TINY_SUBNORMAL(), 0.0, stops.copy(), 0.4, 0.0).sample(F_MAX64()) == 0.4)

    # Malformed stop coordinates and overflow spans.
    var bad_stops = List[List[Tuple[Float32, Float32]]]()
    bad_stops.append(List[Tuple[Float32, Float32]]())
    var b1 = List[Tuple[Float32, Float32]]()
    b1.append(_p(0.0, _nan()))
    bad_stops.append(b1^)
    var b2 = List[Tuple[Float32, Float32]]()
    b2.append(_p(0.0, 0.2))
    b2.append(_p(0.5, _inf()))
    bad_stops.append(b2^)
    var b3 = List[Tuple[Float32, Float32]]()
    b3.append(_p(_nan(), 0.2))
    b3.append(_p(1.0, 0.8))
    bad_stops.append(b3^)
    var b4 = List[Tuple[Float32, Float32]]()
    b4.append(_p(-F_MAX, 0.1))
    b4.append(_p(F_MAX, 0.9))
    bad_stops.append(b4^)
    var b5 = List[Tuple[Float32, Float32]]()
    b5.append(_p(0.0, -F_MAX))
    b5.append(_p(1.0, F_MAX))
    bad_stops.append(b5^)
    var ts: List[Float64] = [0.0, 0.25, 0.5, 0.9, -0.3]
    for st in bad_stops:
        var c = Cycle(1.0, 0.0, st.copy(), 0.4, 0.0)
        for t in ts:
            var y = c.sample(t)
            assert_true(isfinite(y), "bad stops t=" + String(t))


def F_MAX64() -> Float64:
    return 1.7976931348623157e308


def test_non_finite_curve_durations_are_instant_and_unblock_cue_arrived() raises:
    var bads: List[Float32] = [0.0, -0.0, -1.0, _nan(), _inf(), _ninf()]
    for bad in bads:
        var curves: List[Curve] = [
            Curve.linear(bad),
            Curve.Hermite(bad, 0.0),
            Curve.Spring(Spring(bad, 0.0)),
        ]
        for k in range(len(curves)):
            var curve = curves[k].copy()
            assert_true(curve.is_instant(), "curve " + String(k) + " should be instant")
            var d = curve.logical_duration()
            assert_true(isfinite(d) and d == 0.0, "logical_duration")
    assert_false(Curve.linear(0.25).is_instant())
    assert_true(Curve.linear(0.25).logical_duration() == 0.25)
    assert_false(Curve.Spring(Spring(0.3, 0.0)).is_instant())
    assert_true(Curve.Spring(Spring(0.3, 0.0)).logical_duration() == 0.3)

    # Reduced-motion fade contract still caps +Inf tween/Hermite durations instead of snapping.
    assert_true(_curve_is(PropClass.Opacity.reduce(Curve.tween(_inf(), Easing.Linear())), REDUCED_FADE()))
    var pres = PropClass.Opacity.reduce_preserving_easing(Curve.tween(_inf(), Easing.Linear()))
    assert_true(_curve_is(pres, Curve.tween(0.18, Easing.Linear())))
    assert_true(PropClass.Opacity.reduce(Curve.tween(_nan(), Easing.Linear())).is_instant())
    assert_true(PropClass.Opacity.reduce(Curve.tween(_ninf(), Easing.Linear())).is_instant())

    for bad in [_inf(), _ninf(), _nan()]:
        var store = AnimationStore()
        var a = NodeId(1)
        var b = NodeId(2)
        _ = store.set(a, prop_OPACITY(), F32(0.0))
        _ = store.set(b, prop_OPACITY(), F32(0.0))
        var ch = Choreography()
        var ops1 = Ops()
        ops1.animate(a, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(bad)))
        var s1 = ch.step(Cue.now(), ops1^)
        var ops2 = Ops()
        ops2.animate(b, prop_OPACITY(), F32(1.0), Anim.INSTANT())
        var s2 = ch.step(Cue.arrived(s1), ops2^)
        store.set_time(0.0)
        ch.tick(store)
        store.tick()
        assert_true(ch.start_time(s2).value() == 0.0, "blocked Cue.arrived")
        assert_true(ch.is_done(store), "choreography unfinished")
        assert_true(store.get(a, prop_OPACITY()).value().v == 1.0)
        assert_true(store.get(b, prop_OPACITY()).value().v == 1.0)


def test_sin_cos_wide_angles_and_clocks_stay_bounded_and_finite() raises:
    var nan_sc = sin_cos(_nan())
    assert_true(nan_sc[0] == 0.0 and nan_sc[1] == 1.0)
    var inf_sc = sin_cos(_inf())
    assert_true(inf_sc[0] == 0.0 and inf_sc[1] == 1.0)
    var ninf_sc = sin_cos(_ninf())
    assert_true(ninf_sc[0] == 0.0 and ninf_sc[1] == 1.0)

    var just_over = _f32_bits(Float32(1e5).to_bits[DType.uint32]() + 1)
    var pow2_25 = Float32(33554432.0)
    var pow2_89 = _f32_bits(UInt32(0x6C000000))
    var angles: List[Float32] = [
        1e5, -1e5, just_over, -just_over, 2e5, -2e5, 1e6, -1e6, 1e7, -1e7, pow2_25, -pow2_25, 1e9, -1e9,
        1e12, -1e12, 1e13, -1e13, 1e20, -1e20, pow2_89, -pow2_89, 1e30, -1e30, F_MAX, -F_MAX,
    ]
    for x in angles:
        var sc = sin_cos(x)
        var s = sc[0]
        var c = sc[1]
        assert_true(isfinite(s) and isfinite(c), "x=" + String(x))
        assert_true(abs(s) <= 1.0 + 1e-6 and abs(c) <= 1.0 + 1e-6, "bounds x=" + String(x))
        var norm = s * s + c * c
        assert_true(abs(norm - 1.0) < 1e-5, "norm x=" + String(x))
        var xf = Float64(x)
        assert_true(abs(Float64(s) - sin(xf)) < 1e-6, "sin x=" + String(x))
        assert_true(abs(Float64(c) - cos(xf)) < 1e-6, "cos x=" + String(x))

    var refs = List[Tuple[Float32, Float32, Float32]]()
    refs.append(_t3(1e20, 0.65657668, 0.75425928))
    refs.append(_t3(-1e20, -0.65657668, 0.75425928))
    refs.append(_t3(1e30, -0.79116344, -0.61160479))
    refs.append(_t3(-1e30, 0.79116344, -0.61160479))
    refs.append(_t3(F_MAX, -0.52187652, 0.85302104))
    refs.append(_t3(-F_MAX, 0.52187652, 0.85302104))
    refs.append(_t3(pow2_25, -0.97651729, -0.21543904))
    refs.append(_t3(pow2_89, -0.53543468, 0.84457664))
    for r in refs:
        var sc = sin_cos(r[0])
        assert_true(abs(sc[0] - r[1]) < 1e-5, "sin ref x=" + String(r[0]))
        assert_true(abs(sc[1] - r[2]) < 1e-5, "cos ref x=" + String(r[0]))

    var c = Clock.display()
    for bad in [_nan64(), _inf64(), _ninf64()]:
        assert_true(c.frame(bad) == 0.0)
    assert_true(c.frame_count() == 0)
    assert_true(c.frame(100.0) == 0.0)
    assert_true(abs(c.frame(110.0) - 10.0) < 1e-12)
    assert_true(c.frame_count() == 2)
    assert_true(abs(c.time_at(_nan64()) - 10.0) < 1e-12)
    assert_true(abs(c.time_at(_inf64()) - 10.0) < 1e-12)
    assert_true(abs(c.frame(_nan64()) - 10.0) < 1e-12)
    assert_true(c.frame_count() == 2)
    c.seek(_nan64())
    c.seek(_inf64())
    c.seek(_ninf64())
    assert_true(abs(c.now() - 10.0) < 1e-12)

    # Non-finite scale or host is a no-op so time never jumps backward.
    var bad_pairs: List[Tuple[Float64, Float64]] = [
        (_nan64(), 110.0),
        (_inf64(), 110.0),
        (_ninf64(), 110.0),
        (0.5, _nan64()),
        (0.5, _inf64()),
        (0.5, _ninf64()),
    ]
    for p in bad_pairs:
        c.set_scale(p[0], p[1])
        assert_true(c.scale() == 1.0)
    assert_true(abs(c.frame(112.0) - 12.0) < 1e-12)

    c.set_scale(0.5, 112.0)
    assert_true(c.scale() == 0.5)
    assert_true(abs(c.frame(114.0) - 13.0) < 1e-12)

    c.pause(_nan64())
    assert_true(c.is_paused())
    assert_true(abs(c.frame(120.0) - 13.0) < 1e-12)
    c.resume(_nan64())
    assert_true(c.is_paused())
    assert_true(abs(c.frame(122.0) - 13.0) < 1e-12)
    c.resume(122.0)
    assert_false(c.is_paused())
    assert_true(abs(c.frame(124.0) - 14.0) < 1e-12)
    c.set_scale(_inf64(), 124.0)
    assert_true(c.scale() == 0.5)
    c.set_scale(_ninf64(), 124.0)
    assert_true(c.scale() == 0.5)
    c.set_scale(10.0, 124.0)
    assert_true(c.scale() == 4.0)
    c.set_scale(0.001, 124.0)
    assert_true(c.scale() == 0.02)

    var m = ManualClock.new(60.0)
    m.seek(1.5)
    m.seek(_nan64())
    m.seek(_inf64())
    m.seek(_ninf64())
    assert_true(m.now() == 1.5)
    m.set_scale(2.0)
    for bad in [_nan64(), _inf64(), _ninf64()]:
        m.set_scale(bad)
        assert_true(m.scale() == 2.0)
    m.set_scale(10.0)
    assert_true(m.scale() == 4.0)
    m.set_scale(0.001)
    assert_true(m.scale() == 0.02)
    assert_true(abs(m.step() - (1.5 + 0.02 / 60.0)) < 1e-12)


def test_delay_rebase_and_shift_ignore_non_finite_offsets() raises:
    var x = px_of(120)
    var store = AnimationStore()
    var n = NodeId(10)
    _ = store.set(n, x, F32(0.0))
    var id = store.animate(n, x, F32(100.0), Anim.from_curve(Curve.linear(1.0)))
    store.tick_at(0.25)
    var expected_end = store.logical_end(id).value()
    var started: List[TrackId] = [id]
    var bads: List[Float64] = [_nan64(), _inf64(), _ninf64(), 0.0, -0.0, -1.0]
    for bad in bads:
        store.delay(started.copy(), bad)
        assert_true(store.logical_end(id).value() == expected_end, "bad delay")

    # Finite delay that overflows `secs * clock_scale` is rejected inside rebase.
    var n2 = NodeId(11)
    store.set_node_time_scale(n2, 2.0)
    _ = store.set(n2, x, F32(0.0))
    var id2 = store.animate(n2, x, F32(100.0), Anim.from_curve(Curve.linear(1.0)))
    assert_true(store.logical_end(id2).value() == 0.75)
    var one: List[TrackId] = [id2]
    store.delay(one.copy(), F_MAX64())
    assert_true(store.logical_end(id2).value() == 0.75)

    store.tick_at(0.75)
    assert_true(abs(store.get(n, x).value().v - 75.0) < 1e-3)
    assert_true(store.get(n2, x).value().v == 100.0)

    # Non-finite or zero rebase offsets preserve held state without forcing a resample.
    var held = AnimationStore()
    var hn = NodeId(12)
    _ = held.set(hn, x, F32(0.0))
    var hid = held.animate(hn, x, F32(100.0), Anim.from_curve(Curve.linear(1.0)).with_delay(5.0))
    held.tick_at(0.25)
    assert_true(len(held.touched()) > 0)
    held.tick_at(0.5)
    assert_equal(len(held.touched()), 0)
    for bad in [_nan64(), _inf64(), _ninf64(), 0.0, -0.0]:
        held.rebase(hid.index_usize(), bad)
    assert_true(held.logical_end(hid).value() == 6.0)
    held.tick_at(0.75)
    assert_equal(len(held.touched()), 0)

    var anim = Animated[F32](F32(0.0))
    anim.animate_to(F32(10.0), Anim.from_curve(Curve.linear(1.0)), 0.0)
    var before_val = anim.sample(0.25)
    var before_settle = anim.settle_time()
    for bad in [_nan64(), _inf64(), _ninf64()]:
        anim.shift(bad)
        assert_true(anim.sample(0.25).v == before_val.v, "shift value")
        assert_true(anim.settle_time() == before_settle, "shift settle")

    var track = LoopTrack(LoopSpec.rotation(1.0), 0.0)
    track.enabled(False, 0.0)
    var before_phase = track.phase(0.25)
    assert_true(before_phase == 0.25)
    for bad in [_nan64(), _inf64(), _ninf64()]:
        track.shift(bad)
        track.advance(bad)
        assert_true(track.phase(0.25) == before_phase, "loop phase")
        assert_true(track.active(0.05), "loop active early")
        assert_false(track.active(5.0), "loop active late")


def px_of(i: Int) -> Prop[F32]:
    return Prop[F32].custom(UInt16(i), PropClass.Spatial)


def test_keyframes_cap_repeats_and_stop_cubic_wrapping_on_final_pass() raises:
    var x = px_of(121)
    var store = AnimationStore()
    var n = NodeId(20)
    _ = store.set(n, x, F32(0.0))
    var capped = Keyframes().linear(1.0, 0.25).linear(2.0, 0.25).linear(3.0, 0.25).with_repeat(UInt32(4294967295))
    var id = play_keyframes(store, n, x, capped).value()
    # 4,096 / 3 = 1,365 full passes -> 4,095 segments * 0.25 s = 1,023.75 s.
    assert_true(store.logical_end(id).value() == 1023.75)

    # Tracks exceeding 4,096 frames are truncated to the absolute 4,096-segment cap.
    var long = Keyframes()
    for i in range(4100):
        long = long^.linear(Float32(i + 1), 0.25)
    var long2 = long^.with_repeat(4)
    var long_id = play_keyframes(store, NodeId(21), x, long2).value()
    assert_true(store.logical_end(long_id).value() == 1024.0)
    assert_true(store.target(NodeId(21), x).value().v == 4096.0)

    # Reduced-motion duration uses the same capped repeat count.
    var reduced = AnimationStore()
    reduced.set_reduced_motion(True)
    _ = reduced.set(n, prop_OPACITY(), F32(0.0))
    var short = Keyframes().linear(1.0, 0.00001).with_repeat(UInt32(4294967295))
    var rid = play_keyframes(reduced, n, prop_OPACITY(), short).value()
    var rend = reduced.logical_end(rid).value()
    assert_true(abs(rend - Float64(Float32(0.00001) * 4096.0)) < 1e-6, "rend")

    # Repeated cubics stay C1 across intermediate joins and finish at velocity 0 on the final pass.
    var cstore = AnimationStore()
    _ = cstore.set(n, x, F32(0.0))
    var cubic = Keyframes().cubic(10.0, 0.25).cubic(20.0, 0.25).cubic(30.0, 0.25).with_repeat(2)
    _ = play_keyframes(cstore, n, x, cubic).value()
    cstore.tick_at(0.75 - 1e-4)
    var before_join = cstore.velocity(n, x).value().v
    cstore.tick_at(0.75 + 1e-4)
    var after_join = cstore.velocity(n, x).value().v
    assert_true(before_join < -15.0 and after_join < -15.0, "join velocities")
    assert_true(abs(before_join - after_join) < 1.0, "join discontinuity")

    cstore.tick_at(1.5 - 1e-4)
    var near_end = cstore.velocity(n, x).value().v
    assert_true(abs(near_end) < 0.5, "final pass should approach velocity 0")
    cstore.tick_at(1.5)
    assert_true(cstore.get(n, x).value().v == 30.0)
    assert_true(cstore.velocity(n, x).value().v == 0.0)
    assert_false(cstore.is_animating(n, x))

    # A cubic track truncated at 4,096 segments ends its last segment at velocity 0.
    var long_cstore = AnimationStore()
    _ = long_cstore.set(n, x, F32(0.0))
    var long_cubic = Keyframes()
    var vals: List[Float32] = [10.0, 20.0, 30.0]
    for i in range(4100):
        long_cubic = long_cubic^.cubic(vals[i % 3], 0.25)
    var long_cid = play_keyframes(long_cstore, n, x, long_cubic).value()
    assert_true(long_cstore.logical_end(long_cid).value() == 1024.0)
    long_cstore.tick_at(1024.0 - 1e-4)
    var trunc_near_end = long_cstore.velocity(n, x).value().v
    assert_true(abs(trunc_near_end) < 0.5, "truncated cubic should approach velocity 0")
    long_cstore.tick_at(1024.0)
    assert_true(long_cstore.get(n, x).value().v == 10.0)
    assert_true(long_cstore.velocity(n, x).value().v == 0.0)
    assert_false(long_cstore.is_animating(n, x))


def test_pixel_scale_eps_snap_and_gesture_helpers_guard_non_finite_and_extremes() raises:
    var store = AnimationStore()
    store.set_pixel_scale(2.5)
    for bad in [_nan(), _inf(), _ninf(), 0.0, -0.0, -3.0]:
        store.set_pixel_scale(bad)
        assert_true(store.pixel_scale() == 2.5, "pixel scale bad")
    store.set_pixel_scale(0.5)
    assert_true(store.pixel_scale() == 1.0)

    var sp = PropClass.Spatial
    assert_true(_eps_eq(sp.eps(_nan()), sp.eps(1.0)))
    assert_true(_eps_eq(sp.eps(_ninf()), sp.eps(1.0)))
    assert_true(_eps_eq(sp.eps(0.0), sp.eps(1.0)))
    assert_true(_eps_eq(sp.eps(_inf()), sp.eps(1e6)))
    assert_true(_eps_eq(sp.eps(F_MAX), sp.eps(1e6)))
    assert_true(sp.eps(2.0).pos == 1.0 / 256.0)

    assert_true(grid(_nan(), 2.0) == 0.0)
    assert_true(grid(_inf(), 2.0) == 0.0)
    assert_true(grid(_ninf(), 2.0) == 0.0)
    var bad_scales: List[Float32] = [0.0, -1.0, _nan(), _inf(), _ninf(), F_MAX]
    for bs in bad_scales:
        assert_true(grid(12.34, bs) == 12.34, "grid scale")
    assert_true(grid(1e38, 1.0) == 1e38)
    assert_true(grid(F_MAX, 2.3e-41) == F_MAX)
    var expected_snap = round_away(Float32(200.3) * (64.0 * 2.0)) / (64.0 * 2.0)
    assert_true(grid(200.3, 2.0).to_bits[DType.uint32]() == expected_snap.to_bits[DType.uint32]())

    var bad_rates: List[Float32] = [0.0, -0.5, 1.0, 1.5, _nan(), _inf(), _ninf()]
    for br in bad_rates:
        assert_true(project(10.0, 1000.0, br) == 10.0, "project rate")
    assert_true(project(10.0, _nan(), DECELERATION_NORMAL) == 10.0)
    assert_true(project(10.0, _inf(), DECELERATION_NORMAL) == 10.0)
    assert_true(project(_nan(), 100.0, DECELERATION_NORMAL) == 0.0)
    assert_true(project(10.0, F_MAX, 0.999999) == 10.0)
    var expected_proj = Float32(10.0) + (Float32(1000.0) / 1000.0) * DECELERATION_NORMAL / (1.0 - DECELERATION_NORMAL)
    assert_true(project(10.0, 1000.0, DECELERATION_NORMAL).to_bits[DType.uint32]() == expected_proj.to_bits[DType.uint32]())

    assert_true(rubber_band(_inf(), 800.0) == 800.0)
    assert_true(rubber_band(_ninf(), 800.0) == -800.0)
    assert_true(rubber_band(_nan(), 800.0) == 0.0)
    assert_true(rubber_band(100.0, 0.0) == 0.0)
    assert_true(rubber_band(100.0, -800.0) == 0.0)
    assert_true(rubber_band(100.0, _nan()) == 0.0)
    assert_true(rubber_band(_inf(), _inf()) == 0.0)
    var bad_cs: List[Float32] = [0.0, -0.5, _nan(), _inf(), _ninf()]
    for bc in bad_cs:
        assert_true(rubber_band_with(100.0, 800.0, bc) == 0.0, "rubber c")
        assert_true(rubber_band_with(_inf(), 800.0, bc) == 0.0, "rubber c inf")
    assert_true(rubber_band_with(100.0, 100.0, 0.55).to_bits[DType.uint32]() == UInt32(0x420DEF7B))
    var huge = rubber_band_with(F_MAX, F_MAX, 10.0)
    assert_true(isfinite(huge) and huge > 0.0 and huge < F_MAX, "huge")


def _eps_eq(a: Eps, b: Eps) -> Bool:
    return a.pos == b.pos and a.vel == b.vel


def test_choreo_and_phase_animator_sanitize_non_finite_delays_and_holds() raises:
    var bads: List[Float32] = [_nan(), _inf(), _ninf()]
    for bad in bads:
        var store = AnimationStore()
        var a = NodeId(30)
        var ch = Choreography()
        var ops = Ops()
        ops.animate(a, prop_OPACITY(), F32(1.0), Anim.INSTANT())
        var s1 = ch.step(Cue.at(bad).not_before(bad), ops^)
        store.set_time(0.5)
        ch.tick(store)
        store.tick()
        assert_true(ch.start_time(s1).value() == 0.5, "non-finite cue start")
        assert_true(ch.is_done(store))
        assert_true(store.get(a, prop_OPACITY()).value().v == 1.0)

    # Negative finite cue offsets remain allowed for overlapping steps.
    var store = AnimationStore()
    var a = NodeId(31)
    var b = NodeId(32)
    _ = store.set(a, prop_OPACITY(), F32(0.0))
    _ = store.set(b, prop_OPACITY(), F32(0.0))
    var ch = Choreography()
    var ops1 = Ops()
    ops1.animate(a, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(0.5)))
    var s1 = ch.step(Cue.now(), ops1^)
    var ops2 = Ops()
    ops2.animate(b, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(0.25)))
    var s2 = ch.step(Cue.arrived(s1).after(-0.25), ops2^)
    store.set_time(0.0)
    ch.tick(store)
    assert_true(ch.start_time(s2).value() == 0.25)

    var holds: List[Float32] = [_nan(), _inf(), _ninf(), -2.0]
    for bad_hold in holds:
        var rstore = AnimationStore()
        var n = NodeId(33)
        var p1 = Ops()
        p1.animate(n, prop_OPACITY(), F32(0.0), Anim.from_curve(Curve.linear(0.25)))
        var p2 = Ops()
        p2.animate(n, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(0.25)))
        var rep = PhaseAnimator().hold(bad_hold).phase(p1^).phase(p2^)
        rstore.set_time(0.0)
        rep.tick(rstore)
        rstore.tick()
        assert_true(rep.current() == 1, "bad hold phase 1")
        rstore.set_time(0.125)
        rep.tick(rstore)
        rstore.tick()
        assert_true(rep.current() == 1, "bad hold 0.125")
        rstore.set_time(0.25)
        rep.tick(rstore)
        rstore.tick()
        assert_true(rep.current() == 0, "bad hold 0.25")


def test_oklab_unpremul_and_cube_overflow_never_emit_nan() raises:
    var bads: List[Float32] = [_nan(), _inf(), _ninf()]
    for bad in bads:
        assert_false(unpremul_oklab_lanes(SIMD[DType.float32, 4](bad, 0.0, 0.0, 1.0)))
        assert_false(unpremul_oklab_lanes(SIMD[DType.float32, 4](0.5, bad, 0.0, 1.0)))
        assert_false(unpremul_oklab_lanes(SIMD[DType.float32, 4](0.5, 0.0, bad, 1.0)))
        var c = Color.from_oklab(V3(0.5, 0.1, -0.1, 0.0), 1.0)
        assert_true(isfinite(c.r) and isfinite(c.g) and isfinite(c.b) and c.a == 1.0)
        assert_true(Color.from_oklab(V3(0.5, 0.0, 0.0, 0.0), bad).a == 0.0)
    assert_false(unpremul_oklab_lanes(SIMD[DType.float32, 4](F_MAX, 0.0, 0.0, 1e-5)))

    var enc_one = srgb_encode(1.0)
    var one = Color.from_oklab(V3(1e20, 0.1, -0.1, 0.0), 1.0)
    assert_true(one == Color.rgba(enc_one, enc_one, enc_one, 1.0))
    assert_true(Color.from_oklab(V3(-1e20, 0.1, -0.1, 0.0), 1.0) == Color.BLACK())
    var lin = oklab_to_linear(F_MAX, F_MAX, -F_MAX)
    for k in range(3):
        assert_true(isfinite(lin[k]))
    var max_color = Color.from_oklab(V3(F_MAX, F_MAX, -F_MAX, 0.0), 0.5)
    assert_true(isfinite(max_color.r) and isfinite(max_color.g) and isfinite(max_color.b) and max_color.a == 0.5)


def test_velocity_tracker_and_rubber_band_clamp_guard_non_finite_and_order() raises:
    var d = Float32(800.0)
    assert_true(rubber_band_clamp(50.0, 100.0, 0.0, d) == 50.0)
    assert_true(rubber_band_clamp(-20.0, 100.0, 0.0, d) == rubber_band(-20.0, d))
    assert_true(rubber_band_clamp(120.0, 100.0, 0.0, d) == 100.0 + rubber_band(20.0, d))
    assert_true(rubber_band_clamp(_nan(), 10.0, 20.0, d) == 10.0)
    assert_true(rubber_band_clamp(_nan(), 20.0, 10.0, d) == 10.0)
    assert_true(rubber_band_clamp(_nan(), _nan(), _nan(), d) == 0.0)
    assert_true(rubber_band_clamp(50.0, _nan(), 100.0, d) == 50.0)
    assert_true(rubber_band_clamp(50.0, 0.0, _nan(), d) == 50.0)
    assert_true(rubber_band_clamp(50.0, _inf(), _inf(), d) == 50.0)
    assert_true(rubber_band_clamp(50.0, _ninf(), _ninf(), d) == 50.0)
    assert_true(rubber_band_clamp(_inf(), 0.0, _inf(), d) == 0.0)
    assert_true(rubber_band_clamp(_ninf(), _ninf(), 100.0, d) == 100.0)
    assert_true(rubber_band_clamp(_nan(), _nan(), 100.0, d) == 100.0)
    assert_true(rubber_band_clamp(_inf(), 0.0, 100.0, d) == 100.0)
    assert_true(rubber_band_clamp(_ninf(), 0.0, 100.0, d) == 0.0)

    var tr = VelocityTracker[F32]()
    tr.add(0.0, F32(0.0))
    tr.add(0.01, F32(10.0))
    tr.add(0.02, F32(20.0))
    assert_true(abs(tr.velocity().v - 1000.0) < 1e-2)
    var bad_samples = List[Tuple[Float64, Float32]]()
    bad_samples.append((_nan64(), Float32(99.0)))
    bad_samples.append((_inf64(), Float32(99.0)))
    bad_samples.append((_ninf64(), Float32(99.0)))
    bad_samples.append((Float64(0.03), _nan()))
    bad_samples.append((Float64(0.03), _inf()))
    bad_samples.append((Float64(0.03), _ninf()))
    for s in bad_samples:
        tr.add(s[0], F32(s[1]))
    assert_true(abs(tr.velocity().v - 1000.0) < 1e-2, "tracker ignores non-finite")
    # Backward timestamp breaks the regression window instead of mixing old samples.
    tr.add(0.005, F32(5.0))
    assert_true(tr.velocity().v == 0.0)
    tr.add(0.015, F32(25.0))
    assert_true(abs(tr.velocity().v - 2000.0) < 1e-2)

    var v2 = VelocityTracker[Vec2]()
    v2.add(0.0, Vec2.ZERO())
    v2.add(0.01, Vec2(1.0, 2.0))
    v2.add(0.02, Vec2(5.0, _nan()))
    var vel = v2.velocity()
    assert_true(abs(vel.x - 100.0) < 1e-2 and abs(vel.y - 200.0) < 1e-2)


def test_loop_track_sanitizes_non_finite_now_and_large_cycle_ratios() raises:
    var track = LoopTrack(LoopSpec.rotation(1.0), 0.0)
    for bad in [_nan64(), _inf64(), _ninf64()]:
        var phase = track.phase(bad)
        assert_true(isfinite(phase) and phase >= 0.0 and phase <= 1.0, "phase bad")
        assert_true(isfinite(track.sample(bad, False)))
        assert_false(track.active(bad))
        assert_false(track.pending_start(bad))

    var rt = track.copy()
    rt.retime(LoopSpec.rotation(2.0), _inf64())
    var after_rt = rt.phase(1.0)
    assert_true(isfinite(after_rt) and after_rt >= 0.0 and after_rt < 1.0)
    var en = track.copy()
    en.enabled(False, _nan64())
    assert_false(en.is_enabled())

    assert_true(LoopTrack(LoopSpec.rotation(1.0), _nan64()).phase(0.25) == 0.25)
    assert_true(LoopTrack.with_times(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)), UInt32(2), _inf64()).phase(0.25) == 0.25)
    assert_true(isfinite(LoopTrack(LoopSpec.rotation(2.2250738585072014e-308), 0.0).phase(1.7976931348623157e308)))
    assert_true(isfinite(LoopTrack(LoopSpec.rotation(1.0), -1.7976931348623157e308).phase(1.7976931348623157e308)))
    assert_true(LoopTrack(LoopSpec.opacity(1.0, 1.7976931348623157e308, 0.0, 1.0), 1.7976931348623157e308).phase(1.7976931348623157e308) == 0.0)

    var fin = LoopTrack.with_times(LoopSpec.slide(1.0, V2(0.0, 0.0), V2(1.0, 0.0)), UInt32(2), 0.0)
    assert_true(fin.phase(_nan64()) == 0.0)
    assert_true(fin.phase(_ninf64()) == 0.0)
    assert_true(fin.phase(_inf64()) == 1.0)


def test_scene_unmount_preserves_post_order_and_handles_deep_active_chains() raises:
    var scene = Scene()
    var box = Rect(0.0, 0.0, 10.0, 10.0)
    scene.insert(NodeId(1), NodeSpec(box), Mount.Initial)
    scene.insert(NodeId(2), NodeSpec(box).with_parent(NodeId(1)), Mount.Initial)
    scene.insert(NodeId(3), NodeSpec(box).with_parent(NodeId(1)), Mount.Initial)
    scene.insert(NodeId(4), NodeSpec(box).with_parent(NodeId(2)), Mount.Initial)
    scene.insert(NodeId(5), NodeSpec(box).with_parent(NodeId(2)), Mount.Initial)
    scene.insert(NodeId(6), NodeSpec(box).with_parent(NodeId(3)), Mount.Initial)
    var gen_before = scene.mutation_gen()
    scene.unmount(NodeId(1))
    assert_true(scene.mutation_gen() == gen_before + 6)
    assert_true(scene.is_empty())
    var out = scene.frame_at(0.0)
    var want: List[UInt64] = [4, 5, 2, 6, 3, 1]
    assert_equal(len(out.exited), len(want))
    for k in range(len(want)):
        assert_true(out.exited[k].v == want[k], "exit order " + String(k))

    comptime DEPTH = 20000
    var deep = Scene()
    var parent = Optional[NodeId]()
    var parent_slot = Optional[UInt32]()
    for i in range(1, DEPTH + 1):
        var id = NodeId(UInt64(i))
        var slot = deep.insert_resting_child(
            id, parent, parent_slot, Rect.ZERO(), 1.0, Corners.all(0.0), Color.TRANSPARENT(),
            Optional[Transition](), False, 0.0,
        )
        parent = Optional[NodeId](id)
        parent_slot = Optional[UInt32](slot)
    deep.unmount(NodeId(1))
    assert_true(deep.is_empty())
    var deep_out = deep.frame_at(0.0)
    # Copy the exit list once: indexing `deep_out.exited` in the loop would copy it per access.
    var ex = deep_out.exited.copy()
    assert_equal(len(ex), DEPTH)
    assert_true(ex[0].v == UInt64(DEPTH))
    assert_true(ex[DEPTH - 1].v == 1)
    for k in range(DEPTH - 1):
        assert_true(ex[k].v == ex[k + 1].v + 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
