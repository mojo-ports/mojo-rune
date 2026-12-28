# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/rest_within.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on per-animation settle thresholds (`rest_within`), ported from
tests/integration/rest_within.rs (15 upstream tests).

A position-only threshold settles a spring or decay as soon as it is inside the threshold, at the
exact target with zero velocity, without altering the in-flight trajectory.
Ported as value-only checks: every upstream assertion (frame counts, bit-level trajectory equality,
snap values, events, decay rest points, Animated and Scene agreement) is kept.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `Spring::rest_within(x)` is `Anim.from_spring(s).with_rest_within(x)` and
`Curve::Decay(d).rest_within(x)` is `Anim.from_curve(Curve.Decay(d)).with_rest_within(x)`; the Rust
`Option` fields are `Optional` reads; trajectories are compared bit for bit with `to_bits`;
`events()` is a loop over `event_count()` and `event(i)`; the Rust `f32::MAX` is `max_f32()` and
`Anim` equality against a plain spring is checked on its curve and `rest_within` fields.
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import ceil, exp, inf, nan
from rune_motion.animated import Animated
from rune_motion.curve import Anim, Curve, Decay
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore, MotionEvent
from rune_motion.value import F32, Rect, Vec2


comptime DT: Float64 = 1.0 / 120.0


def max_f32() -> Float32:
    return 3.4028234663852886e38


def is_spring_anim(a: Anim, s: Spring) -> Bool:
    match a.curve:
        case Curve.Spring(x):
            return x == s
        case _:
            return False


def run_offset_slide(scale: Float32, anim: Anim) raises -> Tuple[Int, List[Float32], Vec2, Vec2]:
    var store = AnimationStore()
    store.set_pixel_scale(scale)
    var node = NodeId(1)
    _ = store.set(node, prop_OFFSET(), Vec2(-390.0, 0.0))
    store.tick_at(0.0)
    _ = store.animate_with_velocity(node, prop_OFFSET(), Vec2(0.0, 0.0), Vec2(0.0, 0.0), anim.copy())

    var samples = List[Float32]()
    var frames = 0
    while frames < 360:
        frames += 1
        store.tick_at(Float64(frames) * DT)
        samples.append(store.get(node, prop_OFFSET()).value().x)
        if not store.is_animating(node, prop_OFFSET()):
            break
    var final_pos = store.get(node, prop_OFFSET()).value()
    var final_vel = store.velocity(node, prop_OFFSET()).value()
    return (frames, samples^, final_pos, final_vel)


def bits_equal(a: Float32, b: Float32) -> Bool:
    return a.to_bits[DType.uint32]() == b.to_bits[DType.uint32]()


def last_outside(samples: List[Float32], threshold: Float32, centre: Float32) -> Int:
    var k = len(samples) - 1
    while k >= 0:
        if abs(samples[k] - centre) >= threshold:
            return k + 1
        k -= 1
    return -1


def test_anim_defaults_leave_rest_within_none_and_sanitize_invalid_values() raises:
    assert_true(not Anim.INSTANT().rest_within, "INSTANT has no threshold")
    assert_true(not Anim.from_spring(SMOOTH_SPRING()).rest_within, "spring has no threshold")
    assert_true(not Curve.tween_proportional(0.2, Easing.ease_out()).rest_within, "proportional has no threshold")

    var spring = Spring(0.3, 0.0)
    var custom = Anim.from_spring(spring).with_rest_within(0.25)
    assert_true(Bool(custom.rest_within) and custom.rest_within.value() == 0.25, "custom threshold")
    assert_true(is_spring_anim(custom, spring), "curve is the spring")

    var bads = List[Float32]()
    bads.append(0.0)
    bads.append(-0.0)
    bads.append(-1.0)
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    for k in range(len(bads)):
        var cleared = custom.copy().with_rest_within(bads[k])
        assert_true(not cleared.rest_within, "invalid threshold clears")
        assert_true(is_spring_anim(cleared, spring), "cleared equals the plain spring")


def SMOOTH_SPRING() -> Spring:
    from rune_motion.tokens import SMOOTH
    return SMOOTH()


def test_coarser_threshold_settles_earlier_at_exact_target_with_zero_velocity() raises:
    var spring = Spring(0.3, 0.0)
    var scale: Float32 = 2.0
    var half_px = 0.5 / scale

    var d = run_offset_slide(scale, Anim.from_spring(spring))
    var default_frames = d[0]
    var default_samples = d[1].copy()
    var def_pos = d[2]
    var def_vel = d[3]
    var c = run_offset_slide(scale, Anim.from_spring(spring).with_rest_within(half_px))
    var custom_frames = c[0]
    var custom_samples = c[1].copy()
    var cur_pos = c[2]
    var cur_vel = c[3]

    # Default PropClass.Spatial and Spring.settling_duration_from keep their coupled
    # (pos, 10 * pos) thresholds unchanged (~0.714 s, 86 frames at 120 Hz).
    var expected_default = Int(ceil(Float64(spring.settling_duration_from(-390.0, 0.0, 0.0, PropClass.Spatial.eps(scale).pos)) / DT))
    var coupled_custom = Int(ceil(Float64(spring.settling_duration_from(-390.0, 0.0, 0.0, half_px)) / DT))
    assert_equal(default_frames, expected_default)
    # Position-only rest_within settles without the quarter-pixel speed tail.
    assert_true(custom_frames < coupled_custom, "position-only rest_within settles earlier than speed-coupled")
    var lo = last_outside(custom_samples, half_px, 0.0)
    assert_true(lo >= 0, "slide starts well outside half_px")
    assert_true(custom_frames - (lo) <= 2, "settles within 2 frames of the last frame >= 0.5 device px")
    assert_true(default_frames - custom_frames >= 20, "expected >= 20 fewer 120 Hz frames")

    # Trajectory before the settle frame is bit-for-bit identical to default.
    for i in range(custom_frames - 1):
        assert_true(bits_equal(custom_samples[i], default_samples[i]), "custom threshold must not alter in-flight curve")

    # Both snap cleanly to exact (target, 0) with no residual offset or velocity.
    assert_true(def_pos == Vec2(0.0, 0.0), "default snaps to target")
    assert_true(def_vel == Vec2(0.0, 0.0), "default has no velocity")
    assert_true(cur_pos == Vec2(0.0, 0.0), "custom snaps to target")
    assert_true(cur_vel == Vec2(0.0, 0.0), "custom has no velocity")


def test_invalid_thresholds_including_direct_field_writes_match_default() raises:
    var spring = Spring(0.3, 0.0)
    var d = run_offset_slide(2.0, Anim.from_spring(spring))
    var default_frames = d[0]
    var default_samples = d[1].copy()

    var bads = List[Float32]()
    bads.append(0.0)
    bads.append(-0.0)
    bads.append(-0.5)
    bads.append(nan[DType.float32]())
    bads.append(inf[DType.float32]())
    bads.append(-inf[DType.float32]())
    for k in range(len(bads)):
        var bad = bads[k]
        var via_builder = Anim.from_spring(spring).with_rest_within(bad)
        var b = run_offset_slide(2.0, via_builder)
        assert_equal(b[0], default_frames, "builder matches default")
        assert_equal(len(b[1]), len(default_samples))
        for i in range(len(default_samples)):
            assert_true(bits_equal(b[1][i], default_samples[i]), "builder trajectory matches default")
        assert_true(b[2] == Vec2(0.0, 0.0) and b[3] == Vec2(0.0, 0.0), "builder snaps")

        var direct = Anim.from_spring(spring)
        direct.rest_within = Optional[Float32](bad)
        var dd = run_offset_slide(2.0, direct)
        assert_equal(dd[0], default_frames, "direct field matches default")
        assert_equal(len(dd[1]), len(default_samples))
        for i in range(len(default_samples)):
            assert_true(bits_equal(dd[1][i], default_samples[i]), "direct trajectory matches default")
        assert_true(dd[2] == Vec2(0.0, 0.0) and dd[3] == Vec2(0.0, 0.0), "direct snaps")


def test_tighter_threshold_settles_later_than_default() raises:
    var spring = Spring(0.3, 0.0)
    var d = run_offset_slide(2.0, Anim.from_spring(spring))
    var t = run_offset_slide(2.0, Anim.from_spring(spring).with_rest_within(1e-4))
    assert_true(t[0] > d[0], "tight threshold settles later than the default")
    assert_true(t[2] == Vec2(0.0, 0.0) and t[3] == Vec2(0.0, 0.0), "tight snaps to rest")


def test_already_within_threshold_snaps_on_first_tick_and_emits_events() raises:
    var store = AnimationStore()
    var node = NodeId(7)
    _ = store.set(node, prop_OFFSET(), Vec2(-0.1, 0.0))
    store.tick_at(0.0)
    var anim = Anim.from_spring(Spring(0.3, 0.0)).with_rest_within(0.25).completion(42)
    _ = store.animate(node, prop_OFFSET(), Vec2(0.0, 0.0), anim^)

    # Even between ticks, sampling sees exact (target, 0).
    assert_true(store.sample(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "sample is exact")
    assert_true(store.sample_velocity(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "sample velocity is zero")

    store.tick_at(0.0)
    assert_true(not store.running(), "nothing running")
    assert_true(not store.is_animating(node, prop_OFFSET()), "not animating")
    assert_true(store.get(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "exact target")
    assert_true(store.velocity(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "zero velocity")
    var settled = False
    var completed = False
    for i in range(store.event_count()):
        var ev = store.event(i)
        match ev:
            case MotionEvent.Settled(_, n, p):
                if n == node and p == prop_OFFSET().id:
                    settled = True
            case MotionEvent.Completed(tok, n, p, fin):
                if tok == 42 and n == node and p == prop_OFFSET().id and fin:
                    completed = True
    assert_true(settled, "settled event")
    assert_true(completed, "completed event with token 42")


def test_extreme_f32_max_threshold_does_not_overflow_velocity_or_produce_nan() raises:
    var springs = List[Spring]()
    springs.append(Spring(0.3, 0.0))
    springs.append(Spring(0.3, 0.3))
    springs.append(Spring(0.3, -0.3))
    for k in range(len(springs)):
        var r = run_offset_slide(2.0, Anim.from_spring(springs[k]).with_rest_within(max_f32()))
        assert_equal(r[0], 1, "f32::MAX threshold settles immediately")
        assert_true(r[2] == Vec2(0.0, 0.0), "pos zero")
        assert_true(r[3] == Vec2(0.0, 0.0), "vel zero")


def test_underdamped_overdamped_and_decay_honor_rest_within() raises:
    var springs = List[Spring]()
    springs.append(Spring(0.3, 0.25))
    springs.append(Spring(0.3, -0.3))
    for k in range(len(springs)):
        var spring = springs[k]
        var d = run_offset_slide(2.0, Anim.from_spring(spring))
        var cu = run_offset_slide(2.0, Anim.from_spring(spring).with_rest_within(0.5))
        assert_true(cu[0] < d[0], "custom settles earlier than default")
        assert_true(cu[2] == Vec2(0.0, 0.0) and cu[3] == Vec2(0.0, 0.0), "snaps")

    # Decay: a step on blur from velocity 200.
    var def_r = step_decay(Anim.from_curve(Curve.Decay(Decay.IOS_FAST())))
    var cus_r = step_decay(Anim.from_curve(Curve.Decay(Decay.IOS_FAST())).with_rest_within(0.5))
    assert_true(cus_r[0] < def_r[0], "decay custom settles earlier")
    assert_true(cus_r[1] == def_r[1], "decay lands on exact projected rest point")
    assert_true(def_r[2] == 0.0, "default velocity zero")
    assert_true(cus_r[2] == 0.0, "custom velocity zero")


def step_decay(var anim: Anim) raises -> Tuple[Int, Float32, Float32]:
    var s = AnimationStore()
    s.set_pixel_scale(2.0)
    var n = NodeId(9)
    _ = s.set(n, prop_BLUR(), F32(0.0))
    s.tick_at(0.0)
    _ = s.animate_with_velocity(n, prop_BLUR(), F32(0.0), F32(200.0), anim^)
    var f = 0
    while f < 1000:
        f += 1
        s.tick_at(Float64(f) * DT)
        if not s.is_animating(n, prop_BLUR()):
            break
    return (f, s.get(n, prop_BLUR()).value().v, s.velocity(n, prop_BLUR()).value().v)


def test_delayed_animation_preserves_rest_within_when_due() raises:
    var spring = Spring(0.3, 0.0)
    var d = run_delayed(Anim.from_spring(spring))
    var cu = run_delayed(Anim.from_spring(spring).with_rest_within(0.25))
    assert_true(d[0] - cu[0] >= 20, "delayed custom beats default")
    assert_true(cu[1] == Vec2(0.0, 0.0) and cu[2] == Vec2(0.0, 0.0), "delayed custom snaps")


def run_delayed(anim: Anim) raises -> Tuple[Int, Vec2, Vec2]:
    var s = AnimationStore()
    s.set_pixel_scale(2.0)
    var n = NodeId(3)
    _ = s.set(n, prop_OFFSET(), Vec2(-390.0, 0.0))
    s.tick_at(0.0)
    _ = s.animate(n, prop_OFFSET(), Vec2(0.0, 0.0), anim.with_delay(0.1))
    var f = 0
    while f < 360:
        f += 1
        s.tick_at(Float64(f) * DT)
        if not s.is_animating(n, prop_OFFSET()):
            break
    return (f, s.get(n, prop_OFFSET()).value(), s.velocity(n, prop_OFFSET()).value())


def test_delayed_default_animation_still_uses_updated_pixel_scale() raises:
    var s = AnimationStore()
    s.set_pixel_scale(1.0)
    var n = NodeId(4)
    _ = s.set(n, prop_OFFSET(), Vec2(-100.0, 0.0))
    s.tick_at(0.0)
    # Exact binary fraction so `delay as f64` equals `0.0625` bit-for-bit.
    var delay: Float32 = 0.0625
    var delay_f64: Float64 = 0.0625
    _ = s.animate(n, prop_OFFSET(), Vec2(0.0, 0.0), Anim.from_spring(Spring(0.3, 0.0)).with_delay(delay))
    s.set_pixel_scale(4.0)
    s.tick_at(delay_f64)

    var ref_store = AnimationStore()
    ref_store.set_pixel_scale(4.0)
    _ = ref_store.set(n, prop_OFFSET(), Vec2(-100.0, 0.0))
    ref_store.tick_at(delay_f64)
    _ = ref_store.animate(n, prop_OFFSET(), Vec2(0.0, 0.0), Anim.from_spring(Spring(0.3, 0.0)))
    ref_store.tick_at(delay_f64)

    var f = 0
    while f < 300 and (s.is_animating(n, prop_OFFSET()) or ref_store.is_animating(n, prop_OFFSET())):
        f += 1
        var t = delay_f64 + Float64(f) * DT
        s.tick_at(t)
        ref_store.tick_at(t)
        assert_equal(s.is_animating(n, prop_OFFSET()), ref_store.is_animating(n, prop_OFFSET()))


def test_animated_value_honors_and_retargets_with_rest_within() raises:
    var spring = Spring(0.3, 0.0)
    var def_a = Animated[F32](F32(-390.0)).with_class(PropClass.Spatial)
    var cus_a = Animated[F32](F32(-390.0)).with_class(PropClass.Spatial)
    def_a.animate_to(F32(0.0), Anim.from_spring(spring), 0.0)
    cus_a.animate_to(F32(0.0), Anim.from_spring(spring).with_rest_within(0.25), 0.0)
    assert_true(cus_a.settle_time() < def_a.settle_time() - 0.15, "custom settles earlier")
    var t_done = cus_a.settle_time()
    assert_true(cus_a.is_settled(t_done), "settled at its settle time")
    assert_true(cus_a.sample(t_done).v == 0.0, "exact target")
    assert_true(cus_a.velocity(t_done).v == 0.0, "zero velocity")

    # Retarget keeps the custom threshold.
    def_a.retarget(F32(390.0), 0.1)
    cus_a.retarget(F32(390.0), 0.1)
    assert_true(cus_a.settle_time() < def_a.settle_time() - 0.15, "retarget keeps the threshold")


def run_scene(var anim: LayoutAnim) raises -> Int:
    var scene = Scene()
    scene.set_pixel_scale(2.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 100.0, 40.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.set_frame(id, Rect(390.0, 0.0, 100.0, 40.0), anim)
    var f = 0
    while f < 360:
        f += 1
        _ = scene.frame_at(Float64(f) * DT)
        if not scene.store.is_animating(id, prop_FRAME()):
            break
    assert_true(scene.get(id, prop_FRAME()).value() == Rect(390.0, 0.0, 100.0, 40.0), "lands on the frame")
    return f


def test_scene_layout_anim_honors_rest_within() raises:
    var spring = Spring(0.3, 0.0)
    var def_f = run_scene(LayoutAnim.from_spring(spring))
    var cus_f = run_scene(LayoutAnim.new(Anim.from_spring(spring).with_rest_within(0.25)))
    assert_true(def_f - cus_f >= 20, "layout custom beats default")


def test_underdamped_rest_within_does_not_snap_early_on_zero_crossing_or_overshoot() raises:
    var spring = Spring(0.3, 0.3)
    var pos_eps: Float32 = 0.5
    var r = run_offset_slide(2.0, Anim.from_spring(spring).with_rest_within(pos_eps))
    var frames = r[0]
    var samples = r[1].copy()

    # Must cross x = 0 at high speed and reach a large positive overshoot rather than snapping.
    var max_overshoot: Float32 = 0.0
    for x in samples:
        if x > max_overshoot:
            max_overshoot = x
    assert_true(max_overshoot > 10.0, "bouncy spring must not snap at the first zero crossing")
    assert_true(r[2] == Vec2(0.0, 0.0) and r[3] == Vec2(0.0, 0.0), "final snap")

    # Once settled, the remaining analytical trajectory stays within `pos_eps`.
    var settle_t = Float64(frames) * DT
    for i in range(200):
        var t = Float32(settle_t + Float64(i) * 0.002)
        var x = spring.sample(-390.0, 0.0, 0.0, t)[0]
        assert_true(abs(x) <= pos_eps + 1e-4, "future offset stays within rest_within")

    # Starting directly at the target with high velocity must also wait for the envelope.
    var store = AnimationStore()
    var node = NodeId(21)
    _ = store.set(node, prop_OFFSET(), Vec2(0.0, 0.0))
    store.tick_at(0.0)
    _ = store.animate_with_velocity(
        node, prop_OFFSET(), Vec2(0.0, 0.0), Vec2(500.0, 0.0), Anim.from_spring(spring).with_rest_within(pos_eps)
    )
    var peak: Float32 = 0.0
    var impulse_frames = 0
    while impulse_frames < 360:
        impulse_frames += 1
        store.tick_at(Float64(impulse_frames) * DT)
        var ax = abs(store.get(node, prop_OFFSET()).value().x)
        if ax > peak:
            peak = ax
        if not store.is_animating(node, prop_OFFSET()):
            break
    assert_true(peak > 5.0, "zero-offset high-velocity impulse must not snap at t=0")
    assert_true(impulse_frames > 10, "impulse runs until the envelope decays")
    assert_true(store.get(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "exact target at the end")
    assert_true(store.velocity(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "zero velocity at the end")


def test_critical_and_overdamped_launched_past_target_wait_for_peak_and_tail() raises:
    var pos_eps: Float32 = 0.5
    var springs = List[Spring]()
    springs.append(Spring(0.3, 0.0))
    springs.append(Spring(0.3, -0.3))
    var v0s = List[Float32]()
    v0s.append(1000.0)
    v0s.append(2000.0)
    for k in range(len(springs)):
        var spring = springs[k]
        var v0 = v0s[k]
        var store = AnimationStore()
        var node = NodeId(22)
        _ = store.set(node, prop_OFFSET(), Vec2(-10.0, 0.0))
        store.tick_at(0.0)
        _ = store.animate_with_velocity(
            node, prop_OFFSET(), Vec2(0.0, 0.0), Vec2(v0, 0.0), Anim.from_spring(spring).with_rest_within(pos_eps)
        )

        var samples = List[Float32]()
        var frames = 0
        while frames < 360:
            frames += 1
            store.tick_at(Float64(frames) * DT)
            samples.append(store.get(node, prop_OFFSET()).value().x)
            if not store.is_animating(node, prop_OFFSET()):
                break

        var max_overshoot: Float32 = 0.0
        for x in samples:
            if x > max_overshoot:
                max_overshoot = x
        assert_true(max_overshoot > 5.0, "launched past target must cross 0 and overshoot")
        var lo = last_outside(samples, pos_eps, 0.0)
        assert_true(lo >= 0, "overshoot exceeds pos_eps")
        assert_true(frames - lo <= 2, "settles promptly once the tail enters pos_eps")
        var settle_t = Float64(frames) * DT
        for i in range(100):
            var t = Float32(settle_t + Float64(i) * 0.005)
            var x = spring.sample(-10.0, v0, 0.0, t)[0]
            assert_true(abs(x) <= pos_eps + 1e-4, "stays within rest_within after settle")
        assert_true(store.get(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "exact target")
        assert_true(store.velocity(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "zero velocity")


def test_overdamped_already_within_threshold_snaps_immediately() raises:
    var bounces = List[Float32]()
    bounces.append(-0.01)
    bounces.append(-0.3)
    for k in range(len(bounces)):
        var store = AnimationStore()
        var node = NodeId(23)
        _ = store.set(node, prop_OFFSET(), Vec2(-0.1, 0.0))
        store.tick_at(0.0)
        _ = store.animate_with_velocity(
            node,
            prop_OFFSET(),
            Vec2(0.0, 0.0),
            Vec2(0.0, 0.0),
            Anim.from_spring(Spring(0.3, bounces[k])).with_rest_within(0.25),
        )
        store.tick_at(0.0)
        assert_true(not store.is_animating(node, prop_OFFSET()), "settles at t=0")
        assert_true(store.get(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "exact target")
        assert_true(store.velocity(node, prop_OFFSET()).value() == Vec2(0.0, 0.0), "zero velocity")


def test_decay_rest_within_settles_at_position_threshold() raises:
    var decay = Decay.IOS_FAST()
    var pos_eps: Float32 = 0.5
    var store = AnimationStore()
    var node = NodeId(24)
    _ = store.set(node, prop_BLUR(), F32(0.0))
    store.tick_at(0.0)
    _ = store.animate_with_velocity(
        node, prop_BLUR(), F32(0.0), F32(200.0), Anim.from_curve(Curve.Decay(decay)).with_rest_within(pos_eps)
    )

    var samples = List[Float32]()
    var frames = 0
    while frames < 360:
        frames += 1
        store.tick_at(Float64(frames) * DT)
        samples.append(store.get(node, prop_BLUR()).value().v)
        if not store.is_animating(node, prop_BLUR()):
            break
    var rest_x = store.get(node, prop_BLUR()).value().v
    var expected_rest = 200.0 / decay.rate
    assert_true(abs(rest_x - expected_rest) < 1e-3, "decay rests at the projected point")
    assert_true(store.velocity(node, prop_BLUR()).value().v == 0.0, "decay velocity zero")

    var k = len(samples) - 1
    var lo = -1
    while k >= 0:
        if abs(samples[k] - rest_x) >= pos_eps:
            lo = k + 1
            break
        k -= 1
    assert_true(lo >= 0, "decay starts outside pos_eps")
    assert_true(frames - lo <= 2, "decay settles within 2 frames of pos_eps")
    var analytic_rem = (200.0 / decay.rate) * exp(-decay.rate * Float32(frames) * Float32(DT))
    assert_true(analytic_rem <= pos_eps + 1e-4, "remaining decay offset is within pos_eps")

    # Already within pos_eps (|a| = 2 / 10.05 is about 0.199 < 0.5) and f32::MAX settle immediately.
    var v0s = List[Float32]()
    v0s.append(2.0)
    v0s.append(200.0)
    var epss = List[Float32]()
    epss.append(pos_eps)
    epss.append(max_f32())
    for j in range(len(v0s)):
        var v0 = v0s[j]
        var eps = epss[j]
        var s = AnimationStore()
        _ = s.set(node, prop_BLUR(), F32(0.0))
        s.tick_at(0.0)
        _ = s.animate_with_velocity(node, prop_BLUR(), F32(0.0), F32(v0), Anim.from_curve(Curve.Decay(decay)).with_rest_within(eps))
        s.tick_at(0.0)
        assert_true(not s.is_animating(node, prop_BLUR()), "settles at t=0")
        assert_true(s.velocity(node, prop_BLUR()).value().v == 0.0, "zero velocity")
        assert_true(abs(s.get(node, prop_BLUR()).value().v - v0 / decay.rate) < 1e-4, "lands on the projected point")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
