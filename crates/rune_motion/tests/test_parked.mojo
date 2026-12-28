# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parked-subtree tests (upstream external_tests.rs park/unpark cases), on the NodeId API.
Deviations: the upstream `*_by_slot` calls are NodeId calls here, and the Rust-internal fields
(`order_pos`, `resting.pending_frames`, `root_head`) are checked through observable behaviour (the
presented output and `has_pending_present`). The Rust `unmount_materialize_promote_and_compact` test
(compaction and `set_trace` materialization) is not ported here (compaction has no counterpart)."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.store import NONE
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect


def mount_resting(mut s: Scene, slot: UInt32, id: UInt64, parent: Optional[UInt64], r: Rect) -> UInt32:
    var p = Optional[NodeId]()
    if parent:
        p = Optional[NodeId](NodeId(parent.value()))
    return s.insert_lazy_resting_with_slot(
        slot, NodeId(id), p, Optional[UInt32](), r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )


def slot_of_id(s: Scene, id: UInt64) -> UInt32:
    var e = s.external_slot_of(NodeId(id))
    if e:
        return e.value()
    return NONE


def has_node(changed: List[Presented], id: UInt64) -> Bool:
    for k in range(len(changed)):
        if changed[k].node.v == id:
            return True
    return False


def test_park_unpark_resting_and_pending_frames_isolation() raises:
    var s = Scene()
    _ = mount_resting(s, 0, 1, None, Rect(0.0, 0.0, 50.0, 50.0))
    _ = mount_resting(s, 1, 2, None, Rect(10.0, 10.0, 40.0, 20.0))
    _ = mount_resting(s, 2, 3, Optional[UInt64](2), Rect(1.0, 2.0, 10.0, 10.0))
    _ = mount_resting(s, 3, 4, None, Rect(100.0, 200.0, 300.0, 300.0))
    _ = s.frame_at(0.0)

    assert_false(s.unpark_subtree(1, Optional[UInt32]()))
    assert_true(s.park_subtree(1))
    assert_false(s.park_subtree(1))
    assert_false(s.park_subtree(2))
    assert_false(s.unpark_subtree(2, Optional[UInt32]()))
    assert_false(s.is_parked_slot(0))
    assert_true(s.is_parked_slot(1))
    assert_true(s.is_parked_slot(2))
    assert_false(s.is_parked_slot(3))
    assert_equal(s.parked_resting_count, 1)

    # Queue pending frames on the parked root and its child only.
    s.set_frame(NodeId(2), Rect(5.0, 6.0, 40.0, 20.0), LayoutAnim.INSTANT())
    s.set_frame(NodeId(3), Rect(2.0, 3.0, 10.0, 10.0), LayoutAnim.INSTANT())
    assert_false(s.has_pending_present())
    var o1 = s.frame_at(0.1)
    assert_equal(len(o1.changed), 0)
    assert_equal(len(s.paint_changed()), 0)

    # One unparked frame joins the parked ones.
    s.set_frame(NodeId(1), Rect(2.0, 2.0, 50.0, 50.0), LayoutAnim.INSTANT())
    assert_true(s.has_pending_present())
    var o2 = s.frame_at(0.2)
    assert_equal(len(o2.changed), 1)
    assert_equal(o2.changed[0].node.v, 1)
    assert_equal(len(s.paint_changed()), 1)

    # A scale change must not emit the parked subtree or drop its pending frames.
    s.set_pixel_scale(1.5)
    var o3 = s.frame_at(0.3)
    assert_false(has_node(o3.changed, 2))
    assert_false(has_node(o3.changed, 3))
    assert_true(has_node(o3.changed, 1))
    assert_true(has_node(o3.changed, 4))

    # Cycle guards.
    assert_false(s.unpark_subtree(1, Optional[UInt32](1)))
    assert_false(s.unpark_subtree(1, Optional[UInt32](2)))
    assert_true(s.is_parked_slot(1))

    # Unpark under node 4 (100, 200): the queued frames flush under the new parent.
    assert_true(s.unpark_subtree(1, Optional[UInt32](3)))
    assert_false(s.is_parked_slot(1))
    assert_false(s.is_parked_slot(2))
    assert_equal(s.parked_resting_count, 0)
    var o4 = s.frame_at(0.4)
    assert_false(s.has_pending_present())
    assert_true(has_node(o4.changed, 2))
    assert_true(has_node(o4.changed, 3))
    var r2 = s.exact_rect(NodeId(2)).value()
    assert_equal(r2.x, 105.0)
    assert_equal(r2.y, 206.0)
    var r3 = s.exact_rect(NodeId(3)).value()
    assert_equal(r3.x, 107.0)
    assert_equal(r3.y, 209.0)


def test_park_unpark_active_clocks_exiting_and_promotes_resting_parent() raises:
    var s = Scene()
    var keep = NodeId(1)
    var park = NodeId(2)
    var child = NodeId(3)
    var exit_child = NodeId(6)
    s.insert(keep, NodeSpec(Rect(0.0, 0.0, 50.0, 50.0)), Mount.Initial)
    s.insert(park, NodeSpec(Rect(10.0, 20.0, 80.0, 40.0)), Mount.Initial)
    s.insert(child, NodeSpec(Rect(5.0, 5.0, 20.0, 20.0)).with_parent(park), Mount.Initial)
    s.insert(exit_child, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(park), Mount.Initial)
    s.set_external_slot(keep, 0)
    s.set_external_slot(park, 1)
    s.set_external_slot(child, 2)
    s.set_external_slot(exit_child, 5)
    _ = mount_resting(s, 3, 4, Optional[UInt64](2), Rect(3.0, 4.0, 12.0, 12.0))
    _ = mount_resting(s, 4, 5, None, Rect(50.0, 60.0, 200.0, 200.0))
    _ = s.frame_at(0.0)

    s.animate(park, prop_OPACITY(), F32(0.0), Anim.from_spring(SMOOTH()))
    s.set_time_scale(child, 0.5)
    s.animate(child, prop_OPACITY(), F32(0.25), Anim.from_spring(SMOOTH()))
    s.remove(exit_child)
    var mid = s.frame_at(0.05)
    assert_true(mid.animating)
    var ex = s.exiting()
    assert_true(_contains(ex, exit_child))
    var frozen_opacity = s.get(park, prop_OPACITY()).value().v
    assert_true(frozen_opacity > 0.05 and frozen_opacity < 0.99)

    assert_true(s.park_subtree(slot_of_id(s, 2)))
    assert_equal(s.parked_active_count, 1)
    assert_true(s.is_parked_id(park))
    assert_true(s.is_parked_id(child))
    assert_true(s.is_parked_slot(3))
    assert_true(s.is_parked_slot(5))
    assert_false(_contains(s.exiting(), exit_child))

    s.set_frame(NodeId(4), Rect(7.0, 8.0, 12.0, 12.0), LayoutAnim.INSTANT())
    var quiet = s.frame_at(10.0)
    assert_false(quiet.animating)
    assert_false(has_node(quiet.changed, 2))
    assert_false(has_node(quiet.changed, 4))
    assert_true(s.contains(exit_child))
    assert_equal(s.get(park, prop_OPACITY()).value().v.to_bits[DType.uint32](), frozen_opacity.to_bits[DType.uint32]())

    # Cycle guards against self, an active child, and a resting grandchild.
    assert_false(s.unpark_subtree(1, Optional[UInt32](1)))
    assert_false(s.unpark_subtree(1, Optional[UInt32](2)))
    assert_false(s.unpark_subtree(1, Optional[UInt32](3)))

    # Unparking an active root under a resting parent promotes that parent.
    assert_true(s.is_resting(NodeId(5)))
    assert_true(s.unpark_subtree(1, Optional[UInt32](4)))
    assert_false(s.is_resting(NodeId(5)))
    assert_equal(s.parked_active_count, 0)
    assert_true(abs(s.store.node_time_scale(child) - 0.5) < 1e-6)
    assert_true(_contains(s.exiting(), exit_child))

    var resumed = s.frame_at(10.01)
    assert_true(resumed.animating)
    assert_true(has_node(resumed.changed, 2))

    _ = s.frame_at(20.0)
    assert_false(s.contains(exit_child))
    assert_true(s.get(park, prop_OPACITY()).value().v < 0.01)


def test_unmount_parked_roots_keeps_root_list() raises:
    var s = Scene()
    s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.insert(NodeId(2), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.insert(NodeId(3), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(NodeId(2)), Mount.Initial)
    s.insert(NodeId(4), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.set_external_slot(NodeId(1), 0)
    s.set_external_slot(NodeId(2), 1)
    s.set_external_slot(NodeId(3), 2)
    s.set_external_slot(NodeId(4), 3)
    _ = mount_resting(s, 10, 10, None, Rect(0.0, 0.0, 10.0, 10.0))
    _ = mount_resting(s, 11, 11, None, Rect(0.0, 0.0, 10.0, 10.0))
    _ = mount_resting(s, 12, 12, Optional[UInt64](11), Rect(1.0, 1.0, 5.0, 5.0))
    _ = mount_resting(s, 13, 13, None, Rect(0.0, 0.0, 10.0, 10.0))
    _ = s.frame_at(0.0)

    assert_true(s.park_subtree(1))
    assert_true(s.park_subtree(11))
    var head = s.root_head
    var tail = s.root_tail
    assert_true(head != NONE and tail != NONE)

    # Unmounting parked roots must not touch the root list.
    s.unmount(NodeId(2))
    s.unmount(NodeId(11))
    assert_equal(s.root_head, head)
    assert_equal(s.root_tail, tail)
    assert_equal(s.parked_active_count, 0)
    assert_equal(s.parked_resting_count, 0)
    assert_equal(len(s.parked_exiting), 0)
    assert_equal(len(s.parked_clocks), 0)
    assert_false(s.contains(NodeId(3)))
    assert_false(s.contains(NodeId(12)))
    assert_equal(s.slot_raw(1), NONE)
    assert_equal(s.slot_raw(11), NONE)


def test_parked_resting_root_promoted_by_animate_keeps_parked() raises:
    var s = Scene()
    _ = mount_resting(s, 20, 20, None, Rect(0.0, 0.0, 20.0, 20.0))
    _ = mount_resting(s, 21, 21, Optional[UInt64](20), Rect(2.0, 2.0, 8.0, 8.0))
    _ = s.frame_at(0.1)
    assert_true(s.park_subtree(20))
    var root_before = s.root_head
    s.animate(NodeId(21), prop_OPACITY(), F32(0.4), Anim.from_spring(SMOOTH()))
    assert_false(s.is_resting(NodeId(20)))
    assert_false(s.is_resting(NodeId(21)))
    assert_true(s.is_parked_id(NodeId(20)))
    assert_true(s.is_parked_id(NodeId(21)))
    assert_equal(s.parked_resting_count, 0)
    assert_equal(s.parked_active_count, 1)
    assert_equal(s.root_head, root_before)


def _contains(ids: List[NodeId], id: NodeId) -> Bool:
    for k in range(len(ids)):
        if ids[k] == id:
            return True
    return False


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
