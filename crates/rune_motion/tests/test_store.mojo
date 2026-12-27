# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store/typed_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Store tests ported from typed_tests.rs (compaction/Scene/PhaseAnimator parts are not ported)."""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.curve import Anim, Curve, Decay, Blend, Velocity
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.spring import Spring
from rune_motion.store import *
from rune_motion.tokens import SMOOTH
from rune_motion.value import F32, Vec2


def px() -> Prop[F32]:
    return Prop[F32].custom(91, PropClass.Spatial)


def pxy() -> Prop[Vec2]:
    return Prop[Vec2].custom(92, PropClass.Spatial)


def smooth() -> Anim:
    return Anim.from_spring(SMOOTH())


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def check_empty(store: AnimationStore, node: NodeId) raises:
    assert_equal(store.track_len(), 0)
    assert_equal(store.active_len(), 0)
    assert_true(not store.get(node, px()))
    assert_true(not store.get(node, prop_OPACITY()))
    assert_true(not store.velocity(node, px()))
    assert_true(not store.sample(node, px()))
    assert_true(not store.sample_velocity(node, px()))
    assert_true(not store.sample_if_moving_at(node, px(), 0.5))
    assert_true(not store.origin(node, px()))
    assert_true(not store.target(node, px()))
    assert_true(not store.has(node, px()))
    assert_true(not store.is_animating(node, px()))
    assert_true(not store.is_moving(node, px()))
    assert_true(not store.is_lane_animating(node, pxy(), 0))
    assert_true(not store.is_node_animating(node))
    assert_true(not store.is_reflowing(node, px()))
    assert_true(not store.track_id(node, px()))


def test_empty_store_fast_outs_match_populated_then_cleared() raises:
    var n1 = NodeId(1)
    var n2 = NodeId(42)
    var fresh = AnimationStore()
    check_empty(fresh, n1)
    check_empty(fresh, n2)
    fresh.mark_reflow(n1, px())
    fresh.remove(n1, px())
    fresh.remove_node(n1)
    check_empty(fresh, n1)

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
    assert_true(Bool(cleared.sample_if_moving_at(n1, px(), 0.08)))
    cleared.remove(n1, px())
    assert_equal(cleared.track_len(), 1)
    cleared.remove_node(n2)
    check_empty(cleared, n1)
    check_empty(cleared, n2)


def test_dormant_settled_tracks_fast_out_active_queries() raises:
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
    assert_true(Bool(store.track_id(node, px())))
    assert_true(not store.is_animating(node, px()))
    assert_true(not store.is_moving(node, px()))
    assert_true(not store.is_lane_animating(node, px(), 0))
    assert_true(not store.is_node_animating(node))
    assert_true(not store.sample_if_moving_at(node, px(), 5.1))
    store.mark_reflow(node, px())
    assert_true(not store.is_reflowing(node, px()))


def test_sub_clock_scaling_and_nonfinite_time() raises:
    var store = AnimationStore()
    var keep = NodeId(1)
    store.set_node_time_scale(keep, 0.5)
    var kid = store.set(keep, px(), F32(0.0))
    _ = store.animate(keep, px(), F32(100.0), lin(1.0))
    store.tick_at(0.2)
    assert_true(abs(store.node_time_scale(keep) - 0.5) < 1e-6)
    assert_true(abs(store.node_time(keep) - 0.1) < 1e-12)
    store.tick_at(1.2)
    assert_true(abs(store.get(keep, px()).value().v - 60.0) < 1e-2)
    var now_before = store.now()
    var sub_before = store.node_time(keep)
    var bads: List[Float64] = [nan[DType.float64](), inf[DType.float64](), -inf[DType.float64]()]
    for i in range(len(bads)):
        store.set_time(bads[i])
        assert_equal(store.now(), now_before)
        assert_equal(store.node_time(keep), sub_before)
    # freeze, then unfreeze: holds exactly where it is
    store.set_node_time_scale(keep, 0.0)
    var held = store.get(keep, px()).value().v
    store.tick_at(5.0)
    assert_equal(store.get(keep, px()).value().v, held)
    assert_true(not store.running())
    store.set_node_time_scale(keep, 1.0)
    store.tick_at(10.0)
    assert_equal(store.get(keep, px()).value().v, 100.0)
    assert_true(store.is_settled(kid))


def test_non_finite_delays_normalize_to_zero() raises:
    var store = AnimationStore()
    var n = NodeId(50)
    var id = store.set(n, px(), F32(0.0))
    var l0 = Int(store.t_lane0[id.index_usize()])
    var bad: List[Float32] = [inf[DType.float32](), -inf[DType.float32](), nan[DType.float32]()]
    for idx in range(3):
        var target = (Float32(idx) + 1.0) * 10.0
        var t0 = store.now()
        _ = store.animate(n, px(), F32(target), lin(0.1).with_delay(bad[idx]))
        assert_equal(store.l_pending[l0], NONE)
        assert_true(not store.waiting_until())
        store.tick_at(t0 + 0.05)
        var mid = store.get(n, px()).value().v
        assert_true(mid > target - 10.0 and mid < target)
        store.tick_at(t0 + 0.2)
        assert_equal(store.get(n, px()).value().v, target)
        assert_true(store.is_settled(id))
        assert_equal(store.l_pending[l0], NONE)

    var n2 = NodeId(51)
    var id2 = store.set(n2, pxy(), Vec2(0.0, 0.0))
    var l2 = Int(store.t_lane0[id2.index_usize()])
    var t0 = store.now()
    store.animate_axes_2(
        id2.index_usize(), 20.0, 40.0, lin(0.1).with_delay(inf[DType.float32]()),
        lin(0.1).with_delay(nan[DType.float32]()), 0.0, 0.0,
    )
    assert_equal(store.l_pending[l2], NONE)
    assert_equal(store.l_pending[l2 + 1], NONE)
    store.tick_at(t0 + 0.2)
    assert_true(store.get(n2, pxy()).value() == Vec2(20.0, 40.0))
    assert_true(store.is_settled(id2))


def test_settled_mode_is_not_held_and_delayed_start_waits() raises:
    assert_true(not Mode.Settled.holds())
    assert_true(Mode.Frozen.holds())
    assert_true(Mode.Waiting.holds())
    var store = AnimationStore()
    var n1 = NodeId(1)
    var id1 = store.set(n1, px(), F32(0.0))
    _ = store.animate(n1, px(), F32(100.0), lin(0.5))
    store.set_time(1.0)
    match store.mode(id1.index_usize()):
        case Mode.Settled:
            pass
        case _:
            assert_true(False)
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
    # delayed start: waiting_until, then runs
    var n2 = NodeId(2)
    _ = store.set(n2, px(), F32(0.0))
    _ = store.animate(n2, px(), F32(10.0), lin(0.2).with_delay(0.5))
    store.tick_at(1.1)
    assert_equal(store.get(n2, px()).value().v, 0.0)
    assert_true(abs(store.waiting_until().value() - 1.5) < 1e-9)
    assert_equal(store.target(n2, px()).value().v, 10.0)
    store.tick_at(1.6)
    var mid = store.get(n2, px()).value().v
    assert_true(mid > 0.0 and mid < 10.0)
    store.tick_at(2.0)
    assert_equal(store.get(n2, px()).value().v, 10.0)


def test_retarget_keeps_position_and_velocity() raises:
    var store = AnimationStore()
    var n = NodeId(1)
    _ = store.set(n, px(), F32(0.0))
    _ = store.animate(n, px(), F32(100.0), smooth())
    store.tick_at(0.1)
    var x0 = store.sample(n, px()).value().v
    var v0 = store.sample_velocity(n, px()).value().v
    _ = store.animate(n, px(), F32(-50.0), smooth())
    var x1 = store.sample(n, px()).value().v
    var v1 = store.sample_velocity(n, px()).value().v
    assert_true(abs(x0 - x1) < 1e-3)
    assert_true(abs(v0 - v1) < 1e-2)
    store.tick_at(10.0)
    assert_equal(store.get(n, px()).value().v, -50.0)


def test_additive_tween_stack_and_completion_tokens() raises:
    var store = AnimationStore()
    var n = NodeId(3)
    _ = store.set(n, px(), F32(0.0))
    _ = store.animate(n, px(), F32(10.0), lin(0.2).completion(7))
    store.tick_at(0.1)
    _ = store.animate(n, px(), F32(20.0), lin(0.2).completion(8))
    var done7 = False
    var done8 = False
    store.tick_at(0.15)
    for i in range(store.event_count()):
        match store.event(i):
            case MotionEvent.Completed(tok, _, _, fin):
                if tok == 7:
                    done7 = not fin
            case _:
                pass
    assert_true(done7)  # replaced before finishing
    store.tick_at(1.0)
    for i in range(store.event_count()):
        match store.event(i):
            case MotionEvent.Completed(tok, _, _, fin):
                if tok == 8:
                    done8 = fin
            case _:
                pass
    assert_true(done8)
    assert_equal(store.get(n, px()).value().v, 20.0)


def test_release_decay_clamped_lands_on_bound() raises:
    var store = AnimationStore()
    var n = NodeId(4)
    _ = store.set(n, px(), F32(10.0))
    _ = store.release(
        n, px(), F32(2000.0),
        release_decay_clamped(Decay.IOS_NORMAL(), F32(0.0), F32(100.0), SMOOTH()),
    )
    store.tick_at(30.0)
    assert_true(not store.running())
    assert_equal(store.get(n, px()).value().v, 100.0)
    var m = NodeId(5)
    _ = store.set(m, px(), F32(10.0))
    _ = store.release(m, px(), F32(100.0), release_decay(Decay.IOS_NORMAL()))
    store.tick_at(60.0)
    assert_true(abs(store.get(m, px()).value().v - (10.0 + 100.0 / 2.002002)) < 0.05)


def test_reduced_motion_makes_spatial_instant_and_fades_opacity() raises:
    var store = AnimationStore()
    store.set_reduced_motion(True)
    var n = NodeId(6)
    _ = store.set(n, px(), F32(0.0))
    _ = store.set(n, prop_OPACITY(), F32(0.0))
    _ = store.animate(n, px(), F32(100.0), smooth())
    _ = store.animate(n, prop_OPACITY(), F32(1.0), smooth())
    store.tick_at(0.01)
    assert_equal(store.get(n, px()).value().v, 100.0)
    var o = store.get(n, prop_OPACITY()).value().v
    assert_true(o > 0.0 and o < 1.0)
    store.tick_at(0.2)
    assert_equal(store.get(n, prop_OPACITY()).value().v, 1.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
