# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on AnimationStore, ported from tests/integration/store.rs (26 upstream tests).

Ported as value-only checks: the upstream assertions on floats, events, settle times and
C1 continuity are kept. Not ported by name (with reason in each test's note):
  none. Every upstream test has a counterpart below.
Adaptation notes: Rust `Option` asserts are `.value().v` reads; Rust `Prop::custom` ids are
kept (64, 65, 66); `Rect` is built from left/top/right/bottom via `Rect.new(x, y, w, h)`.
The RNG is the same 64-bit LCG as upstream and relies on UInt64 wrapping multiplication.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim, Curve, Decay
from rune_motion.easing import Easing
from rune_motion.gesture import rubber_band_clamp
from rune_motion.keyframes import Keyframes
from rune_motion.play_keyframes import play_keyframes
from rune_motion.props import *
from rune_motion.spring import Spring
from rune_motion.store import *
from rune_motion.tokens import SETTLE, SNAP, GLIDE, DRIFT, REFLOW
from rune_motion.value import Color, Rect, Vec2, F32


comptime N = NodeId(7)


def xprop() -> Prop[F32]:
    return Prop[F32].custom(64, PropClass.Spatial)


def xprop_other() -> Prop[F32]:
    return Prop[F32].custom(65, PropClass.Other)


def xprop_other2() -> Prop[F32]:
    return Prop[F32].custom(66, PropClass.Other)


def sp(s: Spring) -> Anim:
    return Anim.from_spring(s)


def gv(s: AnimationStore, n: NodeId, p: Prop[F32]) raises -> Float32:
    return s.get(n, p).value().v


def state(s: AnimationStore) raises -> Tuple[Float32, Float32]:
    return (s.sample(N, xprop()).value().v, s.sample_velocity(N, xprop()).value().v)


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> Float32:
        self.s = self.s * 6364136223846793005 + 1442695040888963407
        return Float32(UInt64(self.s >> 40)) / Float32(1 << 24)

    def range(mut self, a: Float32, b: Float32) -> Float32:
        return a + (b - a) * self.next()


def lrtb(l: Float32, t: Float32, r: Float32, b: Float32) -> Rect:
    return Rect.new(l, t, r - l, b - t)


def clamped(lo: Float32, hi: Float32, decay: Decay) -> Release:
    return release_decay_clamped[F32](decay, F32(lo), F32(hi), GLIDE())


def completions(s: AnimationStore) -> List[Tuple[UInt64, Bool]]:
    var out = List[Tuple[UInt64, Bool]]()
    for i in range(s.event_count()):
        match s.event(i):
            case MotionEvent.Completed(tok, _, _, fin):
                out.append((tok, fin))
            case MotionEvent.Settled(_, _, _):
                pass
    return out^


def fling(x: Float32, v: Float32, how: Release, until: Float64) raises -> Tuple[List[Float32], AnimationStore]:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(x))
    _ = s.release(N, xprop(), F32(v), how)
    var seen = List[Float32]()
    var k = 1
    while Float64(k) / 120.0 <= until:
        s.tick_at(Float64(k) / 120.0)
        seen.append(gv(s, N, xprop()))
        k += 1
    return (seen^, s^)


def find_settle_time(mut store: AnimationStore, prop: Prop[F32], start: Float64) raises -> Float64:
    var t = start
    for _ in range(4000):
        t += 0.002
        store.tick_at(t)
        if not store.is_animating(N, prop):
            return t
    raise Error("track did not settle within 8 s")


def run_additive_vs_merged(
    prop: Prop[F32], pixel_scale: Float32, retargets: Int, amplitude: Float32
) raises -> Tuple[AnimationStore, AnimationStore, Float64]:
    var spring = Spring(0.4, 0.0)
    var added = AnimationStore()
    added.set_pixel_scale(pixel_scale)
    _ = added.set(N, prop, F32(0.0))
    var t = 0.0
    for i in range(1, retargets + 1):
        t = Float64(i) * 0.01
        added.set_time(t)
        var target = amplitude if i % 2 == 1 else amplitude * 0.5
        target += Float32(i) * (amplitude * 0.05)
        _ = added.animate(N, prop, F32(target), Anim.from_spring(spring).additive())
    var x = added.sample(N, prop).value().v
    var v = added.sample_velocity(N, prop).value().v
    var target = added.target(N, prop).value().v

    var merged = AnimationStore()
    merged.set_pixel_scale(pixel_scale)
    merged.set_time(t)
    _ = merged.set(N, prop, F32(x))
    _ = merged.animate_with_velocity(N, prop, F32(target), F32(v), Anim.from_spring(spring).merge())
    return (added^, merged^, t)


def test_randomized_retargets_are_c1_continuous() raises:
    for seed in range(1, 9):
        var rng = Rng(UInt64(seed))
        var store = AnimationStore()
        _ = store.set(N, xprop(), F32(0.0))
        var t = 0.0
        for step in range(1500):
            t += Float64(rng.range(0.001, 0.06))
            store.set_time(t)
            if step % 3 == 0:
                store.tick()
                var sv = state(store)
                assert_true(abs(gv(store, N, xprop()) - sv[0]) < 1e-3)
                assert_true(abs(store.velocity(N, xprop()).value().v - sv[1]) < 1e-2)
            var s0 = state(store)
            var target = rng.range(-500.0, 500.0)
            var kind = rng.next()
            var anim: Anim
            if kind < 0.6:
                anim = sp(Spring(rng.range(0.1, 0.8), rng.range(-0.6, 0.7)))
            elif kind < 0.85:
                anim = Anim.from_curve(Curve.tween(rng.range(0.05, 0.5), Easing.ease_in_out()))
            elif kind < 0.93:
                anim = Anim.from_curve(Curve.Decay(Decay.IOS_FAST()))
            else:
                anim = sp(Spring(rng.range(0.1, 0.8), 0.0)).additive()
            _ = store.animate(N, xprop(), F32(target), anim^)
            var s1 = state(store)
            var scale = 1.0 + max(abs(s0[0]), abs(s0[1])) * 1e-5
            assert_true(abs(s1[0] - s0[0]) < 2e-3 * scale, "seed/step position jumped")
            assert_true(abs(s1[1] - s0[1]) < 2e-2 * max(scale, 1.0 + abs(s0[1]) * 1e-4), "seed/step velocity jumped")
        store.tick_at(t + 200.0)
        store.tick_at(t + 200.1)
        assert_equal(store.active_len(), 0)
        assert_equal(store.velocity(N, xprop()).value().v, 0.0)


def test_additive_springs_equal_merged_springs() raises:
    var s = REFLOW()
    var merged = AnimationStore()
    var added = AnimationStore()
    _ = merged.set(N, xprop(), F32(0.0))
    _ = added.set(N, xprop(), F32(0.0))
    var rng = Rng(42)
    var t = 0.0
    for _ in range(6):
        var target = rng.range(-300.0, 300.0)
        merged.set_time(t)
        added.set_time(t)
        _ = merged.animate(N, xprop(), F32(target), Anim.from_spring(s).merge())
        _ = added.animate(N, xprop(), F32(target), Anim.from_spring(s).additive())
        for k in range(40):
            var tt = t + Float64(k) * 0.002
            merged.set_time(tt)
            added.set_time(tt)
            var a = state(merged)
            var b = state(added)
            assert_true(abs(a[0] - b[0]) < 2e-3, "position mismatch")
            assert_true(abs(a[1] - b[1]) < 5e-2, "velocity mismatch")
        t += Float64(rng.range(0.03, 0.2))


def test_unchanged_target_keeps_the_trajectory() raises:
    var a = AnimationStore()
    var b = AnimationStore()
    _ = a.set(N, xprop(), F32(0.0))
    _ = a.animate(N, xprop(), F32(100.0), sp(SETTLE()))
    _ = b.set(N, xprop(), F32(0.0))
    _ = b.animate(N, xprop(), F32(100.0), sp(SETTLE()))
    b.set_time(0.1)
    _ = b.animate(N, xprop(), F32(100.0), sp(DRIFT()))  # same target: no restart, curve ignored
    for k in range(1, 60):
        var t = Float64(k) / 120.0
        a.set_time(t)
        b.set_time(t)
        var sa = state(a)
        var sb = state(b)
        assert_equal(sa[0], sb[0])
        assert_equal(sa[1], sb[1])


def test_delays_hold_then_start_exactly_and_newer_animations_cancel_them() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(100.0), sp(SETTLE()).with_delay(0.1))
    s.tick_at(0.05)
    assert_equal(gv(s, N, xprop()), 0.0)
    s.tick_at(0.1 + 0.15)
    var expect = SETTLE().sample(0.0, 0.0, 100.0, 0.15)[0]
    assert_true(abs(gv(s, N, xprop()) - expect) < 1e-3)
    # A delayed retarget, then an immediate one: the delayed one never happens.
    _ = s.animate(N, xprop(), F32(-100.0), sp(SETTLE()).with_delay(0.2))
    s.set_time(0.3)
    _ = s.animate(N, xprop(), F32(50.0), sp(SETTLE()))
    s.tick_at(10.0)
    assert_equal(gv(s, N, xprop()), 50.0)
    assert_equal(s.target(N, xprop()).value().v, 50.0)


def test_a_due_delayed_start_keeps_its_immediate_wake_until_ticked() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(100.0), sp(SETTLE()).with_delay(1.0))
    # Due, and the tick that would apply it hasn't run: an immediate wake, not motion.
    s.set_time(1.0)
    assert_true(s.running())
    assert_equal(s.waiting_until().value(), 1.0)
    s.set_time(1.25)
    assert_equal(s.waiting_until().value(), 1.25)  # and it stays due until a tick applies it
    assert_equal(gv(s, N, xprop()), 0.0)  # nothing has moved yet
    s.tick()
    assert_true(gv(s, N, xprop()) > 0.0)  # the tick starts it


def test_set_is_immediate_and_first_animate_doesnt_animate() raises:
    var s = AnimationStore()
    _ = s.animate(N, xprop(), F32(40.0), sp(SETTLE()))  # first sight: set, no motion
    s.tick_at(0.0)
    assert_equal(gv(s, N, xprop()), 40.0)
    assert_true(not s.is_animating(N, xprop()))
    _ = s.animate(N, xprop(), F32(80.0), sp(SETTLE()))
    s.tick_at(0.05)
    assert_true(s.is_animating(N, xprop()))
    _ = s.set(N, xprop(), F32(10.0))  # the user's hand: 1:1, cancels
    s.tick_at(0.06)
    assert_equal(gv(s, N, xprop()), 10.0)
    assert_true(not s.is_animating(N, xprop()))


def test_settle_and_completion_events() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(1.0), sp(SNAP()).completion(11))
    s.set_time(0.05)
    _ = s.animate(N, xprop(), F32(2.0), sp(SNAP()).completion(12))  # replaces 11
    var completed = List[Tuple[UInt64, Bool]]()
    var settles = 0
    for k in range(400):
        s.tick_at(0.05 + Float64(k) / 120.0)
        for i in range(s.event_count()):
            match s.event(i):
                case MotionEvent.Completed(tok, _, _, fin):
                    completed.append((tok, fin))
                case MotionEvent.Settled(_, _, _):
                    settles += 1
    assert_equal(len(completed), 2)
    assert_equal(completed[0][0], 11)
    assert_true(not completed[0][1])
    assert_equal(completed[1][0], 12)
    assert_true(completed[1][1])
    assert_equal(settles, 1)
    assert_equal(gv(s, N, xprop()), 2.0)
    # Settle snaps below the 1/64 px quantum: the last moving frame was already that close.
    assert_equal(s.active_len(), 0)


def test_removing_an_animating_track_completes_it_unfinished() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(1.0), sp(SNAP()).completion(21))
    s.tick_at(0.02)
    assert_true(s.is_animating(N, xprop()))
    s.remove_node(N)
    s.tick_at(0.03)
    var c1 = completions(s)
    assert_equal(len(c1), 1)  # the node unmounted mid-animation
    assert_equal(c1[0][0], 21)
    assert_true(not c1[0][1])

    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(1.0), sp(SNAP()).completion(22))
    s.tick_at(0.04)
    s.remove(N, xprop())
    s.tick_at(0.05)
    var c2 = completions(s)
    assert_equal(len(c2), 1)  # the property's track went
    assert_equal(c2[0][0], 22)
    assert_true(not c2[0][1])

    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(1.0), sp(SNAP()).completion(23))
    var done = List[Tuple[UInt64, Bool]]()
    for k in range(400):
        s.tick_at(0.06 + Float64(k) / 120.0)
        done.extend(completions(s))
    s.remove_node(N)
    s.tick_at(10.0)
    done.extend(completions(s))
    assert_equal(len(done), 1)  # a finished animation completes once
    assert_equal(done[0][0], 23)
    assert_true(done[0][1])


def test_fling_into_a_bound_hands_off_velocity_smoothly() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.release(N, xprop(), F32(3000.0), clamped(0.0, 500.0, Decay.IOS_NORMAL()))
    # Find the handoff by walking finely; velocity must stay continuous across it.
    var prev = state(s)
    var max_dv: Float32 = 0.0
    var dt = 1.0 / 2000.0
    for k in range(1, 8000):
        s.tick_at(Float64(k) * dt)
        var cur = (gv(s, N, xprop()), s.velocity(N, xprop()).value().v)
        max_dv = max(max_dv, abs(cur[1] - prev[1]))
        prev = cur
    # Decay deceleration is k·v ≈ 6000/s² → 3 per step; the spring's is larger but bounded.
    assert_true(max_dv < 60.0, "velocity jumped")
    assert_equal(gv(s, N, xprop()), 500.0)


def test_rubber_band_then_spring_back() raises:
    var s = AnimationStore()
    var over = rubber_band_clamp(-120.0, 0.0, 500.0, 800.0)
    assert_true(over < 0.0 and over > -120.0 * 0.55)
    _ = s.set(N, xprop(), F32(over))
    _ = s.release(N, xprop(), F32(0.0), clamped(0.0, 500.0, Decay.IOS_NORMAL()))
    s.tick_at(5.0)
    s.tick_at(5.1)
    assert_equal(gv(s, N, xprop()), 0.0)


def test_keyframes_hit_values_and_keep_velocity_through_cubics() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    var kf = Keyframes().linear(10.0, 0.1).cubic(30.0, 0.2).cubic(20.0, 0.2).cubic(40.0, 0.2).spring(0.0, SETTLE())
    assert_true(Bool(play_keyframes(s, N, xprop(), kf)))
    # (value, velocity) at time t
    def at(mut st: AnimationStore, t: Float64) raises -> Tuple[Float32, Float32]:
        st.tick_at(t)
        return (gv(st, N, xprop()), st.velocity(N, xprop()).value().v)

    assert_true(abs(at(s, 0.05)[0] - 5.0) < 1e-3, "linear halfway")
    assert_true(abs(at(s, 0.1)[0] - 10.0) < 1e-3)
    assert_true(abs(at(s, 0.3)[0] - 30.0) < 1e-3)
    # C¹ at the cubic joins: velocity just before and after 0.5 s agree.
    var before = at(s, 0.5 - 1e-4)[1]
    var after = at(s, 0.5 + 1e-4)[1]
    assert_true(abs(before - after) < 0.5, "C1 join")
    assert_true(abs(at(s, 0.7)[0] - 40.0) < 1e-3)
    _ = at(s, 3.0)
    assert_equal(at(s, 3.1)[0], 0.0)


def test_empty_keyframes_are_a_no_op() raises:
    var empty = Keyframes()
    assert_true(empty.is_empty())

    # First call on a fresh property: returns None, does not panic or create a track.
    var s = AnimationStore()
    assert_true(not play_keyframes(s, N, xprop(), empty))
    assert_true(not s.has(N, xprop()))
    assert_equal(s.track_len(), 0)
    assert_equal(s.active_len(), 0)

    # Non-empty keyframes create/play a track and return its TrackId.
    _ = s.set(N, xprop(), F32(0.0))
    var kf = Keyframes().linear(10.0, 0.2).linear(20.0, 0.2)
    assert_true(not kf.is_empty())
    var id = play_keyframes(s, N, xprop(), kf).value()
    assert_true(s.track_id(N, xprop()).value() == id)
    s.tick_at(0.1)
    var epoch_before = s.epoch(id).value()
    assert_true(abs(gv(s, N, xprop()) - 5.0) < 1e-3)

    # Later call on an existing animating property: returns None and leaves the track untouched.
    assert_true(not play_keyframes(s, N, xprop(), empty))
    assert_true(s.track_id(N, xprop()).value() == id)
    assert_equal(s.epoch(id).value(), epoch_before)
    assert_true(s.is_animating(N, xprop()))
    s.tick_at(0.4)
    assert_true(abs(gv(s, N, xprop()) - 20.0) < 1e-3)

    # Reduced motion behaves the same: empty returns None, non-empty returns Some.
    var r = AnimationStore()
    r.set_reduced_motion(True)
    assert_true(not play_keyframes(r, N, xprop(), empty))
    assert_true(not r.has(N, xprop()))
    assert_true(Bool(play_keyframes(r, N, xprop(), kf)))


def test_reduced_motion_maps_by_property_class() raises:
    var s = AnimationStore()
    s.set_reduced_motion(True)
    _ = s.set(N, prop_OFFSET(), Vec2.new(0.0, 0.0))
    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = s.set(N, prop_BLUR(), F32(4.0))
    _ = s.animate(N, prop_OFFSET(), Vec2.new(100.0, 0.0), sp(GLIDE()))
    _ = s.animate(N, prop_OPACITY(), F32(1.0), sp(GLIDE()))
    _ = s.animate(N, prop_BLUR(), F32(0.0), sp(GLIDE()))
    s.tick_at(0.0)
    assert_equal(s.get(N, prop_OFFSET()).value().x, 100.0)  # travel jumps
    assert_equal(gv(s, N, prop_BLUR()), 0.0)  # blur jumps
    s.tick_at(0.09)
    var o = gv(s, N, prop_OPACITY())
    assert_true(o > 0.3 and o < 0.7, "opacity takes the short fade")
    s.tick_at(0.18)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)
    # Gestures are the user's own motion and are untouched.
    _ = s.set(N, prop_SCROLL(), Vec2.new(0.0, 0.0))
    _ = s.release(N, prop_SCROLL(), Vec2.new(0.0, 1000.0), release_decay(Decay.IOS_NORMAL()))
    s.tick_at(0.3)
    assert_true(s.get(N, prop_SCROLL()).value().y > 50.0)


def test_multi_lane_values_share_timing() raises:
    var s = AnimationStore()
    _ = s.set(N, prop_FILL(), Color.hex(0xff0000))
    _ = s.animate(N, prop_FILL(), Color.hex(0x0000ff), sp(SETTLE()))
    s.tick_at(0.15)
    var mid = s.get(N, prop_FILL()).value()
    # All four lanes ride one spring: the colour is the OKLab interpolation at that progress.
    var p = SETTLE().sample(0.0, 0.0, 1.0, 0.15)[0]
    var a = Color.hex(0xff0000).to_oklab()
    var b = Color.hex(0x0000ff).to_oklab()
    var lab = SIMD[DType.float32, 4]()
    for k in range(3):
        lab[k] = a[k] + (b[k] - a[k]) * p
    var want = Color.from_oklab(lab, 1.0)
    assert_true(abs(mid.r - want.r) < 2e-3 and abs(mid.g - want.g) < 2e-3)
    assert_true(abs(mid.b - want.b) < 2e-3 and abs(mid.a - want.a) < 2e-3, "colour lanes share timing")
    s.tick_at(5.0)
    var end = s.get(N, prop_FILL()).value()
    assert_true(abs(end.b - 1.0) < 1e-3 and end.r < 1e-3)


def test_retune_respring_keeps_position_and_velocity() raises:
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.animate(N, xprop(), F32(100.0), sp(DRIFT()))
    s.set_time(0.2)
    var before = state(s)
    s.tick()
    s.retune(DRIFT(), SNAP())
    var after = state(s)
    assert_true(abs(before[0] - after[0]) < 1e-3 and abs(before[1] - after[1]) < 1e-2)
    s.tick_at(0.2 + Float64(SNAP().settling_duration(1e-4)) + 0.1)
    assert_equal(gv(s, N, xprop()), 100.0)


def test_removing_and_reusing_tracks_is_generational() raises:
    var s = AnimationStore()
    var a = s.set(NodeId(1), xprop(), F32(1.0))
    s.remove_node(NodeId(1))
    assert_true(not s.contains(a))
    var b = s.set(NodeId(2), xprop(), F32(2.0))
    assert_true(s.contains(b) and not s.contains(a))
    assert_equal(gv(s, NodeId(2), xprop()), 2.0)
    assert_true(not s.get(NodeId(1), xprop()))


def touched_nodes(s: AnimationStore) -> List[UInt64]:
    var out = List[UInt64]()
    for item in s.touched():
        out.append(item[0].v)
    return out^


def test_a_removed_track_leaves_touched_even_when_its_slot_is_reused() raises:
    var s = AnimationStore()
    _ = s.set(NodeId(1), xprop(), F32(1.0))
    _ = s.set(NodeId(3), xprop(), F32(3.0))
    s.tick()
    assert_equal(touched_nodes(s), [1, 3])
    s.remove_node(NodeId(1))
    assert_equal(touched_nodes(s), [3])
    _ = s.set(NodeId(1), xprop(), F32(1.0))
    s.remove_node(NodeId(1))
    # Node 2's track takes the freed slot; the old track's entry doesn't count for it.
    _ = s.set(NodeId(2), xprop(), F32(2.0))
    s.tick()
    assert_equal(touched_nodes(s), [2])


def test_node_time_scale_holds_slows_and_resumes_in_place() raises:
    var m = NodeId(8)
    var s = AnimationStore()
    _ = s.set(N, xprop(), F32(0.0))
    _ = s.set(m, xprop(), F32(0.0))
    s.set_node_time_scale(m, 0.5)
    _ = s.animate(N, xprop(), F32(100.0), sp(SETTLE()))
    _ = s.animate(m, xprop(), F32(100.0), sp(SETTLE()).with_delay(0.1))
    s.tick_at(0.1)
    var reference = gv(s, N, xprop())
    assert_equal(gv(s, m, xprop()), 0.0)  # the delay runs at half speed too
    s.tick_at(0.4)
    assert_true(abs(gv(s, m, xprop()) - reference) < 1e-3)
    # Stopped: nothing moves and nothing counts as running, pending or not.
    s.set_node_time_scale(N, 0.0)
    s.set_node_time_scale(m, 0.0)
    var held_n = gv(s, N, xprop())
    var held_m = gv(s, m, xprop())
    s.tick_at(5.0)
    assert_equal(gv(s, N, xprop()), held_n)
    assert_equal(gv(s, m, xprop()), held_m)
    assert_true(not s.running() and s.active_len() == 2)
    # Resumed: carries on from the same place on the same curve.
    s.set_node_time_scale(m, 1.0)
    s.tick()
    assert_equal(gv(s, m, xprop()), held_m)
    assert_true(s.running())
    s.tick_at(5.15)
    assert_true(abs(gv(s, m, xprop()) - SETTLE().sample(0.0, 0.0, 100.0, 0.25)[0]) < 1e-3)
    assert_equal(s.node_time_scale(N), 0.0)
    assert_equal(s.node_time_scale(m), 1.0)


def test_is_lane_animating_tracks_individual_lanes_and_delays() raises:
    var s = AnimationStore()
    # Rect lanes are [left, top, right, bottom].
    _ = s.set(N, prop_FRAME(), lrtb(10.0, 20.0, 100.0, 50.0))
    _ = s.animate(N, prop_FRAME(), lrtb(10.0, 20.0, 200.0, 50.0), sp(SETTLE()))
    assert_true(s.is_animating(N, prop_FRAME()))
    assert_true(not s.is_lane_animating(N, prop_FRAME(), 0))  # unchanged left lane
    assert_true(not s.is_lane_animating(N, prop_FRAME(), 1))  # unchanged top lane
    assert_true(s.is_lane_animating(N, prop_FRAME(), 2))  # moving right lane
    assert_true(not s.is_lane_animating(N, prop_FRAME(), 3))  # unchanged bottom lane
    assert_true(not s.is_lane_animating(N, prop_FRAME(), 4))  # out-of-range lane

    # Delayed lane reports animating while waiting, then clears once settled.
    _ = s.animate(N, prop_FRAME(), lrtb(10.0, 20.0, 200.0, 120.0), sp(SETTLE()).with_delay(0.2))
    assert_true(s.is_lane_animating(N, prop_FRAME(), 3))  # delayed bottom lane
    s.tick_at(5.0)
    assert_true(not s.is_animating(N, prop_FRAME()))
    for lane in range(4):
        assert_true(not s.is_lane_animating(N, prop_FRAME(), lane))


def test_reduced_motion_leaves_zero_duration_curves_and_keyframes_instant() raises:
    for cls in [PropClass.Opacity, PropClass.Color, PropClass.Presence]:
        assert_true(is_reduced_instant(cls.reduce(Curve.linear(0.0))))
        assert_true(is_reduced_instant(cls.reduce(Curve.tween(0.0, Easing.ease_out()))))
        assert_true(is_reduced_instant(cls.reduce(Curve.ease_in_out(0.0))))
        assert_true(is_reduced_instant(cls.reduce(Curve.Spring(Spring.NONE()))))
        assert_true(is_reduced_instant(cls.reduce(Curve.Hermite(0.0, 0.0))))

    var s = AnimationStore()
    s.set_reduced_motion(True)
    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = s.animate(N, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(0.0)))
    s.tick_at(0.0)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)  # 0 s opacity tween must stay instant under reduced motion
    assert_true(not s.is_animating(N, prop_OPACITY()))

    _ = s.set(N, prop_FILL(), Color.hex(0xff0000))
    _ = s.animate(N, prop_FILL(), Color.hex(0x0000ff), Anim.from_curve(Curve.tween(0.0, Easing.ease_in_out())))
    s.tick_at(0.0)
    var fill = s.get(N, prop_FILL()).value()
    assert_true(abs(fill.b - 1.0) < 1e-3 and fill.r < 1e-3, "0 s colour tween must stay instant")
    assert_true(not s.is_animating(N, prop_FILL()))

    # Instant keyframes (Move / 0 s segments) must not gain a reduced-motion fade.
    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(s, N, prop_OPACITY(), Keyframes().move_to(1.0))
    s.tick_at(0.0)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)
    assert_true(not s.is_animating(N, prop_OPACITY()))

    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(s, N, prop_OPACITY(), Keyframes().linear(0.5, 0.0).linear(1.0, 0.0))
    s.tick_at(0.0)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)
    assert_true(not s.is_animating(N, prop_OPACITY()))

    # Spring::NONE keyframes stay instant under reduced motion.
    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(s, N, prop_OPACITY(), Keyframes().spring(1.0, Spring.NONE()))
    s.tick_at(0.0)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)
    assert_true(not s.is_animating(N, prop_OPACITY()))

    # Positive-duration opacity keyframes still collapse to the short reduced fade.
    _ = s.set(N, prop_OPACITY(), F32(0.0))
    _ = play_keyframes(s, N, prop_OPACITY(), Keyframes().linear(0.5, 0.2).linear(1.0, 0.2))
    s.tick_at(0.09)
    var mid = gv(s, N, prop_OPACITY())
    assert_true(mid > 0.3 and mid < 0.7, "animated opacity keyframes still take REDUCED_FADE")
    s.tick_at(0.18)
    assert_equal(gv(s, N, prop_OPACITY()), 1.0)


def test_a_fling_whose_bound_rounds_onto_its_asymptote_still_lands_on_it() raises:
    # In f32, x + v/k is past the bound but 1 − (b − x)k/v is exactly 0: the time the decay
    # reaches the bound has no log.
    var x: Float32 = 0.001
    var v: Float32 = 10.040286
    var k = Decay.IOS_FAST()
    assert_true(x + v / k.rate > 1.0 and 1.0 - (1.0 - x) * k.rate / v <= 0.0, "the fixture still rounds")
    var r = fling(x, v, clamped(0.0, 1.0, k), 5.0)
    for i in range(len(r[0])):
        assert_true(r[0][i] == r[0][i])  # finite (not NaN)
    assert_equal(gv(r[1], N, xprop()), 1.0)
    assert_true(not r[1].is_animating(N, xprop()), "the track settles")
    assert_true(not r[1].running())


def test_flings_at_their_bound_settle_finite_for_every_rounding() raises:
    for decay in [Decay.IOS_NORMAL(), Decay.IOS_FAST()]:
        var k = decay.rate
        for hi in [Float32(1.0), 123.456, 500.0, 3000.0]:
            for x in [Float32(0.0), 0.001, hi * 0.5]:
                var exact = (hi - x) * k
                for d in range(-40, 41):
                    var v = exact * (1.0 + Float32(d) * Float32(2.0) ** Float32(-25))
                    var r = fling(x, v, clamped(0.0, hi, decay), 12.0)
                    var at = gv(r[1], N, xprop())
                    assert_true(at >= x and at <= hi + 1e-3, "rest outside bounds")
                    assert_true(not r[1].running(), "still runs")


def test_swapped_bounds_release_as_ordered_ones() raises:
    var cases = [(-10.0, 0.0), (520.0, -50.0), (100.0, 3000.0), (400.0, -3000.0), (250.0, 0.0)]
    for i in range(len(cases)):
        var x = Float32(cases[i][0])
        var v = Float32(cases[i][1])
        var swapped = fling(x, v, clamped(500.0, 0.0, Decay.IOS_NORMAL()), 6.0)
        var ordered = fling(x, v, clamped(0.0, 500.0, Decay.IOS_NORMAL()), 6.0)
        assert_equal(len(swapped[0]), len(ordered[0]))
        for j in range(len(swapped[0])):
            assert_equal(swapped[0][j], ordered[0][j])


def test_still_and_huge_flings_settle_on_or_inside_their_bounds() raises:
    var r0 = fling(250.0, 0.0, clamped(0.0, 500.0, Decay.IOS_NORMAL()), 2.0)
    assert_equal(gv(r0[1], N, xprop()), 250.0)
    assert_true(not r0[1].running())
    var ends = [(Float32(1e5), Float32(500.0)), (Float32(-1e5), Float32(0.0))]
    for i in range(len(ends)):
        var r = fling(250.0, ends[i][0], clamped(0.0, 500.0, Decay.IOS_NORMAL()), 20.0)
        assert_equal(gv(r[1], N, xprop()), ends[i][1])
        assert_true(not r[1].running())


def test_additive_other_collapse_and_under_cap_stack_stay_c1_continuous() raises:
    # Below MAX_ADDITIVE, layers stay stacked and match the merged trajectory in position/velocity.
    var under = run_additive_vs_merged(xprop_other(), 2.0, 4, 100.0)
    var t_u = under[2]
    for k in range(80):
        var tt = t_u + Float64(k) * 0.005
        under[0].set_time(tt)
        under[1].set_time(tt)
        var xa = under[0].sample(N, xprop_other()).value().v
        var va = under[0].sample_velocity(N, xprop_other()).value().v
        var xm = under[1].sample(N, xprop_other()).value().v
        var vm = under[1].sample_velocity(N, xprop_other()).value().v
        assert_true(abs(xa - xm) < 2e-3, "position mismatch")
        assert_true(abs(va - vm) < 5e-2, "velocity mismatch")
    # Past MAX_ADDITIVE on Other (eps = 1e-4), collapse keeps the exact same settle time as merged.
    var over = run_additive_vs_merged(xprop_other(), 2.0, 9, 100.0)
    var t0 = over[2]
    var t_add = find_settle_time(over[0], xprop_other(), t0)
    var t_mrg = find_settle_time(over[1], xprop_other(), t0)
    assert_true(abs(t_add - t_mrg) <= 0.004, "Other additive collapse settle must match merged")


def test_additive_collapse_respects_class_eps_and_pixel_scale() raises:
    # Scale has eps.pos = 1e-5 (10x tighter than 1e-4), so collapsed settle matches merged Scale
    # and stays active strictly longer than a 1e-4 Other track on the same trajectory.
    var scale = run_additive_vs_merged(prop_SCALE(), 2.0, 9, 1.0)
    var t0 = scale[2]
    var other = run_additive_vs_merged(xprop_other2(), 2.0, 9, 1.0)
    var t_scale_add = find_settle_time(scale[0], prop_SCALE(), t0)
    var t_scale_mrg = find_settle_time(scale[1], prop_SCALE(), t0)
    var t_other_add = find_settle_time(other[0], xprop_other2(), t0)
    assert_true(abs(t_scale_add - t_scale_mrg) <= 0.004, "collapsed Scale settle must match merged Scale")
    assert_true(t_scale_add > t_other_add + 0.05, "collapsed Scale (1e-5) must settle later than Other (1e-4)")

    # Spatial uses 1 / (128 * pixel_scale): 1x settles earlier than 3x, and both match merged.
    var sp1 = run_additive_vs_merged(xprop(), 1.0, 9, 100.0)
    var t1 = sp1[2]
    var sp3 = run_additive_vs_merged(xprop(), 3.0, 9, 100.0)
    var t3 = sp3[2]
    var t_sp1_add = find_settle_time(sp1[0], xprop(), t1)
    var t_sp1_mrg = find_settle_time(sp1[1], xprop(), t1)
    var t_sp3_add = find_settle_time(sp3[0], xprop(), t3)
    var t_sp3_mrg = find_settle_time(sp3[1], xprop(), t3)
    assert_true(abs(t_sp1_add - t_sp1_mrg) <= 0.004, "collapsed Spatial @1x must match merged @1x")
    assert_true(abs(t_sp3_add - t_sp3_mrg) <= 0.004, "collapsed Spatial @3x must match merged @3x")
    assert_true(t_sp1_add + 0.03 < t_sp3_add, "collapsed Spatial @1x must settle earlier than @3x")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
