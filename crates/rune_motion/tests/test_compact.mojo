# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/compact_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (58.3 compaction, 1 of 13 not ported, updated 2026-12-28): node_and_track_id_packing_size_locks: reason = Rust layout size locks (Optional[TrackId] is 12 B and Node is 832 B in Mojo, Rust asserts 8 B and 128 B); the lock is about the Rust memory layout, not behaviour.
"""Compaction tests (compact_tests.rs). Ported: 12 of 13 (2026-12-28). The three value-only ports added on 2026-12-28 are: presence_slot_enter_land_exit_revive_and_slab_compact_transitions (presence slab entry counts via presences_live_len; entries_capacity dropped), cold_tracks_round_trip_and_remap_across_node_and_store_compaction (no cold track slab; cold_tracks.len() <= 13 dropped, presented values and targets kept), and shrink_to_live_bounds_active_out_capacity_and_compacts_at_one_point_five_x (out and paint_changed capacity bounds, nodes capacity and pointer checks dropped; unread changed entries, running spring, live counts, second-call estimated_bytes kept). The ported tests keep every value assertion
(geometry, presented state, animation, paths, track ids and transition values after compaction) and drop the Vec
capacity checks (no counterpart). estimated_bytes is ported as compact.mojo `estimated_bytes` (Mojo layout). transition_interning is ported value-only: the
port has no interned transition table, so its table-size and u16 overflow checks are dropped.
2026-12-28: AnimationStore.estimated_bytes and idle store track-slot compaction now exist (store.mojo, owned by
58.3 since the store fix). The packing lock is Rust layout: Mojo TrackId is 8 B, but Optional[TrackId]
is 12 B and Node is 832 B, not 8 / 128 B, so the Rust size asserts do not transfer."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.store import AnimationStore
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.value import Color, Corners, F32, Rect, Sides, Vec2
from rune_motion.curve import Anim
from rune_motion.scene_phase import fx_id, fx_bits_eq
from rune_motion.transition import Transition, Edge
from std.math import tau


def test_shrink_to_live_compacts_unmounted_nodes_and_tracks_preserving_live_state() raises:
    var scene = Scene()
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 900.0, 700.0)), Mount.Initial)
    var kept = List[NodeId]()
    kept.append(NodeId(2))
    kept.append(NodeId(3))
    kept.append(NodeId(4))
    for i in range(3):
        scene.insert(
            kept[i],
            NodeSpec(Rect(10.0, Float32(i) * 30.0, 200.0, 24.0)).with_parent(root),
            Mount.Initial,
        )
    for i in range(2000):
        var id = NodeId(UInt64(100 + i))
        scene.insert(
            id,
            NodeSpec(Rect(0.0, Float32(i) * 20.0, 800.0, 18.0)).with_parent(root),
            Mount.Initial,
        )
        scene.set(id, prop_OPACITY(), F32(0.9))
    _ = scene.frame_at(0.0)
    assert_equal(scene.len(), 2004)

    # Unmount all 2000 temporary nodes and settle.
    for i in range(2000):
        scene.remove(NodeId(UInt64(100 + i)))
    _ = scene.frame_at(1.0)
    assert_equal(scene.len(), 4)

    var before_world = List[Rect]()
    var before_presented = List[Float32]()
    var ids = List[NodeId]()
    ids.append(root)
    for k in range(3):
        ids.append(kept[k])
    for k in range(len(ids)):
        before_world.append(scene.world(ids[k]).value())
        before_presented.append(scene.presented(ids[k]).value().rect.x)

    shrink_to_live(scene)
    assert_equal(len(scene.free), 0)
    assert_equal(len(scene.nodes), 4)
    assert_equal(scene.len(), 4)

    # Live nodes keep identical geometry and presented state.
    for k in range(len(ids)):
        assert_true(scene.world(ids[k]).value() == before_world[k])
        assert_true(scene.presented(ids[k]).value().rect.x == before_presented[k])

    # Compacted live nodes still accept and run new animations.
    scene.set_frame(kept[0], Rect(20.0, 40.0, 220.0, 28.0), LayoutAnim.from_spring(Spring.snappy(0.25, 0.0)))
    var out = scene.frame_at(1.016)
    assert_true(out.animating, "compacted live node still animates cleanly")

    # A second call moves nothing (idempotent).
    shrink_to_live(scene)
    assert_equal(scene.len(), 4)


def _count_paths(scene: Scene) -> Int:
    var n = 0
    for i in range(len(scene.nodes)):
        if scene.nodes[i].alive and scene.nodes[i].has_path():
            n += 1
    return n


def test_shrink_to_live_is_loop_safe_while_animating_and_remaps_moved_slots_and_paths() raises:
    var scene = Scene()
    var root = NodeId(1)
    var loop_node = NodeId(2)
    var traveller = NodeId(3)
    var dirty_node = NodeId(4)

    # Dead holes before and between the survivors, so compaction physically relocates live slots.
    for i in range(500):
        scene.insert(
            NodeId(UInt64(1000 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)),
            Mount.Initial,
        )
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 900.0, 700.0)), Mount.Initial)
    for i in range(500, 1000):
        scene.insert(
            NodeId(UInt64(1000 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)).with_parent(root),
            Mount.Initial,
        )
    scene.insert(loop_node, NodeSpec(Rect(10.0, 10.0, 120.0, 24.0)).with_parent(root), Mount.Initial)
    for i in range(1000, 1500):
        scene.insert(
            NodeId(UInt64(1000 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)).with_parent(root),
            Mount.Initial,
        )
    scene.insert(traveller, NodeSpec(Rect(10.0, 50.0, 120.0, 24.0)).with_parent(root), Mount.Initial)
    scene.insert(dirty_node, NodeSpec(Rect(10.0, 90.0, 120.0, 24.0)).with_parent(root), Mount.Initial)

    _ = scene.frame_at(0.0)
    var root_slot_before = scene.slot(root).value()
    var loop_slot_before = scene.slot(loop_node).value()
    var traveller_slot_before = scene.slot(traveller).value()
    var dirty_slot_before = scene.slot(dirty_node).value()
    assert_true(root_slot_before >= 500)
    assert_true(loop_slot_before >= 1001)
    assert_true(traveller_slot_before >= 1502)

    # Unmount the 1500 temporary nodes and run one frame.
    for i in range(1500):
        scene.unmount(NodeId(UInt64(1000 + i)))
    _ = scene.frame_at(0.1)
    assert_equal(scene.len(), 4)

    # Continuous animation on loop_node and an active screen path on traveller.
    scene.animate(loop_node, prop_OPACITY(), F32(0.25), Anim.from_spring(Spring(0.6, 0.0)))
    scene.set_frame(traveller, Rect(220.0, 180.0, 140.0, 32.0), LayoutAnim.from_spring(Spring(0.5, 0.0)).screen())
    var mid = scene.frame_at(0.15)
    assert_true(mid.animating)
    assert_true(scene.store.active_len() > 0)

    # A pending change on dirty_node right before compacting, to check the remap of pending slots.
    scene.set(dirty_node, prop_OPACITY(), F32(0.5))

    var gen_before = scene.mutation_gen()
    var track_before = scene.store.track_id(loop_node, prop_OPACITY()).value()

    shrink_to_live(scene)
    assert_equal(scene.mutation_gen(), gen_before)
    assert_true(scene.slot(root).value() < root_slot_before)
    assert_true(scene.slot(loop_node).value() < loop_slot_before)
    assert_true(scene.slot(traveller).value() < traveller_slot_before)
    assert_true(scene.slot(dirty_node).value() < dirty_slot_before)
    assert_equal(len(scene.free), 0)
    assert_true(scene.store.active_len() > 0, "active loop animation stays alive")
    assert_true(scene.store.contains(track_before), "active TrackId remains valid across slot compaction")
    assert_equal(_count_paths(scene), 1, "active screen path remapped across slot compaction")
    assert_true(Bool(scene.path_end(traveller)))

    # Order stays valid right after active compaction.
    var se = scene.sampling_error()
    assert_equal(se[0], 4 * 4, "all 4 live nodes stay present in order immediately after compaction")
    assert_true(se[1] < 1.0, "sampling error stays tiny after compaction")

    # Idempotent second call while still animating.
    shrink_to_live(scene)
    assert_equal(_count_paths(scene), 1)

    # Animations and the relocated screen travel finish cleanly.
    var settled = scene.frame_at(4.0)
    assert_true(not settled.animating)
    assert_true(abs(scene.presented(loop_node).value().opacity - 0.25) < 1e-3)
    assert_true(abs(scene.presented(dirty_node).value().opacity - 0.5) < 1e-3)
    assert_true(scene.presented(traveller).value().rect == Rect(220.0, 180.0, 140.0, 32.0))
    assert_equal(_count_paths(scene), 0)


def test_track_id_generation_starts_at_one_and_wraps_nonzero() raises:
    var store = AnimationStore()
    var id1 = store.set(NodeId(1), prop_OPACITY(), F32(0.1))
    assert_equal(id1.generation, UInt32(1), "first TrackId generation starts at 1")
    assert_true(store.contains(id1))

    # Force the generation to u32::MAX, free the slot, and reuse it: must wrap to 1 (never 0).
    store.t_meta[Int(id1.index)].generation = UInt32(4294967295)
    var max_id = store.track_id(NodeId(1), prop_OPACITY()).value()
    assert_equal(max_id.generation, UInt32(4294967295))
    store.remove(NodeId(1), prop_OPACITY())
    assert_true(not store.contains(max_id))

    var wrapped = store.set(NodeId(2), prop_OPACITY(), F32(0.2))
    assert_equal(wrapped.index_usize(), max_id.index_usize(), "reuses freed slot")
    assert_equal(wrapped.generation, UInt32(1), "u32::MAX generation wraps cleanly to 1")
    assert_true(store.contains(wrapped))
    assert_true(not store.contains(max_id), "stale u32::MAX handle stays invalid after wrap")


def test_sparse_path_lifecycle_allocates_only_while_travelling_and_clears_on_exit() raises:
    # Paths are stored per node in the Mojo port (no sparse map), so the Rust map-capacity check is dropped.
    var scene = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    scene.insert(a, NodeSpec(Rect(0.0, 0.0, 100.0, 40.0)), Mount.Initial)
    scene.insert(b, NodeSpec(Rect(120.0, 0.0, 100.0, 40.0)), Mount.Initial)
    scene.insert(c, NodeSpec(Rect(240.0, 0.0, 100.0, 40.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    assert_equal(_count_paths(scene), 0, "idle scene keeps no path")

    # Start a screen-space path on `a` and a matched handover `b -> c`.
    scene.set_frame(a, Rect(40.0, 60.0, 100.0, 40.0), LayoutAnim.from_spring(Spring.snappy(0.25, 0.0)).screen())
    scene.match_geometry(b, c, LayoutAnim.from_spring(Spring.snappy(0.25, 0.0)))
    assert_equal(_count_paths(scene), 2)
    assert_true(Bool(scene.path_end(a)))
    assert_true(Bool(scene.path_end(c)))

    # Land `a` explicitly and unmount `c` mid-flight: both paths clear immediately.
    scene.land_path(a)
    assert_equal(_count_paths(scene), 1)
    assert_true(not Bool(scene.path_end(a)))

    scene.unmount(c)
    assert_equal(_count_paths(scene), 0, "unmounting a travelling node clears its path")
    _ = scene.frame_at(0.1)
    shrink_to_live(scene)
    assert_equal(_count_paths(scene), 0)


def test_settled_at_base_tracks_retire_and_retired_node_keeps_its_values() raises:
    """Ports compact_tests.rs settled_at_base_tracks_retire_and_idle_out_buffer_shrinks_to_256, value checks only.
    The Vec capacity checks and the cold_tracks checks have no Mojo counterpart."""
    var scene = Scene()
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 1000.0, 800.0)), Mount.Initial)
    var base_fill = Color.TRANSPARENT()
    for i in range(1000):
        var id = NodeId(UInt64(10 + i))
        var mount = Mount.Animated if i < 200 else Mount.Initial
        scene.insert(
            id, NodeSpec(Rect(0.0, Float32(i) * 10.0, 200.0, 8.0)).with_parent(root).with_fill(base_fill), mount
        )
    _ = scene.frame_at(0.0)

    # Exercise built-in tracks that settle back to each node's base value.
    var fast = Spring(0.15, 0.0)
    for i in range(200):
        var id = NodeId(UInt64(10 + i))
        scene.set_frame(id, Rect(16.0, Float32(i) * 10.0, 220.0, 8.0), LayoutAnim.from_spring(fast))
        scene.animate(id, prop_OPACITY(), F32(0.4), Anim.from_spring(fast))
        scene.animate(id, prop_OFFSET(), Vec2(12.0, 0.0), Anim.from_spring(fast))
        scene.animate(id, prop_SCALE(), F32(0.9), Anim.from_spring(fast))
        scene.animate(id, prop_FILL(), Color(0.9, 0.1, 0.1, 1.0), Anim.from_spring(fast))
    _ = scene.frame_at(0.05)
    for i in range(200):
        var id = NodeId(UInt64(10 + i))
        scene.animate(id, prop_OPACITY(), F32(1.0), Anim.from_spring(fast))
        scene.animate(id, prop_OFFSET(), Vec2.ZERO(), Anim.from_spring(fast))
        scene.animate(id, prop_SCALE(), F32(1.0), Anim.from_spring(fast))
        scene.animate(id, prop_FILL(), base_fill, Anim.from_spring(fast))

    # Keep one non-base track (OPACITY = 0.4) and one no-base track (SCROLL) that must survive.
    var keep_opacity = NodeId(500)
    var keep_scroll = NodeId(501)
    scene.set(keep_opacity, prop_OPACITY(), F32(0.4))
    scene.set(keep_scroll, prop_SCROLL(), Vec2(0.0, 120.0))

    _ = scene.frame_at(4.0)
    var settled = scene.frame_at(4.1)
    assert_true(not settled.animating)
    assert_equal(len(settled.changed), 0)
    assert_true(scene.store.track_len() >= 1000, "settled tracks present before retirement")

    var sample_id = NodeId(10)
    var before = scene.presented(sample_id).value()
    shrink_to_live(scene)
    assert_equal(scene.store.track_len(), 2, "only non-base OPACITY and no-base SCROLL survive")
    assert_equal(scene.nodes[scene.slot(sample_id).value()].track_mask, 0, "retired node clears track_mask")
    assert_true(scene.store.has(keep_scroll, prop_SCROLL()), "live SCROLL track survives in store")

    # Presented snapshots, non-base tracks, and follow-up layout animations stay intact.
    var after = scene.presented(sample_id).value()
    assert_true(after.rect == before.rect, "retired sample rect unchanged")
    assert_true(after.opacity == before.opacity and after.fill == before.fill, "retired sample opacity/fill unchanged")
    assert_true(scene.get(keep_opacity, prop_OPACITY()).value().v == 0.4)
    assert_true(scene.get(keep_scroll, prop_SCROLL()).value() == Vec2(0.0, 120.0))
    assert_true(scene.get(sample_id, prop_FRAME()).value() == Rect(16.0, 0.0, 220.0, 8.0))

    scene.set_frame(sample_id, Rect(32.0, 0.0, 240.0, 8.0), LayoutAnim.from_spring(fast))
    assert_true(scene.frame_at(4.05).animating, "retired node animates smoothly from settled base frame")
    assert_true(not scene.frame_at(8.0).animating)
    assert_true(scene.presented(sample_id).value().rect == Rect(32.0, 0.0, 240.0, 8.0))

    # Unmounting the node with the surviving SCROLL track drops that track.
    scene.unmount(keep_scroll)
    shrink_to_live(scene)
    assert_true(not scene.store.has(keep_scroll, prop_SCROLL()))


def _landed_identity(scene: Scene, id: NodeId) -> Bool:
    """Upstream PresenceSlot::LandedIdentity: landed, with the identity look (no presence entry)."""
    var i = scene.slot(id).value()
    return scene.presence_is_landed(i) and fx_bits_eq(scene.nodes[i].presence.at0, fx_id())


def _landed_transition(scene: Scene, id: NodeId) -> Bool:
    """Upstream PresenceSlot::LandedTransition: landed, with the node's transition look (no presence entry)."""
    var i = scene.slot(id).value()
    return scene.presence_is_landed(i) and not fx_bits_eq(scene.nodes[i].presence.at0, fx_id())


def _same_presented(a: Presented, b: Presented, label: String) raises:
    """Bit-exact comparison of every presented field (float lanes by bit pattern, composites by value)."""
    assert_equal(a.node.v, b.node.v, label + ": node")
    assert_equal(Bool(a.parent), Bool(b.parent), label + ": parent presence")
    if Bool(a.parent):
        assert_equal(a.parent.value().v, b.parent.value().v, label + ": parent")
    assert_true(a.rect.x.to_bits() == b.rect.x.to_bits() and a.rect.y.to_bits() == b.rect.y.to_bits(), label + ": rect xy")
    assert_true(a.rect.w.to_bits() == b.rect.w.to_bits() and a.rect.h.to_bits() == b.rect.h.to_bits(), label + ": rect wh")
    assert_equal(a.opacity.to_bits(), b.opacity.to_bits(), label + ": opacity")
    assert_true(a.transform == b.transform, label + ": transform")
    assert_true(a.anchor == b.anchor, label + ": anchor")
    assert_equal(a.blur.to_bits(), b.blur.to_bits(), label + ": blur")
    assert_true(a.radius == b.radius, label + ": radius")
    assert_true(a.fill == b.fill, label + ": fill")
    assert_true(a.mask == b.mask, label + ": mask")
    assert_equal(a.in_flow, b.in_flow, label + ": in_flow")
    assert_equal(a.flags, b.flags, label + ": flags")
    assert_equal(a.draw.to_bits(), b.draw.to_bits(), label + ": draw")


def test_presented_reconstructs_bit_exact_across_transforms_visuals_mask_blur_draw_and_in_flow() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.5)
    var root = NodeId(1)
    var styled = NodeId(2)
    var wiped = NodeId(3)
    var drawn = NodeId(4)
    var held_exit = NodeId(5)
    var pop_exit = NodeId(6)
    var anchor_shift = NodeId(7)

    scene.insert(root, NodeSpec(Rect(3.25, 4.75, 600.0, 400.0)), Mount.Initial)
    scene.insert(
        styled,
        NodeSpec(Rect(12.3, 18.7, 140.0, 64.0))
            .with_parent(root)
            .with_opacity(0.85)
            .with_radius(Corners(SIMD[DType.float32, 4](4.0, 6.0, 8.0, 10.0)))
            .with_fill(Color(0.2, 0.4, 0.8, 0.9))
            .with_transition(
                Transition.asymmetric(
                    Transition.scale_anchor(0.92, Vec2(0.2, 0.8)),
                    Transition.scale_anchor(0.95, Vec2(0.9, 0.1)),
                )
            ),
        Mount.Initial,
    )
    scene.insert(
        wiped,
        NodeSpec(Rect(20.0, 100.0, 180.0, 48.0)).with_parent(root).with_transition(Transition.reveal(Edge.Top)),
        Mount.Animated,
    )
    scene.insert(
        drawn,
        NodeSpec(Rect(220.0, 100.0, 120.0, 48.0)).with_parent(root).with_transition(Transition.draw()),
        Mount.Animated,
    )
    scene.insert(
        held_exit,
        NodeSpec(Rect(20.0, 180.0, 100.0, 40.0)).with_parent(root).with_transition(Transition.opacity().hold_layout()),
        Mount.Initial,
    )
    scene.insert(
        pop_exit,
        NodeSpec(Rect(140.0, 180.0, 100.0, 40.0)).with_parent(root).with_transition(Transition.opacity()),
        Mount.Initial,
    )
    scene.insert(
        anchor_shift,
        NodeSpec(Rect(260.0, 180.0, 100.0, 40.0))
            .with_parent(root)
            .with_transition(
                Transition.asymmetric(
                    Transition.scale_anchor(0.92, Vec2(0.1, 0.2)),
                    Transition.scale_anchor(0.95, Vec2(0.8, 0.9)),
                )
            ),
        Mount.Initial,
    )

    scene.set(styled, prop_SCALE(), F32(1.15))
    scene.set(styled, prop_ROTATION(), F32(0.42))
    scene.set(styled, prop_BLUR(), F32(2.5))
    scene.set(styled, prop_RADIUS(), Corners(SIMD[DType.float32, 4](12.0, 10.0, 8.0, 6.0)))
    scene.set(styled, prop_FILL(), Color(0.9, 0.3, 0.1, 1.0))
    scene.set(styled, prop_MASK(), Sides(SIMD[DType.float32, 4](2.0, 4.0, 6.0, 8.0)))
    _ = scene.frame_at(0.0)

    scene.remove(held_exit)
    scene.remove(pop_exit)
    var out = scene.frame_at(0.05)
    for p in out.changed:
        var got = scene.presented(p.node).value()
        _same_presented(got, p, "emitted vs presented")
    var styled_snap = scene.presented(styled).value()
    var wiped_snap = scene.presented(wiped).value()
    var drawn_snap = scene.presented(drawn).value()
    var held_snap = scene.presented(held_exit).value()
    var pop_snap = scene.presented(pop_exit).value()
    var anchor_snap = scene.presented(anchor_shift).value()

    assert_true(wiped_snap.mask.inset.v[3] > 0.0 and wiped_snap.mask.feather.v[3] > 0.0, "reveal wipes the mask")
    assert_true(drawn_snap.draw > 0.0 and drawn_snap.draw < 1.0, "draw is mid-stroke")
    assert_true(held_snap.in_flow, "held exit keeps its layout slot")
    assert_true(not pop_snap.in_flow, "popped exit leaves the flow")

    # Mutate tracks, pixel scale and the node's own state before the next frame: presented() must still
    # report the exact last-presented snapshot bit for bit.
    scene.set(styled, prop_FILL(), Color(0.0, 1.0, 0.0, 1.0))
    scene.set(styled, prop_RADIUS(), Corners.all(24.0))
    scene.set(styled, prop_MASK(), Sides.all(1.0))
    scene.remove(styled)
    scene.remove(anchor_shift)
    scene.set_pixel_scale(2.0)
    _same_presented(scene.presented(styled).value(), styled_snap, "pre-frame isolation styled")
    _same_presented(scene.presented(wiped).value(), wiped_snap, "pre-frame isolation wiped")
    _same_presented(scene.presented(drawn).value(), drawn_snap, "pre-frame isolation drawn")
    _same_presented(scene.presented(held_exit).value(), held_snap, "pre-frame isolation held_exit")
    _same_presented(scene.presented(pop_exit).value(), pop_snap, "pre-frame isolation pop_exit")
    _same_presented(scene.presented(anchor_shift).value(), anchor_snap, "pre-frame isolation anchor_shift")

    # Compaction preserves every snapshot bit for bit too.
    shrink_to_live(scene)
    _same_presented(scene.presented(styled).value(), styled_snap, "post-compact styled")
    _same_presented(scene.presented(held_exit).value(), held_snap, "post-compact held_exit")


def _build_active_lanes(mut scene: Scene) raises:
    """Active scene: a spinning node, a delayed mover, and an additive stacked node."""
    var root = NodeId(1)
    var spinner = NodeId(2)
    var mover = NodeId(3)
    var additive = NodeId(4)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    scene.insert(spinner, NodeSpec(Rect(10.0, 10.0, 32.0, 32.0)).with_parent(root), Mount.Initial)
    scene.insert(mover, NodeSpec(Rect(60.0, 10.0, 120.0, 40.0)).with_parent(root), Mount.Initial)
    scene.insert(additive, NodeSpec(Rect(200.0, 10.0, 80.0, 40.0)).with_parent(root), Mount.Initial)
    _ = scene.frame_at(0.0)

    # Start active springs, a delayed pending segment, and stacked additive layers.
    var slow = Spring(0.8, 0.15)
    scene.animate(spinner, prop_ROTATION(), F32(tau), Anim.from_spring(slow))
    scene.animate(spinner, prop_OPACITY(), F32(0.3), Anim.from_spring(Spring(0.6, 0.0)))
    scene.set_frame(mover, Rect(180.0, 90.0, 200.0, 64.0), LayoutAnim.from_spring(slow))
    scene.animate(
        mover,
        prop_OFFSET(),
        Vec2(24.0, -16.0),
        Anim.from_spring(Spring(0.4, 0.0)).with_delay(0.25),
    )
    scene.animate(additive, prop_SCALE(), F32(1.3), Anim.from_spring(Spring(0.5, 0.0)).additive())
    _ = scene.frame_at(0.05)
    scene.animate(additive, prop_SCALE(), F32(0.9), Anim.from_spring(Spring(0.4, 0.0)).additive())
    _ = scene.frame_at(0.10)


def test_active_store_compaction_runs_while_spring_animates_with_zero_discontinuity() raises:
    """Compacting the arena while springs run leaves every frame bit-identical to an uncompacted twin.
    The Rust byte and lane-capacity checks are dropped (no Vec capacity in the port)."""
    var compacted = Scene()
    var reference = Scene()

    # Bloat `compacted` with 600 temporary multi-track nodes ahead of the live ones, then unmount them.
    for i in range(600):
        var id = NodeId(UInt64(2000 + i))
        compacted.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 50.0, 4.0)), Mount.Initial)
        compacted.set(id, prop_OPACITY(), F32(0.5))
        compacted.set(id, prop_SCALE(), F32(1.2))
        compacted.set_frame(
            id,
            Rect(4.0, Float32(i) * 4.0, 50.0, 4.0),
            LayoutAnim.from_spring(Spring(0.1, 0.0)),
        )
    _ = compacted.frame_at(0.0)
    for i in range(600):
        compacted.unmount(NodeId(UInt64(2000 + i)))

    _build_active_lanes(compacted)
    _build_active_lanes(reference)

    var spinner = NodeId(2)
    var spinner_track = compacted.store.track_id(spinner, prop_ROTATION()).value()
    shrink_to_live(compacted)
    assert_true(compacted.store.contains(spinner_track), "external TrackId stays valid across active compaction")

    # Idempotent second call while still animating.
    shrink_to_live(compacted)

    # Step both scenes frame by frame: every frame must match bit for bit.
    var ids = List[NodeId]()
    ids.append(NodeId(1))
    ids.append(spinner)
    ids.append(NodeId(3))
    ids.append(NodeId(4))
    for step in range(1, 601):
        var t = 0.10 + Float64(step) / 120.0
        var a = compacted.frame_at(t).animating
        var b = reference.frame_at(t).animating
        assert_equal(a, b, "step animating flag diverged")
        for k in range(len(ids)):
            _same_presented(
                compacted.presented(ids[k]).value(),
                reference.presented(ids[k]).value(),
                "active compact continuity",
            )
        if not a:
            break
    shrink_to_live(compacted)


def test_transition_values_survive_shrink_to_live_with_shared_transitions() raises:
    """Ports compact_tests.rs transition_interning_deduplicates_compacts_and_handles_overflow, value half only.
    The port keeps one Transition per node (no interned table), so the table-size and u16 overflow checks are
    dropped; every node's transition value, and set_transition on a live node, must survive compaction."""
    var scene = Scene()
    var t_a = Transition.opacity()
    var t_b = Transition.scale(0.95)
    for i in range(500):
        var t = t_a
        if i % 2 == 1:
            t = t_b
        scene.insert(NodeId(UInt64(i + 1)), NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_transition(t), Mount.Initial)
    _ = scene.frame_at(0.0)

    # Holes before the survivors so compaction relocates them.
    for i in range(1, 200):
        scene.unmount(NodeId(UInt64(i + 1)))
    _ = scene.frame_at(0.1)

    var t_c = Transition.blur(2.0)
    scene.set_transition(NodeId(1), t_c)
    scene.set_transition(NodeId(300), Transition.scale(0.8))
    var t_survivor = scene.nodes[scene.slot(NodeId(300)).value()].transition
    shrink_to_live(scene)

    assert_equal(scene.len(), 301)
    assert_true(scene.nodes[scene.slot(NodeId(1)).value()].transition.insertion == t_c.insertion, "set_transition value kept")
    assert_true(scene.nodes[scene.slot(NodeId(201)).value()].transition.insertion == t_a.insertion, "shared opacity kept")
    assert_true(scene.nodes[scene.slot(NodeId(202)).value()].transition.insertion == t_b.insertion, "shared scale kept")
    assert_true(
        scene.nodes[scene.slot(NodeId(300)).value()].transition.insertion == t_survivor.insertion,
        "updated transition on a relocated node kept",
    )


def test_scene_estimated_bytes_tracks_growth_and_shrink_to_live() raises:
    var scene = Scene()
    var empty_bytes = estimated_bytes(scene)
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 900.0, 700.0)), Mount.Initial)
    for i in range(1000):
        var id = NodeId(UInt64(10 + i))
        scene.insert(id, NodeSpec(Rect(0.0, Float32(i) * 20.0, 400.0, 18.0)).with_parent(root), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.8))
    _ = scene.frame_at(0.0)
    var peak_scene = estimated_bytes(scene)
    var peak_store = scene.store.estimated_bytes()
    assert_true(peak_scene > empty_bytes + 1000 * 8, "peak scene bytes grow with 1000 nodes")
    assert_true(peak_store > 0, "store bytes must be positive with active tracks")
    assert_true(peak_scene > peak_store, "scene bytes include both node tables and store")

    for i in range(1000):
        scene.remove(NodeId(UInt64(10 + i)))
    _ = scene.frame_at(1.0)
    assert_equal(scene.len(), 1, "all 1000 exiting children retired")

    # First trim drops the dead store track slots and their lane storage.
    shrink_to_live(scene)
    assert_true(
        scene.store.estimated_bytes() < peak_store // 4,
        "shrink_to_live must drop store bytes",
    )

    # A clean idle frame, then a second trim, drops the node tables too.
    _ = scene.frame_at(1.1)
    shrink_to_live(scene)
    var rested_scene = estimated_bytes(scene)
    var rested_store = scene.store.estimated_bytes()
    assert_true(rested_scene < peak_scene // 4, "shrink_to_live must drop scene bytes")
    assert_true(rested_store < peak_store // 4, "shrink_to_live must keep store bytes down")


def test_presence_enter_land_exit_revive_and_compact_value_path() raises:
    """Presence slab test (value half). Landed nodes hold no presence entry; 120 entering nodes hold one
    each; the entries are released when they land; exit -> revive mid-exit -> land -> exit -> unmount keeps
    the opacity continuous. The slab capacity checks (entries_capacity) are dropped: no Vec capacity here."""
    var scene = Scene()
    var id_node = NodeId(1)
    var trans_node = NodeId(2)
    scene.insert(id_node, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_transition(Transition.identity()), Mount.Initial)
    scene.insert(trans_node, NodeSpec(Rect(50.0, 0.0, 40.0, 20.0)).with_transition(Transition.opacity()), Mount.Initial)
    assert_true(_landed_identity(scene, id_node), "identity node is LandedIdentity")
    assert_true(_landed_transition(scene, trans_node), "opacity node is LandedTransition")
    assert_equal(scene.presences_live_len(), 0, "landed nodes use zero presence entries")

    var anim_t = Transition.scale(0.95)
    for i in range(120):
        scene.insert(
            NodeId(UInt64(100 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 10.0, 60.0, 10.0)).with_transition(anim_t),
            Mount.Animated,
        )
    _ = scene.frame_at(0.0)
    assert_equal(scene.presences_live_len(), 120)
    assert_true(scene.phase(NodeId(100)).value().is_entering(), "entering node")

    _ = scene.frame_at(3.0)
    assert_true(scene.phase(NodeId(100)).value().is_present(), "entrance settled")
    assert_true(_landed_transition(scene, NodeId(100)), "settled node is LandedTransition again")
    assert_equal(scene.presences_live_len(), 0, "every settled node released its presence entry")
    shrink_to_live(scene)
    assert_equal(scene.presences_live_len(), 0)

    var target = NodeId(100)
    scene.remove(target)
    _ = scene.frame_at(3.05)
    assert_true(scene.phase(target).value().is_exiting(), "exiting after remove")
    assert_equal(scene.phase(target).value().generation(), UInt32(1))
    assert_equal(scene.presences_live_len(), 1)
    var mid_exit_opacity = scene.presented(target).value().opacity
    assert_true(mid_exit_opacity > 0.05 and mid_exit_opacity < 0.95, "mid-exit opacity is partial")

    scene.insert(target, NodeSpec(Rect(0.0, 0.0, 60.0, 10.0)).with_transition(anim_t), Mount.Animated)
    assert_true(scene.phase(target).value().is_entering(), "revive re-enters")
    _ = scene.frame_at(3.05)
    var at_revive_opacity = scene.presented(target).value().opacity
    assert_true(abs(at_revive_opacity - mid_exit_opacity) < 1e-3, "revive keeps opacity continuous")

    _ = scene.frame_at(7.0)
    assert_true(scene.phase(target).value().is_present(), "revived node lands")

    scene.remove(target)
    var out = scene.frame_at(10.0)
    var exited = False
    for k in range(len(out.exited)):
        if out.exited[k] == target:
            exited = True
    assert_true(exited, "exit settled")
    assert_true(not scene.contains(target), "unmounted after exit")
    assert_equal(scene.presences_live_len(), 0)
    shrink_to_live(scene)
    assert_equal(scene.presences_live_len(), 0)


def test_cold_tracks_round_trip_and_remap_across_node_and_store_compaction() raises:
    """Cold tracks test (value half). Dead holes carry store tracks ahead of survivors, so compaction moves
    both scene slots and store track slots. Cold-slab counts (cold_tracks.len() <= 13) are dropped: the port
    has no cold track slab; the presented values and the animating targets are kept."""
    var scene = Scene()
    var root = NodeId(1)
    var static_cold = NodeId(2)
    var anim_cold = NodeId(3)
    for i in range(300):
        var id = NodeId(UInt64(1000 + i))
        scene.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
        scene.set(id, prop_SCALE(), F32(1.1))
        scene.set(id, prop_BLUR(), F32(1.5))
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    scene.insert(static_cold, NodeSpec(Rect(10.0, 10.0, 100.0, 40.0)).with_parent(root), Mount.Initial)
    scene.insert(anim_cold, NodeSpec(Rect(120.0, 10.0, 100.0, 40.0)).with_parent(root), Mount.Initial)

    var custom_fill = Color.rgba(0.25, 0.65, 0.85, 1.0)
    var custom_radius = Corners(SIMD[DType.float32, 4](3.0, 5.0, 7.0, 9.0))
    var custom_mask = Sides(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0))
    var custom_scroll = Vec2(12.0, 48.0)
    scene.set(static_cold, prop_SCALE(), F32(1.25))
    scene.set(static_cold, prop_ROTATION(), F32(0.5))
    scene.set(static_cold, prop_BLUR(), F32(3.0))
    scene.set(static_cold, prop_RADIUS(), custom_radius)
    scene.set(static_cold, prop_FILL(), custom_fill)
    scene.set(static_cold, prop_MASK(), custom_mask)
    scene.set(static_cold, prop_SCROLL(), custom_scroll)
    _ = scene.frame_at(0.0)

    var spring = Anim.from_spring(Spring(0.35, 0.0))
    var target_fill = Color.rgba(0.8, 0.2, 0.4, 1.0)
    var target_radius = Corners.all(14.0)
    var target_mask = Sides(SIMD[DType.float32, 4](4.0, 0.0, 4.0, 0.0))
    scene.animate(anim_cold, prop_SCALE(), F32(0.85), spring)
    scene.animate(anim_cold, prop_ROTATION(), F32(1.0), spring)
    scene.animate(anim_cold, prop_BLUR(), F32(2.0), spring)
    scene.animate(anim_cold, prop_RADIUS(), target_radius, spring)
    scene.animate(anim_cold, prop_FILL(), target_fill, spring)
    scene.animate(anim_cold, prop_MASK(), target_mask, spring)
    _ = scene.frame_at(0.05)

    var slot_before = scene.slot(static_cold).value()
    var static_before = scene.presented(static_cold).value()
    for i in range(300):
        scene.unmount(NodeId(UInt64(1000 + i)))
    _ = scene.frame_at(0.06)
    shrink_to_live(scene)

    assert_true(scene.slot(static_cold).value() < slot_before, "cold-track node slot compacted downward")
    _same_presented(scene.presented(static_cold).value(), static_before, "static cold preserved")
    assert_true(scene.get(static_cold, prop_SCROLL()).value() == custom_scroll, "static cold scroll kept")

    # Animating cold tracks run cleanly to their exact targets after slot + store compaction.
    var done = scene.frame_at(4.0)
    assert_true(not done.animating, "cold animations settled")
    var p = scene.presented(anim_cold).value()
    assert_true(abs(p.transform.scale.x - 0.85) < 1e-4, "cold scale reaches target")
    assert_true(abs(p.transform.rotate - 1.0) < 1e-4, "cold rotation reaches target")
    assert_true(abs(p.blur - 2.0) < 1e-4, "cold blur reaches target")
    assert_true(p.radius == target_radius, "cold radius reaches target")
    assert_true(p.mask.inset == target_mask, "cold mask reaches target")
    assert_true(abs(p.fill.r - target_fill.r) < 1e-3 and abs(p.fill.g - target_fill.g) < 1e-3, "cold fill reaches target")


def test_shrink_to_live_active_out_and_sparse_threshold_value_path() raises:
    """Out-capacity test (value half). An active spring keeps running through shrink_to_live, the unread
    changed entry is kept, and the sparse / boundary live counts, value reads and second-call idempotence
    hold. The Vec capacity bounds (out, paint_changed, nodes, free, pointer equality) are dropped: no
    Mojo counterpart."""
    var scene = Scene()
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 1000.0, 800.0)), Mount.Initial)
    for i in range(1500):
        scene.insert(
            NodeId(UInt64(10 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 200.0, 4.0)).with_parent(root),
            Mount.Initial,
        )
    _ = scene.frame_at(0.0)

    var active_node = NodeId(10)
    scene.animate(active_node, prop_OPACITY(), F32(0.25), Anim.from_spring(Spring(1.0, 0.0)))
    var mid = scene.frame_at(0.05)
    assert_true(mid.animating, "active spring animating")
    assert_true(scene.store.running(), "store reports a running spring")
    var unread = scene.changed()
    assert_equal(len(unread), 1, "one unread changed entry")

    shrink_to_live(scene)
    assert_true(scene.store.running(), "active spring stays running")
    var after = scene.changed()
    assert_equal(len(after), len(unread), "unread changed entry count preserved")
    assert_equal(after[0].node.v, unread[0].node.v, "unread changed entry preserved")
    assert_true(after[0].opacity.to_bits() == unread[0].opacity.to_bits(), "unread changed opacity preserved")

    # Sparse: 185 inserted, 35 unmounted -> 150 live; compaction keeps the live count and values.
    var sparse = Scene()
    for i in range(185):
        sparse.insert(NodeId(UInt64(1 + i)), NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
    _ = sparse.frame_at(0.0)
    for i in range(150, 185):
        sparse.unmount(NodeId(UInt64(1 + i)))
    _ = sparse.frame_at(0.1)
    assert_equal(sparse.len(), 150)
    shrink_to_live(sparse)
    assert_equal(sparse.len(), 150, "dead slots compacted, live count kept")
    var bytes_once = estimated_bytes(sparse)
    shrink_to_live(sparse)
    assert_equal(estimated_bytes(sparse), bytes_once, "second shrink_to_live is idempotent")

    sparse.insert(NodeId(9999), NodeSpec(Rect(0.0, 0.0, 40.0, 4.0)), Mount.Initial)
    _ = sparse.frame_at(0.2)
    assert_equal(sparse.len(), 151)
    shrink_to_live(sparse)
    assert_equal(sparse.len(), 151, "zero-dead-slot growth keeps every node")

    # Boundary: 150 inserted, 37 unmounted -> 113 live.
    var boundary = Scene()
    for i in range(150):
        boundary.insert(NodeId(UInt64(1 + i)), NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
    _ = boundary.frame_at(0.0)
    for i in range(113, 150):
        boundary.unmount(NodeId(UInt64(1 + i)))
    _ = boundary.frame_at(0.1)
    shrink_to_live(boundary)
    assert_equal(boundary.len(), 113)
    var boundary_bytes = estimated_bytes(boundary)
    shrink_to_live(boundary)
    assert_equal(estimated_bytes(boundary), boundary_bytes, "live=113 boundary is idempotent")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
