# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/compact_edge_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (58.3 compaction, 0 of 12 deferred by name, updated 2026-12-31): none. Since the storage wiring (58.3 N4)
# the slab, table and live-count assertions are kept: hot_tracks (hot_slot, live_len, modelled slots_cap),
# cold_tracks, presences, the interned transition table with OVERFLOW, and the visual table with overflow and
# promotion. Dropped (layout rule): Rust Vec capacity and pointer checks of the scene's own lists.
"""Compaction edge tests (compact_edge_tests.rs). Ported: 12 of 12. The transparent-red fill guard is split into a
fill-guard test and the full test with the dead-set_touched half (13 functions). The value assertions are kept and
the Vec capacity checks of the scene's own lists are dropped; the modelled slab and table capacities
(`HotTrackSlab.slots_cap`, `VisualTable.entries_cap`) are checked where upstream checks them."""
from std.testing import assert_true, assert_equal, TestSuite
from std.memory import bitcast
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.value import Color, Corners, F32, Rect, Vec2
from rune_motion.curve import Anim, Velocity
from rune_motion.store import AnimationStore, MotionEvent, TrackId
from rune_motion.choreo import Choreography, Cue, Ops
from rune_motion.transition import Transition, Edge
from rune_motion.scene import NONE
from rune_motion.scene_storage import NO_SLOT
from rune_motion.scene_storage_slab import PresenceSlot
from rune_motion.scene_intern import TransitionTable, VisualTable, InternRef, OVERFLOW_ID, transition_key


def test_transparent_red_fill_guard_prevents_drift_after_shrink_to_live() raises:
    var scene = Scene()
    var id = NodeId(1)
    # Transparent red: decodes to (1,0,0,0), which is not the same bits as Color.TRANSPARENT.
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 50.0, 20.0)).with_fill(Color(1.0, 0.0, 0.0, 0.0)), Mount.Initial)
    _ = scene.frame_at(0.0)

    # Animate away and back to TRANSPARENT (same premultiplied OKLab lanes, different decoded RGBA).
    var fast = Spring(0.1, 0.0)
    scene.animate(id, prop_FILL(), Color(0.1, 0.2, 0.9, 1.0), Anim.from_spring(fast))
    _ = scene.frame_at(0.03)
    scene.animate(id, prop_FILL(), Color.TRANSPARENT(), Anim.from_spring(fast))
    _ = scene.frame_at(2.0)
    assert_true(scene.presented(id).value().fill == Color.TRANSPARENT())

    # Must NOT retire FILL because the lanes do not round-trip to transparent red.
    shrink_to_live(scene)
    assert_true(scene.store.has(id, prop_FILL()), "non-round-tripping FILL must not retire")
    scene.set(id, prop_OPACITY(), F32(0.85))
    _ = scene.frame_at(2.1)
    assert_true(
        scene.presented(id).value().fill == Color.TRANSPARENT(),
        "dirty re-present keeps TRANSPARENT without drifting to transparent red",
    )


def test_shrink_to_live_preserves_unread_changed_and_paint_changed_then_shrinks_after_clean_frame() raises:
    var scene = Scene()
    var root = NodeId(1)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 900.0, 700.0)), Mount.Initial)
    for i in range(600):
        scene.insert(
            NodeId(UInt64(10 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 6.0, 200.0, 5.0)).with_parent(root),
            Mount.Initial,
        )
    _ = scene.frame_at(0.0)
    assert_equal(len(scene.changed()), 601)
    assert_equal(len(scene.paint_changed()), 601)
    var unread_changed = scene.changed()
    var unread_paint = scene.paint_changed()

    # shrink_to_live() while out / paint_changed hold unread output must never erase them.
    shrink_to_live(scene)
    var after_changed = scene.changed()
    var after_paint = scene.paint_changed()
    assert_equal(len(after_changed), len(unread_changed))
    assert_equal(len(after_paint), len(unread_paint))
    for k in range(len(unread_changed)):
        assert_true(after_changed[k].node == unread_changed[k].node)
        assert_true(after_changed[k].rect == unread_changed[k].rect)
    for k in range(len(unread_paint)):
        assert_true(after_paint[k] == unread_paint[k])

    # A clean idle frame empties out / paint_changed; shrink_to_live() then leaves them empty.
    _ = scene.frame_at(0.1)
    assert_equal(len(scene.changed()), 0)
    assert_equal(len(scene.paint_changed()), 0)
    shrink_to_live(scene)
    assert_equal(len(scene.changed()), 0)


def test_direct_store_mut_set_pixel_scale_re_presents_without_presented_scale_drift() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(1.1111, 2.2222, 40.3333, 20.4444)), Mount.Initial)
    _ = scene.frame_at(0.0)
    var at_1x = scene.presented(id).value().rect

    # Change pixel scale through store_mut(), bypassing Scene.set_pixel_scale.
    scene.store_mut().set_pixel_scale(1.5)
    assert_true(scene.presented(id).value().rect == at_1x, "pre-frame presented() stays at previous 1x snap")

    var out = scene.frame_at(0.1)
    assert_equal(len(out.changed), 1, "store_mut pixel_scale change forces full re-present")
    var emitted = out.changed[0].rect
    assert_true(scene.presented(id).value().rect == emitted, "reconstructed presented() matches 1.5x emitted pose")
    assert_true(not (emitted == at_1x), "1.5x snapping differs from 1.0x snapping")


def test_transparent_red_fill_guard_and_dead_set_touched_keep_compact_idempotent() raises:
    """The full compact_edge_tests.rs test: the fill guard, then a dead `set_touched` entry from an
    unmounted node must not delay base-track retirement (settled FRAME tracks go on the first shrink)."""
    var scene = Scene()
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 50.0, 20.0)).with_fill(Color(1.0, 0.0, 0.0, 0.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    var fast = Spring(0.1, 0.0)
    scene.animate(id, prop_FILL(), Color(0.1, 0.2, 0.9, 1.0), Anim.from_spring(fast))
    _ = scene.frame_at(0.03)
    scene.animate(id, prop_FILL(), Color.TRANSPARENT(), Anim.from_spring(fast))
    _ = scene.frame_at(2.0)
    assert_true(scene.presented(id).value().fill == Color.TRANSPARENT())

    shrink_to_live(scene)
    assert_true(scene.store.has(id, prop_FILL()), "non-round-tripping FILL must not retire")
    scene.set(id, prop_OPACITY(), F32(0.85))
    _ = scene.frame_at(2.1)
    assert_true(
        scene.presented(id).value().fill == Color.TRANSPARENT(),
        "dirty re-present keeps TRANSPARENT without drifting to transparent red",
    )

    for i in range(80):
        var nid = NodeId(UInt64(100 + i))
        scene.insert(nid, NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
        scene.set_frame(nid, Rect(8.0, Float32(i) * 4.0, 40.0, 4.0), LayoutAnim.from_spring(fast))
    _ = scene.frame_at(5.0)
    var temp = NodeId(9999)
    scene.insert(temp, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    scene.set(temp, prop_OPACITY(), F32(0.5))
    scene.unmount(temp)

    shrink_to_live(scene)
    var tracks_after_first = scene.store.track_len()
    assert_equal(tracks_after_first, 2, "settled FRAME tracks retired on first shrink despite dead set_touched")
    shrink_to_live(scene)
    assert_equal(scene.store.track_len(), tracks_after_first, "second shrink_to_live is idempotent")


def _has_completed(events: List[MotionEvent], token: UInt64, id: NodeId, prop: PropId) -> Bool:
    for ev in events:
        match ev:
            case MotionEvent.Completed(tok, node, p, fin):
                if tok == token and node == id and p == prop and fin:
                    return True
            case _:
                pass
    return False


def test_animate_completion_token_and_velocity_impulse_work_after_base_track_retirement() raises:
    var scene = Scene()
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 60.0, 20.0)), Mount.Initial)
    _ = scene.frame_at(0.0)

    # Move away and settle back onto base, then retire both tracks.
    var fast = Spring(0.15, 0.0)
    scene.animate(id, prop_OPACITY(), F32(0.5), Anim.from_spring(fast))
    scene.animate(id, prop_OFFSET(), Vec2(20.0, 0.0), Anim.from_spring(fast))
    _ = scene.frame_at(0.05)
    scene.animate(id, prop_OPACITY(), F32(1.0), Anim.from_spring(fast))
    scene.animate(id, prop_OFFSET(), Vec2.ZERO(), Anim.from_spring(fast))
    _ = scene.frame_at(3.0)
    shrink_to_live(scene)
    assert_equal(scene.store.track_len(), 0, "settled at-base tracks retired")

    # 1. No-op animation at base with a completion token still emits Completed { finished: true }.
    scene.animate(id, prop_OPACITY(), F32(1.0), Anim.from_spring(Spring.smooth()).completion(42))
    var out = scene.frame_at(3.01)
    assert_true(_has_completed(out.events, 42, id, prop_OPACITY().id), "completion token on retired at-base prop")
    assert_equal(scene.store.track_len(), 0, "no-op completion token avoids allocating a track")

    # 2. Explicit velocity impulse at base kicks the spring off base and delivers its completion token.
    scene.animate(
        id,
        prop_OFFSET(),
        Vec2.ZERO(),
        Anim.from_spring(Spring(0.3, 0.0)).with_velocity(Velocity.Uniform(400.0)).completion(99),
    )
    var kicked = scene.frame_at(3.03)
    assert_true(kicked.animating, "velocity impulse animates from retired base")
    assert_true(scene.presented(id).value().rect.x > 1.0, "velocity impulse displaced rect.x")

    var landed = scene.frame_at(6.0)
    assert_true(not landed.animating)
    assert_true(_has_completed(landed.events, 99, id, prop_OFFSET().id), "velocity impulse delivers its token")
    assert_equal(scene.presented(id).value().rect.x, 0.0)


def _same_presented(a: Presented, b: Presented, label: String) raises:
    """Bit-exact comparison of every presented field (float lanes by bit pattern, composites by value)."""
    assert_equal(a.node.v, b.node.v, label + ": node")
    assert_equal(Bool(a.parent), Bool(b.parent), label + ": parent presence")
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


def _build_sparse_children(
    mut s: Scene,
    parent: NodeId,
    wiped: NodeId,
    anchored: NodeId,
    rider: NodeId,
    bottom_rider: NodeId,
    anchor_in: Vec2,
    anchor_out: Vec2,
) raises:
    s.insert(
        wiped,
        NodeSpec(Rect(12.0, 16.0, 140.0, 48.0)).with_parent(parent).with_transition(Transition.reveal(Edge.Top)),
        Mount.Animated,
    )
    s.insert(
        anchored,
        NodeSpec(Rect(20.0, 70.0, 100.0, 40.0))
            .with_parent(parent)
            .with_transition(
                Transition.asymmetric(
                    Transition.scale_anchor(0.92, anchor_in),
                    Transition.scale_anchor(0.95, anchor_out),
                )
            ),
        Mount.Initial,
    )
    s.insert(rider, NodeSpec(Rect(220.0, 80.0, 60.0, 24.0)).with_parent(parent), Mount.Initial)
    s.insert(bottom_rider, NodeSpec(Rect(20.0, 160.0, 80.0, 24.0)).with_parent(parent), Mount.Initial)
    s.set_ride_trailing(rider, True)
    s.set_ride_vertical(rider, 0.5)
    s.set_ride_vertical(bottom_rider, 1.0)
    _ = s.frame_at(0.0)


def test_sparse_reveal_anchor_and_ride_vertical_remap_across_shrink_to_live() raises:
    """Dead holes before and between live nodes relocate the survivors; reveal, anchor and ride-vertical
    state must follow them and every frame must match an uncompacted twin bit for bit. The Rust sparse-map
    capacity checks are dropped (per-node storage in the port)."""
    var compacted = Scene()
    var reference = Scene()
    var parent = NodeId(1)
    var wiped = NodeId(2)
    var anchored = NodeId(3)
    var rider = NodeId(4)
    var bottom_rider = NodeId(5)

    # Dead holes before the parent and between the survivors on `compacted` only.
    for i in range(250):
        compacted.insert(
            NodeId(UInt64(8000 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)),
            Mount.Initial,
        )
    compacted.insert(parent, NodeSpec(Rect(10.0, 20.0, 300.0, 200.0)), Mount.Initial)
    reference.insert(parent, NodeSpec(Rect(10.0, 20.0, 300.0, 200.0)), Mount.Initial)
    for i in range(250, 500):
        compacted.insert(
            NodeId(UInt64(8000 + i)),
            NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)).with_parent(parent),
            Mount.Initial,
        )
    var anchor_in = Vec2(0.2, 0.8)
    var anchor_out = Vec2(0.9, 0.1)
    _build_sparse_children(compacted, parent, wiped, anchored, rider, bottom_rider, anchor_in, anchor_out)
    _build_sparse_children(reference, parent, wiped, anchored, rider, bottom_rider, anchor_in, anchor_out)

    var wiped_slot_before = compacted.slot(wiped).value()
    var anchored_slot_before = compacted.slot(anchored).value()
    var rider_slot_before = compacted.slot(rider).value()
    var bottom_slot_before = compacted.slot(bottom_rider).value()
    for i in range(500):
        compacted.unmount(NodeId(UInt64(8000 + i)))

    var slow = Spring(0.5, 0.0)
    compacted.set_frame(parent, Rect(10.0, 20.0, 420.0, 320.0), LayoutAnim.from_spring(slow))
    compacted.animate(anchored, prop_SCALE(), F32(1.15), Anim.from_spring(slow))
    _ = compacted.frame_at(0.05)
    reference.set_frame(parent, Rect(10.0, 20.0, 420.0, 320.0), LayoutAnim.from_spring(slow))
    reference.animate(anchored, prop_SCALE(), F32(1.15), Anim.from_spring(slow))
    _ = reference.frame_at(0.05)

    shrink_to_live(compacted)
    assert_true(compacted.slot(wiped).value() < wiped_slot_before, "reveal node moved down")
    assert_true(compacted.slot(anchored).value() < anchored_slot_before, "anchored node moved down")
    assert_true(compacted.slot(rider).value() < rider_slot_before, "rider moved down")
    assert_true(compacted.slot(bottom_rider).value() < bottom_slot_before, "bottom rider moved down")
    assert_true(compacted.anchor_frac(anchored).value() == anchor_in, "anchor follows its node")
    assert_true(compacted.ride_vertical(rider) == 0.5, "ride vertical follows rider")
    assert_true(compacted.ride_vertical(bottom_rider) == 1.0, "ride vertical follows bottom rider")

    # Every frame through settle matches the uncompacted reference bit for bit.
    var ids = List[NodeId]()
    ids.append(parent)
    ids.append(wiped)
    ids.append(anchored)
    ids.append(rider)
    ids.append(bottom_rider)
    for step in range(1, 601):
        var t = 0.05 + Float64(step) / 120.0
        var a = compacted.frame_at(t).animating
        var b = reference.frame_at(t).animating
        assert_equal(a, b, "step animating flag diverged")
        for k in range(len(ids)):
            assert_equal(Bool(compacted.presented(ids[k])), Bool(reference.presented(ids[k])))
            if Bool(compacted.presented(ids[k])):
                _same_presented(compacted.presented(ids[k]).value(), reference.presented(ids[k]).value(), "sparse step")
        if not a:
            break

    compacted.set_ride_vertical(rider, 0.0)
    assert_true(compacted.ride_vertical(rider) == 0.0, "ride vertical reset to zero")
    compacted.unmount(wiped)
    compacted.unmount(anchored)
    compacted.unmount(bottom_rider)
    shrink_to_live(compacted)
    assert_true(compacted.contains(parent) and compacted.contains(rider), "survivors remain after sparse unmount")


def _op_opacity(node: NodeId, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_OPACITY(), F32(target), anim^)
    return ops^


def _op_scale(node: NodeId, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_SCALE(), F32(target), anim^)
    return ops^


def test_active_lane_compaction_preserves_external_choreography_and_track_ids() raises:
    """Compaction while a choreography runs keeps external TrackIds valid, so the second step still waits
    for the first and then springs smoothly. The Rust lane-capacity checks are dropped."""
    var scene = Scene()
    for i in range(500):
        var id = NodeId(UInt64(5000 + i))
        scene.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.5))
        scene.set(id, prop_SCALE(), F32(1.1))
        scene.set_frame(id, Rect(4.0, Float32(i) * 4.0, 40.0, 4.0), LayoutAnim.INSTANT())
    _ = scene.frame_at(0.0)
    for i in range(500):
        scene.unmount(NodeId(UInt64(5000 + i)))

    var a = NodeId(1)
    var b = NodeId(2)
    scene.insert(a, NodeSpec(Rect(0.0, 0.0, 80.0, 20.0)), Mount.Initial)
    scene.insert(b, NodeSpec(Rect(0.0, 30.0, 80.0, 20.0)), Mount.Initial)
    _ = scene.store_mut().set(a, prop_OPACITY(), F32(1.0))
    _ = scene.store_mut().set(b, prop_SCALE(), F32(1.0))
    _ = scene.frame_at(0.0)

    var ch = Choreography()
    var s1 = ch.step(Cue.now(), _op_opacity(a, 0.2, Anim.from_spring(Spring(0.4, 0.0))))
    var s2 = ch.step(Cue.settled(s1), _op_scale(b, 1.5, Anim.from_spring(Spring(0.2, 0.0))))

    ch.tick(scene.store_mut())
    var a_track = scene.store.track_id(a, prop_OPACITY()).value()
    _ = scene.frame_at(0.05)
    assert_true(not Bool(ch.start_time(s2)), "s2 waits for s1 to settle")

    # Active compaction trims dead slots without renumbering the store's track ids, so the handles held by
    # Choreography stay valid and s2 does not trigger early.
    shrink_to_live(scene)
    assert_true(scene.store.contains(a_track), "external TrackId remains valid while active")

    scene.set_time(0.06)
    ch.tick(scene.store_mut())
    assert_true(not Bool(ch.start_time(s2)), "s2 must still wait after active compaction")
    _ = scene.frame()

    # Once s1 settles, s2 springs smoothly from its seeded 1.0 pose toward 1.5.
    scene.set_time(2.5)
    _ = scene.frame()
    assert_true(scene.store.has(b, prop_SCALE()), "seeded scale track survives active compaction")
    ch.tick(scene.store_mut())
    assert_true(Bool(ch.start_time(s2)), "s2 starts once s1 settles")
    _ = scene.frame_at(2.55)
    var mid_scale = scene.presented(b).value().transform.scale.x
    assert_true(mid_scale > 1.05 and mid_scale < 1.45, "s2 springs smoothly from 1.0 toward 1.5")
    _ = scene.frame_at(5.0)
    assert_true(ch.is_done(scene.store), "choreography completes cleanly")
    assert_true(abs(scene.presented(a).value().opacity - 0.2) < 1e-3, "step one lands at 0.2")
    assert_true(abs(scene.presented(b).value().transform.scale.x - 1.5) < 1e-3, "step two lands at 1.5")


def _settled_track_of(scene: Scene, node: NodeId) -> Optional[TrackId]:
    for i in range(scene.store.event_count()):
        var ev = scene.store.event(i)
        match ev:
            case MotionEvent.Settled(track, n, _):
                if n == node:
                    return Optional[TrackId](track)
            case _:
                pass
    return Optional[TrackId]()


def test_dead_settled_event_never_aliases_compacted_or_reallocated_track() raises:
    """A Settled event for an unmounted node keeps a track handle that is no longer live after compaction, and
    the handle must not match a survivor that takes the same arena slot (compact_edge_tests.rs case 1), nor a
    fresh track allocated after a zero-track compaction (case 2). Store track slots are not renumbered in the
    Mojo port, so the stale handle stays dead by generation."""
    var scene = Scene()
    var done_node = NodeId(1)
    scene.insert(done_node, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    scene.set(done_node, prop_OPACITY(), F32(0.9))
    for i in range(200):
        var id = NodeId(UInt64(100 + i))
        scene.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 20.0, 4.0)), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.8))
    var survivor = NodeId(999)
    scene.insert(survivor, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    scene.set(survivor, prop_OPACITY(), F32(0.7))
    _ = scene.frame_at(0.0)

    scene.animate(done_node, prop_OPACITY(), F32(0.3), Anim.from_spring(Spring.smooth()))
    _ = scene.frame_at(1.0)
    var settled = _settled_track_of(scene, done_node)
    assert_true(Bool(settled), "Settled event emitted for done_node")
    var dead_track = settled.value()

    scene.unmount(done_node)
    for i in range(200):
        scene.unmount(NodeId(UInt64(100 + i)))
    shrink_to_live(scene)
    assert_true(not scene.store.contains(dead_track), "dead Settled track must not alias compacted survivor")

    # Zero-track path: the dying node's track is the only track, compaction leaves none, a fresh node allocates.
    var empty = Scene()
    var dying = NodeId(1)
    empty.insert(dying, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    empty.set(dying, prop_OPACITY(), F32(0.9))
    for i in range(200):
        var id = NodeId(UInt64(100 + i))
        empty.insert(id, NodeSpec(Rect(0.0, 0.0, 20.0, 4.0)), Mount.Initial)
        empty.set(id, prop_OPACITY(), F32(0.6))
    _ = empty.frame_at(0.0)
    empty.animate(dying, prop_OPACITY(), F32(0.4), Anim.from_spring(Spring.smooth()))
    _ = empty.frame_at(1.0)
    var dying_track = _settled_track_of(empty, dying)
    assert_true(Bool(dying_track), "Settled event kept for dying node")
    empty.unmount(dying)
    for i in range(200):
        empty.unmount(NodeId(UInt64(100 + i)))
    shrink_to_live(empty)

    var fresh = NodeId(42)
    empty.insert(fresh, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    empty.set(fresh, prop_OPACITY(), F32(0.25))
    assert_true(not empty.store.contains(dying_track.value()), "dead Settled track must not alias new slot-0 track")


def test_direct_store_mut_remove_prunes_stale_hot_slot_while_animating() raises:
    """A track removed through store_mut() and its store slot reused by another node while `runner` animates:
    the stale hot slot is pruned, the reused track keeps its value through shrink_to_live, and the runner
    still lands on its target."""
    var scene = Scene()
    var root = NodeId(1)
    var victim = NodeId(2)
    var runner = NodeId(3)
    var reuser = NodeId(4)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    for i in range(200):
        var id = NodeId(UInt64(7000 + i))
        scene.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)).with_parent(root), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.8))
    scene.insert(victim, NodeSpec(Rect(10.0, 10.0, 80.0, 24.0)).with_parent(root), Mount.Initial)
    scene.insert(runner, NodeSpec(Rect(10.0, 40.0, 80.0, 24.0)).with_parent(root), Mount.Initial)
    scene.insert(reuser, NodeSpec(Rect(10.0, 70.0, 80.0, 24.0)).with_parent(root), Mount.Initial)
    scene.set(victim, prop_OPACITY(), F32(0.5))
    scene.animate(runner, prop_OPACITY(), F32(0.25), Anim.from_spring(Spring(0.6, 0.0)))
    _ = scene.frame_at(0.05)
    for i in range(200):
        scene.unmount(NodeId(UInt64(7000 + i)))
    assert_true(scene.nodes[scene.slot(victim).value()].hot_slot != NO_SLOT)
    assert_equal(scene.hot_tracks.live_len(), 2)

    # Remove `victim`'s track directly through store_mut() and reuse its store slot while `runner` animates.
    scene.store_mut().remove(victim, prop_OPACITY())
    _ = scene.store_mut().set(reuser, prop_SCALE(), F32(1.25))
    assert_true(scene.store.active_len() > 0, "runner still animating before compaction")

    shrink_to_live(scene)
    assert_true(scene.store.active_len() > 0, "runner keeps animating through compaction")
    var victim_slot = scene.slot(victim).value()
    assert_equal(scene.nodes[victim_slot].hot_slot, NO_SLOT, "stale hot_slot pruned while animating")
    assert_equal(scene.nodes[victim_slot].track_mask, 0, "stale track_mask bit cleared")
    assert_equal(scene.hot_tracks.live_len(), 1, "only live animating runner retains a hot slot")
    assert_true(scene.hot_tracks.slots_cap <= 16, "hot slab compacted around runner")
    assert_true(scene.store.has(reuser, prop_SCALE()), "generation-reused store track untouched")
    assert_true(scene.get(reuser, prop_SCALE()).value().v == 1.25, "generation-reused store value untouched")
    assert_true(not scene.store.has(victim, prop_OPACITY()), "removed victim track stays removed")

    var done = scene.frame_at(4.0)
    assert_true(not done.animating, "runner settles")
    assert_true(abs(scene.presented(runner).value().opacity - 0.25) < 1e-3, "runner lands on its target")


def test_idle_compaction_prunes_stale_cold_and_presence_opacity_handles_after_slot_reuse() raises:
    """Idle store compaction relocates the survivor's track, prunes node_a's stale cold RADIUS and
    presence-opacity handles (not re-stamped onto the 1-lane tracks that reuse their slots) and drains
    `cold_tracks`, leaves mutation_gen unchanged, and the next frame re-presents node_a at its base radius.
    Then a whole-store replacement that recreates the same (index, generation) pairs for another owner is
    pruned by owner as well."""
    var scene = Scene()
    var box = Rect(0.0, 0.0, 40.0, 40.0)
    var base_radius = Corners.all(2.0)
    var node_a = NodeId(1)
    var node_b_radius = NodeId(2)
    var node_b_presence = NodeId(3)
    var survivor = NodeId(4)

    # Dead leading tracks so the idle store compaction relocates the survivor.
    for i in range(200):
        var id = NodeId(UInt64(9000 + i))
        scene.insert(id, NodeSpec(box), Mount.Initial)
        scene.set(id, prop_OPACITY(), F32(0.5))

    scene.insert(node_a, NodeSpec(box).with_radius(base_radius).with_transition(Transition.opacity()), Mount.Initial)
    scene.insert(node_b_radius, NodeSpec(box), Mount.Initial)
    scene.insert(node_b_presence, NodeSpec(box), Mount.Initial)
    scene.insert(survivor, NodeSpec(box), Mount.Initial)

    scene.set(node_a, prop_RADIUS(), Corners.all(12.0))
    scene.set(node_a, prop_PRESENCE_OPACITY(), F32(0.4))
    scene.set(survivor, prop_OPACITY(), F32(0.8))
    _ = scene.frame_at(0.0)

    var old_radius = scene.store.track_id(node_a, prop_RADIUS()).value()
    var old_presence_opacity = scene.store.track_id(node_a, prop_PRESENCE_OPACITY()).value()
    var survivor_old = scene.store.track_id(survivor, prop_OPACITY()).value()
    var a_slot_before = scene.slot(node_a).value()
    assert_true(scene.node_track(a_slot_before, prop_RADIUS().id).value() == old_radius)
    assert_true(scene.presence_opacity_track(a_slot_before).value() == old_presence_opacity)

    # Drop the fillers, then remove node_a's two tracks so their slots sit on top of the free list.
    for i in range(200):
        scene.unmount(NodeId(UInt64(9000 + i)))
    scene.store_mut().remove(node_a, prop_RADIUS())
    scene.store_mut().remove(node_a, prop_PRESENCE_OPACITY())

    # Reuse both freed slots with scene-owned 1-lane OPACITY tracks (LIFO order).
    scene.set(node_b_presence, prop_OPACITY(), F32(0.25))
    scene.set(node_b_radius, prop_OPACITY(), F32(0.35))
    var b_presence_id = scene.store.track_id(node_b_presence, prop_OPACITY()).value()
    var b_radius_id = scene.store.track_id(node_b_radius, prop_OPACITY()).value()
    assert_equal(b_presence_id.index_usize(), old_presence_opacity.index_usize())
    assert_equal(b_radius_id.index_usize(), old_radius.index_usize())
    assert_true(not (b_presence_id == old_presence_opacity), "reused slot has a new generation")
    assert_true(not (b_radius_id == old_radius), "reused slot has a new generation")
    assert_equal(scene.store.active_len(), 0)

    # Idle compaction must prune node_a's stale handles and must not bump mutation_gen.
    var gen_before = scene.mutation_gen()
    shrink_to_live(scene)
    assert_equal(scene.mutation_gen(), gen_before, "pruning stale handles must not bump mutation_gen")

    var survivor_new = scene.store.track_id(survivor, prop_OPACITY()).value()
    assert_true(survivor_new.index_usize() < survivor_old.index_usize(), "full idle compaction ran")
    var a_slot = scene.slot(node_a).value()
    assert_true(not Bool(scene.node_track(a_slot, prop_RADIUS().id)), "stale RADIUS handle pruned")
    assert_equal(
        Int(scene.nodes[a_slot].track_mask & (UInt16(1) << UInt16(prop_RADIUS().id.v))),
        0,
        "stale RADIUS track_mask bit cleared",
    )
    assert_equal(len(scene.cold_tracks), 0, "cold_tracks drained of stale entry")
    assert_true(not Bool(scene.presence_opacity_track(a_slot)), "stale presence_opacity handle pruned")
    assert_equal(len(scene.presence_opacity_tracks), 0)

    # Pruning dirties node_a, so the next frame re-presents its base radius and opacity.
    _ = scene.frame_at(0.1)
    var emitted = False
    for p in scene.changed():
        if p.node == node_a:
            emitted = True
            assert_true(p.radius == base_radius, "pruned node_a emitted at its base radius")
    assert_true(emitted, "pruned node_a emitted in changed()")
    var in_paint = False
    for q in scene.paint_changed():
        if q == node_a:
            in_paint = True
    assert_true(in_paint, "pruned node_a emitted in paint_changed()")
    var presented_a = scene.presented(node_a).value()
    assert_true(presented_a.radius == base_radius, "pruned node_a re-presents at its base radius")
    assert_true(abs(presented_a.opacity - 1.0) < 1e-6, "pruned node_a re-presents at full opacity")
    assert_true(abs(scene.presence_opacity_value(a_slot, 0.75) - 0.75) < 1e-6)
    assert_true(abs(scene.presented(node_b_presence).value().opacity - 0.25) < 1e-6, "b_presence keeps its value")
    assert_true(abs(scene.presented(node_b_radius).value().opacity - 0.35) < 1e-6, "b_radius keeps its value")

    # A whole-store replacement recreating the exact (index, generation) pairs for another (node, prop) owner
    # is pruned too, and re-dirties the clean node.
    var replaced = Scene()
    replaced.insert(node_a, NodeSpec(box).with_radius(base_radius), Mount.Initial)
    replaced.insert(node_b_radius, NodeSpec(box), Mount.Initial)
    replaced.set(node_a, prop_RADIUS(), Corners.all(16.0))
    replaced.set(node_a, prop_OPACITY(), F32(0.6))
    replaced.set(node_a, prop_PRESENCE_OPACITY(), F32(0.5))
    _ = replaced.frame_at(0.0)
    var prev_r = replaced.store.track_id(node_a, prop_RADIUS()).value()
    var prev_o = replaced.store.track_id(node_a, prop_OPACITY()).value()
    var prev_p = replaced.store.track_id(node_a, prop_PRESENCE_OPACITY()).value()

    _ = replaced.store_mut()
    replaced.store = AnimationStore()
    assert_true(replaced.store_mut().set(node_b_radius, prop_OPACITY(), F32(1.0)) == prev_r)
    assert_true(replaced.store_mut().set(node_b_radius, prop_SCALE(), F32(1.0)) == prev_o)
    assert_true(replaced.store_mut().set(node_b_radius, prop_BLUR(), F32(1.0)) == prev_p)
    replaced.store_mut().set_scene_owned(prev_r, True)
    replaced.store_mut().set_scene_owned(prev_o, True)
    replaced.store_mut().set_scene_owned(prev_p, True)
    replaced.store_mut().tick()
    shrink_to_live(replaced)

    var ra_slot = replaced.slot(node_a).value()
    assert_equal(replaced.nodes[ra_slot].hot_slot, NO_SLOT, "replaced-store hot handle pruned")
    assert_equal(replaced.nodes[ra_slot].track_mask, 0, "replaced-store track_mask cleared")
    assert_equal(len(replaced.cold_tracks), 0)
    assert_equal(len(replaced.presence_opacity_tracks), 0)
    assert_true(replaced.store.get(node_b_radius, prop_OPACITY()).value().v == 1.0)
    assert_true(replaced.store.get(node_b_radius, prop_SCALE()).value().v == 1.0)
    assert_true(replaced.store.get(node_b_radius, prop_BLUR()).value().v == 1.0)
    _ = replaced.frame_at(0.1)
    var emitted_ra = False
    for p in replaced.changed():
        if p.node == node_a:
            emitted_ra = True
            assert_true(p.radius == base_radius, "replaced-store pruned node_a emitted at its base radius")
    assert_true(emitted_ra, "replaced-store pruned node_a emitted in changed()")
    var ra_paint = False
    for q in replaced.paint_changed():
        if q == node_a:
            ra_paint = True
    assert_true(ra_paint, "replaced-store pruned node_a in paint_changed()")
    var presented_ra = replaced.presented(node_a).value()
    assert_true(presented_ra.radius == base_radius)
    assert_true(abs(presented_ra.opacity - 1.0) < 1e-6)


def _same_transition(a: Transition, b: Transition) -> Bool:
    return transition_key(a) == transition_key(b)


def test_overflow_transition_migration_preserves_landed_presence_across_overflow_and_table() raises:
    var table = TransitionTable()
    var first_table_t = Transition.offset(1.0, 0.0)
    for i in range(65535):
        var t = first_table_t if i == 0 else Transition.offset(Float32(i + 1), 0.0)
        var tid = table.intern(NodeId(UInt64(100000 + i)), t)
        assert_true(tid != OVERFLOW_ID)
    assert_equal(table.len(), 65535)

    var scene = Scene()
    scene.transitions = table^
    var id = NodeId(7)
    var ov_scale = Transition.scale(0.92)
    var ov_blur = Transition.blur(2.0)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_transition(ov_scale), Mount.Initial)
    var slot = scene.slot(id).value()
    assert_equal(scene.nodes[slot].transition, OVERFLOW_ID)
    assert_true(scene.nodes[slot].presence == PresenceSlot.landed_transition())
    assert_true(scene.presence_scales(id))

    # OVERFLOW -> OVERFLOW with a different insertion look snapshots the old look before the overflow entry
    # is overwritten, and does not skip the presence carry because old == next == OVERFLOW.
    scene.set_transition(id, ov_blur)
    assert_equal(scene.nodes[slot].transition, OVERFLOW_ID)
    assert_true(_same_transition(scene.node_transition(slot), ov_blur))
    assert_true(scene.nodes[slot].presence.is_active())
    assert_true(scene.presence_scales(id), "previous overflow scale look preserved across OVERFLOW -> OVERFLOW")

    # Switching back to `ov_scale` folds the slab entry back into LandedTransition.
    scene.set_transition(id, ov_scale)
    assert_true(scene.nodes[slot].presence == PresenceSlot.landed_transition())
    assert_equal(scene.presences.live_len(), 0)

    # OVERFLOW -> table entry also snapshots the old look before interning drops the overflow entry.
    scene.set_transition(id, first_table_t)
    assert_true(scene.nodes[slot].transition != OVERFLOW_ID)
    assert_true(_same_transition(scene.node_transition(slot), first_table_t))
    assert_true(scene.nodes[slot].presence.is_active())
    assert_true(scene.presence_scales(id), "previous overflow scale look preserved across OVERFLOW -> table")


def test_hot_track_slab_alloc_retire_and_live_compact_parity() raises:
    """The reference scene never has the 300 temporary nodes. Resting nodes hold no hot slot; the hot slab
    shrinks while animating, the animating nodes match the reference frame by frame, and retired hot tracks
    free their slot (the slab capacity is the modelled Rust `Vec` capacity)."""
    var compacted = Scene()
    var reference = Scene()
    var root = NodeId(1)
    var mover = NodeId(2)
    var fader = NodeId(3)
    var enterer = NodeId(4)
    compacted.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    reference.insert(root, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    assert_equal(compacted.nodes[compacted.slot(root).value()].hot_slot, NO_SLOT)
    assert_equal(compacted.hot_tracks.live_len(), 0)
    assert_equal(compacted.hot_tracks.slots_cap, 0)

    var fast = Spring(0.25, 0.0)
    for i in range(300):
        var id = NodeId(UInt64(4000 + i))
        compacted.insert(id, NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)).with_parent(root), Mount.Initial)
        compacted.set(id, prop_OPACITY(), F32(0.7))
        compacted.set_frame(id, Rect(8.0, Float32(i) * 4.0, 40.0, 4.0), LayoutAnim.from_spring(fast))
    _ = compacted.frame_at(0.0)
    _ = reference.frame_at(0.0)
    assert_equal(compacted.hot_tracks.live_len(), 300)
    assert_true(compacted.hot_tracks.slots_cap >= 300)

    compacted.insert(mover, NodeSpec(Rect(10.0, 10.0, 100.0, 30.0)).with_parent(root), Mount.Initial)
    compacted.insert(fader, NodeSpec(Rect(10.0, 50.0, 100.0, 30.0)).with_parent(root), Mount.Initial)
    compacted.insert(
        enterer,
        NodeSpec(Rect(10.0, 90.0, 100.0, 30.0)).with_parent(root).with_transition(Transition.opacity()),
        Mount.Animated,
    )
    reference.insert(mover, NodeSpec(Rect(10.0, 10.0, 100.0, 30.0)).with_parent(root), Mount.Initial)
    reference.insert(fader, NodeSpec(Rect(10.0, 50.0, 100.0, 30.0)).with_parent(root), Mount.Initial)
    reference.insert(
        enterer,
        NodeSpec(Rect(10.0, 90.0, 100.0, 30.0)).with_parent(root).with_transition(Transition.opacity()),
        Mount.Animated,
    )

    for i in range(300):
        compacted.unmount(NodeId(UInt64(4000 + i)))
    var slow = Spring(0.6, 0.1)
    compacted.set_frame(mover, Rect(120.0, 40.0, 160.0, 44.0), LayoutAnim.from_spring(slow))
    compacted.animate(mover, prop_OFFSET(), Vec2(14.0, -8.0), Anim.from_spring(slow))
    compacted.animate(fader, prop_OPACITY(), F32(0.35), Anim.from_spring(slow))
    _ = compacted.frame_at(0.05)
    reference.set_frame(mover, Rect(120.0, 40.0, 160.0, 44.0), LayoutAnim.from_spring(slow))
    reference.animate(mover, prop_OFFSET(), Vec2(14.0, -8.0), Anim.from_spring(slow))
    reference.animate(fader, prop_OPACITY(), F32(0.35), Anim.from_spring(slow))
    _ = reference.frame_at(0.05)

    var fader_op_tid = compacted.store.track_id(fader, prop_OPACITY()).value()
    var mover_frame_tid = compacted.store.track_id(mover, prop_FRAME()).value()
    assert_equal(compacted.hot_tracks.live_len(), 3, "exactly mover, fader, enterer hold hot slots")
    shrink_to_live(compacted)
    assert_equal(compacted.hot_tracks.live_len(), 3)
    assert_true(compacted.hot_tracks.slots_cap <= 16, "hot track slab compacted while animating")
    assert_true(compacted.store.contains(fader_op_tid), "fader OPACITY track survives compaction while animating")
    assert_true(compacted.store.contains(mover_frame_tid), "mover FRAME track survives compaction while animating")
    var bytes_once = estimated_bytes(compacted)
    shrink_to_live(compacted)
    assert_equal(estimated_bytes(compacted), bytes_once, "live compaction is idempotent")

    var ids = List[NodeId]()
    ids.append(root)
    ids.append(mover)
    ids.append(fader)
    ids.append(enterer)
    var last_t = 0.05
    for step in range(1, 601):
        var t = 0.05 + Float64(step) / 120.0
        last_t = t
        var a = compacted.frame_at(t).animating
        var b = reference.frame_at(t).animating
        assert_equal(a, b, "step " + String(step) + ": animating flag diverged")
        for k in range(len(ids)):
            _same_presented(
                compacted.presented(ids[k]).value(),
                reference.presented(ids[k]).value(),
                "step " + String(step),
            )
        if not a:
            break
    assert_true(not compacted.store.running(), "parity run settled")

    # Retirement: the mover's OFFSET returns to base and its track leaves the store; the fader keeps its
    # non-base OPACITY track; after the fader returns to base its track is gone too.
    compacted.animate(mover, prop_OFFSET(), Vec2.ZERO(), Anim.from_spring(fast))
    _ = compacted.frame_at(last_t + 3.0)
    shrink_to_live(compacted)
    assert_true(not Bool(compacted.store.track_id(mover, prop_OFFSET())), "mover OFFSET track retired at base")
    assert_true(not Bool(compacted.store.track_id(mover, prop_FRAME())), "mover FRAME track retired at base")
    assert_true(Bool(compacted.store.track_id(fader, prop_OPACITY())), "fader keeps non-base OPACITY")
    var enterer_slot = compacted.slot(enterer).value()
    assert_true(not Bool(compacted.presence_opacity_track(enterer_slot)), "enterer PRESENCE track retired")
    assert_equal(compacted.nodes[compacted.slot(mover).value()].hot_slot, NO_SLOT, "mover retired FRAME & OFFSET")
    assert_equal(compacted.nodes[enterer_slot].hot_slot, NO_SLOT, "enterer retired PRESENCE")
    assert_true(compacted.nodes[compacted.slot(fader).value()].hot_slot != NO_SLOT, "fader keeps non-base OPACITY")
    assert_equal(compacted.hot_tracks.live_len(), 1)

    compacted.animate(fader, prop_OPACITY(), F32(1.0), Anim.from_spring(fast))
    _ = compacted.frame_at(last_t + 6.0)
    shrink_to_live(compacted)
    assert_true(not Bool(compacted.store.track_id(fader, prop_OPACITY())), "fader OPACITY retired at base")
    assert_equal(compacted.nodes[compacted.slot(fader).value()].hot_slot, NO_SLOT)
    assert_equal(compacted.hot_tracks.live_len(), 0)
    assert_equal(compacted.hot_tracks.slots_cap, 0)


def test_visual_table_default_zero_alloc_dedup_overflow_and_compaction() raises:
    """Default nodes share VisualId 0 with no table entry; custom visuals deduplicate (bitwise-distinct
    colours stay apart); shrink_to_live drops the table when no custom visual is live; more than 65,534
    custom visuals overflow and a live overflow entry is promoted on compaction; -0.0 and NaN payloads stay
    bit-distinct in the table, in overflow, and through presentation (the presented-value checks are kept
    from the earlier value port). The table capacity is the modelled Rust `Vec` capacity."""
    var scene = Scene()
    for i in range(200):
        scene.insert(NodeId(UInt64(i)), NodeSpec(Rect(0.0, Float32(i) * 4.0, 40.0, 4.0)), Mount.Initial)
        assert_equal(scene.nodes[scene.slot(NodeId(UInt64(i))).value()].visual, 0)
    assert_equal(scene.visuals.len(), 0)
    assert_equal(scene.visuals.entries_cap, 0)
    assert_equal(scene.visuals.overflow_len(), 0)
    _ = scene.frame_at(0.0)
    for i in range(200):
        var p = scene.presented(NodeId(UInt64(i))).value()
        assert_true(p.radius == Corners.all(0.0), "default radius")
        assert_true(p.fill == Color.TRANSPARENT(), "default fill")

    var c_a = Color.rgba(0.2, 0.4, 0.8, 1.0)
    var r_a = Corners.all(8.0)
    var c_b = Color.rgba(0.9, 0.1, 0.3, 0.75)
    var r_b = Corners(SIMD[DType.float32, 4](2.0, 4.0, 6.0, 8.0))
    var transparent_red = Color.rgba(1.0, 0.0, 0.0, 0.0)
    for i in range(100):
        var r = r_a if i % 2 == 0 else r_b
        var c = c_a if i % 2 == 0 else c_b
        scene.insert(
            NodeId(UInt64(1000 + i)),
            NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_radius(r).with_fill(c),
            Mount.Initial,
        )
    scene.insert(NodeId(2000), NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_fill(transparent_red), Mount.Initial)
    # Slot 0 (default) + 3 distinct custom pairs = 4 entries.
    assert_equal(scene.visuals.len(), 4)
    assert_equal(scene.visuals.overflow_len(), 0)
    _ = scene.frame_at(0.0)
    assert_true(scene.presented(NodeId(1000)).value().radius == r_a, "custom radius A presented")
    assert_true(scene.presented(NodeId(1000)).value().fill == c_a, "custom fill A presented")
    assert_true(scene.presented(NodeId(1001)).value().radius == r_b, "custom radius B presented")
    assert_true(scene.presented(NodeId(1001)).value().fill == c_b, "custom fill B presented")
    var tr = scene.presented(NodeId(2000)).value().fill
    assert_equal(tr.r.to_bits(), transparent_red.r.to_bits(), "transparent red keeps its bits")
    assert_true(tr.a == 0.0, "transparent red alpha")

    for i in range(100):
        scene.unmount(NodeId(UInt64(1000 + i)))
    scene.unmount(NodeId(2000))
    shrink_to_live(scene)
    assert_equal(scene.len(), 200, "custom-visual nodes gone, default nodes kept")
    assert_equal(scene.visuals.len(), 0)
    assert_equal(scene.visuals.entries_cap, 0)

    # More than 65,534 custom visuals: overflow to OVERFLOW_ID, then promotion on compaction.
    var table = VisualTable()
    assert_equal(table.intern(NodeId(0), Corners.all(0.0), Color.TRANSPARENT()), 0)
    var overflow_node = NodeId(0)
    var overflow_r = Corners.all(0.0)
    var overflow_vid = OVERFLOW_ID
    var ov_c = Color.rgba(0.5, 0.25, 0.75, 1.0)
    for i in range(1, 65535 + 2):
        var r = Corners(SIMD[DType.float32, 4](Float32(i), 0.0, 0.0, 0.0))
        var nid = NodeId(UInt64(10000 + i))
        var vid = table.intern(nid, r, ov_c)
        var got = table.get(vid, nid)
        assert_true(got[0] == r and got[1] == ov_c)
        if i == 65535:
            overflow_node = nid
            overflow_r = r
            overflow_vid = vid
    assert_equal(table.len(), 65535, "slot 0 default + 65,534 custom entries")
    assert_equal(overflow_vid, OVERFLOW_ID)
    assert_equal(table.overflow_len(), 2)
    assert_equal(table.intern(NodeId(99999), Corners.all(0.0), Color.TRANSPARENT()), 0)
    table.release(OVERFLOW_ID, NodeId(UInt64(10000 + 65535 + 1)))
    assert_equal(table.overflow_len(), 1)

    var compact_scene = Scene()
    compact_scene.insert(overflow_node, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    compact_scene.visuals = table^
    compact_scene.nodes[0].visual = overflow_vid
    var refs = List[InternRef]()
    refs.append(InternRef(True, overflow_node.v, overflow_vid))
    compact_scene.visuals.compact_refs(refs)
    compact_scene.nodes[0].visual = refs[0].id
    assert_equal(compact_scene.visuals.len(), 2, "slot 0 default + promoted live overflow entry")
    assert_equal(compact_scene.visuals.overflow_len(), 0)
    assert_true(compact_scene.nodes[0].visual != OVERFLOW_ID)
    var promoted = compact_scene.node_visual(0)
    assert_true(promoted[0] == overflow_r and promoted[1] == ov_c)

    # Signed zero and distinct NaN payloads stay bit-distinct after presentation.
    var neg_zero_r = Corners(SIMD[DType.float32, 4](-0.0, 0.0, 0.0, 0.0))
    var neg_zero_c = Color.rgba(-0.0, 0.0, 0.0, 0.0)
    var nan_a = Corners(SIMD[DType.float32, 4](bitcast[DType.float32](UInt32(0x7FC0_0001)), 0.0, 0.0, 0.0))
    var nan_b = Corners(SIMD[DType.float32, 4](bitcast[DType.float32](UInt32(0x7FC0_0002)), 0.0, 0.0, 0.0))
    var bit_table = VisualTable()
    var v_neg = bit_table.intern(NodeId(1), neg_zero_r, neg_zero_c)
    var v_nan_a = bit_table.intern(NodeId(2), nan_a, Color.TRANSPARENT())
    var v_nan_b = bit_table.intern(NodeId(3), nan_b, Color.TRANSPARENT())
    assert_true(v_neg != 0, "signed -0.0 must not alias default +0.0")
    assert_true(v_nan_a != v_nan_b, "distinct NaN payloads must stay distinct")
    var got_neg = bit_table.get(v_neg, NodeId(1))
    assert_equal(got_neg[0].v[0].to_bits(), Float32(-0.0).to_bits())
    assert_equal(got_neg[1].r.to_bits(), Float32(-0.0).to_bits())
    assert_true(bit_table.get(v_nan_a, NodeId(2))[0].v[0].to_bits[DType.uint32]() == UInt32(0x7FC0_0001))
    assert_true(bit_table.get(v_nan_b, NodeId(3))[0].v[0].to_bits[DType.uint32]() == UInt32(0x7FC0_0002))

    var full_table = VisualTable()
    for i in range(1, 65535):
        _ = full_table.intern(NodeId(UInt64(50000 + i)), Corners(SIMD[DType.float32, 4](Float32(i), 0.0, 0.0, 0.0)), Color.WHITE())
    assert_equal(full_table.intern(NodeId(900001), neg_zero_r, neg_zero_c), OVERFLOW_ID)
    assert_equal(full_table.intern(NodeId(900002), nan_a, Color.TRANSPARENT()), OVERFLOW_ID)
    assert_equal(full_table.intern(NodeId(900003), nan_b, Color.TRANSPARENT()), OVERFLOW_ID)
    var ov = full_table.get(OVERFLOW_ID, NodeId(900001))
    assert_equal(ov[0].v[0].to_bits(), Float32(-0.0).to_bits())
    assert_equal(ov[1].r.to_bits(), Float32(-0.0).to_bits())
    assert_true(full_table.get(OVERFLOW_ID, NodeId(900002))[0].v[0].to_bits[DType.uint32]() == UInt32(0x7FC0_0001))
    assert_true(full_table.get(OVERFLOW_ID, NodeId(900003))[0].v[0].to_bits[DType.uint32]() == UInt32(0x7FC0_0002))
    var bits = Scene()
    bits.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)).with_radius(neg_zero_r).with_fill(neg_zero_c), Mount.Initial)
    bits.insert(NodeId(2), NodeSpec(Rect(0.0, 30.0, 40.0, 20.0)).with_radius(nan_a), Mount.Initial)
    bits.insert(NodeId(3), NodeSpec(Rect(0.0, 60.0, 40.0, 20.0)).with_radius(nan_b), Mount.Initial)
    bits.insert(NodeId(4), NodeSpec(Rect(0.0, 90.0, 40.0, 20.0)), Mount.Initial)
    _ = bits.frame_at(0.0)
    var pz = bits.presented(NodeId(1)).value()
    assert_equal(pz.radius.v[0].to_bits(), Float32(-0.0).to_bits(), "signed -0.0 radius kept")
    assert_equal(pz.fill.r.to_bits(), Float32(-0.0).to_bits(), "signed -0.0 fill kept")
    assert_true(bits.presented(NodeId(2)).value().radius.v[0].to_bits() == nan_a.v[0].to_bits(), "NaN payload A kept")
    assert_true(bits.presented(NodeId(3)).value().radius.v[0].to_bits() == nan_b.v[0].to_bits(), "NaN payload B kept")

    # Non-sharing (upstream: -0.0 must not alias default +0.0; distinct NaN payloads stay distinct).
    var default_pz = bits.presented(NodeId(4)).value()
    assert_true(default_pz.radius.v[0].to_bits() == Float32(0.0).to_bits(), "default +0.0 radius")
    assert_true(pz.radius.v[0].to_bits() != default_pz.radius.v[0].to_bits(), "-0.0 radius does not alias +0.0")
    assert_true(pz.fill.r.to_bits() != default_pz.fill.r.to_bits(), "-0.0 fill does not alias +0.0")
    assert_true(
        bits.presented(NodeId(2)).value().radius.v[0].to_bits()
        != bits.presented(NodeId(3)).value().radius.v[0].to_bits(),
        "NaN payloads A and B do not share",
    )

    # Past 65,534 custom visuals (upstream: overflow to VisualId::OVERFLOW). Mojo has no interned visual
    # table, so the overflow is checked on presented values: 65,536 distinct custom radii, and the
    # -0.0 and NaN payloads placed beyond entry 65,534 keep their bits and stay distinct.
    var big = Scene()
    var big_count = 65536
    for i in range(1, big_count + 1):
        big.insert(
            NodeId(UInt64(10000 + i)),
            NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)).with_radius(Corners(SIMD[DType.float32, 4](Float32(i), 0.0, 0.0, 0.0))),
            Mount.Initial,
        )
    big.insert(NodeId(900001), NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)).with_radius(neg_zero_r).with_fill(neg_zero_c), Mount.Initial)
    big.insert(NodeId(900002), NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)).with_radius(nan_a), Mount.Initial)
    big.insert(NodeId(900003), NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)).with_radius(nan_b), Mount.Initial)
    _ = big.frame_at(0.0)
    for i in range(1, big_count + 1, 997):
        assert_equal(big.presented(NodeId(UInt64(10000 + i))).value().radius.v[0], Float32(i), "overflow radius kept")
    assert_equal(
        big.presented(NodeId(UInt64(10000 + big_count))).value().radius.v[0], Float32(big_count), "last entry kept"
    )
    var ov_neg = big.presented(NodeId(900001)).value()
    assert_equal(ov_neg.radius.v[0].to_bits(), Float32(-0.0).to_bits(), "overflow -0.0 radius kept")
    assert_equal(ov_neg.fill.r.to_bits(), Float32(-0.0).to_bits(), "overflow -0.0 fill kept")
    assert_true(
        big.presented(NodeId(900002)).value().radius.v[0].to_bits() == nan_a.v[0].to_bits(),
        "overflow NaN payload A kept",
    )
    assert_true(
        big.presented(NodeId(900003)).value().radius.v[0].to_bits() == nan_b.v[0].to_bits(),
        "overflow NaN payload B kept",
    )
    assert_true(
        big.presented(NodeId(900002)).value().radius.v[0].to_bits()
        != big.presented(NodeId(900003)).value().radius.v[0].to_bits(),
        "overflow NaN payloads do not share",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
