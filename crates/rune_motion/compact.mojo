# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/compact.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compaction of dead scene arena slots (compact.rs `shrink_to_live`, the part with a Mojo counterpart).

The Mojo arena is one `List[Node]` with a `free` list of dead slots. `shrink_to_live` drops those dead
slots: live nodes move to dense indices in their original order, and every arena index held by the scene
moves with them (node links, root head/tail, `order`, `order_pos`, `index`, `to_remove`, `travelling`,
`pending_slots`, and the external slot tables `slot_to_scene` / `node_ext`). External slot ids and
`NodeId`s do not change, so presented values, `changed` / `paint_changed` (unread output is not touched)
and the animation store (tracks are keyed by track index, not arena index) are unchanged.

Also ported: base-track retirement (`retire_settled_base_tracks`): a built-in track on a resting node
that has settled back to the node's own base value is removed from the store, when no `set_touched`
update is pending.

Not ported (no counterpart): the Vec capacity shrinks, the hot/cold track slabs, interned transition/visual tables, the presence slab, and the sparse-map remaps of those storages.
"""
from std.collections import Dict
from std.sys import size_of
from rune_motion.props import PropId, prop_OPACITY, prop_FRAME, prop_OFFSET, prop_SCALE, prop_ROTATION
from rune_motion.props import prop_BLUR, prop_RADIUS, prop_FILL, prop_MASK, prop_PRESENCE, prop_PRESENCE_OPACITY
from rune_motion.scene import Scene, Node, Rest, B, NONE
from rune_motion.store import TrackId
from rune_motion.value import Color, Lanes, Rect


def _remap_index(remap: List[UInt32], old_len: Int, x: UInt32) -> UInt32:
    if x == NONE or Int(x) >= old_len:
        return NONE
    return remap[Int(x)]


def _base_lanes(scene: Scene, i: Int, p: PropId) -> Optional[Tuple[Lanes, Int]]:
    """Base lane values matching the node's own base (opacity, frame, radius, fill, ...) for built-in
    properties that can be retired once settled. None for properties without a node-stored base
    (SCROLL, TRAVEL), and for FRAME or FILL when the lanes do not round-trip to the stored bits."""
    var n = scene.nodes[i].copy()
    if p == prop_OPACITY().id:
        var l = Lanes(0)
        l[0] = n.opacity
        return Optional[Tuple[Lanes, Int]]((l, 1))
    if p == prop_FRAME().id:
        var e = n.frame.write_lanes()
        var rt = Rect.read_lanes(e)
        if (
            rt.x.to_bits() == n.frame.x.to_bits()
            and rt.y.to_bits() == n.frame.y.to_bits()
            and rt.w.to_bits() == n.frame.w.to_bits()
            and rt.h.to_bits() == n.frame.h.to_bits()
        ):
            return Optional[Tuple[Lanes, Int]]((e, 4))
        return Optional[Tuple[Lanes, Int]]()
    if p == prop_OFFSET().id:
        return Optional[Tuple[Lanes, Int]]((Lanes(0), 2))
    if p == prop_SCALE().id:
        var l = Lanes(0)
        l[0] = 1.0
        return Optional[Tuple[Lanes, Int]]((l, 1))
    if p == prop_ROTATION().id or p == prop_BLUR().id:
        return Optional[Tuple[Lanes, Int]]((Lanes(0), 1))
    if p == prop_RADIUS().id:
        return Optional[Tuple[Lanes, Int]]((n.radius.write_lanes(), 4))
    if p == prop_FILL().id:
        var fill = n.fill
        var l = fill.write_lanes()
        var rt = Color.read_lanes(l)
        if (
            rt.r.to_bits() == fill.r.to_bits()
            and rt.g.to_bits() == fill.g.to_bits()
            and rt.b.to_bits() == fill.b.to_bits()
            and rt.a.to_bits() == fill.a.to_bits()
        ):
            return Optional[Tuple[Lanes, Int]]((l, 4))
        return Optional[Tuple[Lanes, Int]]()
    if p == prop_MASK().id:
        return Optional[Tuple[Lanes, Int]]((Lanes(0), 4))
    if p == prop_PRESENCE().id or p == prop_PRESENCE_OPACITY().id:
        var l = Lanes(0)
        l[0] = 1.0
        return Optional[Tuple[Lanes, Int]]((l, 1))
    return Optional[Tuple[Lanes, Int]]()


def _retire_settled_base_tracks(mut scene: Scene):
    """Removes scene-owned built-in tracks that sit exactly at the node's base value (compact.rs
    `retire_settled_base_tracks`). Skips nodes with a path or a non-resting presence."""
    for i in range(len(scene.nodes)):
        if not scene.nodes[i].alive or scene.nodes[i].has_path() or not scene.presence_resting(i):
            continue
        var mask = scene.nodes[i].track_mask
        for k in range(16):
            var bit = UInt16(1) << UInt16(k)
            if (mask & bit) == 0:
                continue
            var prop = PropId(UInt16(k))
            var t = scene.node_track(i, prop)
            if not Bool(t):
                scene.clear_node_track(i, prop)
                continue
            var tid = t.value()
            var base = _base_lanes(scene, i, prop)
            if not Bool(base):
                continue
            var pair = base.value()
            if scene.store.is_scene_owned(tid) and scene.store.is_track_at_rest_on_bits(tid, pair[0], pair[1]):
                scene.store.remove_track_id(tid)
                scene.clear_node_track(i, prop)
        if len(scene.presence_opacity_tracks) > 0 and not Bool(scene.node_track(i, prop_PRESENCE().id)):
            var po = scene.presence_opacity_track(i)
            if Bool(po):
                var tid = po.value()
                var one = Lanes(0)
                one[0] = 1.0
                if scene.store.is_scene_owned(tid) and scene.store.is_track_at_rest_on_bits(tid, one, 1):
                    scene.store.remove_track_id(tid)
                    _ = scene.presence_opacity_tracks.pop(scene.nodes[i].id.v, TrackId(0, 0))


def _compact_store_tracks(mut scene: Scene):
    """Prunes stale track handles, then idle store track-slot compaction (store `compact_idle_tracks`) with the
    scene's cached handles remapped: the per-node-prop track slots (`tr_idx` / `tr_gen`, with their
    `track_mask` bits) and `presence_opacity_tracks`. A handle whose track is gone (removed directly through
    store_mut, or retired) is cleared, never re-stamped onto a track that reuses its slot."""
    var n_slots = len(scene.tr_gen)
    var slot_live = List[Bool]()
    for k in range(n_slots):
        var g = scene.tr_gen[k]
        var live = g != 0 and scene.store.contains(TrackId(scene.tr_idx[k], g))
        slot_live.append(live)
        if not live:
            scene.tr_idx[k] = 0
            scene.tr_gen[k] = 0
            var i = k // B
            if i < len(scene.nodes):
                scene.nodes[i].track_mask &= ~(UInt16(1) << UInt16(k % B))
                if g != 0:
                    # A pruned handle re-presents its node's base value on the next frame.
                    scene.mark_dirty(i)
    var po_nodes = List[UInt64]()
    var po_ids = List[TrackId]()
    for key in scene.presence_opacity_tracks.keys():
        var tid = scene.presence_opacity_tracks.get(key).value()
        if scene.store.contains(tid):
            po_nodes.append(key)
            po_ids.append(tid)
    var remap = scene.store.compact_idle_tracks()
    if len(remap) > 0:
        for k in range(n_slots):
            if slot_live[k]:
                var ni = remap[Int(scene.tr_idx[k])]
                scene.tr_idx[k] = ni
                scene.tr_gen[k] = scene.store.t_meta[Int(ni)].generation
        for j in range(len(po_ids)):
            var ni = remap[Int(po_ids[j].index)]
            po_ids[j] = TrackId(ni, scene.store.t_meta[Int(ni)].generation)
    scene.presence_opacity_tracks = Dict[UInt64, TrackId]()
    for j in range(len(po_nodes)):
        scene.presence_opacity_tracks[po_nodes[j]] = po_ids[j]


def estimated_bytes(scene: Scene) -> Int:
    """Heap bytes the scene's arena, per-slot handles and store hold (Mojo layout, capacity times element
    size). Stands in for upstream `Scene::estimated_bytes`; the relative sizes are what the tests check."""
    var total = scene.nodes.capacity() * size_of[Node]()
    total += scene.rests.capacity() * size_of[Rest]()
    total += scene.tr_idx.capacity() * size_of[UInt32]()
    total += scene.tr_gen.capacity() * size_of[UInt32]()
    total += scene.store.estimated_bytes()
    return total


def shrink_to_live(mut scene: Scene):
    """Drops dead arena slots and renumbers the live ones densely. Idempotent: a second call with no
    dead slots moves nothing. Safe while animations run (the store is not touched by the arena pass).
    Settled base tracks are retired first unless a `set_touched` update is still pending, then idle
    store track slots are compacted and the scene's track handles remapped."""
    if not scene.store.has_live_pending_sets():
        _retire_settled_base_tracks(scene)
    _compact_store_tracks(scene)
    var old_len = len(scene.nodes)
    var remap = List[UInt32]()
    var live = 0
    for i in range(old_len):
        if scene.nodes[i].alive:
            remap.append(UInt32(live))
            live += 1
        else:
            remap.append(NONE)
    if live == old_len and len(scene.free) == 0:
        return

    var new_nodes = List[Node]()
    var new_rests = List[Rest]()
    var new_tr_idx = List[UInt32]()
    var new_tr_gen = List[UInt32]()
    for i in range(old_len):
        if not scene.nodes[i].alive:
            continue
        var n = scene.nodes[i].copy()
        n.parent = _remap_index(remap, old_len, n.parent)
        n.first_child = _remap_index(remap, old_len, n.first_child)
        n.last_child = _remap_index(remap, old_len, n.last_child)
        n.next_sibling = _remap_index(remap, old_len, n.next_sibling)
        n.prev_sibling = _remap_index(remap, old_len, n.prev_sibling)
        new_nodes.append(n^)
        new_rests.append(scene.rests[i].copy())
        for p in range(B):
            new_tr_idx.append(scene.tr_idx[i * B + p])
            new_tr_gen.append(scene.tr_gen[i * B + p])

    var new_index = Dict[UInt64, UInt32]()
    for j in range(len(new_nodes)):
        new_index[new_nodes[j].id.v] = UInt32(j)

    var new_order = List[UInt32]()
    for k in range(len(scene.order)):
        var m = _remap_index(remap, old_len, scene.order[k])
        if m != NONE:
            new_order.append(m)
    var new_order_pos = List[UInt32]()
    for _ in range(len(new_nodes)):
        new_order_pos.append(NONE)
    for pos in range(len(new_order)):
        new_order_pos[Int(new_order[pos])] = UInt32(pos)

    var new_pending = List[UInt32]()
    for k in range(len(scene.pending_slots)):
        var m = _remap_index(remap, old_len, scene.pending_slots[k])
        if m != NONE:
            new_pending.append(m)
    var new_remove = List[UInt32]()
    for k in range(len(scene.to_remove)):
        var m = _remap_index(remap, old_len, scene.to_remove[k])
        if m != NONE:
            new_remove.append(m)
    var new_travel = List[UInt32]()
    for k in range(len(scene.travelling)):
        var m = _remap_index(remap, old_len, scene.travelling[k])
        if m != NONE:
            new_travel.append(m)

    # External slots: slot_to_scene is the arena index per slot; node_ext is its inverse.
    var new_slot_to_scene = List[UInt32]()
    var new_node_ext = Dict[UInt32, UInt32]()
    for s in range(len(scene.slot_to_scene)):
        var old_arena = scene.slot_to_scene[s]
        var m = _remap_index(remap, old_len, old_arena)
        new_slot_to_scene.append(m)
        if m != NONE:
            new_node_ext[m] = UInt32(s)

    scene.nodes = new_nodes^
    scene.rests = new_rests^
    scene.tr_idx = new_tr_idx^
    scene.tr_gen = new_tr_gen^
    scene.free = List[UInt32]()
    scene.index = new_index^
    scene.root_head = _remap_index(remap, old_len, scene.root_head)
    scene.root_tail = _remap_index(remap, old_len, scene.root_tail)
    scene.order = new_order^
    scene.order_pos = new_order_pos^
    scene.pending_slots = new_pending^
    scene.to_remove = new_remove^
    scene.travelling = new_travel^
    scene.slot_to_scene = new_slot_to_scene^
    scene.node_ext = new_node_ext^
