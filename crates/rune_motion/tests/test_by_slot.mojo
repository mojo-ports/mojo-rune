# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`*_by_slot` tests (upstream by_slot_methods_match_node_id_methods, whole test): every by-slot getter
and mutator agrees with its NodeId method, for present, resting, missing and sentinel slots.
The parent-origin family is checked by id against its by-slot form (the parent arguments are not
ported: see scene.mojo). Step 58 open items are in ROADMAP.md."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene, AncestorPose, OriginPresented, OffscreenRect, RigidOrigin, StationaryPose
from rune_motion.store import NONE
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def mount_resting(mut s: Scene, slot: UInt32, id: UInt64, parent: Optional[UInt64], r: Rect) -> UInt32:
    var p = Optional[NodeId]()
    if parent:
        p = Optional[NodeId](NodeId(parent.value()))
    return s.insert_lazy_resting_with_slot(
        slot, NodeId(id), p, Optional[UInt32](), r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )


def same_presented(a: Optional[Presented], b: Optional[Presented]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value().rect
    var y = b.value().rect
    return x.x == y.x and x.y == y.y and x.w == y.w and x.h == y.h and a.value().node == b.value().node


def same_rect(a: Optional[Rect], b: Optional[Rect]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    return x.x == y.x and x.y == y.y and x.w == y.w and x.h == y.h


def same_f64(a: Optional[Float64], b: Optional[Float64]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    return a.value() == b.value()


def same_f32(a: Optional[F32], b: Optional[F32]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    return a.value().v == b.value().v


def _dbits(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def parent_of(s: Scene, id: NodeId) -> Optional[NodeId]:
    var i = s.slot(id)
    if not i:
        return Optional[NodeId]()
    var p = s.nodes[i.value()].parent
    if p == NONE:
        return Optional[NodeId]()
    return Optional[NodeId](s.nodes[Int(p)].id)


def same_origin(a: Optional[OriginPresented], b: Optional[OriginPresented]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    return (
        same_presented(Optional[Presented](x.presented), Optional[Presented](y.presented))
        and _dbits(x.origin_x) == _dbits(y.origin_x) and _dbits(x.origin_y) == _dbits(y.origin_y)
        and x.child_intent == y.child_intent
    )


def same_offscreen(a: Optional[OffscreenRect], b: Optional[OffscreenRect]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    return x.edges == y.edges and _dbits(x.origin_x) == _dbits(y.origin_x) and _dbits(x.origin_y) == _dbits(y.origin_y) and x.child_intent == y.child_intent


def same_rigid(a: Optional[RigidOrigin], b: Optional[RigidOrigin]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    var p = x.pose
    var q = y.pose
    return (
        p.rect == q.rect and p.anchor == q.anchor and p.opacity == q.opacity
        and p.radius == q.radius and p.fill == q.fill and p.flags == q.flags
        and p.has_rest == q.has_rest and p.is_resting == q.is_resting
        and _dbits(x.origin_x) == _dbits(y.origin_x) and _dbits(x.origin_y) == _dbits(y.origin_y)
        and x.child_intent == y.child_intent and x.anc_moving == y.anc_moving
    )


def same_stationary(a: Optional[StationaryPose], b: Optional[StationaryPose]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    return (
        same_presented(Optional[Presented](x.presented), Optional[Presented](y.presented))
        and _dbits(x.origin_x) == _dbits(y.origin_x) and _dbits(x.origin_y) == _dbits(y.origin_y)
        and x.w == y.w and x.h == y.h
    )


def same_anc(a: Optional[AncestorPose], b: Optional[AncestorPose]) -> Bool:
    if not a or not b:
        return Bool(a) == Bool(b)
    var x = a.value()
    var y = b.value()
    return (
        _dbits(x.origin_x) == _dbits(y.origin_x) and _dbits(x.origin_y) == _dbits(y.origin_y)
        and _dbits(x.rest_x) == _dbits(y.rest_x) and _dbits(x.rest_y) == _dbits(y.rest_y)
        and x.anc_moving == y.anc_moving and x.anc_intent == y.anc_intent
        and x.settled_stationary == y.settled_stationary and x.is_active == y.is_active
        and x.parent_id.v == y.parent_id.v
    )


def check_case(s: Scene, id: NodeId, slot: UInt32, label: String) raises:
    assert_equal(s.contains_by_slot(slot), s.contains(id), label + " contains")
    assert_equal(s.is_resting_by_slot(slot), s.is_resting(id), label + " is_resting")
    assert_equal(s.is_presented_by_slot(slot), s.is_presented(id), label + " is_presented")
    assert_true(same_presented(s.presented_by_slot(slot), s.presented(id)), label + " presented")
    assert_true(same_rect(s.exact_rect_by_slot(slot), s.exact_rect(id)), label + " exact_rect")
    assert_true(same_rect(s.rest_by_slot(slot), s.rest(id)), label + " rest")
    assert_true(same_f64(s.exact_x_f64_by_slot(slot), s.exact_x_f64(id)), label + " exact_x")
    assert_true(same_f64(s.exact_y_f64_by_slot(slot), s.exact_y_f64(id)), label + " exact_y")
    assert_true(same_f32(s.get_by_slot(slot, prop_OPACITY()), s.get(id, prop_OPACITY())), label + " opacity")
    assert_true(same_rect(
        Optional[Rect](s.get_by_slot(slot, prop_FRAME()).value()) if s.get_by_slot(slot, prop_FRAME()) else Optional[Rect](),
        Optional[Rect](s.get(id, prop_FRAME()).value()) if s.get(id, prop_FRAME()) else Optional[Rect](),
    ), label + " frame")
    var at = Rect(50.0, 60.0, 100.0, 80.0)
    assert_equal(s.is_resting_at_by_slot(slot, at), s.is_resting_at(id, at), label + " is_resting_at")
    assert_equal(s.is_pose_settled_by_slot(slot), s.is_pose_settled(id), label + " is_pose_settled")
    assert_true(same_origin(s.presented_with_parent_origin_by_slot(slot), s.presented_with_parent_origin(id)), label + " presented_with_parent_origin")
    assert_true(same_offscreen(s.offscreen_rect_with_parent_origin_by_slot(slot), s.offscreen_rect_with_parent_origin(id)), label + " offscreen_rect")
    assert_true(same_rigid(s.rigid_child_pose_with_parent_origin_by_slot(slot), s.rigid_child_pose_with_parent_origin(id)), label + " rigid_child_pose")
    assert_true(same_stationary(s.presented_stationary_top_down_by_slot(slot, parent_of(s, id)), s.presented_stationary_top_down(id, parent_of(s, id))), label + " presented_stationary_top_down")
    assert_true(same_anc(s.ancestor_pose_by_slot(slot), s.ancestor_pose(id)), label + " ancestor_pose")


def check_all(s: Scene, label: String) raises:
    var ids = List[NodeId]()
    ids.append(NodeId(1))
    ids.append(NodeId(2))
    ids.append(NodeId(3))
    ids.append(NodeId(4))
    ids.append(NodeId(5))
    var slots = List[UInt32]()
    slots.append(0)
    slots.append(1)
    slots.append(2)
    slots.append(3)
    slots.append(4)
    for k in range(len(ids)):
        check_case(s, ids[k], slots[k], label + " id=" + String(ids[k].v))
    # Missing id under a free slot, and the sentinel slot.
    check_case(s, NodeId(999), 77, label + " missing")
    check_case(s, NodeId(999), NONE, label + " sentinel")


def test_by_slot_methods_match_node_id_methods() raises:
    var s = Scene()
    var a0 = NodeId(1)
    var a1 = NodeId(2)
    s.insert(a0, NodeSpec(Rect(10.0, 20.0, 200.0, 100.0)).with_radius(Corners.all(4.0)), Mount.Initial)
    s.insert(a1, NodeSpec(Rect(5.0, 6.0, 40.0, 30.0)).with_parent(a0), Mount.Initial)
    s.set_external_slot(a0, 0)
    s.set_external_slot(a1, 1)
    _ = mount_resting(s, 2, 3, Optional[UInt64](1), Rect(12.0, 14.0, 25.0, 25.0))
    _ = mount_resting(s, 3, 4, None, Rect(50.0, 60.0, 100.0, 80.0))
    _ = s.insert_lazy_resting_with_slot(
        4, NodeId(5), Optional[NodeId](NodeId(4)), Optional[UInt32](), Rect(7.0, 8.0, 16.0, 16.0),
        1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](Transition.scale(0.5)), False, 0.0,
    )

    check_all(s, "before-frame")
    _ = s.frame_at(0.0)
    check_all(s, "after-frame")

    # Mutate through the by-slot entry points.
    s.set_frame_by_slot(1, Rect(15.0, 16.0, 40.0, 30.0), LayoutAnim.from_spring(SMOOTH()))
    s.set_frame_by_slot(3, Rect(55.0, 65.0, 100.0, 80.0), LayoutAnim.INSTANT())
    s.land_frame_by_slot(2, Rect(20.0, 22.0, 25.0, 25.0))
    s.set_transition_by_slot(4, Transition.blur(4.0))
    # Absent and sentinel mutations are safe no-ops.
    s.set_frame_by_slot(NONE, Rect(1.0, 1.0, 1.0, 1.0), LayoutAnim.INSTANT())
    s.land_frame_by_slot(88, Rect(1.0, 1.0, 1.0, 1.0))
    s.set_transition_by_slot(NONE, Transition.opacity())

    assert_true(s.presence_scales(NodeId(5)))
    assert_false(s.is_resting_by_slot(4), "changing insertion fx promotes resting node")
    assert_equal(s.slot_raw(4), s.slot_of(NodeId(5)).value())

    _ = s.frame_at(0.05)
    assert_true(s.rest_by_slot(1).__bool__())
    assert_true(same_rect(s.rest_by_slot(1), s.rest(a1)))
    assert_true(same_rect(s.exact_rect_by_slot(3), Optional[Rect](Rect(55.0, 65.0, 100.0, 80.0))))
    assert_true(same_rect(s.exact_rect_by_slot(2), Optional[Rect](Rect(30.0, 42.0, 25.0, 25.0))))
    check_all(s, "mid-motion")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
