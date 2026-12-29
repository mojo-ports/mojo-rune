# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/{mod,commit,lifecycle,query,slot}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LayoutStore`: phase-aligned SoA arenas indexed by `SlotId(UInt32)` plus the commit lifecycle.

Ported subset: keyed slot reuse, free list, per-commit mount marking, children arena with
compaction, dirty tracking, query API. Not ported: parking / exiting / partial commits, the
compact cache, cull caches and prev-box restore (see the crate README in the port report).
"""
from rune_layout.geom import Opt, Rc, Sz
from rune_layout.style import LayoutStyle
from rune_layout.types import BoxLayout, DetailedGridInfo, Display
from rune_layout.cache import LayoutCache
from rune_layout.store.uniform import UniformDirtyEvent, UniformGridCache, invalidate_uniform_grid_ancestor

comptime NO_SLOT: UInt32 = 0xFFFFFFFF
comptime STATE_FREE: UInt8 = 0
comptime STATE_UNMOUNTED: UInt8 = 1
comptime STATE_MOUNTED: UInt8 = 2


@fieldwise_init
struct Opt2U32(Copyable, ImplicitlyCopyable):
    var v: UInt32
    var s: Bool


@fieldwise_init
struct SlotId(Copyable, ImplicitlyCopyable):
    var id: UInt32

    def idx(self) -> Int:
        return Int(self.id)

    def eq(self, o: SlotId) -> Bool:
        return self.id == o.id


@fieldwise_init
struct SyncResult(Copyable, ImplicitlyCopyable):
    var slot: SlotId
    var changed: Bool


@fieldwise_init
struct StorageStats(Copyable, ImplicitlyCopyable):
    var slots: Int
    var live: Int
    var free: Int
    var children_arena: Int
    var dead_children: Int


@fieldwise_init
struct ScrollCullResult(Copyable, ImplicitlyCopyable):
    """Summary recorded when the culled `PerformLayout` fast path ran (`flex::cull::ScrollCullResult`)."""

    var viewport_h: Float32
    var list_top: Float32
    var content_h: Float32
    var scroll_y: Float32
    var mat_y0: Float32
    var mat_y1: Float32
    var active_start: UInt32
    var active_end: UInt32
    var culled_count: UInt32


struct ScrollCullTarget(Copyable):
    """Armed offscreen culling request for one eligible definite-height vertical scroll list."""

    var list_slot: SlotId
    var vp_slot: SlotId
    var scroll_y: Float32
    var overscan_viewports: Float32
    var pinned_bottom: Bool
    var pinned_children: List[UInt32]
    var resolved_vp_h: Opt
    var vp_top_inset: Float32
    var has_result: Bool
    var result: ScrollCullResult

    def __init__(
        out self,
        list_slot: SlotId,
        vp_slot: SlotId,
        scroll_y: Float32,
        overscan_viewports: Float32,
        pinned_bottom: Bool,
        var pinned_children: List[UInt32],
    ):
        # `normalize_pinned_children`: sort ascending and dedup.
        var n = len(pinned_children)
        for i in range(1, n):
            var key = pinned_children[i]
            var j = i
            while j >= 1 and pinned_children[j - 1] > key:
                pinned_children[j] = pinned_children[j - 1]
                j -= 1
            pinned_children[j] = key
        var dd = List[UInt32]()
        for i in range(n):
            if i == 0 or pinned_children[i] != pinned_children[i - 1]:
                dd.append(pinned_children[i])
        self.list_slot = list_slot
        self.vp_slot = vp_slot
        self.scroll_y = scroll_y
        self.overscan_viewports = overscan_viewports
        self.pinned_bottom = pinned_bottom
        self.pinned_children = dd^
        self.resolved_vp_h = Opt.none()
        self.vp_top_inset = 0.0
        self.has_result = False
        self.result = ScrollCullResult(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0)


struct LayoutStore(Movable):
    # --- SoA arenas, all indexed by SlotId
    var styles: List[LayoutStyle]
    var boxes: List[BoxLayout]
    var final_overflow: List[Rc]
    var final_baseline: List[Opt]
    var child_start: List[UInt32]
    var child_len: List[UInt32]
    var parents: List[UInt32]
    var keys: List[UInt64]
    var node_idx: List[UInt32]
    var has_ctx: List[Bool]
    var ctx: List[UInt64]
    var state: List[UInt8]
    var dirty: List[Bool]
    # --- children arena (+ per-commit scratch)
    var curr_children: List[UInt32]
    var child_scratch: List[UInt32]
    var dead_children: Int
    # --- key table / free list
    var key_map: Dict[UInt64, UInt32]
    var free_slots: List[UInt32]
    var in_commit: Bool
    var live: Int
    var total_computed: Int
    var last_computed: Int
    var measure_w: Dict[UInt64, Float32]
    var measure_h: Dict[UInt64, Float32]
    var measure_tab: List[Sz]  # dense ctx -> size table (like the Rust driver's Vec); NaN width = absent
    var cache: LayoutCache
    var cache_flags: List[UInt8]
    var height_mono: List[UInt8]
    var scroll_cull_targets: List[ScrollCullTarget]
    var grid_infos: Dict[UInt64, DetailedGridInfo]  # key = slot id
    var retain_grid_info: Bool
    var uniform_grids: Dict[UInt64, UniformGridCache]  # key = slot id

    def __init__(out self):
        self.styles = List[LayoutStyle]()
        self.boxes = List[BoxLayout]()
        self.final_overflow = List[Rc]()
        self.final_baseline = List[Opt]()
        self.child_start = List[UInt32]()
        self.child_len = List[UInt32]()
        self.parents = List[UInt32]()
        self.keys = List[UInt64]()
        self.node_idx = List[UInt32]()
        self.has_ctx = List[Bool]()
        self.ctx = List[UInt64]()
        self.state = List[UInt8]()
        self.dirty = List[Bool]()
        self.curr_children = List[UInt32]()
        self.child_scratch = List[UInt32]()
        self.dead_children = 0
        self.key_map = Dict[UInt64, UInt32]()
        self.free_slots = List[UInt32]()
        self.in_commit = False
        self.live = 0
        self.total_computed = 0
        self.last_computed = 0
        self.measure_w = Dict[UInt64, Float32]()
        self.measure_h = Dict[UInt64, Float32]()
        self.measure_tab = List[Sz]()
        self.cache = LayoutCache()
        self.cache_flags = List[UInt8]()
        self.height_mono = List[UInt8]()
        self.scroll_cull_targets = List[ScrollCullTarget]()
        self.grid_infos = Dict[UInt64, DetailedGridInfo]()
        self.retain_grid_info = False
        self.uniform_grids = Dict[UInt64, UniformGridCache]()

    def clear_all_caches(mut self):
        for i in range(len(self.styles)):
            self.cache.clear(i)

    def set_scroll_cull_targets(mut self, var targets: List[ScrollCullTarget]):
        """Arms culling; the auto-height memo is dropped because target nodes are excluded from the walk."""
        for i in range(len(self.height_mono)):
            self.height_mono[i] = 0
        self.scroll_cull_targets = targets^

    def is_scroll_cull_node(self, slot: Int) -> Bool:
        for i in range(len(self.scroll_cull_targets)):
            if Int(self.scroll_cull_targets[i].list_slot.id) == slot or Int(self.scroll_cull_targets[i].vp_slot.id) == slot:
                return True
        return False

    def set_measure_size_raw(mut self, ctx: UInt64, w: Float32, h: Float32):
        """Bench harness only: like set_measure_size without the O(slots) cache clear (caches are cold)."""
        self.measure_w[ctx] = w
        self.measure_h[ctx] = h
        var c = Int(ctx)
        while len(self.measure_tab) <= c:
            self.measure_tab.append(Sz(Float32.max, Float32.max))
        self.measure_tab[c] = Sz(w, h)

    def set_measure_size(mut self, ctx: UInt64, w: Float32, h: Float32):
        """Registers the fixed content size returned by the default leaf measure for context `ctx`."""
        self.measure_w[ctx] = w
        self.measure_h[ctx] = h
        self.clear_all_caches()

    # ------------------------------------------------------------ lifecycle
    def slot_len(self) -> Int:
        return len(self.styles)

    def live_count(self) -> Int:
        return self.live

    def slot_of_key(self, key: UInt64) -> Optional[SlotId]:
        var r = self.key_map.get(key)
        if r:
            return SlotId(r.value())
        return None

    def is_slot_mounted(self, slot: SlotId) -> Bool:
        return self.state[slot.idx()] == STATE_MOUNTED

    def clear(mut self):
        self.styles.clear()
        self.boxes.clear()
        self.final_overflow.clear()
        self.final_baseline.clear()
        self.child_start.clear()
        self.child_len.clear()
        self.parents.clear()
        self.keys.clear()
        self.node_idx.clear()
        self.has_ctx.clear()
        self.ctx.clear()
        self.state.clear()
        self.dirty.clear()
        self.cache.clear_all()
        self.cache_flags.clear()
        self.height_mono.clear()
        self.scroll_cull_targets.clear()
        self.grid_infos = Dict[UInt64, DetailedGridInfo]()
        self.retain_grid_info = False
        self.uniform_grids = Dict[UInt64, UniformGridCache]()
        self.curr_children.clear()
        self.child_scratch.clear()
        self.dead_children = 0
        self.key_map = Dict[UInt64, UInt32]()
        self.free_slots.clear()
        self.in_commit = False
        self.live = 0

    def stats(self) -> StorageStats:
        return StorageStats(
            len(self.styles), self.live, len(self.free_slots), len(self.curr_children), self.dead_children
        )

    def _alloc_slot(mut self, key: UInt64) -> SlotId:
        var id: UInt32
        if len(self.free_slots) > 0:
            id = self.free_slots.pop()
        else:
            id = UInt32(len(self.styles))
            self.styles.append(LayoutStyle())
            self.boxes.append(BoxLayout.zero())
            self.final_overflow.append(Rc(0.0, 0.0, 0.0, 0.0))
            self.final_baseline.append(Opt.none())
            self.child_start.append(0)
            self.child_len.append(0)
            self.parents.append(NO_SLOT)
            self.keys.append(0)
            self.node_idx.append(0)
            self.has_ctx.append(False)
            self.ctx.append(0)
            self.state.append(STATE_FREE)
            self.dirty.append(True)
            self.cache.push_slot()
            self.cache_flags.append(255)
        self.key_map[key] = id
        self.keys[Int(id)] = key
        self.live += 1
        return SlotId(id)

    def _retire_slot(mut self, id: UInt32):
        var i = Int(id)
        var _ = self.key_map.pop(self.keys[i], 0)
        self.dead_children += Int(self.child_len[i])
        self.child_len[i] = 0
        self.child_start[i] = 0
        self.parents[i] = NO_SLOT
        self.state[i] = STATE_FREE
        self.has_ctx[i] = False
        self.boxes[i] = BoxLayout.zero()
        self.final_overflow[i] = Rc(0.0, 0.0, 0.0, 0.0)
        self.final_baseline[i] = Opt.none()
        self.styles[i] = LayoutStyle()
        self.cache.clear(i)
        self.cache_flags[i] = 255
        if len(self.grid_infos) > 0:
            var _ = self.grid_infos.pop(UInt64(id), DetailedGridInfo())
        if len(self.uniform_grids) > 0:
            try:
                _ = self.uniform_grids.pop(UInt64(id))
            except:
                pass
        self.free_slots.append(id)
        self.live -= 1

    # ------------------------------------------------------------- commit
    def begin_commit(mut self):
        """Starts a full flatten: every mounted slot becomes unmounted until `sync_node` visits it."""
        if self.dead_children > len(self.curr_children) // 2:
            self._compact_children_arena()
        self.in_commit = True
        self.child_scratch.clear()
        for i in range(len(self.state)):
            if self.state[i] == STATE_MOUNTED:
                self.state[i] = STATE_UNMOUNTED

    def begin_children(self) -> Int:
        return len(self.child_scratch)

    def push_child(mut self, child: SlotId):
        self.child_scratch.append(child.id)

    def can_reuse(self, key: UInt64, slot: SlotId) -> Bool:
        var r = self.key_map.get(key)
        return Bool(r) and r.value() == slot.id

    def is_used_this_commit(self, key: UInt64) -> Bool:
        var r = self.key_map.get(key)
        if not r:
            return False
        return self.state[Int(r.value())] == STATE_MOUNTED

    def sync_node(
        mut self,
        key: UInt64,
        node_idx: UInt32,
        var style: LayoutStyle,
        has_measure: Bool,
        measure: UInt64,
        force_measure_dirty: Bool,
        child_mark: Int,
        children_dirty: Bool,
    ) -> SyncResult:
        """Inserts or reconciles the node `key`, consuming `child_scratch[child_mark..]` as its children."""
        var child_len = len(self.child_scratch) - child_mark
        var r = self.key_map.get(key)
        var slot: SlotId
        var changed = False
        if r:
            slot = SlotId(r.value())
            var i = slot.idx()
            self.state[i] = STATE_MOUNTED
            self.node_idx[i] = node_idx
            if not self.styles[i].same_as(style):
                changed = True
            if self.has_ctx[i] != has_measure or (has_measure and self.ctx[i] != measure):
                changed = True
            if force_measure_dirty:
                changed = True
            var old_start = Int(self.child_start[i])
            var old_len = Int(self.child_len[i])
            var kids_changed = old_len != child_len
            if not kids_changed:
                for k in range(child_len):
                    if self.curr_children[old_start + k] != self.child_scratch[child_mark + k]:
                        kids_changed = True
                        break
            if kids_changed or children_dirty:
                changed = True
            if kids_changed:
                for k in range(old_len):
                    var c = Int(self.curr_children[old_start + k])
                    if self.parents[c] == slot.id:
                        self.parents[c] = NO_SLOT
                self.dead_children += old_len
                self.child_start[i] = UInt32(len(self.curr_children))
                self.child_len[i] = UInt32(child_len)
                for k in range(child_len):
                    self.curr_children.append(self.child_scratch[child_mark + k])
        else:
            slot = self._alloc_slot(key)
            var i = slot.idx()
            changed = True
            self.state[i] = STATE_MOUNTED
            self.node_idx[i] = node_idx
            self.child_start[i] = UInt32(len(self.curr_children))
            self.child_len[i] = UInt32(child_len)
            for k in range(child_len):
                self.curr_children.append(self.child_scratch[child_mark + k])
        var i = slot.idx()
        self.has_ctx[i] = has_measure
        self.ctx[i] = measure
        self.dirty[i] = changed
        if changed:
            self.cache.clear(i)
            self.cache_flags[i] = 255
        var cs = Int(self.child_start[i])
        for k in range(Int(self.child_len[i])):
            self.parents[Int(self.curr_children[cs + k])] = slot.id
        self.styles[i] = style^
        self.child_scratch.shrink(child_mark)
        return SyncResult(slot, changed)

    def finish_flatten(mut self):
        """Ends the flatten phase (all `sync_node` calls done)."""
        self.child_scratch.clear()

    def end_commit(mut self, mut root: SlotId):
        """Retires every slot that was not visited this commit (it returns to the free list)."""
        for i in range(len(self.state)):
            if self.state[i] == STATE_UNMOUNTED:
                self._retire_slot(UInt32(i))
        self.in_commit = False
        _ = root

    def _compact_children_arena(mut self):
        var fresh = List[UInt32]()
        for i in range(len(self.styles)):
            if self.state[i] == STATE_FREE:
                continue
            var s = Int(self.child_start[i])
            var n = Int(self.child_len[i])
            self.child_start[i] = UInt32(len(fresh))
            for k in range(n):
                fresh.append(self.curr_children[s + k])
        self.curr_children = fresh^
        self.dead_children = 0

    # --------------------------------------------------------------- query
    def style(self, id: SlotId) -> LayoutStyle:
        return self.styles[id.idx()].copy()

    def children_of(self, id: SlotId) -> List[SlotId]:
        var out = List[SlotId]()
        var s = Int(self.child_start[id.idx()])
        for k in range(Int(self.child_len[id.idx()])):
            out.append(SlotId(self.curr_children[s + k]))
        return out^

    def child_count(self, id: SlotId) -> Int:
        return Int(self.child_len[id.idx()])

    def parent_of(self, id: SlotId) -> Opt2U32:
        var p = self.parents[id.idx()]
        return Opt2U32(p, p != NO_SLOT)

    def box_layout(self, id: SlotId) -> BoxLayout:
        return self.boxes[id.idx()]

    def layout(self, id: SlotId) -> BoxLayout:
        return self.boxes[id.idx()]

    def content_size(self, id: SlotId) -> Sz:
        """Right/bottom of the final scrollable overflow rect (`LayoutStore::content_size`)."""
        var r = self.cache.final_overflow_rect(id.idx())
        return Sz(r.right, r.bottom)

    def first_baseline(self, id: SlotId) -> Opt:
        return self.cache.final_first_baseline(id.idx())

    def has_cached_layout(self, id: SlotId) -> Bool:
        """`LayoutStore::has_cached_layout` (query.rs): false when out of range, else not `is_empty`."""
        var i = id.idx()
        if i < 0 or i >= len(self.cache.nodes):
            return False
        return not self.cache.is_empty(i)

    def set_retain_grid_info(mut self, retain: Bool):
        """Turning retention on invalidates every cache and dirties every slot, so grid info is rebuilt on the next layout."""
        if retain and not self.retain_grid_info:
            self.clear_all_caches()
            for i in range(len(self.dirty)):
                self.dirty[i] = True
        self.retain_grid_info = retain

    def get_retain_grid_info(self) -> Bool:
        return self.retain_grid_info

    def detailed_grid_info(self, id: SlotId) -> Optional[DetailedGridInfo]:
        """Copy of the stored grid info for `id`, or None when the slot has none."""
        var r = self.grid_infos.get(UInt64(id.id))
        if r:
            return r.value().copy()
        return None

    def insert_uniform_grid(mut self, key: UInt64, var cache: UniformGridCache):
        """`LayoutStore::insert_uniform_grid` (partial.rs line 364), without the undo record."""
        # TODO(S9): record uniform_grid_undo
        self.uniform_grids[key] = cache^

    def invalidate_uniform_grid_ancestor_slot(mut self, slot: UInt32, is_oof: Bool) raises:
        """Drops the entry for an out-of-flow ancestor, or steps an in-flow one to `Overflow` (partial.rs line 377)."""
        # TODO(S9): record_uniform_grid_existing(slot)
        invalidate_uniform_grid_ancestor(self.uniform_grids, slot, is_oof)

    def overflow_uniform_grids(mut self, except_key: Optional[UInt64]):
        """Steps every cached uniform grid to `Overflow`, except `except_key` (mod.rs line 592)."""
        if len(self.uniform_grids) == 0:
            return
        var keys = List[UInt64]()
        for k in self.uniform_grids.keys():
            keys.append(k)
        for k in keys:
            if except_key and except_key.value() == k:
                continue
            var ug = self.uniform_grids[k].copy()
            ug.dirty.step(UniformDirtyEvent.overflow())
            self.uniform_grids[k] = ug^

    def set_style_and_mark_ancestors(mut self, id: SlotId, var style: LayoutStyle):
        self.styles[id.idx()] = style^
        self.cache_flags[id.idx()] = 255
        self.mark_dirty_and_ancestors(id)

    def restore_style_after_subtree(mut self, id: SlotId, var style: LayoutStyle):
        """Like `set_style_and_mark_ancestors` for a style that is being restored, not changed: the ancestors keep their cache.

        Ported subset of `store/query.rs` line 386."""
        # TODO(S16): full-commit undo journal (needs S6/S13)
        # TODO(S16): uniform-grid removal (needs S8)
        # TODO(S16): invalidate_cull_column_slot (needs S10)
        # TODO(S16): clear_hidden_cleared (needs S15)
        var i = id.idx()
        self.styles[i] = style^
        self.cache_flags[i] = 255
        if len(self.grid_infos) > 0 and self.styles[i].display() != Display.Grid:
            var _ = self.grid_infos.pop(UInt64(id.id), DetailedGridInfo())
        self.cache.invalidate_for_style_restore(i)

    def mark_dirty_and_ancestors(mut self, id: SlotId):
        var cur = id.id
        while cur != NO_SLOT:
            self.dirty[Int(cur)] = True
            self.cache.clear(Int(cur))
            cur = self.parents[Int(cur)]

    def is_dirty(self, id: SlotId) -> Bool:
        return self.dirty[id.idx()]

    def clear_dirty(mut self):
        for i in range(len(self.dirty)):
            self.dirty[i] = False

