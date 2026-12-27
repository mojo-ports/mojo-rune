# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/{phase,presence,layout,frame,props}_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scene tests: the phase state machine, presence, layout/travel and frame tests that do not need the
resting tier, external slots or compaction (those are not ported)."""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan, isfinite, isnan
from rune_motion.curve import Anim, Curve, Decay, Velocity
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_phase import *
from rune_motion.scene_types import *
from rune_motion.snap import snap_rect
from rune_motion.spring import Spring
from rune_motion.store import MotionEvent
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def roll() -> Transition:
    var t = Transition.roll(Edge.Top)
    t.insertion = t.insertion.kit_rules(False)
    t.removal = t.removal.kit_rules(True)
    return t


def opacity_at(state: Presence, p: Float32) -> Float32:
    return lerp_fx(state.at0, state.at1, p)[0]


def retires(acts: List[Act]) -> Bool:
    for i in range(len(acts)):
        match acts[i]:
            case Act.Retire():
                return True
            case _:
                pass
    return False


def mount_ev(ins: Effect, animate: Bool, fx: Optional[Anim]) -> Event:
    return Event.Mount(MountEv(ins, animate, Anim.INSTANT(), fx.copy()))


def exit_ev(p: Float32, p_fx: Float32, rem: Effect, fx: Optional[Anim]) -> Event:
    return Event.Exit(ExitEv(p, p_fx, rem, Anim.INSTANT(), fx.copy()))


def revive_ev(p: Float32, p_fx: Float32, ins: Effect, fx: Optional[Anim]) -> Event:
    return Event.Revive(ReviveEv(p, p_fx, ins, Anim.INSTANT(), fx.copy()))


# --- phase_tests.rs


def test_roll_exit_mid_entrance_keeps_opacity_continuous() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(state, generation, mount_ev(t.insertion, True, Optional[Anim]()))
    var ps: List[Float32] = [0.2, 0.5, 0.7, 0.95]
    for k in range(len(ps)):
        var p = ps[k]
        var s = state
        var before = opacity_at(s, p)
        _ = step(s, generation, exit_ev(p, p, t.removal, Optional[Anim]()))
        assert_true(s.exiting())
        assert_true(abs(opacity_at(s, p) - before) < 1e-4)


def test_roll_revive_mid_exit_keeps_opacity_continuous() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(state, generation, mount_ev(t.insertion, False, Optional[Anim]()))
    _ = step(state, generation, exit_ev(1.0, 1.0, t.removal, Optional[Anim]()))
    var ps: List[Float32] = [0.35, 0.6, 0.9]
    for k in range(len(ps)):
        var p = ps[k]
        var s = state
        var before = opacity_at(s, p)
        _ = step(s, generation, revive_ev(p, p, t.insertion, Optional[Anim]()))
        assert_true(s.entering())
        assert_true(abs(opacity_at(s, p) - before) < 1e-4)


def test_faded_retires_a_roll_exit_once_its_window_has_closed() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(state, generation, mount_ev(t.insertion, False, Optional[Anim]()))
    _ = step(state, generation, exit_ev(1.0, 1.0, t.removal, Optional[Anim]()))
    assert_true(retires(step(state, generation, Event.Faded(0.29))))
    assert_true(not retires(step(state, generation, Event.Faded(0.6))))


def test_reduced_sample_keeps_a_stationary_crossfade_whole() raises:
    var t = roll()
    var ins = fx_of(t.insertion)
    var rem = fx_of(t.removal)
    var ps: List[Float32] = [0.0, 0.1, 0.3, 0.5, 0.8, 1.0]
    for k in range(len(ps)):
        var p = ps[k]
        var incoming = sample_fx_split(ins, fx_id(), p, p, True)
        var outgoing = sample_fx_split(rem, fx_id(), 1.0 - p, 1.0 - p, True)
        assert_true(abs(incoming[0] + outgoing[0] - 1.0) < 1e-6)
        for j in range(1, 11):
            assert_equal(incoming[j], fx_id()[j])


def test_lerp_fx_is_exact_at_both_ends() raises:
    var a = fx_id()
    a[0] = 0.0
    var los: List[Float32] = [0.45, 0.0, 1.0, 0.5]
    var his: List[Float32] = [1.0, 0.3, 1.0, 0.5]
    for k in range(4):
        a[9] = los[k]
        a[10] = his[k]
        assert_equal(lerp_fx(a, fx_id(), 0.0)[0], 0.0)
        assert_equal(lerp_fx(a, fx_id(), 1.0)[0], 1.0)
    a[9] = 0.45
    a[10] = 1.0
    assert_equal(lerp_fx(a, fx_id(), 0.4)[0], 0.0)


def test_move_edge_fade_last_stays_opaque_across_travel_and_fades_at_end() raises:
    var t = Transition.move_edge(Edge.Leading).fade_last(0.01)
    var ins = t.insertion.kit_rules(False)
    var rem = t.removal.kit_rules(True)
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(state, generation, mount_ev(ins, False, Optional[Anim]()))
    _ = step(state, generation, exit_ev(1.0, 1.0, rem, Optional[Anim]()))
    var travel: List[Float32] = [1.0, 0.9, 0.5, 0.1, 0.02, 0.01]
    for k in range(len(travel)):
        var p = travel[k]
        assert_equal(opacity_at(state, p), 1.0)
        assert_true(not retires(step(state, generation, Event.Faded(p))))
    var prev = Float32(1.0)
    var sliver: List[Float32] = [0.009, 0.007, 0.005, 0.003, 0.001, 0.0]
    for k in range(len(sliver)):
        var op = opacity_at(state, sliver[k])
        assert_true(isfinite(op) and op >= 0.0 and op <= 1.0)
        assert_true(op < prev)
        prev = op
    assert_true(abs(opacity_at(state, 0.005) - 0.5) < 1e-6)
    assert_equal(opacity_at(state, 0.0), 0.0)
    assert_true(retires(step(state, generation, Event.Faded(0.0))))


def test_fade_last_edge_inputs_never_produce_nan_or_divide_by_zero() raises:
    var fractions: List[Float32] = [0.0, -0.5, -10.0, 1e-6, 0.01, 1.0, 2.0, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    var ps: List[Float32] = [0.0, 0.0005, 0.001, 0.005, 0.01, 0.5, 1.0]
    for f in range(len(fractions)):
        var fraction = fractions[f]
        var rem = Transition.move_edge(Edge.Leading).fade_last(fraction).removal.kit_rules(True)
        var at0 = fx_of(rem)
        for k in range(len(ps)):
            var op = lerp_fx(at0, fx_id(), ps[k])[0]
            assert_true(isfinite(op) and op >= 0.0 and op <= 1.0)
        assert_equal(lerp_fx(at0, fx_id(), 0.0)[0], 0.0)
        assert_equal(lerp_fx(at0, fx_id(), 1.0)[0], 1.0)
        if fraction <= 0.0:
            assert_equal(lerp_fx(at0, fx_id(), 0.01)[0], 1.0)
            assert_equal(lerp_fx(at0, fx_id(), 0.5)[0], 1.0)


def test_scene_move_edge_fade_last_keeps_exit_opaque_until_leaving_footprint() raises:
    var scene = Scene()
    var pane = NodeId(1)
    var rect = Rect(0.0, 0.0, 200.0, 400.0)
    scene.set_transition_motion(pane, lin(0.2), lin(0.2))
    scene.insert(
        pane, NodeSpec(rect).with_transition(Transition.move_edge(Edge.Leading).fade_last(0.01)), Mount.Initial
    )
    _ = scene.frame_at(0.0)
    scene.remove(pane)
    var ts: List[Float64] = [0.05, 0.10, 0.15, 0.19]
    for k in range(len(ts)):
        var out = scene.frame_at(ts[k])
        var found = False
        for j in range(len(out.changed)):
            if out.changed[j].node == pane:
                found = True
                assert_equal(out.changed[j].opacity, 1.0)
                assert_true(out.changed[j].rect.x < 0.0)
        assert_true(found)
        assert_equal(len(out.exited), 0)
    var out = scene.frame_at(0.199)
    var op = Float32(-1.0)
    for j in range(len(out.changed)):
        if out.changed[j].node == pane:
            op = out.changed[j].opacity
    assert_true(op > 0.0 and op < 1.0)
    var out2 = scene.frame_at(0.201)
    assert_equal(len(out2.exited), 1)
    assert_true(out2.exited[0] == pane)


def test_split_presence_exit_and_revive_keep_spatial_and_effects_continuous() raises:
    var t = Transition.blur_replace()
    var ins = t.insertion.kit_rules(False)
    var rem = t.removal.kit_rules(True)
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(state, generation, mount_ev(ins, True, Optional[Anim](Anim.INSTANT())))
    var ps: List[Float32] = [0.25, 0.8, 0.5, 1.0]
    var pfs: List[Float32] = [0.9, 0.3, 1.0, 0.4]
    var lanes: List[Int] = [0, 1, 6]
    for c in range(4):
        var p = ps[c]
        var p_fx = pfs[c]
        var s = state
        var before = lerp_fx_split(s.at0, s.at1, p, p_fx)
        _ = step(s, generation, exit_ev(p, p_fx, rem, Optional[Anim](Anim.INSTANT())))
        assert_true(s.exiting())
        var after = lerp_fx_split(s.at0, s.at1, p, p_fx)
        for j in range(3):
            assert_true(abs(after[lanes[j]] - before[lanes[j]]) < 1e-4)
        var rp = Float32(0.7)
        var rp_fx = Float32(0.25)
        var before_rev = lerp_fx_split(s.at0, s.at1, rp, rp_fx)
        _ = step(s, generation, revive_ev(rp, rp_fx, ins, Optional[Anim](Anim.INSTANT())))
        assert_true(s.entering())
        var after_rev = lerp_fx_split(s.at0, s.at1, rp, rp_fx)
        for j in range(3):
            assert_true(abs(after_rev[lanes[j]] - before_rev[lanes[j]]) < 1e-4)


# --- presence_tests.rs


def test_a_child_under_a_removed_parent_roots_instead_of_panicking() raises:
    var scene = Scene()
    var gone = NodeId(7)
    scene.insert(gone, spec(0.0, 0.0, 10.0, 10.0), Mount.Initial)
    scene.unmount(gone)
    assert_true(not scene.slot(gone))
    var child = NodeId(8)
    scene.insert(child, spec(0.0, 0.0, 5.0, 5.0).with_parent(gone), Mount.Initial)
    var i = scene.slot(child).value()
    assert_true(scene.nodes[i].alive)
    assert_equal(scene.nodes[i].parent, UInt32.max_finite)


def test_child_scale_entrance_plays_under_entering_fading_parent_without_doubling_fade() raises:
    var scene = Scene()
    var parent = NodeId(1)
    var card = NodeId(2)
    var label = NodeId(3)
    scene.insert(NodeId(99), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.insert(parent, spec(0.0, 0.0, 400.0, 400.0), Mount.Animated)
    scene.insert(
        card,
        spec(50.0, 50.0, 100.0, 100.0).with_parent(parent).with_transition(
            Transition.scale(0.9).combined(Transition.opacity())
        ),
        Mount.Animated,
    )
    scene.insert(label, spec(10.0, 10.0, 40.0, 20.0).with_parent(card), Mount.Animated)
    _ = scene.frame_at(0.0)
    var pp0 = scene.presented(parent).value()
    var cp0 = scene.presented(card).value()
    var lp0 = scene.presented(label).value()
    assert_true(pp0.phase == Phase.Entering())
    assert_true(pp0.opacity < 1e-3)
    assert_true(cp0.phase == Phase.Entering())
    assert_true(abs(cp0.transform.scale.x - 0.9) < 1e-4)
    assert_equal(cp0.opacity, 1.0)
    assert_true(lp0.phase == Phase.Present())
    assert_equal(lp0.opacity, 1.0)
    _ = scene.frame_at(1.0 / 60.0)
    var cp1 = scene.presented(card).value()
    assert_true(cp1.transform.scale.x > 0.9 and cp1.transform.scale.x < 1.0)
    assert_equal(cp1.opacity, 1.0)
    _ = scene.frame_at(2.0)
    assert_true(scene.phase(parent).value() == Phase.Present())
    assert_true(scene.phase(card).value() == Phase.Present())
    assert_true(abs(scene.presented(card).value().transform.scale.x - 1.0) < 1e-4)
    scene.remove(card)
    _ = scene.frame_at(2.0 + 0.05)
    var ex = scene.presented(card).value()
    assert_true(ex.phase.is_exiting())
    assert_true(ex.transform.scale.x < 1.0)
    assert_true(ex.opacity < 1.0)


def test_child_scale_keeps_its_fade_under_non_fading_entering_parent() raises:
    var scene = Scene()
    var parent = NodeId(10)
    var card = NodeId(11)
    scene.insert(NodeId(99), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.insert(
        parent, spec(0.0, 0.0, 200.0, 200.0).with_transition(Transition.move_edge(Edge.Leading)), Mount.Animated
    )
    scene.insert(
        card,
        spec(20.0, 20.0, 80.0, 80.0).with_parent(parent).with_transition(Transition.scale(0.9)),
        Mount.Animated,
    )
    _ = scene.frame_at(0.0)
    var pp = scene.presented(parent).value()
    var cp = scene.presented(card).value()
    assert_equal(pp.opacity, 1.0)
    assert_true(cp.phase == Phase.Entering())
    assert_true(abs(cp.transform.scale.x - 0.9) < 1e-4)
    assert_true(cp.opacity < 1e-3)


def test_child_offset_reveal_and_delay_play_under_entering_parent() raises:
    var scene = Scene()
    var parent = NodeId(20)
    var slid = NodeId(21)
    var wiped = NodeId(22)
    var delayed = NodeId(23)
    scene.insert(NodeId(99), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.insert(parent, spec(0.0, 0.0, 300.0, 300.0), Mount.Animated)
    scene.insert(
        slid,
        spec(0.0, 10.0, 100.0, 40.0).with_parent(parent).with_transition(Transition.offset(0.0, 20.0)),
        Mount.Animated,
    )
    scene.insert(
        wiped,
        spec(0.0, 60.0, 100.0, 40.0).with_parent(parent).with_transition(Transition.reveal(Edge.Top)),
        Mount.Animated,
    )
    scene.insert_delayed(delayed, spec(0.0, 110.0, 100.0, 40.0).with_parent(parent), Mount.Animated, 0.15)
    _ = scene.frame_at(0.0)
    assert_true(scene.phase(slid).value() == Phase.Entering())
    assert_true(abs(scene.presented(slid).value().rect.y - 30.0) < 1e-3)
    assert_true(scene.phase(wiped).value() == Phase.Entering())
    assert_true(scene.presented(wiped).value().mask.inset.v[3] > 30.0)
    assert_true(scene.phase(delayed).value() == Phase.Entering())
    assert_equal(scene.presented(delayed).value().opacity, 0.0)
    _ = scene.frame_at(0.05)
    assert_equal(scene.presented(delayed).value().opacity, 0.0)
    _ = scene.frame_at(0.20)
    assert_true(scene.presented(delayed).value().opacity > 0.0)


def test_plain_children_ride_entering_parent_and_nested_exit_unmounts_subtree() raises:
    var scene = Scene()
    var parent = NodeId(30)
    var plain_child = NodeId(31)
    var plain_grand = NodeId(32)
    var scaled_child = NodeId(33)
    scene.insert(NodeId(99), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.insert(parent, spec(0.0, 0.0, 200.0, 200.0), Mount.Animated)
    scene.insert(plain_child, spec(0.0, 0.0, 100.0, 100.0).with_parent(parent), Mount.Animated)
    scene.insert(plain_grand, spec(0.0, 0.0, 50.0, 50.0).with_parent(plain_child), Mount.Animated)
    scene.insert(
        scaled_child,
        spec(10.0, 10.0, 80.0, 80.0).with_parent(parent).with_transition(Transition.scale(0.9)),
        Mount.Animated,
    )
    _ = scene.frame_at(0.0)
    assert_true(scene.phase(parent).value() == Phase.Entering())
    assert_true(scene.phase(plain_child).value() == Phase.Present())
    assert_true(scene.phase(plain_grand).value() == Phase.Present())
    assert_true(scene.phase(scaled_child).value() == Phase.Entering())
    _ = scene.frame_at(2.0)
    scene.remove(parent)
    var t = Float64(2.0)
    while t < 3.0:
        t += 1.0 / 120.0
        var out = scene.frame_at(t)
        var hit = False
        for j in range(len(out.exited)):
            if out.exited[j] == parent:
                hit = True
        if hit:
            break
    assert_true(not scene.contains(parent))
    assert_true(not scene.contains(plain_child))
    assert_true(not scene.contains(plain_grand))
    assert_true(not scene.contains(scaled_child))


def test_child_mounting_under_exiting_parent_rides_exit_even_with_own_entrance() raises:
    var scene = Scene()
    var parent = NodeId(40)
    var scaled = NodeId(41)
    var delayed = NodeId(42)
    scene.insert(parent, spec(0.0, 0.0, 200.0, 200.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.remove(parent)
    scene.insert(
        scaled,
        spec(10.0, 10.0, 60.0, 60.0).with_parent(parent).with_transition(Transition.scale(0.9)),
        Mount.Animated,
    )
    scene.insert_delayed(delayed, spec(10.0, 80.0, 60.0, 40.0).with_parent(parent), Mount.Animated, 0.1)
    _ = scene.frame_at(0.0)
    assert_true(scene.phase(scaled).value() == Phase.Present())
    assert_true(scene.phase(delayed).value() == Phase.Present())


def test_reduced_motion_suppresses_child_spatial_entrance_without_doubling_fade() raises:
    var scene = Scene()
    scene.set_reduced_motion(True)
    var fade_parent = NodeId(50)
    var fade_child = NodeId(51)
    var slide_parent = NodeId(52)
    var slide_child = NodeId(53)
    scene.insert(NodeId(99), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.insert(fade_parent, spec(0.0, 0.0, 200.0, 200.0), Mount.Animated)
    scene.insert(
        fade_child,
        spec(20.0, 20.0, 80.0, 80.0).with_parent(fade_parent).with_transition(
            Transition.scale(0.9).combined(Transition.opacity())
        ),
        Mount.Animated,
    )
    scene.insert(
        slide_parent,
        spec(220.0, 0.0, 200.0, 200.0).with_transition(Transition.move_edge(Edge.Leading)),
        Mount.Animated,
    )
    scene.insert(
        slide_child,
        spec(20.0, 20.0, 80.0, 80.0).with_parent(slide_parent).with_transition(Transition.scale(0.9)),
        Mount.Animated,
    )
    _ = scene.frame_at(0.0)
    var fp = scene.presented(fade_parent).value()
    var fc = scene.presented(fade_child).value()
    assert_true(fp.phase == Phase.Entering())
    assert_true(fp.opacity < 1e-3)
    assert_true(fc.phase == Phase.Present())
    assert_equal(fc.transform.scale.x, 1.0)
    assert_equal(fc.opacity, 1.0)
    var sc = scene.presented(slide_child).value()
    assert_true(sc.phase == Phase.Entering())
    assert_equal(sc.transform.scale.x, 1.0)
    assert_true(sc.opacity < 1e-3)
    _ = scene.frame_at(0.09)
    var fp_mid = scene.presented(fade_parent).value()
    var sc_mid = scene.presented(slide_child).value()
    assert_true(fp_mid.opacity > 0.3 and fp_mid.opacity < 0.7)
    assert_true(sc_mid.opacity > 0.3 and sc_mid.opacity < 0.7)
    assert_equal(sc_mid.transform.scale.x, 1.0)
    _ = scene.frame_at(0.25)
    assert_true(scene.phase(fade_parent).value() == Phase.Present())
    assert_true(scene.phase(slide_child).value() == Phase.Present())


def test_presence_blur_never_drops_for_any_count_entrance_exit_or_swap() raises:
    var tr = Transition.scale(0.96).combined(Transition.opacity()).combined(Transition.blur(2.0))
    var counts: List[UInt64] = [1, 8, 9, 64, 100, 256]
    for c in range(len(counts)):
        var n = counts[c]
        var scene = Scene()
        for i in range(n):
            scene.insert_delayed(
                NodeId(1 + i),
                spec(Float32(i % 10) * 30.0, Float32(i // 10) * 20.0, 24.0, 16.0).with_transition(tr),
                Mount.Animated,
                Float32(i) * 0.008,
            )
        _ = scene.frame_at(0.0)
        for i in range(n):
            var p = scene.presented(NodeId(1 + i)).value()
            assert_true(p.phase == Phase.Entering())
            assert_true(p.blur > 1.5)
        var last_mid = Float64(n - 1) * 0.008 + 0.05
        _ = scene.frame_at(last_mid)
        assert_true(scene.presented(NodeId(n)).value().blur > 0.1)
        _ = scene.frame_at(last_mid + 6.0)
    var scene = Scene()
    for i in range(256):
        scene.insert(
            NodeId(1 + UInt64(i)),
            spec(Float32(i % 16) * 10.0, Float32(i // 16) * 10.0, 10.0, 10.0).with_transition(tr),
            Mount.Initial,
        )
    var explicit_id = NodeId(256)
    scene.set(explicit_id, prop_BLUR(), F32(3.0))
    _ = scene.frame_at(0.0)
    for i in range(256):
        scene.remove(NodeId(1 + UInt64(i)))
    _ = scene.frame_at(0.05)
    for i in range(255):
        assert_true(scene.presented(NodeId(1 + UInt64(i))).value().blur > 0.0)
    assert_true(scene.presented(explicit_id).value().blur >= 3.0 - 1e-4)
    _ = scene.frame_at(4.0)
    for i in range(50):
        scene.insert(
            NodeId(10000 + UInt64(i)), spec(Float32(i) * 10.0, 0.0, 10.0, 10.0).with_transition(tr), Mount.Initial
        )
    _ = scene.frame_at(5.0)
    for i in range(50):
        scene.remove(NodeId(10000 + UInt64(i)))
        scene.insert(
            NodeId(20000 + UInt64(i)), spec(Float32(i) * 10.0, 20.0, 10.0, 10.0).with_transition(tr), Mount.Animated
        )
    _ = scene.frame_at(5.05)
    for i in range(50):
        assert_true(scene.presented(NodeId(10000 + UInt64(i))).value().blur > 0.0)
        assert_true(scene.presented(NodeId(20000 + UInt64(i))).value().blur > 0.0)
    _ = scene.frame_at(10.0)


def test_presence_gen_tracks_presence_and_stays_constant_on_steady_steps() raises:
    var scene = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    scene.insert(a, spec(0.0, 0.0, 120.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    var g1 = scene.presence_gen()
    var mut_before = scene.mutation_gen()
    scene.insert(a, spec(0.0, 0.0, 120.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    assert_true(scene.mutation_gen() != mut_before)
    assert_equal(scene.presence_gen(), g1)
    scene.animate(a, prop_OPACITY(), F32(0.4), Anim.from_curve(Curve.linear(0.4)))
    _ = scene.frame_at(0.0)
    _ = scene.frame_at(0.1)
    _ = scene.frame_at(0.2)
    _ = scene.frame_at(1.0)
    assert_equal(scene.presence_gen(), g1)
    var tween = lin(0.5)
    scene.set_transition_motion(b, tween, tween)
    scene.insert(b, spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)
    _ = scene.frame_at(1.0)
    assert_true(scene.phase(b).value() == Phase.Entering())
    var g2 = scene.presence_gen()
    assert_true(g2 > g1)
    _ = scene.frame_at(1.1)
    assert_true(scene.phase(b).value() == Phase.Entering())
    assert_equal(scene.presence_gen(), g2)
    _ = scene.frame_at(2.0)
    assert_true(scene.phase(b).value() == Phase.Present())
    var g3 = scene.presence_gen()
    assert_true(g3 > g2)
    scene.remove(b)
    assert_true(scene.phase(b).value().is_exiting())
    var g4 = scene.presence_gen()
    assert_true(g4 > g3)
    _ = scene.frame_at(2.05)
    assert_true(scene.phase(b).value().is_exiting())
    assert_equal(scene.presence_gen(), g4)
    scene.insert(b, spec(0.0, 0.0, 40.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)
    assert_true(scene.phase(b).value() == Phase.Entering())
    var g5 = scene.presence_gen()
    assert_true(g5 > g4)
    _ = scene.frame_at(3.0)
    assert_true(scene.phase(b).value() == Phase.Present())
    scene.remove(b)
    var g6 = scene.presence_gen()
    _ = scene.frame_at(4.0)
    assert_true(not scene.contains(b))
    var g7 = scene.presence_gen()
    assert_true(g7 > g6)
    scene.reenter(a)
    var g8 = scene.presence_gen()
    assert_true(g8 > g7)
    scene.unmount(a)
    assert_true(scene.presence_gen() > g8)


# --- layout_tests.rs / frame_tests.rs / props.rs tests


def completed(s: Scene) -> List[Tuple[UInt64, Bool]]:
    var out = List[Tuple[UInt64, Bool]]()
    for k in range(s.store.event_count()):
        match s.store.event(k):
            case MotionEvent.Completed(token, _, _, finished):
                out.append((token, finished))
            case _:
                pass
    return out^


def test_instant_frame_cancels_active_spring_immediately() raises:
    var scene = Scene()
    var id = NodeId(1)
    var r0 = Rect(0.0, 0.0, 100.0, 40.0)
    var r_target = Rect(200.0, 40.0, 140.0, 60.0)
    var r_snap = Rect(150.0, 20.0, 120.0, 50.0)
    scene.insert(id, NodeSpec(r0), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.set_frame(id, r_target, LayoutAnim.from_spring(Spring(0.4, 0.0)))
    var mid = scene.frame_at(0.06)
    assert_true(mid.animating)
    var mid_x = scene.presented(id).value().rect.x
    assert_true(mid_x > 0.0 and mid_x < 200.0)
    scene.set_frame(id, r_snap, LayoutAnim.INSTANT())
    var landed = scene.frame_at(0.06)
    assert_true(not landed.animating)
    assert_true(scene.presented(id).value().rect == r_snap)
    scene.set_frame(id, r_target, LayoutAnim.from_spring(Spring(0.4, 0.0)))
    assert_true(scene.frame_at(0.12).animating)
    scene.set_frame(id, r_target, LayoutAnim.INSTANT())
    assert_true(not scene.frame_at(0.12).animating)
    assert_true(scene.presented(id).value().rect == r_target)
    scene.keep_flights(True)
    scene.set_frame(id, r0, LayoutAnim.from_spring(Spring(0.4, 0.0)))
    assert_true(scene.frame_at(0.18).animating)
    scene.set_frame(id, r0, LayoutAnim.INSTANT())
    assert_true(scene.frame_at(0.20).animating)


def test_active_non_animating_node_instant_frame_keeps_zero_tracks() raises:
    var scene = Scene()
    var root = NodeId(1)
    var child = NodeId(2)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 400.0, 300.0)), Mount.Initial)
    scene.insert(child, NodeSpec(Rect(10.0, 10.0, 80.0, 30.0)).with_parent(root), Mount.Initial)
    _ = scene.frame_at(0.0)
    assert_equal(scene.store.track_len(), 0)
    var c1 = Rect(50.0, 40.0, 120.0, 36.0)
    scene.set_frame(child, c1, LayoutAnim.INSTANT())
    var out = scene.frame_at(1.0 / 60.0)
    assert_true(not out.animating)
    assert_equal(scene.store.track_len(), 0)
    assert_true(scene.presented(child).value().rect == c1)
    var pc = scene.paint_changed()
    assert_equal(len(pc), 1)
    assert_true(pc[0] == child)
    var c2 = Rect(90.0, 60.0, 140.0, 40.0)
    scene.land_frame(child, c2)
    scene.present()
    assert_equal(scene.store.track_len(), 0)
    assert_true(scene.presented(child).value().rect == c2)


def test_store_mut_live_spring_cancelled_by_instant_set_frame_to_current_frame() raises:
    var r_a = Rect(0.0, 0.0, 80.0, 30.0)
    var r_b = Rect(20.0, 30.0, 100.0, 40.0)
    var r_c = Rect(220.0, 90.0, 160.0, 60.0)
    var scene = Scene()
    var active_id = NodeId(1)
    scene.insert(active_id, NodeSpec(r_b), Mount.Initial)
    _ = scene.frame_at(0.0)
    _ = scene.store_mut().set(active_id, prop_FRAME(), r_b)
    _ = scene.store_mut().animate(active_id, prop_FRAME(), r_c, Anim.from_spring(Spring.smooth()))
    scene.set_frame(active_id, r_b, LayoutAnim.INSTANT())
    var out = scene.frame_at(0.05)
    assert_true(not out.animating)
    assert_true(scene.presented(active_id).value().rect == r_b)
    var keep_scene = Scene()
    var keep_id = NodeId(3)
    keep_scene.insert(keep_id, NodeSpec(r_b), Mount.Initial)
    _ = keep_scene.frame_at(0.0)
    keep_scene.keep_flights(True)
    _ = keep_scene.store_mut().set(keep_id, prop_FRAME(), r_a)
    _ = keep_scene.store_mut().animate(keep_id, prop_FRAME(), r_b, Anim.from_spring(Spring(0.4, 0.0)))
    keep_scene.set_frame(keep_id, r_b, LayoutAnim.INSTANT())
    assert_true(keep_scene.frame_at(0.05).animating)


def test_mid_flight_set_frame_with_identical_target_preserves_completion_and_edges() raises:
    var r0 = Rect(0.0, 0.0, 60.0, 40.0)
    var r_ulp = Rect(1024.0, 1024.0, 20.1, 20.1)
    var scene = Scene()
    var id = NodeId(1)
    scene.insert(id, NodeSpec(r0), Mount.Initial)
    _ = scene.frame_at(0.0)
    var anim = Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(22)
    scene.set_frame(id, r_ulp, LayoutAnim.new(anim))
    _ = scene.frame_at(0.04)
    assert_true(scene.store.is_animating(id, prop_FRAME()))
    assert_equal(len(completed(scene)), 0)
    scene.set_frame(id, r_ulp, LayoutAnim.new(anim))
    _ = scene.frame_at(0.08)
    assert_equal(len(completed(scene)), 0)
    _ = scene.frame_at(0.14)
    var c = completed(scene)
    assert_equal(len(c), 1)
    assert_true(c[0][0] == 22 and c[0][1])
    scene.set_frame(id, r_ulp, LayoutAnim.new(anim))
    _ = scene.frame_at(0.20)
    assert_equal(len(completed(scene)), 0)
    assert_true(not scene.store.is_animating(id, prop_FRAME()))

    var r2 = Rect(40.0, 20.0, 100.0, 50.0)
    var vscene = Scene()
    var u_id = NodeId(2)
    var d_id = NodeId(3)
    vscene.insert(u_id, NodeSpec(r0), Mount.Initial)
    vscene.insert(d_id, NodeSpec(r0), Mount.Initial)
    _ = vscene.frame_at(0.0)
    var u_anim = Anim.from_curve(Curve.tween(0.12, Easing.Linear())).with_velocity(Velocity.Uniform(40.0)).completion(31)
    var d_anim = Anim.from_curve(Curve.Decay(Decay.IOS_FAST())).with_velocity(Velocity.Uniform(120.0)).completion(32)
    vscene.set_frame(u_id, r2, LayoutAnim.new(u_anim))
    vscene.set_frame(d_id, r2, LayoutAnim.new(d_anim))
    _ = vscene.frame_at(0.04)
    assert_true(vscene.store.is_animating(d_id, prop_FRAME()))
    assert_equal(len(completed(vscene)), 0)
    var decay_pos_before = vscene.store.sample(d_id, prop_FRAME()).value()
    vscene.set_frame(u_id, r2, LayoutAnim.new(u_anim))
    vscene.set_frame(d_id, r2, LayoutAnim.new(d_anim))
    assert_true(vscene.store.sample(d_id, prop_FRAME()).value() == decay_pos_before)
    var all = List[Tuple[UInt64, Bool]]()
    for st in range(3, 121):
        _ = vscene.frame_at(Float64(st) * 0.02)
        var cc = completed(vscene)
        for j in range(len(cc)):
            all.append(cc[j])
    assert_equal(len(all), 2)
    var has31 = False
    var has32 = False
    for j in range(len(all)):
        if all[j][0] == 31 and all[j][1]:
            has31 = True
        if all[j][0] == 32 and all[j][1]:
            has32 = True
    assert_true(has31 and has32)

    var rec = Scene()
    var rid = NodeId(4)
    rec.insert(rid, NodeSpec(r2), Mount.Initial)
    _ = rec.frame_at(0.0)
    _ = rec.store_mut().set(rid, prop_FRAME(), r0)
    rec.set_frame(rid, r2, LayoutAnim.new(Anim.from_curve(Curve.tween(0.10, Easing.Linear())).completion(41)))
    _ = rec.frame_at(0.05)
    assert_true(rec.store.is_animating(rid, prop_FRAME()))
    assert_equal(len(completed(rec)), 0)
    _ = rec.frame_at(0.12)
    var c41 = completed(rec)
    assert_equal(len(c41), 1)
    assert_true(c41[0][0] == 41 and c41[0][1])
    assert_true(rec.presented(rid).value().rect == r2)
    rec.set_frame(rid, r0, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(42)))
    _ = rec.frame_at(0.15)
    assert_true(rec.store.is_animating(rid, prop_FRAME()))
    rec.set_frame(rid, r0, LayoutAnim.INSTANT())
    _ = rec.frame_at(0.16)
    assert_true(not rec.store.is_animating(rid, prop_FRAME()))
    assert_true(rec.presented(rid).value().rect == r0)
    var c42 = completed(rec)
    assert_equal(len(c42), 1)
    assert_true(c42[0][0] == 42 and not c42[0][1])

    var stale = Scene()
    var sid = NodeId(5)
    var other = NodeId(6)
    stale.insert(sid, NodeSpec(r0), Mount.Initial)
    stale.insert(other, NodeSpec(r0), Mount.Initial)
    _ = stale.frame_at(0.0)
    stale.set_frame(sid, r2, LayoutAnim.new(lin(0.10)))
    _ = stale.frame_at(0.02)
    stale.store_mut().remove(sid, prop_FRAME())
    _ = stale.store_mut().set(other, prop_OPACITY(), F32(0.5))
    _ = stale.store_mut().set(sid, prop_FRAME(), r0)
    stale.set_frame(sid, r2, LayoutAnim.new(Anim.from_curve(Curve.tween(0.10, Easing.Linear())).completion(43)))
    _ = stale.frame_at(0.06)
    assert_true(stale.store.is_animating(sid, prop_FRAME()))
    _ = stale.frame_at(0.14)
    var c43 = completed(stale)
    assert_equal(len(c43), 1)
    assert_true(c43[0][0] == 43 and c43[0][1])
    assert_true(stale.presented(sid).value().rect == r2)


def test_match_geometry_completion_fires_once_at_settle_normal_and_reduced_motion() raises:
    var scene = Scene()
    var a1 = NodeId(1)
    var b1 = NodeId(2)
    scene.insert(
        a1, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_radius(Corners.all(8.0)).with_fill(Color.BLACK()), Mount.Initial
    )
    scene.insert(
        b1, NodeSpec(Rect(160.0, 0.0, 80.0, 40.0)).with_radius(Corners.all(8.0)).with_fill(Color.BLACK()), Mount.Initial
    )
    _ = scene.frame_at(0.0)
    scene.match_geometry(
        a1, b1, LayoutAnim.new(Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(77)).screen()
    )
    _ = scene.frame_at(0.0)
    assert_equal(len(completed(scene)), 0)
    _ = scene.frame_at(0.06)
    assert_equal(len(completed(scene)), 0)
    _ = scene.frame_at(0.14)
    var c = completed(scene)
    assert_equal(len(c), 1)
    assert_true(c[0][0] == 77 and c[0][1])

    var a2 = NodeId(3)
    var b2 = NodeId(4)
    scene.insert(
        a2, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_radius(Corners.all(4.0)).with_fill(Color.BLACK()), Mount.Initial
    )
    scene.insert(
        b2, NodeSpec(Rect(160.0, 0.0, 80.0, 40.0)).with_radius(Corners.all(12.0)).with_fill(Color.WHITE()), Mount.Initial
    )
    _ = scene.frame_at(0.14)
    scene.match_geometry(
        a2, b2, LayoutAnim.new(Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(78)).screen()
    )
    _ = scene.frame_at(0.14)
    assert_equal(len(completed(scene)), 0)
    _ = scene.frame_at(0.28)
    var c2 = completed(scene)
    assert_equal(len(c2), 1)
    assert_true(c2[0][0] == 78 and c2[0][1])

    # Reduce Motion: attaches to FadeIn, once at fade settle.
    var rm = Scene()
    rm.set_reduced_motion(True)
    var r_from = NodeId(10)
    var r_to = NodeId(11)
    rm.insert(r_from, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    rm.insert(r_to, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    _ = rm.frame_at(0.0)
    rm.match_geometry(
        r_from, r_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(77)).screen()
    )
    _ = rm.frame_at(0.0)
    assert_equal(len(completed(rm)), 0)
    _ = rm.frame_at(0.08)
    assert_equal(len(completed(rm)), 0)
    _ = rm.frame_at(0.25)
    var c3 = completed(rm)
    assert_equal(len(c3), 1)
    assert_true(c3[0][0] == 77 and c3[0][1])

    var r_from2 = NodeId(12)
    var r_to2 = NodeId(13)
    rm.insert(r_from2, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    rm.insert(r_to2, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    rm.set_transition_motion(r_to2, Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(55), lin(0.12))
    _ = rm.frame_at(0.30)
    rm.match_geometry(
        r_from2, r_to2, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(79)).screen()
    )
    _ = rm.frame_at(0.30)
    var c4 = completed(rm)
    assert_equal(len(c4), 1)
    assert_true(c4[0][0] == 79 and c4[0][1])
    _ = rm.frame_at(0.50)
    var c5 = completed(rm)
    assert_equal(len(c5), 1)
    assert_true(c5[0][0] == 55 and c5[0][1])

    # Already-entering node carrying its own entrance token.
    var m_from = NodeId(14)
    var m_to = NodeId(15)
    rm.insert(m_from, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    _ = rm.frame_at(0.60)
    rm.set_transition_motion(m_to, Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(55), lin(0.12))
    rm.insert(m_to, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Animated)
    rm.match_geometry(
        m_from, m_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(79)).screen()
    )
    _ = rm.frame_at(0.60)
    var c6 = completed(rm)
    assert_equal(len(c6), 1)
    assert_true(c6[0][0] == 79 and c6[0][1])
    _ = rm.frame_at(0.80)
    var c7 = completed(rm)
    assert_equal(len(c7), 1)
    assert_true(c7[0][0] == 55 and c7[0][1])

    # Split presence tracks where spatial PRESENCE already owns token 77.
    var s_from = NodeId(16)
    var s_to = NodeId(17)
    rm.insert(s_from, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
    _ = rm.frame_at(0.90)
    rm.set_transition_motion(s_to, Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(77), lin(0.12))
    rm.set_transition_opacity_motion(s_to, lin(0.12), lin(0.12))
    rm.insert(s_to, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Animated)
    rm.match_geometry(
        s_from, s_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(77)).screen()
    )
    _ = rm.frame_at(0.90)
    assert_equal(len(completed(rm)), 0)
    _ = rm.frame_at(1.10)
    var c8 = completed(rm)
    assert_equal(len(c8), 1)
    assert_true(c8[0][0] == 77 and c8[0][1])

    # Both split tracks carry token 77: deduplicate and fire once.
    var mounts: List[Mount] = [Mount.Animated, Mount.Initial]
    for idx in range(2):
        var base_t = 1.20 + Float64(idx) * 0.30
        var d_from = NodeId(20 + UInt64(idx) * 2)
        var d_to = NodeId(21 + UInt64(idx) * 2)
        rm.insert(d_from, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), Mount.Initial)
        _ = rm.frame_at(base_t)
        rm.set_transition_motion(d_to, Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(77), lin(0.12))
        rm.set_transition_opacity_motion(d_to, Anim.from_curve(Curve.tween(0.12, Easing.Linear())).completion(77), lin(0.12))
        rm.insert(d_to, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.opacity()), mounts[idx])
        rm.match_geometry(
            d_from, d_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(77)).screen()
        )
        _ = rm.frame_at(base_t)
        assert_equal(len(completed(rm)), 0)
        _ = rm.frame_at(base_t + 0.20)
        var cd = completed(rm)
        assert_equal(len(cd), 1)
        assert_true(cd[0][0] == 77 and cd[0][1])

    # Transition.none(): skips FadeIn, completes immediately.
    for idx in range(2):
        var base_t = 1.90 + Float64(idx) * 0.30
        var i_from = NodeId(30 + UInt64(idx) * 2)
        var i_to = NodeId(31 + UInt64(idx) * 2)
        rm.insert(i_from, NodeSpec(Rect(0.0, 0.0, 40.0, 40.0)).with_transition(Transition.none()), Mount.Initial)
        _ = rm.frame_at(base_t)
        rm.insert(i_to, NodeSpec(Rect(160.0, 0.0, 40.0, 40.0)).with_transition(Transition.none()), mounts[idx])
        rm.match_geometry(
            i_from, i_to, LayoutAnim.new(Anim.from_curve(Curve.tween(0.20, Easing.Linear())).completion(88)).screen()
        )
        var out = rm.frame_at(base_t)
        assert_true(not out.animating)
        var p = rm.presented(i_to).value()
        assert_true(p.phase == Phase.Present())
        assert_equal(p.opacity, 1.0)
        var ci = completed(rm)
        assert_equal(len(ci), 1)
        assert_true(ci[0][0] == 88 and ci[0][1])


def test_exact_rect_preserves_unquantized_shown_rect() raises:
    var scales: List[Float32] = [1.0, 1.5, 2.0]
    for si in range(3):
        var scale = scales[si]
        var scene = Scene()
        scene.set_pixel_scale(scale)
        var parent = NodeId(1)
        var child = NodeId(2)
        var p_frame = Rect(1.1111, 2.2222, 200.0, 200.0)
        var c_frame = Rect(11.2345, 2.5669, 48.0049, 48.0049)
        scene.insert(parent, NodeSpec(p_frame), Mount.Initial)
        scene.insert(child, NodeSpec(c_frame).with_parent(parent), Mount.Initial)
        assert_true(not scene.exact_rect(child))
        _ = scene.frame_at(0.0)
        var expected = Rect(p_frame.x + c_frame.x, p_frame.y + c_frame.y, c_frame.w, c_frame.h)
        var exact = scene.exact_rect(child).value()
        var snapped = scene.presented(child).value().rect
        assert_true(exact == expected)
        assert_true(snapped != exact)
        var off = Vec2(0.0031, -0.0027)
        scene.set(child, prop_OFFSET(), off)
        _ = scene.frame_at(1.0 / 60.0)
        var expected_off = Rect(
            Float32(Float64(p_frame.x) + Float64(c_frame.x) + Float64(off.x)),
            Float32(Float64(p_frame.y) + Float64(c_frame.y) + Float64(off.y)),
            c_frame.w,
            c_frame.h,
        )
        assert_true(scene.exact_rect(child).value() == expected_off)
        scene.unmount(child)
        assert_true(not scene.exact_rect(child))


def test_counter_slide_cancels_bit_identically_across_binade_boundaries() raises:
    var scales: List[Float32] = [1.0, 1.5, 2.0]
    var bases: List[Float32] = [240.3, 250.25, 255.75, 490.3, 505.25, 511.75]
    for si in range(3):
        for bi in range(6):
            var scale = scales[si]
            var base_x = bases[bi]
            var scene = Scene()
            scene.set_pixel_scale(scale)
            var ancestor = NodeId(1)
            var label = NodeId(2)
            var base_text = NodeId(3)
            var sheen = NodeId(4)
            var lit = NodeId(5)
            var lit_text = NodeId(6)
            scene.insert(ancestor, NodeSpec(Rect(0.0, 0.0, 900.0, 80.0)), Mount.Initial)
            scene.insert(label, NodeSpec(Rect(base_x, 12.25, 160.0, 20.0)).with_parent(ancestor), Mount.Initial)
            scene.insert(base_text, NodeSpec(Rect(0.0, 0.0, 160.0, 20.0)).with_parent(label), Mount.Initial)
            scene.insert(sheen, NodeSpec(Rect(0.0, 0.0, 48.0, 20.0)).with_parent(label), Mount.Initial)
            scene.insert(lit, NodeSpec(Rect(0.0, 0.0, 48.0, 20.0)).with_parent(sheen), Mount.Initial)
            scene.insert(lit_text, NodeSpec(Rect(0.0, 0.0, 160.0, 20.0)).with_parent(lit), Mount.Initial)
            _ = scene.frame_at(0.0)
            for st in range(1, 41):
                var ow = Float32(-48.0) + Float32(st) * 5.7131
                scene.set(sheen, prop_OFFSET(), Vec2(ow, 0.0))
                scene.set(lit, prop_OFFSET(), Vec2(-ow, 0.0))
                _ = scene.frame_at(Float64(st) / 60.0)
                assert_equal(
                    scene.exact_rect(lit_text).value().x.to_bits[DType.uint32](),
                    scene.exact_rect(base_text).value().x.to_bits[DType.uint32](),
                )
                assert_equal(
                    scene.presented(lit_text).value().rect.x.to_bits[DType.uint32](),
                    scene.presented(base_text).value().rect.x.to_bits[DType.uint32](),
                )
                assert_true(not scene.rest(lit_text))
                var pc = scene.paint_changed()
                for j in range(len(pc)):
                    assert_true(pc[j] != lit_text)
            scene.animate(ancestor, prop_OFFSET(), Vec2(14.3, 0.0), Anim.from_spring(Spring(0.3, 0.0)))
            for st in range(1, 21):
                var ow = Float32(-48.0) + Float32(st) * 11.317
                scene.set(sheen, prop_OFFSET(), Vec2(ow, 0.0))
                scene.set(lit, prop_OFFSET(), Vec2(-ow, 0.0))
                _ = scene.frame_at(1.0 + Float64(st) / 60.0)
                assert_equal(
                    scene.exact_rect(lit_text).value().x.to_bits[DType.uint32](),
                    scene.exact_rect(base_text).value().x.to_bits[DType.uint32](),
                )
                var er_a = scene.exact_rest(lit_text)
                var er_b = scene.exact_rest(base_text)
                assert_equal(Bool(er_a), Bool(er_b))
                if er_a:
                    assert_equal(
                        er_a.value().x.to_bits[DType.uint32](), er_b.value().x.to_bits[DType.uint32]()
                    )
                var r_a = scene.rest(lit_text)
                var r_b = scene.rest(base_text)
                assert_equal(Bool(r_a), Bool(r_b))
                if r_a:
                    assert_equal(r_a.value().x.to_bits[DType.uint32](), r_b.value().x.to_bits[DType.uint32]())


def test_rest_omits_same_grid_cell_deltas_while_preserving_exact_rest_and_multi_cell_motion() raises:
    var scene = Scene()
    scene.set_pixel_scale(2.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 200.0, 400.0, 50.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.animate(id, prop_OFFSET(), Vec2(0.0, 1.0), lin(1.0))
    var target = Rect(0.0, 201.0, 400.0, 50.0)
    _ = scene.frame_at(127.0 / 128.0)
    assert_true(scene.presented(id).value().rect == Rect(0.0, 200.0 + 127.0 / 128.0, 400.0, 50.0))
    assert_true(scene.rest(id).value() == target)
    assert_true(scene.exact_rest(id).value() == target)
    _ = scene.frame_at(0.998)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    assert_true(scene.exact_rect(id).value() != target)
    _ = scene.frame_at(1.0 - 1.0 / 65536.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    assert_equal(scene.exact_rect(id).value().y, Float32(201.0) - Float32(1.0) / Float32(65536.0))


def test_rest_uses_last_presented_pixel_scale_and_snaps_fractional_targets() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.animate(id, prop_OFFSET(), Vec2(0.0, 1.0), lin(1.0))
    _ = scene.frame_at(0.994)
    var target = Rect(0.0, 1.0, 40.0, 20.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    scene.set_pixel_scale(4.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    scene.present()
    assert_true(scene.presented(id).value().rect == Rect(0.0, 254.0 / 256.0, 40.0, 20.0))
    assert_true(scene.rest(id).value() == target)
    var frac_id = NodeId(2)
    scene.insert(frac_id, NodeSpec(Rect(0.0, 200.0, 400.0, 50.0)), Mount.Initial)
    _ = scene.frame_at(2.0)
    scene.set_pixel_scale(2.0)
    scene.animate(frac_id, prop_OFFSET(), Vec2(0.0, 1.01), lin(1.0))
    _ = scene.frame_at(2.5)
    var exact_target = Rect(0.0, 201.01, 400.0, 50.0)
    var snapped_target = snap_rect(exact_target, 2.0)
    assert_true(snapped_target != exact_target)
    assert_true(scene.rest(frac_id).value() == snapped_target)
    assert_true(scene.exact_rest(frac_id).value() == exact_target)


def test_custom_prop_ticks_stay_self_only_without_cascading_to_descendants() raises:
    var custom_min = Prop[F32].custom(64, PropClass.Other)
    var custom_w = Prop[F32].custom(103, PropClass.Shape)
    var scene = Scene()
    var root = NodeId(1)
    var child = NodeId(2)
    var grand = NodeId(3)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 200.0, 120.0)), Mount.Initial)
    scene.insert(child, NodeSpec(Rect(10.0, 12.0, 80.0, 30.0)).with_parent(root), Mount.Initial)
    scene.insert(grand, NodeSpec(Rect(4.0, 6.0, 24.0, 12.0)).with_parent(child), Mount.Initial)
    _ = scene.frame_at(0.0)
    var before_c = scene.presented(child).value()
    scene.set(root, custom_min, F32(0.0))
    scene.animate(root, custom_min, F32(1.0), Anim.from_spring(Spring.smooth()))
    scene.set(root, custom_w, F32(200.0))
    scene.animate(root, custom_w, F32(320.0), Anim.from_spring(Spring.smooth()))
    var ri = scene.slot(root).value()
    assert_true((not scene.nodes[ri].dirty) and scene.nodes[ri].paint_dirty)
    assert_true(scene.frame_at(1.0 / 60.0).animating)
    assert_equal(len(scene.changed()), 1)
    assert_true(scene.changed()[0].node == root)
    var w1 = scene.store.get(root, custom_w).value().v
    assert_true(w1 > 200.0 and w1 < 320.0)
    assert_equal(scene.get(root, custom_w).value().v, w1)
    assert_true(scene.frame_at(2.0 / 60.0).animating)
    assert_equal(len(scene.changed()), 1)
    var w2 = scene.store.get(root, custom_w).value().v
    assert_true(w2 > w1 and w2 < 320.0)
    assert_true(scene.presented(child).value().rect == before_c.rect)
    assert_true(not scene.frame_at(10.0).animating)
    assert_equal(len(scene.changed()), 1)
    assert_equal(scene.store.get(root, custom_w).value().v, 320.0)
    scene.land_frame(root, Rect(20.0, 0.0, 320.0, 120.0))
    scene.present()
    assert_equal(scene.presented(child).value().rect.x, 30.0)


def test_is_resting_at_tracks_presence_frame_and_active_animations() raises:
    var s = Scene()
    var id = NodeId(1)
    var r0 = Rect(0.0, 0.0, 40.0, 20.0)
    var r1 = Rect(10.0, 0.0, 40.0, 20.0)
    assert_true(not s.is_resting_at(id, r0))
    s.insert(id, NodeSpec(r0), Mount.Initial)
    assert_true(s.is_resting_at(id, r0))
    assert_true(not s.is_resting_at(id, r1))
    s.set_frame(id, r1, LayoutAnim.from_spring(Spring.smooth()))
    assert_true(not s.is_resting_at(id, r0))
    assert_true(not s.is_resting_at(id, r1))
    _ = s.frame_at(5.0)
    assert_true(s.is_resting_at(id, r1))
    s.animate(id, prop_OPACITY(), F32(0.5), Anim.from_spring(Spring.smooth()))
    assert_true(not s.is_resting_at(id, r1))
    _ = s.frame_at(10.0)
    assert_true(s.is_resting_at(id, r1))
    s.remove(id)
    assert_true(not s.is_resting_at(id, r1))


def test_shortest_angle_and_blend_rotation_guard_non_finite() raises:
    from rune_motion.scene import shortest_angle_delta, blend_rotation
    var bad: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for k in range(3):
        var b = bad[k]
        assert_equal(shortest_angle_delta(b, 0.5), 0.0)
        assert_equal(shortest_angle_delta(0.5, b), 0.0)
        assert_equal(shortest_angle_delta(b, b), 0.0)
        assert_equal(blend_rotation(b, b, 0.5), 0.0)
        assert_equal(blend_rotation(b, 1.2, 0.5), 1.2)
        assert_equal(blend_rotation(0.4, b, 0.5), 0.4)
    assert_equal(blend_rotation(nan[DType.float32](), inf[DType.float32](), 0.5), 0.0)
    assert_equal(blend_rotation(0.4, 1.2, -inf[DType.float32]()), 0.4)
    assert_equal(blend_rotation(0.4, 1.2, inf[DType.float32]()), 1.2)
    assert_equal(blend_rotation(0.4, 1.2, nan[DType.float32]()), 1.2)
    assert_equal(blend_rotation(0.3, 0.9, 0.0), 0.3)
    assert_equal(blend_rotation(0.3, 0.9, 1.0), 0.9)
    assert_equal(shortest_angle_delta(0.0, 3.1415927), 3.1415927)
    assert_equal(shortest_angle_delta(0.0, -3.1415927), 3.1415927)
    assert_equal(shortest_angle_delta(0.0, 6.2831855), 0.0)
    assert_equal(blend_rotation(0.0, 2.0, 3.4028235e38), 2.0)
    assert_equal(blend_rotation(0.0, 2.0, -3.4028235e38), 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
