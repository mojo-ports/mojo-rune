# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/proportional.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on proportional (CSS-style) reversal, ported from tests/integration/proportional.rs
(13 upstream tests).

A reversed tween runs for the fraction of its duration it had travelled, keeps its position and
never dips or overshoots; multiple flips follow the CSS reversing shortening factor.
Ported as value-only checks: the logical ends, the sampled values, the settle frames, the
completion event and the reduced-motion policy are all kept.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: Rust `Easing::LINEAR` is `Easing.Linear()` and `Easing::EASE_OUT` is
`Easing.ease_out()`; `Option` asserts are `.value()` reads; the `Animated` cases use `Animated[F32]`;
`store.events().contains(..)` is a loop over `event_count()` and `event(i)`; `Anim` equality is
checked field by field (blend and velocity) because `Anim` has no `__eq__`.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.animated import Animated
from rune_motion.curve import Anim, Blend, Curve, Velocity
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.store import AnimationStore, MotionEvent
from rune_motion.tokens import SETTLE
from rune_motion.value import Color, F32, Rect


comptime N = NodeId(42)


def is_inherit(v: Velocity) -> Bool:
    match v:
        case Velocity.Inherit():
            return True
        case _:
            return False


def is_zero(v: Velocity) -> Bool:
    match v:
        case Velocity.Zero():
            return True
        case _:
            return False


def X() -> Prop[F32]:
    return Prop[F32].custom(64, PropClass.Spatial)


def close(got: Float32, want: Float32, tol: Float32, msg: String) raises:
    assert_true(abs(got - want) <= tol, msg + ": got " + String(got) + ", want " + String(want))


def gv(s: AnimationStore, p: Prop[F32]) raises -> Float32:
    return s.get(N, p).value().v


def test_start_from_rest_runs_full_duration() raises:
    var store = AnimationStore()
    _ = store.set(N, prop_SCALE(), F32(1.0))
    var anim = Curve.tween_proportional(0.1, Easing.Linear())
    var id = store.animate(N, prop_SCALE(), F32(0.96), anim^)
    assert_true(abs(store.logical_end(id).value() - 0.1) < 1e-6, "logical end is the full duration")

    store.tick_at(0.05)
    assert_true(store.is_animating(N, prop_SCALE()), "animating")
    close(gv(store, prop_SCALE()), 0.98, 1e-5, "halfway linear")

    store.tick_at(0.099)
    assert_true(store.is_animating(N, prop_SCALE()), "still running before full duration")

    store.tick_at(0.1001)
    assert_true(not store.is_animating(N, prop_SCALE()), "settled at full duration")
    assert_equal(gv(store, prop_SCALE()), 0.96)


def test_linear_mid_flight_reversal_scales_duration_proportionally() raises:
    var store = AnimationStore()
    var anim = Curve.tween_proportional(0.1, Easing.Linear())
    _ = store.set(N, prop_SCALE(), F32(1.0))
    _ = store.animate(N, prop_SCALE(), F32(0.96), anim.copy())

    # 30 ms into a 100 ms linear tween -> 30% traveled (0.988).
    store.tick_at(0.03)
    close(gv(store, prop_SCALE()), 0.988, 1e-5, "30% into press")

    # Reverse back to 1.0: return duration should be 30 ms (ends at t = 0.06).
    var id = store.animate(N, prop_SCALE(), F32(1.0), anim.copy())
    assert_true(abs(store.logical_end(id).value() - 0.06) < 1e-5, "logical end reflects the shortened 30 ms")

    # Position continuous at reversal instant, no velocity dip.
    close(store.sample(N, prop_SCALE()).value().v, 0.988, 1e-5, "continuous at reversal")

    # Halfway back (t = 0.045): exact midpoint 0.994.
    store.tick_at(0.045)
    assert_true(store.is_animating(N, prop_SCALE()), "animating halfway back")
    close(gv(store, prop_SCALE()), 0.994, 1e-5, "halfway back")

    # Still moving just before 60 ms, settled right after 60 ms (far earlier than 130 ms).
    store.tick_at(0.059)
    assert_true(store.is_animating(N, prop_SCALE()), "still moving before 60 ms")
    store.tick_at(0.0601)
    assert_true(not store.is_animating(N, prop_SCALE()), "settled after proportional 30 ms return")
    assert_equal(gv(store, prop_SCALE()), 1.0)


def test_ease_out_mid_flight_reversal_matches_css_reversing_factor_and_is_monotonic() raises:
    var store = AnimationStore()
    var anim = Curve.tween_proportional(0.1, Easing.ease_out())
    _ = store.set(N, prop_SCALE(), F32(1.0))
    _ = store.animate(N, prop_SCALE(), F32(0.96), anim.copy())

    store.tick_at(0.03)
    var p = Easing.ease_out().eval(0.3)
    var x_rev = 1.0 - 0.04 * p
    close(gv(store, prop_SCALE()), x_rev, 1e-5, "eased sample at 30 ms")

    var expected_return_dur = 0.1 * Float64(p)
    var id = store.animate(N, prop_SCALE(), F32(1.0), anim.copy())
    assert_true(abs(store.logical_end(id).value() - (0.03 + expected_return_dur)) < 1e-5, "expected return end")
    assert_true(expected_return_dur < 0.05, "return duration shortened below half")

    # Return is strictly non-decreasing back to 1.0 with no dip below x_rev or overshoot above 1.0.
    var prev = x_rev
    for k in range(1, 21):
        var t = 0.03 + expected_return_dur * (Float64(k) / 20.0)
        store.tick_at(t)
        var cur = gv(store, prop_SCALE())
        assert_true(cur >= prev - 1e-6, "return does not regress")
        assert_true(cur <= 1.0 + 1e-6, "return does not overshoot 1.0")
        prev = cur
    store.tick_at(0.03 + expected_return_dur + 1e-4)
    assert_true(not store.is_animating(N, prop_SCALE()), "settled")
    assert_equal(gv(store, prop_SCALE()), 1.0)


def test_ease_in_late_reversal_never_overshoots_and_ext_preserves_velocity_policy() raises:
    # Curve.tween_proportional uses Velocity.Zero (exact CSS transition: no overshoot past 1.0).
    var css = AnimationStore()
    var anim_css = Curve.tween_proportional(0.1, Easing.ease_in())
    _ = css.set(N, prop_OPACITY(), F32(0.0))
    _ = css.animate(N, prop_OPACITY(), F32(1.0), anim_css.copy())
    css.tick_at(0.095)
    var x_rev = gv(css, prop_OPACITY())
    _ = css.animate(N, prop_OPACITY(), F32(0.0), anim_css.copy())
    for k in range(1, 31):
        css.tick_at(0.095 + 0.1 * (Float64(k) / 30.0))
        var v = gv(css, prop_OPACITY())
        assert_true(v <= x_rev + 1e-6 and v >= 0.0, "CSS proportional does not dip past reversal")

    # Anim.proportional keeps Velocity.Inherit unless .with_velocity(Velocity.Zero()) is chained.
    var ext = Anim.from_curve(Curve.tween(0.1, Easing.ease_in_out())).proportional()
    assert_true(ext.blend == Blend.Proportional, "proportional blend")
    assert_true(is_inherit(ext.velocity), "inherits velocity")
    var zeroed = ext.with_velocity(Velocity.Zero())
    var want = Curve.tween_proportional(0.1, Easing.ease_in_out())
    assert_true(zeroed.blend == want.blend and is_zero(zeroed.velocity), "zero velocity matches CSS tween")

    # C1 continuous velocity turnaround when inheriting velocity on EASE_IN_OUT.
    var inh = AnimationStore()
    _ = inh.set(N, X(), F32(0.0))
    _ = inh.animate(N, X(), F32(100.0), ext.copy())
    inh.set_time(0.05)
    var x0 = inh.sample(N, X()).value().v
    var v0 = inh.sample_velocity(N, X()).value().v
    var id = inh.animate(N, X(), F32(0.0), ext.copy())
    var x1 = inh.sample(N, X()).value().v
    var v1 = inh.sample_velocity(N, X()).value().v
    close(x1, x0, 1e-4, "position continuous")
    close(v1, v0, 1e-2, "velocity continuous with Velocity.Inherit")
    assert_true(abs(inh.logical_end(id).value() - 0.1) < 1e-4, "50% reversal shortens to 50 ms")


def test_multiple_rapid_flips_track_css_reversing_shortening_factor() raises:
    var dur: Float32 = 0.1
    var easings = List[Easing]()
    easings.append(Easing.Linear())
    easings.append(Easing.ease_out())
    easings.append(Easing.ease_in_out())
    for e in range(len(easings)):
        var easing = easings[e].copy()
        var store = AnimationStore()
        var anim = Curve.tween_proportional(dur, easing.copy())
        _ = store.set(N, X(), F32(0.0))
        var id = store.animate(N, X(), F32(1.0), anim.copy())

        # Track W3C CSS Transitions Level 1 reversing shortening factor explicitly.
        var r: Float64 = 1.0
        var t0: Float64 = 0.0
        var cur_dur = Float64(dur)
        var flip_t = List[Float64]()
        var flip_target = List[Float32]()
        flip_t.append(0.03)
        flip_target.append(0.0)
        flip_t.append(0.04)
        flip_target.append(1.0)
        flip_t.append(0.07)
        flip_target.append(0.0)
        flip_t.append(0.08)
        flip_target.append(1.0)
        flip_t.append(0.095)
        flip_target.append(0.0)
        for k in range(len(flip_t)):
            var t = flip_t[k]
            var next_target = flip_target[k]
            store.tick_at(t)
            var u = Float32(min(max((t - t0) / cur_dur, 0.0), 1.0))
            var p = Float64(easing.eval(u))
            var expected_r = min(max(abs(p * r + (1.0 - r)), 0.0), 1.0)
            var expected_dur = Float64(dur) * expected_r

            _ = store.animate(N, X(), F32(next_target), anim.copy())
            var got_end = store.logical_end(id).value()
            assert_true(abs(got_end - (t + expected_dur)) < 2e-5, "flip end matches the CSS shortening factor")
            r = expected_r
            t0 = t
            cur_dur = expected_dur
        store.tick_at(t0 + cur_dur + 1e-4)
        assert_true(not store.is_animating(N, X()), "settled after final flip")
        assert_equal(gv(store, X()), 0.0)


def test_partial_farther_and_same_direction_retargets() raises:
    var anim = Curve.tween_proportional(0.1, Easing.Linear())

    # Partial reversal: hover 1.02 -> press 0.96, at 0.05 release to 1.00.
    var store = AnimationStore()
    _ = store.set(N, prop_SCALE(), F32(1.02))
    var id = store.animate(N, prop_SCALE(), F32(0.96), anim.copy())
    store.tick_at(0.05)
    close(gv(store, prop_SCALE()), 0.99, 1e-5, "halfway")
    _ = store.animate(N, prop_SCALE(), F32(1.0), anim.copy())
    assert_true(abs(store.logical_end(id).value() - (0.05 + 0.1 / 6.0)) < 2e-5, "partial reversal scaled by 1/6")

    # Farther reversal past origin is capped at full duration and resets origin to x.
    var far = AnimationStore()
    _ = far.set(N, X(), F32(0.0))
    var id_far = far.animate(N, X(), F32(1.0), anim.copy())
    far.tick_at(0.03)
    _ = far.animate(N, X(), F32(-2.0), anim.copy())
    assert_true(abs(far.logical_end(id_far).value() - 0.13) < 1e-5, "capped at full duration")
    far.tick_at(0.06)
    _ = far.animate(N, X(), F32(0.3), anim.copy())
    assert_true(abs(far.logical_end(id_far).value() - 0.09) < 2e-5, "fresh origin after farther reversal")

    # Same-direction retarget keeps full duration.
    var same = AnimationStore()
    _ = same.set(N, X(), F32(0.0))
    var id_same = same.animate(N, X(), F32(1.0), anim.copy())
    same.tick_at(0.03)
    _ = same.animate(N, X(), F32(0.6), anim.copy())
    assert_true(abs(same.logical_end(id_same).value() - 0.13) < 1e-5, "same-direction keeps full duration")


def test_overshoot_clamps_to_duration_and_same_timestamp_reversal_is_instant() raises:
    # Overshoot easing reversed while past target clamps return duration to `duration`.
    var over = AnimationStore()
    var anim_over = Curve.tween_proportional(0.1, Easing.overshoot())
    _ = over.set(N, X(), F32(0.0))
    var id_over = over.animate(N, X(), F32(1.0), anim_over.copy())
    over.tick_at(0.05)
    assert_true(gv(over, X()) > 1.0, "expected overshoot above 1.0")
    _ = over.animate(N, X(), F32(0.0), anim_over.copy())
    assert_true(abs(over.logical_end(id_over).value() - 0.15) < 1e-5, "overshoot reversal caps at full duration")

    # Immediate reversal at t = t0 (zero movement yet) settles immediately at origin.
    var imm = AnimationStore()
    var anim = Curve.tween_proportional(0.1, Easing.ease())
    _ = imm.set(N, prop_SCALE(), F32(1.0))
    _ = imm.animate(N, prop_SCALE(), F32(0.96), anim.copy())
    var id_imm = imm.animate(N, prop_SCALE(), F32(1.0), anim.copy().completion(99))
    assert_true(abs(imm.logical_end(id_imm).value()) < 1e-6, "zero-length return")
    imm.tick_at(0.0)
    assert_true(not imm.is_animating(N, prop_SCALE()), "not animating")
    assert_equal(gv(imm, prop_SCALE()), 1.0)
    var completed = False
    for i in range(imm.event_count()):
        var ev = imm.event(i)
        match ev:
            case MotionEvent.Completed(tok, n, p, fin):
                if tok == 99 and n == N and p == prop_SCALE().id and fin:
                    completed = True
            case _:
                pass
    assert_true(completed, "completion event emitted immediately")


def test_zero_negative_and_nan_durations_land_instantly_without_nan() raises:
    var bads = List[Float32]()
    bads.append(0.0)
    bads.append(-0.1)
    bads.append(nan_f32())
    for k in range(len(bads)):
        var bad = bads[k]
        var store = AnimationStore()
        var anim = Curve.tween_proportional(bad, Easing.ease_out())
        _ = store.set(N, prop_SCALE(), F32(1.0))
        _ = store.animate(N, prop_SCALE(), F32(0.5), anim.copy())
        store.tick_at(0.0)
        assert_true(not store.is_animating(N, prop_SCALE()), "duration settles immediately")
        assert_equal(gv(store, prop_SCALE()), 0.5)
        assert_true(store.velocity(N, prop_SCALE()).value().v == store.velocity(N, prop_SCALE()).value().v, "velocity is not NaN")

        # Also when reversing an in-flight tween with a non-positive/NaN proportional tween.
        _ = store.animate(N, prop_SCALE(), F32(1.0), Curve.tween_proportional(0.1, Easing.Linear()))
        store.tick_at(0.03)
        _ = store.animate(N, prop_SCALE(), F32(0.5), anim.copy())
        store.tick_at(0.03)
        assert_true(not store.is_animating(N, prop_SCALE()), "reversing with a bad duration settles immediately")
        assert_equal(gv(store, prop_SCALE()), 0.5)


def nan_f32() -> Float32:
    from std.math import nan
    return nan[DType.float32]()


def test_reduced_motion_policy_is_respected() raises:
    var store = AnimationStore()
    store.set_reduced_motion(True)

    # Spatial / Scale jump immediately under reduced motion.
    _ = store.set(N, prop_SCALE(), F32(1.0))
    _ = store.animate(N, prop_SCALE(), F32(0.96), Curve.tween_proportional(0.1, Easing.ease_out()))
    store.tick_at(0.0)
    assert_true(not store.is_animating(N, prop_SCALE()), "scale jumps")
    assert_equal(gv(store, prop_SCALE()), 0.96)

    # Zero-duration opacity stays instant under reduced motion.
    _ = store.set(N, prop_OPACITY(), F32(0.0))
    _ = store.animate(N, prop_OPACITY(), F32(1.0), Curve.tween_proportional(0.0, Easing.ease_out()))
    store.tick_at(0.0)
    assert_true(not store.is_animating(N, prop_OPACITY()), "zero-duration opacity is instant")
    assert_equal(gv(store, prop_OPACITY()), 1.0)

    # Short opacity tween (< 0.18 s) switches to EASE_IN_OUT and still reverses proportionally.
    _ = store.set(N, prop_OPACITY(), F32(0.0))
    var id = store.animate(N, prop_OPACITY(), F32(1.0), Curve.tween_proportional(0.1, Easing.Linear()))
    store.tick_at(0.05)
    close(gv(store, prop_OPACITY()), 0.5, 1e-4, "reduced opacity uses EASE_IN_OUT")
    _ = store.animate(N, prop_OPACITY(), F32(0.0), Curve.tween_proportional(0.1, Easing.Linear()))
    assert_true(abs(store.logical_end(id).value() - 0.10) < 1e-4, "reduced opacity reversal scales proportionally")
    store.tick_at(0.101)
    assert_true(not store.is_animating(N, prop_OPACITY()), "settled")
    assert_equal(gv(store, prop_OPACITY()), 0.0)

    # Long opacity tween (> 0.18 s) caps at REDUCED_FADE (0.18 s) and reverses proportionally.
    _ = store.set(N, prop_OPACITY(), F32(0.0))
    var id2 = store.animate(N, prop_OPACITY(), F32(1.0), Curve.tween_proportional(0.8, Easing.ease_out()))
    assert_true(abs(store.logical_end(id2).value() - 0.281) < 1e-4, "capped at 0.18 s fade")
    store.tick_at(0.101 + 0.09)
    _ = store.animate(N, prop_OPACITY(), F32(0.0), Curve.tween_proportional(0.8, Easing.ease_out()))
    assert_true(abs(store.logical_end(id2).value() - (0.101 + 0.18)) < 1e-4, "reversed reduced fade scales off the cap")


def test_asymmetric_enter_leave_delayed_pulse_and_unchanged_target_noop() raises:
    # Asymmetric durations: 80 ms press, 160 ms release; reversed at 25% -> 40 ms return.
    var store = AnimationStore()
    var press = Curve.tween_proportional(0.08, Easing.Linear())
    var release = Curve.tween_proportional(0.16, Easing.Linear())
    _ = store.set(N, prop_SCALE(), F32(1.0))
    var id = store.animate(N, prop_SCALE(), F32(0.96), press.copy())

    # Re-declaring the same target while in flight must NOT restart the tween.
    store.tick_at(0.02)
    var epoch = store.epoch(id).value()
    _ = store.animate(N, prop_SCALE(), F32(0.96), press.copy())
    assert_equal(store.epoch(id).value(), epoch)
    assert_true(abs(store.logical_end(id).value() - 0.08) < 1e-6, "unchanged target keeps the end")

    # Reverse on 160 ms release -> 0.25 * 0.16 = 0.04 s (ends at 0.06).
    _ = store.animate(N, prop_SCALE(), F32(1.0), release.copy())
    assert_true(abs(store.logical_end(id).value() - 0.06) < 1e-5, "release reversal ends at 0.06")
    store.tick_at(0.0601)
    assert_true(not store.is_animating(N, prop_SCALE()), "settled")
    assert_equal(gv(store, prop_SCALE()), 1.0)

    # Re-declaring the same target while at rest must NOT wake the track.
    _ = store.animate(N, prop_SCALE(), F32(1.0), release.copy())
    assert_true(not store.is_animating(N, prop_SCALE()), "still at rest")

    # Delayed reversal (as in Live::pulse): scales at the scheduled due time.
    var pulse = AnimationStore()
    var lin = Curve.tween_proportional(0.1, Easing.Linear())
    _ = pulse.set(N, prop_SCALE(), F32(1.0))
    _ = pulse.animate(N, prop_SCALE(), F32(0.96), lin.copy())
    _ = pulse.animate(N, prop_SCALE(), F32(1.0), lin.copy().with_delay(0.03))
    pulse.tick_at(0.045)
    close(gv(pulse, prop_SCALE()), 0.994, 1e-5, "delayed pulse midpoint")
    pulse.tick_at(0.0601)
    assert_true(not pulse.is_animating(N, prop_SCALE()), "delayed pulse settles at 60 ms")
    assert_equal(gv(pulse, prop_SCALE()), 1.0)


def test_multilane_color_and_default_tween_regression() raises:
    # Multi-lane OKLab color reverses synchronously across moving lanes.
    var store = AnimationStore()
    var anim = Curve.tween_proportional(0.1, Easing.Linear())
    var red = Color.hex(0xFF0000)
    var blue = Color.hex(0x0000FF)
    _ = store.set(N, prop_FILL(), red)
    var id = store.animate(N, prop_FILL(), blue, anim.copy())
    store.tick_at(0.03)
    _ = store.animate(N, prop_FILL(), red, anim.copy())
    assert_true(abs(store.logical_end(id).value() - 0.06) < 1e-5, "color reversal ends at 0.06")
    store.tick_at(0.0601)
    assert_true(not store.is_animating(N, prop_FILL()), "settled")
    var settled = store.get(N, prop_FILL()).value()
    close(settled.r, red.r, 1e-3, "red.r")
    close(settled.b, red.b, 1e-3, "red.b")

    # Reversing a default additive Curve.tween with Curve.tween_proportional cancels the stack.
    var mixed = AnimationStore()
    _ = mixed.set(N, X(), F32(0.0))
    _ = mixed.animate(N, X(), F32(1.0), Anim.from_curve(Curve.tween(0.1, Easing.Linear())))
    mixed.tick_at(0.03)
    var id_mix = mixed.animate(N, X(), F32(0.0), anim.copy())
    assert_true(abs(mixed.logical_end(id_mix).value() - 0.06) < 1e-5, "mixed reversal ends at 0.06")
    mixed.tick_at(0.0601)
    assert_true(not mixed.is_animating(N, X()), "mixed settled")
    assert_equal(gv(mixed, X()), 0.0)

    # Default Curve.tween remains untouched (additive, full duration).
    var def_store = AnimationStore()
    _ = def_store.set(N, X(), F32(0.0))
    _ = def_store.animate(N, X(), F32(1.0), Anim.from_curve(Curve.tween(0.1, Easing.Linear())))
    def_store.tick_at(0.03)
    var id_def = def_store.animate(N, X(), F32(0.0), Anim.from_curve(Curve.tween(0.1, Easing.Linear())))
    assert_true(abs(def_store.logical_end(id_def).value() - 0.13) < 1e-5, "additive keeps full duration")
    def_store.tick_at(0.07)
    assert_true(def_store.is_animating(N, X()), "default Curve.tween stays full-duration additive")


def test_animated_value_and_retarget_match_store() raises:
    var anim = Curve.tween_proportional(0.1, Easing.ease_out())
    var a = Animated[F32](F32(1.0))
    var store = AnimationStore()
    _ = store.set(N, prop_SCALE(), F32(1.0))

    a.animate_to(F32(0.96), anim.copy(), 0.0)
    _ = store.animate(N, prop_SCALE(), F32(0.96), anim.copy())

    # Unchanged target is a no-op on Animated too.
    a.animate_to(F32(0.96), anim.copy(), 0.02)
    assert_true(abs(a.settle_time() - 0.1) < 1e-6, "settle time unchanged")

    # Reverse at 30 ms using `retarget` (preserves Blend.Proportional + Velocity.Zero).
    a.retarget(F32(1.0), 0.03)
    store.set_time(0.03)
    _ = store.animate(N, prop_SCALE(), F32(1.0), anim.copy())

    # Flip again at 45 ms using `retarget`.
    a.retarget(F32(0.96), 0.045)
    store.set_time(0.045)
    _ = store.animate(N, prop_SCALE(), F32(0.96), anim.copy())

    for k in range(21):
        var t = 0.045 + Float64(k) * 0.005
        store.set_time(t)
        close(a.sample(t).v, store.sample(N, prop_SCALE()).value().v, 1e-5, "Animated vs Store")
    assert_true(a.is_settled(a.settle_time() + 1e-5), "animated settled")
    assert_equal(a.sample(a.settle_time() + 1e-5).v, 0.96)


def test_scene_and_non_tween_blend_proportional_behave_cleanly() raises:
    var scene = Scene()
    scene.insert(N, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    var anim = Curve.tween_proportional(0.1, Easing.Linear())
    scene.animate(N, prop_SCALE(), F32(0.5), anim.copy())
    _ = scene.frame_at(0.03)
    close(scene.get(N, prop_SCALE()).value().v, 0.85, 1e-5, "scene scale 30%")
    scene.animate(N, prop_SCALE(), F32(1.0), anim.copy())
    _ = scene.frame_at(0.045)
    close(scene.get(N, prop_SCALE()).value().v, 0.925, 1e-5, "scene scale halfway back")
    var out = scene.frame_at(0.061)
    assert_true(not out.animating, "scene settled after shortened 30 ms return")
    assert_equal(scene.get(N, prop_SCALE()).value().v, 1.0)

    # Blend.Proportional on a Spring merges cleanly like Blend.Merge.
    var a = AnimationStore()
    var b = AnimationStore()
    _ = a.set(N, X(), F32(0.0))
    _ = b.set(N, X(), F32(0.0))
    _ = a.animate(N, X(), F32(100.0), Anim.from_spring(SETTLE()).proportional())
    _ = b.animate(N, X(), F32(100.0), Anim.from_spring(SETTLE()).merge())
    a.tick_at(0.05)
    b.tick_at(0.05)
    _ = a.animate(N, X(), F32(0.0), Anim.from_spring(SETTLE()).proportional())
    _ = b.animate(N, X(), F32(0.0), Anim.from_spring(SETTLE()).merge())
    a.tick_at(0.09)
    b.tick_at(0.09)
    assert_equal(gv(a, X()), gv(b, X()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
