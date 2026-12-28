# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store/typed_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed store tests (typed_tests.rs), against store.mojo and the public Scene API.

Not applicable (the Mojo store has no counterpart; each is recorded in its test's header comment):
- Compaction and capacity: `compact_with_remap`, `shrink_to_live`, `estimated_bytes`, `t_meta` pointer and
  capacity checks, `lane_capacity`, free-list emptiness, `clock_free` / `node_clock` capacities, sparse
  sub-clock release. Mojo keeps dead slots (no remap), so the generation-wrap and track-remap checks have
  nothing to exercise.
- Panic tests (`catch_unwind` on mismatched lane counts): Mojo aborts instead of unwinding.
- `node_tracks_fingerprint` and the fused `node_animating_and_fingerprint_except`: not ported.
- `set_touch_log_filter` (custom filter) and the `prop_mask` / `prop_counts` bucket counters: not ported.
  `has_prop_bucket` exists in Mojo but returns "any track exists", not the 128-bit bucket bit.
- `Mode::Waiting { due }` carries no due time in Mojo; the due time is read from `waiting_until()`.
- `PhaseAnimator` and `When` tests use the Mojo choreo API (`choreo.mojo`), which is covered by test_choreo.
"""
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from std.math import inf, nan, isfinite
from rune_motion.curve import Anim, Blend, Curve, Decay
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore, MotionEvent, Mode, NONE, release_decay, release_decay_clamped, release_spring
from rune_motion.tokens import SMOOTH
from rune_motion.value import F32, Rect, Vec2


def nan_f64() -> Float64:
    return nan[DType.float64]()


def inf_f64() -> Float64:
    return inf[DType.float64]()


def nan_f32() -> Float32:
    return nan[DType.float32]()


def inf_f32() -> Float32:
    return inf[DType.float32]()


def isfinite_f64(x: Float64) -> Bool:
    return isfinite(x)


def isfinite_f32(x: Float32) -> Bool:
    return isfinite(x)


def px() -> Prop[F32]:
    return Prop[F32].custom(91, PropClass.Spatial)


def pxy() -> Prop[Vec2]:
    return Prop[Vec2].custom(92, PropClass.Spatial)


def smooth() -> Anim:
    return Anim.from_spring(SMOOTH())


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def assert_all_empty_queries(store: AnimationStore, node: NodeId) raises:
    assert_equal(store.track_len(), 0)
    assert_equal(store.active_len(), 0)
    assert_false(store.get(node, px()))
    assert_false(store.get(node, prop_OPACITY()))
    assert_false(store.velocity(node, px()))
    assert_false(store.sample(node, px()))
    assert_false(store.sample_velocity(node, px()))
    assert_false(store.sample_if_moving_at(node, px(), 0.5))
    assert_false(store.origin(node, px()))
    assert_false(store.target(node, px()))
    assert_false(store.has(node, px()))
    assert_false(store.is_animating(node, px()))
    assert_false(store.is_moving(node, px()))
    assert_false(store.is_lane_animating(node, pxy(), 0))
    assert_false(store.is_node_animating(node))
    assert_false(store.is_reflowing(node, px()))
    assert_false(store.track_id(node, px()))


def test_empty_store_fast_outs_match_populated_then_cleared_store() raises:
    var n1 = NodeId(1)
    var n2 = NodeId(42)

    # 1. Fresh empty store.
    var fresh = AnimationStore()
    assert_all_empty_queries(fresh, n1)
    assert_all_empty_queries(fresh, n2)
    fresh.mark_reflow(n1, px())
    fresh.remove(n1, px())
    fresh.remove_node(n1)
    assert_all_empty_queries(fresh, n1)

    # 2. Populated, animated, reflow-marked, then cleared store.
    var cleared = AnimationStore()
    _ = cleared.set(n1, px(), F32(10.0))
    _ = cleared.animate(n1, px(), F32(100.0), smooth())
    cleared.mark_reflow(n1, px())
    _ = cleared.set(n2, pxy(), Vec2(1.0, 2.0))
    _ = cleared.animate(n2, pxy(), Vec2(20.0, 30.0), smooth())
    cleared.tick_at(0.05)
    assert_equal(cleared.track_len(), 2)
    assert_equal(cleared.active_len(), 2)
    assert_true(cleared.has(n1, px()))
    assert_true(cleared.is_animating(n1, px()))
    assert_true(cleared.is_moving(n1, px()))
    assert_true(cleared.is_lane_animating(n2, pxy(), 0))
    assert_true(cleared.is_node_animating(n1))
    assert_true(cleared.is_reflowing(n1, px()))
    assert_true(cleared.sample_if_moving_at(n1, px(), 0.08))

    cleared.remove(n1, px())
    assert_equal(cleared.track_len(), 1)
    cleared.remove_node(n2)
    assert_all_empty_queries(cleared, n1)
    assert_all_empty_queries(cleared, n2)
    # Deviation: the compaction check (`compact_with_remap`) is not applicable.


def test_dormant_settled_tracks_fast_out_active_queries_while_preserving_read_values() raises:
    var node = NodeId(7)
    var store = AnimationStore()
    _ = store.set(node, px(), F32(0.0))
    _ = store.animate(node, px(), F32(50.0), smooth())
    store.tick_at(5.0)

    assert_equal(store.track_len(), 1)
    assert_equal(store.active_len(), 0)
    assert_true(store.has(node, px()))
    assert_equal(store.get(node, px()).value().v, 50.0)
    assert_equal(store.target(node, px()).value().v, 50.0)
    assert_equal(store.origin(node, px()).value().v, 50.0)
    assert_equal(store.velocity(node, px()).value().v, 0.0)
    assert_equal(store.sample(node, px()).value().v, 50.0)
    assert_equal(store.sample_velocity(node, px()).value().v, 0.0)
    assert_true(store.track_id(node, px()))

    assert_false(store.is_animating(node, px()))
    assert_false(store.is_moving(node, px()))
    assert_false(store.is_lane_animating(node, px(), 0))
    assert_false(store.is_node_animating(node))
    assert_false(store.is_reflowing(node, px()))
    assert_false(store.sample_if_moving_at(node, px(), 5.1))
    store.mark_reflow(node, px())
    assert_false(store.is_reflowing(node, px()))


def test_pre_compaction_dead_track_ids_never_alias_survivors_or_fresh_allocations() raises:
    """Not applicable: every check here is about slot relocation after compaction or `shrink_to_live`
    (old and new TrackIds, generation bumps, `estimated_bytes`, `t_meta` pointer identity) and the
    generation wrap `u32::MAX -> 1`. The Mojo store never remaps or reuses slots, so there is nothing to
    alias. The one live-path check that does not depend on compaction is covered by test_dormant_* and
    test_scene's track checks."""
    pass


def test_idle_shrink_to_live_preserves_live_external_and_phase_animator_track_ids() raises:
    """Partially applicable. The capacity and `shrink_to_live` checks are not applicable (no counterpart).
    The external-track and trailing-track id checks use the live store without shrinking: a scene track
    created before a phase animator step keeps its id and value across a later idle frame."""
    var scene = Scene()
    var box = Rect(0.0, 0.0, 20.0, 20.0)
    var ext_node = NodeId(1)
    scene.insert(ext_node, NodeSpec(box), Mount.Initial)
    _ = scene.store_mut().set(ext_node, px(), F32(10.0))
    var ext_id = scene.store.track_id(ext_node, px()).value()
    scene.set_time(0.0)
    for i in range(1000, 1200):
        var id = NodeId(UInt64(i))
        scene.insert(id, NodeSpec(box), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.5))
    for i in range(1000, 1200):
        scene.unmount(NodeId(UInt64(i)))
    assert_true(scene.store.contains(ext_id))
    assert_true(scene.store.track_id(ext_node, px()).value() == ext_id)
    _ = scene.frame_at(0.1)
    assert_true(scene.store.contains(ext_id))


def test_sub_clocks_reclaim_on_shrink_and_infinite_delay_or_nan_time_never_corrupt_store() raises:
    """Partially applicable. The sub-clock reclaim and `clocks_sparse` checks (capacities, free list)
    are not applicable. The rest is ported: sub-clock time scale and time, non-finite `set_time` ignored,
    and non-finite delays normalised to 0 with no orphaned pending segment."""
    var store = AnimationStore()
    for i in range(80):
        store.set_node_time_scale(NodeId(UInt64(100 + i)), 2.0 + Float32(i) * 0.1)
    var keep = NodeId(1)
    store.set_node_time_scale(keep, 0.5)
    _ = store.set(keep, px(), F32(0.0))
    _ = store.animate(keep, px(), F32(100.0), lin(1.0))
    store.tick_at(0.2)
    assert_true(abs(store.node_time_scale(keep) - 0.5) < 1e-6)
    assert_true(abs(store.node_time(keep) - 0.1) < 1e-12)
    store.tick_at(1.2)
    assert_true(abs(store.get(keep, px()).value().v - 60.0) < 1e-2)

    var now_before = store.now()
    var sub_before = store.node_time(keep)
    var bads: List[Float64] = [nan_f64(), inf_f64(), -inf_f64()]
    for b in bads:
        store.set_time(b)
        assert_equal(store.now(), now_before)
        assert_equal(store.node_time(keep), sub_before)

    var n = NodeId(50)
    var id = store.set(n, px(), F32(0.0))
    var l0 = Int(store.t_lane0[id.index_usize()])
    var bad_delays: List[Float32] = [inf_f32(), -inf_f32(), nan_f32()]
    for idx in range(3):
        var target = (Float32(idx) + 1.0) * 10.0
        var t0 = store.now()
        _ = store.animate(n, px(), F32(target), lin(0.1).with_delay(bad_delays[idx]))
        assert_equal(store.l_pending[l0], NONE)
        assert_false(store.waiting_until())
        store.tick_at(t0 + 0.05)
        var mid = store.get(n, px()).value().v
        assert_true(mid > target - 10.0 and mid < target)
        store.tick_at(t0 + 0.2)
        assert_equal(store.get(n, px()).value().v, target)
        assert_true(store.is_settled(id))
        assert_equal(store.l_pending[l0], NONE)
    assert_true(len(store.pending) == 0)

    var n2 = NodeId(51)
    var id2 = store.set(n2, pxy(), Vec2.ZERO())
    var l2 = Int(store.t_lane0[id2.index_usize()])
    var t0b = store.now()
    store.animate_axes_2(
        id2.index_usize(), 20.0, 40.0, lin(0.1).with_delay(inf_f32()), lin(0.1).with_delay(nan_f32()), 0.0, 0.0,
    )
    assert_equal(store.l_pending[l2], NONE)
    assert_equal(store.l_pending[l2 + 1], NONE)
    store.tick_at(t0b + 0.2)
    assert_true(store.get(n2, pxy()).value() == Vec2(20.0, 40.0))
    assert_true(store.is_settled(id2))


def test_settled_mode_is_not_held_and_tick_updates_t_held_after_apply_due_and_unfreeze() raises:
    assert_false(Mode.Settled.holds())
    assert_true(Mode.Frozen.holds())
    assert_true(Mode.Waiting.holds())

    var store = AnimationStore()
    var n1 = NodeId(1)
    var id1 = store.set(n1, px(), F32(0.0))
    _ = store.animate(n1, px(), F32(100.0), lin(0.5))
    store.set_time(1.0)
    assert_true(store.mode(id1.index_usize()) == Mode.Settled)
    store.t_held[id1.index_usize()] = True
    store.tick()
    assert_true(store.is_settled(id1))
    assert_equal(store.active_len(), 0)
    assert_equal(store.get(n1, px()).value().v, 100.0)
    var found = False
    for i in range(store.event_count()):
        match store.event(i):
            case MotionEvent.Settled(tr, _, _):
                if tr == id1:
                    found = True
            case _:
                pass
    assert_true(found)

    var n2 = NodeId(2)
    var id2 = store.set(n2, px(), F32(0.0))
    var t2 = id2.index_usize()
    store.schedule(t2, 0, 2.0, 10.0, Curve.Instant(), Blend.Merge, Optional[Float32]())
    store.schedule(t2, 0, 5.0, 20.0, Curve.linear(1.0), Blend.Merge, Optional[Float32]())
    store.commit_scheduled(t2, 6.0, 0)
    store.tick_at(2.0)
    assert_equal(store.get(n2, px()).value().v, 10.0)
    assert_true(store.t_held[t2])
    store.tick_at(3.0)
    assert_equal(len(store.touched()), 0)
    store.tick_at(6.5)
    assert_true(store.is_settled(id2))
    assert_equal(store.get(n2, px()).value().v, 20.0)

    # Transitioning out of a frozen clock resamples even when delta == 0.
    var n3 = NodeId(3)
    var id3 = store.set(n3, px(), F32(0.0))
    _ = store.animate(n3, px(), F32(50.0), lin(1.0).with_delay(4.0))
    store.set_node_time_scale(n3, 0.0)
    store.tick()
    assert_true(store.t_held[id3.index_usize()])
    store.set_node_time_scale(n3, 1.0)
    assert_false(store.t_held[id3.index_usize()])
    store.tick()
    assert_equal(len(store.touched()), 1)
    assert_true(store.t_held[id3.index_usize()])


def test_typed_readers_reject_mismatched_lane_counts() raises:
    """Not applicable: the Rust test catches the panic of each mismatched typed reader with
    `catch_unwind`. Mojo has no unwinding, so the mismatch aborts; the lane-count contract is kept by
    the typed `Prop[T]` parameter (a `Prop[F32]` cannot be read as `Vec2`)."""
    pass


def test_release_flushes_due_sanitizes_bounds_sets_logical_end_and_clears_scene_owned() raises:
    var spring = Spring(0.4, 0.0)
    var store = AnimationStore()
    var n1 = NodeId(10)
    _ = store.set(n1, px(), F32(0.0))
    _ = store.animate(n1, px(), F32(100.0), Anim.INSTANT().with_delay(0.5))
    store.set_time(0.5)
    var id1 = store.release(
        n1, px(), F32(0.0), release_decay_clamped(Decay.IOS_NORMAL(), F32(0.0), F32(500.0), spring)
    )
    assert_equal(store.sample(n1, px()).value().v, 100.0)
    assert_true(store.logical_end(id1).value() > 0.5)

    var n2 = NodeId(11)
    _ = store.set(n2, pxy(), Vec2(600.0, 100.0))
    var id2 = store.release(
        n2, pxy(), Vec2.ZERO(), release_decay_clamped(Decay.IOS_NORMAL(), Vec2.ZERO(), Vec2(500.0, 500.0), spring)
    )
    var expected2 = 0.5 + Float64(max(Float32(0.4), 1.0 / Decay.IOS_NORMAL().rate))
    assert_true(abs(store.logical_end(id2).value() - expected2) < 1e-6)

    var n3 = NodeId(12)
    _ = store.set(n3, px(), F32(0.0))
    var id3 = store.release(n3, px(), F32(3000.0), release_decay_clamped(Decay.IOS_NORMAL(), F32(0.0), F32(500.0), spring))
    var end3 = store.logical_end(id3).value()
    assert_true(end3 > 0.9 and isfinite_f64(end3), "end3")

    var cases: List[Tuple[Float32, Float32, Float32]] = [
        (nan_f32(), Float32(500.0), Float32(100.0)),
        (Float32(0.0), nan_f32(), Float32(-100.0)),
        (nan_f32(), nan_f32(), Float32(50.0)),
        (inf_f32(), inf_f32(), Float32(50.0)),
        (-inf_f32(), -inf_f32(), Float32(50.0)),
        (Float32(0.0), Float32(500.0), nan_f32()),
        (Float32(0.0), Float32(500.0), inf_f32()),
        (Float32(0.0), Float32(500.0), -inf_f32()),
        (Float32(0.0), Float32(500.0), Float32(3.4028235e38)),
    ]
    for c in cases:
        var s = AnimationStore()
        var node = NodeId(20)
        _ = s.set(node, px(), F32(100.0))
        var tid = s.release(
            node, px(), F32(c[2]), release_decay_clamped(Decay.IOS_NORMAL(), F32(c[0]), F32(c[1]), spring)
        )
        assert_true(isfinite_f64(s.logical_end(tid).value()))
        s.tick_at(0.1)
        assert_true(isfinite_f32(s.get(node, px()).value().v))
        s.tick_at(125.0)
        assert_true(isfinite_f32(s.get(node, px()).value().v))
        assert_false(s.is_animating(node, px()))

    # release clears scene_owned like other direct store mutations.
    var scene = Scene()
    var sn = NodeId(30)
    scene.insert(sn, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    scene.set(sn, prop_OPACITY(), F32(0.5))
    var stid = scene.store.track_id(sn, prop_OPACITY()).value()
    assert_true(scene.store.is_scene_owned(stid))
    var rtid = scene.store_mut().release(sn, prop_OPACITY(), F32(0.0), release_decay(Decay.IOS_NORMAL()))
    assert_true(rtid == stid)
    assert_false(scene.store.is_scene_owned(rtid))


def test_touch_log_preserves_settled_and_set_touches_across_ticks_and_overflows_cleanly() raises:
    """Partially applicable. Ported: touch sequence numbers, logging of direct sets and settlements, no
    spam mid-flight, and the 256-entry ring overflow (`touches_since` returns None for a stale cursor).
    Not ported: the `set_touch_log_filter` custom filter (Mojo has no filter hook) and the split into a
    spatial and non-spatial slice (Mojo returns one list)."""
    var store = AnimationStore()
    var n1 = NodeId(41)
    var n2 = NodeId(42)
    assert_equal(store.touch_seq(), 0)
    assert_equal(len(store.touches_since(0).value().copy()), 0)
    assert_false(store.touches_since(5))

    _ = store.set(n1, px(), F32(5.0))
    store.tick()
    var s1 = store.touch_seq()
    assert_equal(s1, 1)
    store.tick()
    assert_equal(len(store.touched()), 0)
    var got1 = store.touches_since(0).value().copy()
    assert_equal(len(got1), 1)
    assert_true(got1[0][0] == n1 and got1[0][1] == px().id)

    for k in range(300):
        _ = store.set(NodeId(UInt64(1000 + k)), prop_OPACITY(), F32(0.5))
        _ = store.set(NodeId(UInt64(2000 + k)), prop_ROTATION(), F32(1.0))
    store.tick()
    assert_equal(store.touch_seq(), s1)

    _ = store.set(n2, px(), F32(0.0))
    store.tick()
    var s2 = store.touch_seq()
    _ = store.animate(n2, px(), F32(10.0), lin(1.0))
    store.tick_at(0.5)
    assert_equal(store.touch_seq(), s2)
    store.tick_at(1.5)
    var s3 = store.touch_seq()
    assert_equal(s3, s2 + 1)
    store.tick_at(2.0)
    assert_equal(len(store.touched()), 0)

    for k in range(257):
        _ = store.set(NodeId(UInt64(100 + k)), px(), F32(Float32(k)))
        store.tick()
    assert_false(store.touches_since(s3))
    var cur = store.touch_seq()
    var recent = store.touches_since(cur - 6).value().copy()
    assert_equal(len(recent), 6)
    for j in range(6):
        assert_true(recent[j][0] == NodeId(UInt64(100 + 251 + j)))
    assert_false(store.touches_since(cur + 1))


def test_node_tracks_fingerprint_is_order_independent_and_distinguishes_absent_zero_and_nan() raises:
    """Not applicable: `node_tracks_fingerprint` has no Mojo counterpart (the Rust test pins a
    hash-like fingerprint for the render cache, which the Mojo port does not compute)."""
    pass


def pulse_fade() -> Anim:
    var a = Anim.from_curve(Curve.tween(0.2, Easing.ease()))
    a.blend = Blend.Merge
    return a^


def test_repeated_pulse_preserves_in_flight_merge_enter_and_reaches_waiting() raises:
    var fade = pulse_fade()
    var store = AnimationStore()
    var n = NodeId(201)
    var id = store.set(n, prop_OPACITY(), F32(0.0))
    var t = id.index_usize()
    _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
    var settle0 = store.t_settle_at[t]
    assert_true(abs(settle0 - Float64(Float32(0.2))) < 1e-9)
    store.tick()
    var prev = Float32(0.0)
    var waiting_frame = -1
    for frame in range(1, 21):
        store.set_time(Float64(frame) / 60.0)
        _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
        assert_equal(store.t_settle_at[t], settle0)
        store.tick()
        var v = store.get(n, prop_OPACITY()).value().v
        assert_true(prev <= v and v <= 1.0)
        prev = v
        if waiting_frame < 0 and store.mode(t) == Mode.Waiting:
            waiting_frame = frame
    var last_due = 20.0 / 60.0 + Float64(Float32(0.8))
    assert_equal(waiting_frame, 13)
    assert_equal(store.get(n, prop_OPACITY()).value().v, 1.0)
    assert_false(store.is_moving(n, prop_OPACITY()))
    assert_true(abs(store.waiting_until().value() - last_due) < 1e-9)


def test_scene_pulse_during_hold_plateau_extends_waiting_until_and_fades_after_silence() raises:
    var fade = pulse_fade()
    var scene = Scene()
    var n = NodeId(202)
    scene.insert(n, NodeSpec(Rect(0.0, 0.0, 8.0, 40.0)).with_opacity(0.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    _ = scene.pulse(NodeId(999), prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
    _ = scene.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
    _ = scene.frame_at(0.25)
    assert_equal(scene.store.get(n, prop_OPACITY()).value().v, 1.0)
    for now in [0.4, 0.6, 0.9]:
        scene.set_time(now)
        _ = scene.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
        var want = now + Float64(Float32(0.8))
        assert_equal(scene.store.get(n, prop_OPACITY()).value().v, 1.0)
        assert_true(abs(scene.store.waiting_until().value() - want) < 1e-9)
        _ = scene.frame()
        assert_equal(scene.presented(n).value().opacity, 1.0)
    _ = scene.frame_at(1.2)
    assert_equal(len(scene.changed()), 0)
    _ = scene.frame_at(1.8)
    var mid = scene.presented(n).value().opacity
    assert_true(mid > 0.0 and mid < 1.0, "mid")
    _ = scene.frame_at(1.95)
    assert_equal(scene.presented(n).value().opacity, 0.0)
    assert_false(scene.store.is_animating(n, prop_OPACITY()))
    assert_false(scene.store.waiting_until())


def test_pulse_during_fade_out_restarts_enter_and_equal_targets_cancel_pending() raises:
    var fade = pulse_fade()
    var store = AnimationStore()
    var n = NodeId(203)
    var id = store.set(n, prop_OPACITY(), F32(0.0))
    var t = id.index_usize()
    var l = Int(store.t_lane0[t])
    _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
    store.tick_at(0.9)
    var mid = store.get(n, prop_OPACITY()).value().v
    assert_true(mid > 0.0 and mid < 1.0 and store.l_target[l] == 0.0, "mid")
    _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), fade.with_delay(0.8))
    assert_true(store.l_target[l] == 1.0 and store.is_moving(n, prop_OPACITY()))
    assert_true(abs(store.t_settle_at[t] - (0.9 + Float64(Float32(0.2)))) < 1e-9)
    assert_true(abs(store.t_next_due[t] - (0.9 + Float64(Float32(0.8)))) < 1e-9)
    store.tick_at(1.0)
    var rising = store.get(n, prop_OPACITY()).value().v
    assert_true(rising > mid and rising < 1.0, "rising")
    store.tick_at(1.15)
    assert_equal(store.get(n, prop_OPACITY()).value().v, 1.0)
    var tokened = fade.copy().completion(77)
    _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(0.0), tokened.with_delay(0.8))
    _ = store.pulse(n, prop_OPACITY(), F32(1.0), fade.copy(), F32(1.0), fade.with_delay(0.8))
    assert_true(store.t_next_due[t] == inf_f64())
    assert_false(store.waiting_until())
    store.tick_at(1.2)
    assert_true(store.is_settled(id))
    var saw = False
    for i in range(store.event_count()):
        match store.event(i):
            case MotionEvent.Completed(tok, _, _, fin):
                if tok == 77 and not fin:
                    saw = True
            case _:
                pass
    assert_true(saw)


def test_prop_mask_tracks_insert_remove_collision_and_compact() raises:
    """Partially applicable. Ported: a track is visible through `has_prop_bucket` after it is set and
    gone after its node is removed, and the removal of one of two tracks keeps the other readable. Not
    ported: the 128-bit bucket counters (`prop_mask`, `prop_counts`), the collision of props 64 and
    64+128, and the live compaction that follows them (not applicable)."""
    var s = AnimationStore()
    var n1 = NodeId(1)
    var n2 = NodeId(2)
    var p_low = Prop[F32].custom(64, PropClass.Opacity)
    var p_collide = Prop[F32].custom(64 + 128, PropClass.Opacity)
    assert_false(s.has_prop_bucket(p_low.id))
    _ = s.set(n1, p_low, F32(0.25))
    assert_true(s.has_prop_bucket(p_low.id))
    _ = s.set(n1, p_low, F32(0.75))
    _ = s.set(n2, p_collide, F32(1.0))
    assert_equal(s.get(n1, p_low).value().v, 0.75)
    assert_equal(s.get(n2, p_collide).value().v, 1.0)
    assert_false(s.get(n1, prop_OPACITY()))
    s.remove_node(n1)
    assert_false(s.get(n1, p_low))
    assert_equal(s.get(n2, p_collide).value().v, 1.0)


def test_is_node_animating_and_fused_fingerprint_match_across_active_counts() raises:
    """Partially applicable. Ported: `is_node_animating` across 1..6 active tracks and the property that
    animating only FRAME still counts as animating the node. Not ported: the fused fingerprint
    (`node_animating_and_fingerprint_except`), which Mojo does not have."""
    var store = AnimationStore()
    var probe = NodeId(99)
    assert_false(store.is_node_animating(probe))
    for k in range(1, 7):
        var id = NodeId(UInt64(k))
        _ = store.set(id, px(), F32(0.0))
        _ = store.animate(id, px(), F32(10.0 * Float32(k)), smooth())
        _ = store.set(id, prop_FRAME(), Rect(0.0, 0.0, 10.0, 10.0))
        for check in range(1, 9):
            assert_equal(store.is_node_animating(NodeId(UInt64(check))), check <= k, "k=" + String(k))

    var frame_only = NodeId(50)
    _ = store.set(frame_only, prop_FRAME(), Rect(0.0, 0.0, 10.0, 10.0))
    _ = store.animate(frame_only, prop_FRAME(), Rect(5.0, 0.0, 10.0, 10.0), smooth())
    assert_true(store.is_node_animating(frame_only))
    store.remove(frame_only, prop_FRAME())
    assert_false(store.is_node_animating(frame_only))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
