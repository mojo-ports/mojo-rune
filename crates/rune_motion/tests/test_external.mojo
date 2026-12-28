# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""External-slot tests: the slot table is a bijection with nodes, follows promotion and unmount,
survives remaps (swaps, cycles, holes, drops), and the `_by_slot` queries agree with the NodeId ones.
Not ported: the panic tests (Mojo aborts instead of unwinding), capacity and `estimated_bytes`
checks (the tables here have no capacity model); park/unpark tests are in test_parked.mojo."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene, RESTING_BIT
from rune_motion.store import NONE
from rune_motion.scene_types import *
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


def ext_of(s: Scene, id: UInt64) -> UInt32:
    var e = s.external_slot_of(NodeId(id))
    if e:
        return e.value()
    return NONE


def id_at(s: Scene, slot: UInt32) -> UInt64:
    var id = s.external_slot_id(slot)
    if id:
        return id.value().v
    return UInt64.max_finite


def rect(x: Float32, y: Float32, w: Float32, h: Float32) -> Rect:
    return Rect(x, y, w, h)


def test_set_clear_rebind_promote_unmount_and_reuse() raises:
    var s = Scene()
    var r_raw = mount_resting(s, 3, 10, None, rect(0.0, 0.0, 40.0, 20.0))
    assert_true((r_raw & RESTING_BIT) != 0)
    assert_equal(s.slot_raw(3), r_raw)
    assert_equal(ext_of(s, 10), 3)

    # Idempotent set.
    s.set_external_slot(NodeId(10), 3)
    assert_equal(s.slot_raw(3), r_raw)

    # Rebind the same node to a new slot clears the old slot.
    s.set_external_slot(NodeId(10), 1)
    assert_equal(s.slot_raw(3), NONE)
    assert_equal(s.slot_raw(1), r_raw)
    assert_equal(ext_of(s, 10), 1)

    # Active node; stealing an occupied slot clears the evicted reverse map.
    s.insert(NodeId(20), NodeSpec(rect(0.0, 0.0, 30.0, 30.0)), Mount.Initial)
    s.set_external_slot(NodeId(20), 1)
    assert_equal(ext_of(s, 10), NONE)
    assert_equal(ext_of(s, 20), 1)
    assert_equal(s.slot_raw(1), s.slot_of(NodeId(20)).value())

    # Binding an absent NodeId clears the target slot.
    s.set_external_slot(NodeId(999), 1)
    assert_equal(s.slot_raw(1), NONE)
    assert_equal(ext_of(s, 20), NONE)

    # Promote resting -> active keeps the binding and updates the raw handle.
    s.set_external_slot(NodeId(10), 2)
    s.set_external_slot(NodeId(20), 5)
    _ = s.frame_at(0.0)
    s.animate(NodeId(10), prop_OPACITY(), F32(0.25), Anim.from_spring(SMOOTH()))
    var promoted_raw = s.slot_of(NodeId(10)).value()
    assert_equal(promoted_raw & RESTING_BIT, 0)
    assert_equal(s.slot_raw(2), promoted_raw)
    assert_equal(ext_of(s, 10), 2)
    assert_true(not s.is_resting_by_slot(2))

    # Unmount clears bindings of resting and active nodes.
    var r2_raw = mount_resting(s, 4, 30, None, rect(0.0, 0.0, 10.0, 10.0))
    assert_equal(s.slot_raw(4), r2_raw)
    s.unmount(NodeId(30))
    assert_equal(s.slot_raw(4), NONE)
    assert_equal(ext_of(s, 30), NONE)
    assert_true(not s.contains_by_slot(4))

    s.unmount(NodeId(10))
    assert_equal(s.slot_raw(2), NONE)
    assert_equal(ext_of(s, 10), NONE)

    # Free-list reuse must not inherit a cleared external slot.
    s.insert(NodeId(40), NodeSpec(rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    assert_equal(ext_of(s, 40), NONE)
    _ = s.insert_lazy_resting(
        NodeId(41), Optional[NodeId](), Optional[UInt32](), rect(0.0, 0.0, 10.0, 10.0), 1.0,
        Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    assert_equal(ext_of(s, 41), NONE)

    # Clearing unbound, out-of-range, and sentinel slots is a no-op.
    s.clear_external_slot(5)
    s.clear_external_slot(500)
    s.clear_external_slot(NONE)
    s.unmount(NodeId(20))
    s.unmount(NodeId(40))
    s.unmount(NodeId(41))
    assert_equal(s.slot_raw(5), NONE)


def test_remap_identity_swaps_cycles_holes_and_empty() raises:
    var s = Scene()
    s.remap_external_slots(List[UInt32](), 0)
    var ident = List[UInt32]()
    ident.append(0)
    ident.append(1)
    s.remap_external_slots(ident, 2)

    var r0 = mount_resting(s, 0, 1, None, rect(0.0, 0.0, 10.0, 10.0))
    s.insert(NodeId(2), NodeSpec(rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.set_external_slot(NodeId(2), 1)
    var r1 = s.slot_of(NodeId(2)).value()
    var r2 = mount_resting(s, 2, 3, None, rect(0.0, 0.0, 10.0, 10.0))
    s.insert(NodeId(4), NodeSpec(rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.set_external_slot(NodeId(4), 3)
    var r3 = s.slot_of(NodeId(4)).value()

    # Identity remaps (explicit, and empty with new_len >= len).
    var ident4 = List[UInt32]()
    for i in range(4):
        ident4.append(UInt32(i))
    s.remap_external_slots(ident4, 4)
    s.remap_external_slots(List[UInt32](), 4)
    s.remap_external_slots(List[UInt32](), 10)
    assert_equal(s.slot_raw(0), r0)
    assert_equal(s.slot_raw(1), r1)
    assert_equal(s.slot_raw(2), r2)
    assert_equal(s.slot_raw(3), r3)

    # 2-cycle swap (0 <-> 1).
    var swap = List[UInt32]()
    swap.append(1)
    swap.append(0)
    swap.append(2)
    swap.append(3)
    s.remap_external_slots(swap, 4)
    assert_equal(s.slot_raw(0), r1)
    assert_equal(s.slot_raw(1), r0)
    assert_equal(ext_of(s, 1), 1)
    assert_equal(ext_of(s, 2), 0)

    # 3-cycle (0 -> 1 -> 2 -> 0).
    var cyc = List[UInt32]()
    cyc.append(1)
    cyc.append(2)
    cyc.append(0)
    cyc.append(3)
    s.remap_external_slots(cyc, 4)
    assert_equal(s.slot_raw(0), r2)
    assert_equal(s.slot_raw(1), r1)
    assert_equal(s.slot_raw(2), r0)
    assert_equal(s.slot_raw(3), r3)
    assert_equal(ext_of(s, 3), 0)
    assert_equal(ext_of(s, 2), 1)
    assert_equal(ext_of(s, 1), 2)
    assert_equal(ext_of(s, 4), 3)

    # Hole (NONE) and out-of-range target (>= new_len) drop bindings; nodes stay mounted.
    # old 0 (r2) -> 2, old 1 (r1) -> NONE (dropped), old 2 (r0) -> 0, old 3 (r3) -> 9 (dropped).
    var drop = List[UInt32]()
    drop.append(2)
    drop.append(NONE)
    drop.append(0)
    drop.append(9)
    s.remap_external_slots(drop, 3)
    assert_equal(s.slot_raw(0), r0)
    assert_equal(s.slot_raw(1), NONE)
    assert_equal(s.slot_raw(2), r2)
    assert_equal(s.slot_raw(3), NONE)
    assert_equal(ext_of(s, 1), 0)
    assert_equal(ext_of(s, 2), NONE)
    assert_equal(ext_of(s, 3), 2)
    assert_equal(ext_of(s, 4), NONE)
    assert_true(s.contains(NodeId(2)))
    assert_true(s.contains(NodeId(4)))

    # Promote after remap keeps the reverse table in sync.
    s.animate(NodeId(1), prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    var r0_active = s.slot_of(NodeId(1)).value()
    assert_equal(s.slot_raw(0), r0_active)
    assert_equal(ext_of(s, 1), 0)

    # Empty remap clears every binding.
    s.remap_external_slots(List[UInt32](), 0)
    assert_equal(ext_of(s, 1), NONE)
    assert_equal(ext_of(s, 3), NONE)
    assert_equal(s.slot_raw(0), NONE)

    # Rebind, then clear with an all-NONE remap.
    s.set_external_slot(NodeId(1), 0)
    var none1 = List[UInt32]()
    none1.append(NONE)
    s.remap_external_slots(none1, 0)
    assert_equal(s.slot_raw(0), NONE)


def test_by_slot_methods_match_node_id_methods() raises:
    var s = Scene()
    s.insert(NodeId(1), NodeSpec(rect(10.0, 20.0, 200.0, 100.0)).with_radius(Corners.all(4.0)), Mount.Initial)
    s.insert(NodeId(2), NodeSpec(rect(5.0, 6.0, 40.0, 30.0)).with_parent(NodeId(1)), Mount.Initial)
    s.set_external_slot(NodeId(1), 0)
    s.set_external_slot(NodeId(2), 1)
    _ = mount_resting(s, 2, 3, Optional[UInt64](1), rect(12.0, 14.0, 25.0, 25.0))
    _ = mount_resting(s, 3, 4, Optional[UInt64](), rect(50.0, 60.0, 100.0, 80.0))

    for pass_i in range(2):
        if pass_i == 1:
            _ = s.frame_at(0.0)
        for slot in range(6):
            var sl = UInt32(slot)
            var id = s.external_slot_id(sl)
            var contains_id = Bool(id) and s.contains(id.value())
            assert_equal(s.contains_by_slot(sl), contains_id)
            if id:
                var nid = id.value()
                assert_equal(Bool(s.phase_by_slot(sl)), Bool(s.phase(nid)))
                assert_equal(s.is_resting_by_slot(sl), s.is_resting(nid))
                assert_equal(s.is_presented_by_slot(sl), Bool(s.presented(nid)))
                assert_true(s.exact_rect_by_slot(sl) == s.exact_rect(nid))
                assert_true(s.rest_by_slot(sl) == s.rest(nid))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
