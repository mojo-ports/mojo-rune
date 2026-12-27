# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting_tests.rs and props.rs tests
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier tests: a lazily mounted static tree answers every query like an eagerly mounted one,
promotes only when something animates it, and counts match (`resting_len`, `materialized_len`).
Storage-only upstream tests (byte footprint, epoch wrap, scratch-buffer capacity, 150k-node growth)
have no counterpart: the tier here is logical (see scene.mojo header)."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.trace import MotionTrace, TraceHeader
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def b(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def sig(p: Presented) -> String:
    var s = String(p.node.v, " ", b(p.rect.x), " ", b(p.rect.y), " ", b(p.rect.w), " ", b(p.rect.h), " ", b(p.opacity))
    s += String(" ", b(p.transform.translate.x), " ", b(p.transform.translate.y), " ", b(p.transform.scale.x), " ", b(p.transform.scale.y))
    s += String(" ", b(p.transform.rotate), " ", b(p.anchor.x), " ", b(p.anchor.y), " ", b(p.blur), " ", p.flags, " ", b(p.draw))
    s += String(" ", b(p.fill.r), " ", b(p.fill.g), " ", b(p.fill.b), " ", b(p.fill.a))
    for j in range(4):
        s += String(" ", b(p.radius.v[j]))
    if p.parent:
        s += String(" p", p.parent.value().v)
    return s


def assert_same(a: Scene, e: Scene, id: NodeId) raises:
    var ap = a.presented(id)
    var ep = e.presented(id)
    assert_true(Bool(ap) == Bool(ep))
    if ap:
        assert_equal(sig(ap.value()), sig(ep.value()))
    assert_true(a.exact_rect(id) == e.exact_rect(id))
    assert_true(a.world(id) == e.world(id))


def lazy(mut s: Scene, id: UInt64, parent: Optional[UInt64], r: Rect, op: Float32 = 1.0, rad: Float32 = 0.0):
    var p = Optional[NodeId]()
    if parent:
        p = Optional[NodeId](NodeId(parent.value()))
    _ = s.insert_lazy_resting(
        NodeId(id), p, Optional[UInt32](), r, op, Corners.all(rad), Color.TRANSPARENT(), Optional[Transition](), False, 0.0
    )


def eager(mut s: Scene, id: UInt64, parent: Optional[UInt64], r: Rect, op: Float32 = 1.0, rad: Float32 = 0.0):
    var sp = NodeSpec(r).with_opacity(op).with_radius(Corners.all(rad))
    if parent:
        sp = sp^.with_parent(NodeId(parent.value()))
    s.insert(NodeId(id), sp, Mount.Initial)


def sm() -> Anim:
    return Anim.from_spring(SMOOTH())


def test_static_tree_stays_unmaterialized_and_matches_eager_bit_for_bit() raises:
    var lz = Scene()
    var eg = Scene()
    lz.set_pixel_scale(1.5)
    eg.set_pixel_scale(1.5)
    comptime N = 300
    var root_r = Rect(0.0, 0.0, 800.0, 60000.0)
    lazy(lz, 1, Optional[UInt64](), root_r)
    eager(eg, 1, Optional[UInt64](), root_r)
    for k in range(1, N):
        var r = Rect(8.0, Float32(k - 1) * 24.5, 784.0, 22.0)
        var op = Float32(0.8) if k % 17 == 0 else Float32(1.0)
        var rad = Float32(4.0) if k % 11 == 0 else Float32(0.0)
        lazy(lz, UInt64(k + 1), Optional[UInt64](1), r, op, rad)
        eager(eg, UInt64(k + 1), Optional[UInt64](1), r, op, rad)
    assert_equal(lz.len(), N)
    assert_equal(lz.materialized_len(), 0)
    assert_equal(lz.resting_len(), N)
    assert_true(not lz.presented(NodeId(1)))
    var out = lz.frame_at(0.0)
    assert_equal(len(out.changed), 0)  # a lazy mount emits nothing
    assert_equal(len(out.exited), 0)
    assert_true(not out.animating)
    assert_equal(lz.materialized_len(), 0)
    _ = eg.frame_at(0.0)
    for k in range(N):
        var id = NodeId(UInt64(k + 1))
        assert_true(lz.contains(id))
        assert_true(lz.phase(id).value() == Phase.Present())
        assert_same(lz, eg, id)
        assert_true(lz.exact_x_f64(id) == eg.exact_x_f64(id))
        assert_true(lz.exact_y_f64(id) == eg.exact_y_f64(id))
        assert_true(lz.anchor_frac(id) == eg.anchor_frac(id))
        assert_true(lz.get(id, prop_OPACITY()).value().v == eg.get(id, prop_OPACITY()).value().v)
        assert_true(lz.get(id, prop_FRAME()).value() == eg.get(id, prop_FRAME()).value())


def test_resting_node_promotes_lazily_on_frame_2_and_animates_without_jump() raises:
    var lz = Scene()
    var eg = Scene()
    var root_r = Rect(10.0, 20.0, 400.0, 300.0)
    var card_r0 = Rect(12.0, 16.0, 100.0, 40.0)
    var child_r = Rect(4.0, 6.0, 40.0, 16.0)
    lazy(lz, 1, Optional[UInt64](), root_r)
    lazy(lz, 2, Optional[UInt64](1), card_r0, 1.0, 6.0)
    lazy(lz, 3, Optional[UInt64](2), child_r)
    eager(eg, 1, Optional[UInt64](), root_r)
    eager(eg, 2, Optional[UInt64](1), card_r0, 1.0, 6.0)
    eager(eg, 3, Optional[UInt64](2), child_r)
    _ = lz.frame_at(0.0)
    _ = eg.frame_at(0.0)
    assert_equal(lz.materialized_len(), 0)
    var card_r1 = Rect(112.0, 16.0, 160.0, 40.0)
    lz.set_frame(NodeId(2), card_r1, LayoutAnim.from_spring(SMOOTH()))
    eg.set_frame(NodeId(2), card_r1, LayoutAnim.from_spring(SMOOTH()))
    lz.animate(NodeId(2), prop_OPACITY(), F32(0.25), sm())
    eg.animate(NodeId(2), prop_OPACITY(), F32(0.25), sm())
    assert_equal(lz.resting_len(), 1)  # the root and the card's child: the card promoted its ancestor chain only
    for step in range(1, 21):
        var t = Float64(step) / 60.0
        _ = lz.frame_at(t)
        _ = eg.frame_at(t)
        for id in range(1, 4):
            assert_same(lz, eg, NodeId(UInt64(id)))
            assert_true(lz.rest(NodeId(UInt64(id))) == eg.rest(NodeId(UInt64(id))))
        var pc = lz.paint_changed()
        var seen = False
        for j in range(len(pc)):
            if pc[j] == NodeId(3):
                seen = True
        assert_true(seen)


def test_parent_instant_size_only_resize_keeps_resting_children_unmaterialized() raises:
    var s = Scene()
    s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 400.0, 300.0)), Mount.Initial)
    for k in range(128):
        lazy(s, UInt64(100 + k), Optional[UInt64](1), Rect(8.0, Float32(k) * 20.0, 200.0, 18.0))
    _ = s.frame_at(0.0)
    assert_equal(s.materialized_len(), 1)
    assert_equal(s.resting_len(), 128)
    s.set_frame(NodeId(1), Rect(0.0, 0.0, 640.0, 480.0), LayoutAnim.INSTANT())
    _ = s.frame_at(1.0 / 60.0)
    assert_equal(s.materialized_len(), 1)
    assert_equal(s.resting_len(), 128)
    # A moving parent promotes its resting children.
    s.set_frame(NodeId(1), Rect(50.0, 0.0, 640.0, 480.0), LayoutAnim.from_spring(SMOOTH()))
    _ = s.frame_at(2.0 / 60.0)
    assert_equal(s.resting_len(), 0)


def test_instant_frame_and_land_frame_preserve_pre_present_pose_and_emit_changed() raises:
    var lz = Scene()
    var eg = Scene()
    var root_r = Rect(0.0, 0.0, 400.0, 300.0)
    var a0 = Rect(10.0, 20.0, 100.0, 40.0)
    var ac0 = Rect(5.0, 6.0, 30.0, 12.0)
    var b0 = Rect(10.0, 80.0, 90.0, 30.0)
    lazy(lz, 1, Optional[UInt64](), root_r)
    lazy(lz, 2, Optional[UInt64](1), a0)
    lazy(lz, 3, Optional[UInt64](2), ac0)
    lazy(lz, 4, Optional[UInt64](1), b0)
    eager(eg, 1, Optional[UInt64](), root_r)
    eager(eg, 2, Optional[UInt64](1), a0)
    eager(eg, 3, Optional[UInt64](2), ac0)
    eager(eg, 4, Optional[UInt64](1), b0)
    _ = lz.frame_at(0.0)
    _ = eg.frame_at(0.0)
    assert_equal(lz.materialized_len(), 0)
    var a1 = Rect(60.0, 20.0, 120.0, 40.0)
    var b1 = Rect(30.0, 100.0, 90.0, 30.0)
    lz.set_frame(NodeId(2), a1, LayoutAnim.INSTANT())
    eg.set_frame(NodeId(2), a1, LayoutAnim.INSTANT())
    lz.land_frame(NodeId(4), b1)
    eg.land_frame(NodeId(4), b1)
    for id in range(1, 5):
        assert_same(lz, eg, NodeId(UInt64(id)))
    # Promoting a child in the same commit still sees the frame-0 pose.
    lz.animate(NodeId(3), prop_OPACITY(), F32(0.5), sm())
    eg.animate(NodeId(3), prop_OPACITY(), F32(0.5), sm())
    assert_same(lz, eg, NodeId(3))
    var lo = lz.frame_at(1.0 / 60.0)
    var eo = eg.frame_at(1.0 / 60.0)
    assert_equal(len(lo.changed), len(eo.changed))
    for j in range(len(lo.changed)):
        assert_equal(sig(lo.changed[j]), sig(eo.changed[j]))
    var lp = lz.paint_changed()
    var ep = eg.paint_changed()
    assert_equal(len(lp), len(ep))
    for j in range(len(lp)):
        assert_true(lp[j] == ep[j])
    for id in range(1, 5):
        assert_same(lz, eg, NodeId(UInt64(id)))


def test_unmount_resting_subtree_reports_children_first_and_reclaims_counts() raises:
    var s = Scene()
    lazy(s, 1, Optional[UInt64](), Rect(0.0, 0.0, 100.0, 100.0))
    lazy(s, 2, Optional[UInt64](1), Rect(0.0, 0.0, 10.0, 10.0))
    lazy(s, 3, Optional[UInt64](2), Rect(0.0, 0.0, 5.0, 5.0))
    lazy(s, 4, Optional[UInt64](1), Rect(0.0, 20.0, 10.0, 10.0))
    _ = s.frame_at(0.0)
    assert_equal(s.resting_len(), 4)
    s.unmount(NodeId(1))
    assert_equal(s.resting_len(), 0)
    assert_equal(s.len(), 0)
    var out = s.frame_at(1.0 / 60.0)
    var ids = List[UInt64]()
    for j in range(len(out.exited)):
        ids.append(out.exited[j].v)
    assert_equal(len(ids), 4)
    assert_equal(ids[0], 3)
    assert_equal(ids[1], 2)
    assert_equal(ids[2], 4)
    assert_equal(ids[3], 1)


def test_enabling_motion_trace_materializes_all_resting_nodes() raises:
    var s = Scene()
    lazy(s, 1, Optional[UInt64](), Rect(0.0, 0.0, 200.0, 100.0))
    lazy(s, 2, Optional[UInt64](1), Rect(10.0, 12.0, 50.0, 20.0))
    _ = s.frame_at(0.0)
    assert_equal(s.materialized_len(), 0)
    assert_equal(s.resting_len(), 2)
    var trace = MotionTrace.in_memory(TraceHeader("lazy-resting-test", 200.0, 100.0, 60.0, 1.0))
    s.set_trace(Optional[MotionTrace](trace^))
    assert_equal(s.resting_len(), 0)
    assert_equal(s.materialized_len(), 2)
    var out = s.frame_at(1.0 / 60.0)
    assert_equal(len(out.changed), 2)


def test_fallbacks_mount_active_and_queries_stay_resting() raises:
    var s = Scene()
    lazy(s, 1, Optional[UInt64](), Rect(0.0, 0.0, 100.0, 100.0))
    # edge riding, an existing id, a custom anchor all fall back to the active tier
    _ = s.insert_lazy_resting(
        NodeId(2), Optional[NodeId](NodeId(1)), Optional[UInt32](), Rect(0.0, 0.0, 10.0, 10.0), 1.0, Corners(),
        Color.TRANSPARENT(), Optional[Transition](), True, 0.0,
    )
    assert_true(s.is_resting(NodeId(1)) == False)  # promoted: an active child needs an active parent
    assert_true(not s.is_resting(NodeId(2)))
    lazy(s, 3, Optional[UInt64](), Rect(0.0, 0.0, 10.0, 10.0))
    assert_true(s.is_resting(NodeId(3)))
    assert_true(s.is_pose_settled(NodeId(3)))
    assert_equal(s.resting_len(), 1)
    lazy(s, 3, Optional[UInt64](), Rect(5.0, 5.0, 10.0, 10.0))  # already mounted: the active path promotes it
    assert_true(not s.is_resting(NodeId(3)))
    assert_equal(s.resting_len(), 0)
    # animating to the base value keeps a node resting; any other target promotes it
    lazy(s, 4, Optional[UInt64](), Rect(0.0, 0.0, 10.0, 10.0))
    s.animate(NodeId(4), prop_OPACITY(), F32(1.0), sm())
    assert_true(s.is_resting(NodeId(4)))
    s.animate(NodeId(4), prop_OPACITY(), F32(0.5), sm())
    assert_true(not s.is_resting(NodeId(4)))
    assert_equal(s.resting_len(), 0)


def test_is_resting_at_follows_the_queued_frame() raises:
    var s = Scene()
    var r0 = Rect(0.0, 0.0, 40.0, 20.0)
    var r1 = Rect(10.0, 0.0, 40.0, 20.0)
    lazy(s, 1, Optional[UInt64](), r0)
    assert_true(s.is_resting_at(NodeId(1), r0))
    _ = s.frame_at(0.0)
    s.set_frame(NodeId(1), r1, LayoutAnim.INSTANT())
    assert_true(s.is_resting_at(NodeId(1), r1))  # the queued target
    assert_true(s.is_resting(NodeId(1)))
    assert_true(s.exact_rect(NodeId(1)).value() == r0)  # still the last presented pose
    _ = s.frame_at(1.0 / 60.0)
    assert_true(s.exact_rect(NodeId(1)).value() == r1)
    assert_true(s.is_resting(NodeId(1)))


def test_set_transition_promotes_only_when_the_insertion_look_changes() raises:
    var s = Scene()
    _ = s.insert_lazy_resting(
        NodeId(1), Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 10.0, 10.0), 1.0, Corners(),
        Color.TRANSPARENT(), Optional[Transition](Transition.scale(0.9)), False, 0.0,
    )
    _ = s.insert_lazy_resting(
        NodeId(2), Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 10.0, 10.0), 1.0, Corners(),
        Color.TRANSPARENT(), Optional[Transition](Transition.identity()), False, 0.0,
    )
    assert_equal(s.resting_len(), 2)
    s.set_transition(NodeId(1), Transition.scale(0.9))
    assert_true(s.is_resting(NodeId(1)))
    s.set_transition(NodeId(2), Transition.scale(1.05))  # a landed identity stays resting
    assert_true(s.is_resting(NodeId(2)))
    s.set_transition(NodeId(1), Transition.scale(1.05))
    assert_true(not s.is_resting(NodeId(1)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
