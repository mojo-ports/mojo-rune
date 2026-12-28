# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/presence_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Presence tests (presence_tests.rs, 12 upstream tests): child entrances under entering or fading parents,
reduce motion, blur on entrance, exit and swap, PresenceSlab compaction, insert_resting_child parity and
presence_gen bookkeeping. Scene internals that the port does not have (PresenceSlot::LandedTransition,
the rest of the Scene node arrays) are left out and noted in each test."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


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
        parent,
        spec(0.0, 0.0, 200.0, 200.0).with_transition(Transition.move_edge(Edge.Leading)),
        Mount.Animated,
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
        assert_equal(scene.presences_live_len(), 0)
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
    assert_equal(scene.presences_live_len(), 0)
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
    assert_equal(scene.presences_live_len(), 0)


def test_reduced_motion_is_the_only_path_that_drops_presence_blur_and_compacts_slab() raises:
    var scene = Scene()
    var tr = Transition.opacity().combined(Transition.blur(2.0))
    var travel = LayoutAnim.from_spring(Spring.snappy(0.25, 0.0))
    scene.set_reduced_motion(True)
    for i in range(16):
        scene.insert(NodeId(1 + UInt64(i)), spec(Float32(i) * 24.0, 0.0, 20.0, 20.0).with_transition(tr), Mount.Animated)
    _ = scene.frame_at(0.05)
    for i in range(16):
        assert_equal(scene.presented(NodeId(1 + UInt64(i))).value().blur, 0.0)
    for i in range(12):
        var from_ = NodeId(100 + UInt64(i) * 2)
        var to = NodeId(101 + UInt64(i) * 2)
        scene.insert(from_, spec(0.0, 40.0, 32.0, 20.0).with_transition(tr), Mount.Initial)
        scene.insert(to, spec(80.0, 40.0, 32.0, 20.0).with_transition(tr), Mount.Initial)
        scene.match_geometry(from_, to, travel)
        assert_true(scene.phase(to).value() == Phase.Entering())
    _ = scene.frame_at(0.1)
    for i in range(12):
        assert_equal(scene.presented(NodeId(101 + UInt64(i) * 2)).value().blur, 0.0)
    _ = scene.frame_at(6.0)
    assert_equal(scene.presences_live_len(), 0)


def test_scaled_child_under_fading_ancestor_compacts_presence_slab_after_landing() raises:
    var scene = Scene()
    scene.insert(NodeId(99_999), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = scene.frame_at(0.0)
    var parent = NodeId(1)
    var child = NodeId(2)
    scene.insert(parent, spec(0.0, 0.0, 200.0, 200.0), Mount.Animated)
    scene.insert(
        child,
        spec(20.0, 20.0, 80.0, 80.0)
        .with_parent(parent)
        .with_transition(Transition.scale(0.96).combined(Transition.opacity())),
        Mount.Animated,
    )
    _ = scene.frame_at(0.0)
    assert_true(scene.phase(child).value() == Phase.Entering())
    assert_equal(scene.presented(child).value().opacity, 1.0)
    assert_true(abs(scene.presented(child).value().transform.scale.x - 0.96) < 1e-4)
    _ = scene.frame_at(4.0)
    assert_true(scene.phase(parent).value() == Phase.Present())
    assert_true(scene.phase(child).value() == Phase.Present())
    # Upstream also asserts PresenceSlot::LandedTransition here; the port has no PresenceSlot enum.
    assert_equal(scene.presences_live_len(), 0)


def test_insert_resting_child_matches_insert_delayed_bit_for_bit() raises:
    var fast = Scene()
    var slow = Scene()
    var p1 = NodeId(1)
    var c2 = NodeId(2)
    var c3 = NodeId(3)
    var g4 = NodeId(4)
    var g5 = NodeId(5)

    # Root.
    _ = fast.insert_resting_child(
        p1, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 400.0, 300.0), 1.0, Corners.all(0.0),
        Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    slow.insert_delayed(p1, NodeSpec(Rect(0.0, 0.0, 400.0, 300.0)), Mount.Initial, 0.0)

    # Child with fill, radius, opacity and ride_trailing.
    var s_p1 = fast.slot_of(p1).value()
    _ = fast.insert_resting_child(
        c2, Optional[NodeId](p1), Optional[UInt32](s_p1), Rect(8.0, 12.0, 120.0, 32.0), 0.75,
        Corners.all(4.0), Color.rgba(0.2, 0.5, 0.8, 0.9), Optional[Transition](), True, 0.5,
    )
    slow.insert_delayed(
        c2,
        NodeSpec(Rect(8.0, 12.0, 120.0, 32.0)).with_parent(p1).with_opacity(0.75).with_radius(Corners.all(4.0))
        .with_fill(Color.rgba(0.2, 0.5, 0.8, 0.9)),
        Mount.Initial, 0.0,
    )
    slow.set_ride_trailing(c2, True)
    slow.set_ride_vertical(c2, 0.5)

    # Child with an identity transition.
    _ = fast.insert_resting_child(
        c3, Optional[NodeId](p1), Optional[UInt32](s_p1), Rect(8.0, 50.0, 120.0, 32.0), 1.0,
        Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](Transition.identity()), False, 0.0,
    )
    slow.insert_delayed(
        c3, NodeSpec(Rect(8.0, 50.0, 120.0, 32.0)).with_parent(p1).with_transition(Transition.identity()),
        Mount.Initial, 0.0,
    )

    # Grandchild with a scale anchor, under c2.
    var s_c2 = fast.slot_of(c2).value()
    _ = fast.insert_resting_child(
        g4, Optional[NodeId](c2), Optional[UInt32](s_c2), Rect(4.0, 4.0, 40.0, 16.0), 1.0,
        Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](Transition.scale_anchor(0.95, Vec2(0.25, 0.75))), False, 1.0,
    )
    slow.insert_delayed(
        g4,
        NodeSpec(Rect(4.0, 4.0, 40.0, 16.0)).with_parent(c2)
        .with_transition(Transition.scale_anchor(0.95, Vec2(0.25, 0.75))),
        Mount.Initial, 0.0,
    )
    slow.set_ride_vertical(g4, 1.0)

    # Grandchild with a reveal, under c2.
    _ = fast.insert_resting_child(
        g5, Optional[NodeId](c2), Optional[UInt32](s_c2), Rect(48.0, 4.0, 60.0, 16.0), 0.5,
        Corners.all(4.0), Color.rgba(0.9, 0.1, 0.2, 1.0), Optional[Transition](Transition.reveal(Edge.Top)), True, 0.0,
    )
    slow.insert_delayed(
        g5,
        NodeSpec(Rect(48.0, 4.0, 60.0, 16.0)).with_parent(c2).with_opacity(0.5).with_radius(Corners.all(4.0))
        .with_fill(Color.rgba(0.9, 0.1, 0.2, 1.0)).with_transition(Transition.reveal(Edge.Top)),
        Mount.Initial, 0.0,
    )
    slow.set_ride_trailing(g5, True)

    var live: List[NodeId] = [p1, c2, c3, g4, g5]
    assert_equal(fast.mutation_gen(), slow.mutation_gen())
    assert_equal(fast.presence_gen(), slow.presence_gen())
    assert_equal(fast.len(), slow.len())
    for k in range(len(live)):
        var id = live[k]
        assert_equal(fast.slot(id).value(), slow.slot(id).value())
        assert_true(fast.phase(id).value() == slow.phase(id).value())
        assert_equal(fast.nodes[fast.slot(id).value()].parent, slow.nodes[slow.slot(id).value()].parent)

    # Unmount c3 and re-mount a recycled slot with a stale parent hint: the hint is validated and the
    # real parent slot is used, so both scenes still agree.
    fast.unmount(c3)
    slow.unmount(c3)
    var s_stale = fast.insert_resting_child(
        NodeId(6), Optional[NodeId](p1), Optional[UInt32](s_c2), Rect(8.0, 90.0, 100.0, 24.0), 1.0,
        Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    slow.insert_delayed(NodeId(6), NodeSpec(Rect(8.0, 90.0, 100.0, 24.0)).with_parent(p1), Mount.Initial, 0.0)
    assert_equal(fast.slot(NodeId(6)).value(), Int(s_stale))
    assert_equal(fast.mutation_gen(), slow.mutation_gen())
    assert_equal(fast.presence_gen(), slow.presence_gen())
    assert_equal(fast.len(), slow.len())

    _ = fast.frame_at(0.0)
    _ = slow.frame_at(0.0)
    for k in range(len(live)):
        if live[k] == c3:
            continue
        var fp = fast.presented(live[k]).value()
        var sp = slow.presented(live[k]).value()
        assert_equal(fp.rect.x.to_bits[DType.uint32](), sp.rect.x.to_bits[DType.uint32]())
        assert_equal(fp.rect.y.to_bits[DType.uint32](), sp.rect.y.to_bits[DType.uint32]())
        assert_equal(fp.opacity.to_bits[DType.uint32](), sp.opacity.to_bits[DType.uint32]())
        assert_true(fp.phase == sp.phase)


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
    scene.animate(a, prop_OPACITY(), F32(0.4), lin(0.4))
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
