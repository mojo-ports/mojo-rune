# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""External-slot tests, step 58.2 gap ports (the tests missing from test_external.mojo).
Ported: sizes_and_lazy_zero_capacity_when_unused (value half: the queries, the no-op calls and
estimated_bytes stay equal; Rust size_of and Vec capacity asserts dropped, there is no Rust layout here),
compaction_preserves_active_and_resting_external_slots, unmount_materialize_promote_and_compact_with_parked_roots
(root_head/root_tail checks use the one shared root list; Mojo has no separate resting root list, so the
resting-list half of the root checks is dropped; resting_ext capacity dropped).
Not ported: set_external_slot_rejects_sentinel and insert_lazy_resting_with_slot_rejects_sentinel. Upstream
expects a panic with "SCENE_NONE"; Mojo calls abort() on NONE (scene.mojo set_external_slot), and an abort
cannot be caught by a test, so these need a subprocess harness, not a test function."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene, RESTING_BIT
from rune_motion.store import NONE
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.trace import MotionTrace, TraceHeader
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


def has_node(changed: List[Presented], id: UInt64) -> Bool:
    for k in range(len(changed)):
        if changed[k].node.v == id:
            return True
    return False


def test_sizes_and_lazy_zero_capacity_when_unused() raises:
    var s = Scene()
    var empty_bytes = estimated_bytes(s)
    assert_equal(s.parked_active_count, 0)
    assert_equal(s.parked_resting_count, 0)

    for i in range(1, 65):
        _ = s.insert_lazy_resting(
            NodeId(UInt64(i)), Optional[NodeId](), Optional[UInt32](), Rect(0.0, Float32(i), 10.0, 10.0), 1.0,
            Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
        )
    for i in range(101, 133):
        s.insert(NodeId(UInt64(i)), NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    _ = s.frame_at(0.0)
    s.set_frame(NodeId(1), Rect(5.0, 5.0, 10.0, 10.0), LayoutAnim.INSTANT())
    s.animate(NodeId(2), prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    _ = s.frame_at(0.05)
    s.unmount(NodeId(3))
    s.unmount(NodeId(101))

    var bytes_before_queries = estimated_bytes(s)
    assert_equal(s.slot_raw(0), NONE)
    assert_equal(s.slot_raw(NONE), NONE)
    assert_false(Bool(s.external_slot_of(NodeId(1))))
    assert_false(s.contains_by_slot(0))
    assert_false(s.is_parked_slot(0))
    assert_false(s.park_subtree(0))
    assert_false(s.park_subtree(NONE))
    assert_false(s.unpark_subtree(0, Optional[UInt32]()))
    assert_false(s.unpark_subtree(NONE, Optional[UInt32]()))
    s.clear_external_slot(0)
    s.clear_external_slot(NONE)
    s.set_external_slot(NodeId(999999), 4)
    var remap = List[UInt32]()
    remap.append(0)
    remap.append(1)
    remap.append(2)
    s.remap_external_slots(remap, 3)
    assert_equal(estimated_bytes(s), bytes_before_queries)
    assert_true(empty_bytes <= bytes_before_queries)


def test_compaction_preserves_active_and_resting_external_slots() raises:
    var s = Scene()
    for i in range(200):
        var id = UInt64(1000 + i)
        s.insert(NodeId(id), NodeSpec(Rect(0.0, Float32(i), 10.0, 10.0)), Mount.Initial)
        s.set_external_slot(NodeId(id), UInt32(i))
    for i in range(200):
        _ = mount_resting(s, UInt32(200 + i), UInt64(2000 + i), Optional[UInt64](), Rect(0.0, Float32(i), 10.0, 10.0))
    _ = s.frame_at(0.0)

    for i in range(180):
        s.unmount(NodeId(UInt64(1000 + i)))
        s.unmount(NodeId(UInt64(2000 + i)))
    var before_compact = estimated_bytes(s)
    shrink_to_live(s)
    var after_compact = estimated_bytes(s)
    assert_true(after_compact < before_compact)
    shrink_to_live(s)
    assert_equal(estimated_bytes(s), after_compact)

    for i in range(180):
        assert_equal(s.slot_raw(UInt32(i)), NONE)
        assert_equal(s.slot_raw(UInt32(200 + i)), NONE)
    for i in range(180, 200):
        var aid = NodeId(UInt64(1000 + i))
        assert_equal(s.slot_raw(UInt32(i)), s.slot_of(aid).value())
        assert_equal(s.external_slot_of(aid).value(), UInt32(i))
        var rid = NodeId(UInt64(2000 + i))
        assert_equal(s.slot_raw(UInt32(200 + i)), s.slot_of(rid).value() | RESTING_BIT)
        assert_equal(s.external_slot_of(rid).value(), UInt32(200 + i))

    # Unmount the remaining resting nodes; the resting list must be empty after compaction.
    for i in range(180, 200):
        s.unmount(NodeId(UInt64(2000 + i)))
    shrink_to_live(s)
    assert_equal(s.resting_len(), 0)


def test_unmount_materialize_promote_and_compact_with_parked_roots() raises:
    var s = Scene()
    s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)  # a0
    s.insert(NodeId(2), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)  # a_park
    s.insert(NodeId(3), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(NodeId(2)), Mount.Initial)  # a_exit
    s.insert(NodeId(4), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)  # a1
    s.set_external_slot(NodeId(1), 0)
    s.set_external_slot(NodeId(2), 1)
    s.set_external_slot(NodeId(3), 2)
    s.set_external_slot(NodeId(4), 3)

    _ = mount_resting(s, 10, 10, Optional[UInt64](), Rect(0.0, 0.0, 10.0, 10.0))
    _ = mount_resting(s, 11, 11, Optional[UInt64](), Rect(0.0, 0.0, 10.0, 10.0))
    _ = mount_resting(s, 12, 12, Optional[UInt64](11), Rect(1.0, 1.0, 5.0, 5.0))
    _ = mount_resting(s, 13, 13, Optional[UInt64](), Rect(0.0, 0.0, 10.0, 10.0))
    _ = s.frame_at(0.0)

    s.animate(NodeId(2), prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    s.remove(NodeId(3))
    assert_true(s.park_subtree(1))
    assert_true(s.park_subtree(11))
    var ah = s.root_head
    var at = s.root_tail
    assert_true(ah != NONE)
    assert_true(at != NONE)

    # Unmounting parked roots must not overwrite the active root_head or root_tail.
    s.unmount(NodeId(2))
    s.unmount(NodeId(11))
    assert_equal(s.root_head, ah)
    assert_equal(s.root_tail, at)
    assert_equal(s.parked_active_count, 0)
    assert_equal(s.parked_resting_count, 0)
    assert_equal(len(s.parked_exiting), 0)
    assert_equal(len(s.parked_clocks), 0)
    assert_false(s.contains(NodeId(3)))
    assert_false(s.contains(NodeId(12)))
    assert_equal(s.slot_raw(1), NONE)
    assert_equal(s.slot_raw(11), NONE)
    assert_equal(s.slot_raw(12), NONE)

    # Promoting inside a parked resting subtree keeps the node parked and off the root list.
    _ = mount_resting(s, 20, 20, Optional[UInt64](), Rect(0.0, 0.0, 20.0, 20.0))
    _ = mount_resting(s, 21, 21, Optional[UInt64](20), Rect(2.0, 2.0, 8.0, 8.0))
    _ = s.frame_at(0.1)
    assert_true(s.park_subtree(20))
    var ah2 = s.root_head
    var at2 = s.root_tail
    s.animate(NodeId(21), prop_OPACITY(), F32(0.4), Anim.from_spring(SMOOTH()))
    assert_false(s.is_resting_by_slot(20))
    assert_false(s.is_resting_by_slot(21))
    assert_true(s.is_parked_slot(20))
    assert_true(s.is_parked_slot(21))
    assert_equal(s.parked_resting_count, 0)
    assert_equal(s.parked_active_count, 1)
    assert_equal(s.root_head, ah2)
    assert_equal(s.root_tail, at2)
    assert_equal(s.slot_raw(20), s.slot_of(NodeId(20)).value())

    # Compaction while both active and resting parked roots exist.
    _ = mount_resting(s, 30, 30, Optional[UInt64](), Rect(0.0, 0.0, 15.0, 15.0))
    _ = mount_resting(s, 31, 31, Optional[UInt64](30), Rect(1.0, 1.0, 5.0, 5.0))
    _ = s.frame_at(0.2)
    assert_true(s.park_subtree(30))
    s.set_frame_by_slot(31, Rect(4.0, 5.0, 5.0, 5.0), LayoutAnim.INSTANT())
    for k in range(150):
        s.insert(NodeId(UInt64(500 + k)), NodeSpec(Rect(0.0, 0.0, 4.0, 4.0)), Mount.Initial)
        _ = s.insert_lazy_resting(
            NodeId(UInt64(700 + k)), Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 4.0, 4.0), 1.0,
            Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
        )
    for k in range(150):
        s.unmount(NodeId(UInt64(500 + k)))
        s.unmount(NodeId(UInt64(700 + k)))
    shrink_to_live(s)
    assert_true(s.is_parked_slot(20))
    assert_true(s.is_parked_slot(30))
    assert_equal(s.slot_raw(20), s.slot_of(NodeId(20)).value())
    assert_equal(s.slot_raw(30), s.slot_of(NodeId(30)).value() | RESTING_BIT)
    assert_equal(s.slot_raw(31), s.slot_of(NodeId(31)).value() | RESTING_BIT)
    assert_equal(s.parked_active_count, 1)
    assert_equal(s.parked_resting_count, 1)

    # Enabling a trace materializes the parked resting roots.
    s.set_trace(Optional[MotionTrace](MotionTrace.in_memory(TraceHeader("external-slot-test", 400.0, 300.0, 120.0, 1.0))))
    assert_equal(s.resting_len(), 0)
    assert_equal(s.parked_resting_count, 0)
    assert_equal(s.parked_active_count, 2)
    assert_true(s.is_parked_slot(30))
    assert_true(s.is_parked_slot(31))
    assert_true(s.unpark_subtree(30, Optional[UInt32]()))
    _ = s.frame_at(0.3)
    var out = s.changed()
    assert_true(has_node(out, 30))
    assert_true(has_node(out, 31))
    assert_true(s.exact_rect_by_slot(31).value() == Rect(4.0, 5.0, 5.0, 5.0))
    assert_true(s.contains(NodeId(10)) and s.contains(NodeId(13)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
