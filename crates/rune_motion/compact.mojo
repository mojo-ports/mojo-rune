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

Also compacted: the `cold_tracks` keys follow their node's new arena index; the interned transition and
visual tables rebuild around live nodes when sparse (refs in arena order; upstream passes active nodes, then
resting ones, which only changes table ids); the presence slab and the hot track slab renumber when sparse.

Not ported (no counterpart): the Vec capacity shrinks of the scene's scratch lists. The order of the passes
differs from upstream (base retirement and the store pass run before the arena pass); the observable
results are the same.
"""
from std.collections import Dict
from std.sys import size_of
from rune_motion.props import NodeId, PropId, prop_OPACITY, prop_FRAME, prop_OFFSET, prop_SCALE, prop_ROTATION
from rune_motion.props import prop_BLUR, prop_RADIUS, prop_FILL, prop_MASK, prop_PRESENCE, prop_PRESENCE_OPACITY
from rune_motion.scene import Scene, Node, Rest, B, NONE
from rune_motion.store import TrackId
from rune_motion.value import Color, Lanes, Rect
from rune_motion.scene_storage import cold_track_key, split_cold_track_key
from rune_motion.scene_storage_slab import PresenceSlot
from rune_motion.scene_intern import InternRef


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
        return Optional[Tuple[Lanes, Int]]((scene.node_visual(i)[0].write_lanes(), 4))
    if p == prop_FILL().id:
        var fill = scene.node_visual(i)[1]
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


def _owned_by(scene: Scene, tid: TrackId, node: NodeId, p: PropId) -> Bool:
    """compact.rs `prune_stale_cached_tracks` test: the store still has `tid` and it belongs to `(node, p)`
    (a handle recreated for another owner, e.g. after the store was replaced, is stale)."""
    var o = scene.store.owner(tid)
    return Bool(o) and o.value()[0] == node and o.value()[1] == p


def _prune_stale_cached_tracks(mut scene: Scene):
    """compact.rs `prune_stale_cached_tracks`: clears every cached hot, cold and presence-opacity handle whose
    track is gone or now belongs to another `(node, prop)` owner. A pruned built-in handle dirties its node,
    so the next frame re-presents the base value."""
    for i in range(len(scene.nodes)):
        var mask = scene.nodes[i].track_mask
        if mask == 0:
            continue
        var nid = scene.nodes[i].id
        for k in range(B):
            if (mask & (UInt16(1) << UInt16(k))) == 0:
                continue
            var prop = PropId(UInt16(k))
            var t = scene.node_track(i, prop)
            if not (Bool(t) and _owned_by(scene, t.value(), nid, prop)):
                scene.clear_node_track(i, prop)
                if Bool(t):
                    scene.mark_dirty(i)
    if len(scene.presence_opacity_tracks) > 0:
        var stale = List[UInt64]()
        for key in scene.presence_opacity_tracks.keys():
            var tid = scene.presence_opacity_tracks.get(key).value()
            if not _owned_by(scene, tid, NodeId(key), prop_PRESENCE_OPACITY().id):
                stale.append(key)
        for k in range(len(stale)):
            _ = scene.presence_opacity_tracks.pop(stale[k], TrackId(0, 0))


def _compact_store_tracks(mut scene: Scene):
    """Prunes stale track handles, then idle store track-slot compaction (store `compact_idle_tracks`) with the
    scene's cached handles remapped: the hot slab cells and `cold_tracks` entries (with their `track_mask`
    bits) and `presence_opacity_tracks`. A handle whose track is gone (removed directly through store_mut, or
    retired) is cleared, never re-stamped onto a track that reuses its slot."""
    var h_node = List[Int]()
    var h_prop = List[PropId]()
    var h_id = List[TrackId]()
    for i in range(len(scene.nodes)):
        var mask = scene.nodes[i].track_mask
        var nid = scene.nodes[i].id
        if mask == 0:
            continue
        for k in range(B):
            if (mask & (UInt16(1) << UInt16(k))) == 0:
                continue
            var prop = PropId(UInt16(k))
            var t = scene.node_track(i, prop)
            if Bool(t) and _owned_by(scene, t.value(), nid, prop):
                h_node.append(i)
                h_prop.append(prop)
                h_id.append(t.value())
            else:
                scene.clear_node_track(i, prop)
                if Bool(t):
                    # A pruned handle re-presents its node's base value on the next frame.
                    scene.mark_dirty(i)
    var po_nodes = List[UInt64]()
    var po_ids = List[TrackId]()
    for key in scene.presence_opacity_tracks.keys():
        var tid = scene.presence_opacity_tracks.get(key).value()
        if _owned_by(scene, tid, NodeId(key), prop_PRESENCE_OPACITY().id):
            po_nodes.append(key)
            po_ids.append(tid)
    var remap = scene.store.compact_idle_tracks()
    if len(remap) > 0:
        for j in range(len(h_id)):
            var ni = remap[Int(h_id[j].index)]
            scene.set_node_track(h_node[j], h_prop[j], TrackId(ni, scene.store.t_meta[Int(ni)].generation))
        for j in range(len(po_ids)):
            var ni = remap[Int(po_ids[j].index)]
            po_ids[j] = TrackId(ni, scene.store.t_meta[Int(ni)].generation)
    scene.presence_opacity_tracks = Dict[UInt64, TrackId]()
    for j in range(len(po_nodes)):
        scene.presence_opacity_tracks[po_nodes[j]] = po_ids[j]


def _compact_slabs(mut scene: Scene):
    """compact.rs step 3 and the closing hot-slab pass: the interned transition and visual tables rebuild
    around live nodes when sparse, and the dense presence slab and the hot track slab renumber their live
    entries when sparse (each node's handle moves with it). The arena holds active and resting nodes in one
    list, so the intern refs are passed in arena order (upstream passes active nodes, then resting ones)."""
    var trefs = List[InternRef]()
    var vrefs = List[InternRef]()
    for i in range(len(scene.nodes)):
        ref n = scene.nodes[i]
        trefs.append(InternRef(n.alive, n.id.v, n.transition))
        vrefs.append(InternRef(n.alive, n.id.v, n.visual))
    scene.transitions.compact_refs(trefs)
    scene.visuals.compact_refs(vrefs)
    for i in range(len(scene.nodes)):
        if scene.nodes[i].alive:
            scene.nodes[i].transition = trefs[i].id
            scene.nodes[i].visual = vrefs[i].id
    var alive = List[Bool]()
    var pslots = List[PresenceSlot]()
    var hslots = List[UInt32]()
    for i in range(len(scene.nodes)):
        alive.append(scene.nodes[i].alive)
        pslots.append(scene.nodes[i].presence)
        hslots.append(scene.nodes[i].hot_slot)
    scene.presences.compact(pslots, alive)
    scene.hot_tracks.compact(hslots, alive)
    for i in range(len(scene.nodes)):
        if scene.nodes[i].alive:
            scene.nodes[i].presence = pslots[i]
            scene.nodes[i].hot_slot = hslots[i]


def estimated_bytes(scene: Scene) -> Int:
    """Heap bytes the scene's arena, track slabs, presence slab and store hold (Mojo layout, capacity times
    element size; `cold_tracks` counts its entries). Stands in for upstream `Scene::estimated_bytes`; the
    relative sizes are what the tests check."""
    var total = scene.nodes.capacity() * size_of[Node]()
    total += scene.rests.capacity() * size_of[Rest]()
    total += scene.hot_tracks.estimated_bytes()
    total += len(scene.cold_tracks) * (size_of[UInt64]() + size_of[TrackId]())
    total += scene.presences.estimated_bytes()
    total += scene.store.estimated_bytes()
    return total


def shrink_to_live(mut scene: Scene):
    """Drops dead arena slots and renumbers the live ones densely. Idempotent: a second call with no
    dead slots moves nothing. Safe while animations run (the store is not touched by the arena pass).
    Settled base tracks are retired first unless a `set_touched` update is still pending, then idle
    store track slots are compacted and the scene's track handles remapped."""
    # Stale handles go first, so retirement never removes a track that now belongs to another owner.
    _prune_stale_cached_tracks(scene)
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
    if live != old_len or len(scene.free) != 0:
        _compact_arena(scene, remap, old_len)
    _compact_slabs(scene)


def _compact_arena(mut scene: Scene, remap: List[UInt32], old_len: Int):
    """Moves live nodes to dense arena indices and remaps every arena index the scene holds."""
    var new_nodes = List[Node]()
    var new_rests = List[Rest]()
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
    if len(scene.cold_tracks) > 0:
        var new_cold = Dict[UInt64, TrackId]()
        for item in scene.cold_tracks.items():
            var parts = split_cold_track_key(item.key)
            var m = _remap_index(remap, old_len, parts[0])
            if m != NONE:
                new_cold[cold_track_key(m, parts[1])] = item.value
        scene.cold_tracks = new_cold^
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
