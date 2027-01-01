# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/{mod,commit,lifecycle,query,slot}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LayoutStore`: phase-aligned SoA arenas indexed by `SlotId(UInt32)` plus the commit lifecycle.

Ported subset: keyed slot reuse, free list, per-commit mount marking, children arena with
compaction, dirty tracking, query API, box-written bits with the pre-commit `prev_boxes` log,
retired-slot snapshots and `restore_prev_boxes` (prev.rs), `clear_slot_cache`, the upstream
`mark_dirty_and_ancestors` / `set_style_and_mark_ancestors` signatures with an ancestor list, and
erased leaf closures passed down to the solver (`LeafMeasure`, `LeafObserver`, `LeafLayout`).
Not ported: parking / exiting / partial commits and their undo journals, full-commit abort,
slot compaction with remap, the standalone `CompactCache` / `CacheOverflowPool`, the
`CulledColumnCache`, and trim (see the crate README in the port report).
"""
from std.memory import bitcast
from rune_layout.geom import Opt, Rc, Sz, OSz, ASz
from rune_port_rt.dyn_fn import DynFn1
from rune_layout.style import LayoutStyle
from rune_layout.types import BoxLayout, DetailedGridInfo, Display, RunMode, RequestedAxis, LayoutOutput
from rune_layout.cache import LayoutCache
from rune_layout.store.uniform import UniformDirtyEvent, UniformGridCache, invalidate_uniform_grid_ancestor
from rune_layout.store.slot import box_bit_eq, encode_style_flags, SlotMeta
from rune_layout.store.simple_box import style_flags_mask
from rune_layout.store.prev import PrevBox, PrevBoxIndex, lookup_prev
from rune_layout.store.hidden_cleared import clear_hidden_cleared

comptime NO_SLOT: UInt32 = 0xFFFFFFFF
comptime STATE_FREE: UInt8 = 0
comptime STATE_UNMOUNTED: UInt8 = 1
comptime STATE_MOUNTED: UInt8 = 2
comptime STATE_EXITING: UInt8 = 3  # resident, keeps box and key, no style or cache (upstream EXITING)
comptime STATE_PARKED: UInt8 = 4  # detached by `stage_park_slots` + `commit_staged_park_slots`
comptime STATE_PARKED_STAGED: UInt8 = 5  # parked inside a commit, not yet committed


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


@fieldwise_init
struct MeasureArgs(Copyable, ImplicitlyCopyable):
    """Arguments of an erased leaf measure: the leaf's measure context plus upstream's `(known, avail)`."""

    var ctx: UInt64
    var known: OSz
    var avail: ASz
    var run_mode: RunMode  # upstream `inputs.run_mode` of the measured node
    var axis: RequestedAxis  # upstream `inputs.axis` of the measured node


comptime LeafMeasure = DynFn1[MeasureArgs, Sz]
"""Erased leaf measure closure (upstream's `compute_leaf_layout(.., |known, avail| ..)` with `ctx` captured)."""


@fieldwise_init
struct LeafCall(Copyable, ImplicitlyCopyable):
    """One call of upstream's outer `compute_layout(.., |inp, ctx, style| ..)` closure on a cache miss of a leaf."""

    var has_ctx: Bool
    var ctx: UInt64  # upstream's `ctx`: the slot's node index (valid only when `has_ctx`)
    var run_mode: RunMode
    var axis: RequestedAxis
    var known: OSz  # upstream `inp.known_dimensions`
    var avail: ASz  # upstream `inp.available_space`


comptime LeafObserver = DynFn1[LeafCall, Bool]
"""Erased observer of leaf closure calls (return value unused). Lets tests count probes per context."""

comptime LeafLayout = DynFn1[LeafCall, Optional[LayoutOutput]]
"""Erased leaf closure that may return the whole `LayoutOutput` (upstream's outer closure returning
its own output instead of `compute_leaf_layout`); `None` falls back to the built-in leaf layout."""


struct PrevBoxesCursor[o: Origin[mut=False]]:
    """Borrowed reader over the store's pre-commit `prev_boxes` log (upstream `prev::PrevBoxesCursor`)."""

    var store: Pointer[LayoutStore, Self.o]
    var boxes_clean: Bool

    def __init__(out self, store: Pointer[LayoutStore, Self.o]):
        self.store = store
        self.boxes_clean = store[].boxes_clean

    def prev_box_layout(mut self, slot: SlotId) -> BoxLayout:
        """Same answer as `LayoutStore.prev_box_layout`."""
        if not self.boxes_clean or not self.store[].is_box_written(slot):
            return self.store[].try_box_layout(slot)
        return self.prev_box_layout_written(slot)

    def prev_box_layout_written(mut self, slot: SlotId) -> BoxLayout:
        """Lookup when the caller already checked `boxes_clean_since_apply()` and `is_box_written(slot)`."""
        return lookup_prev(self.store[].prev_boxes, self.store[].prev_box_index, slot.id)


struct LayoutStore(Movable):
    # --- SoA arenas, all indexed by SlotId
    var styles: List[LayoutStyle]
    var meta: List[SlotMeta]  # per slot, parallel to `styles`: its style mask in bits 22..26 (see `_sync_meta`)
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
    var leaf_measure: Optional[LeafMeasure]  # erased measure for leaves with a context; None = fixed table
    var leaf_observer: Optional[LeafObserver]  # sees every leaf closure call (upstream's outer closure)
    var leaf_layout: Optional[LeafLayout]  # may replace the built-in leaf layout for one call
    # --- box-written tracking (upstream store/prev.rs)
    var box_written_slots: List[UInt64]
    var boxes_clean: Bool  # upstream `boxes_clean_since_apply`
    var prev_boxes: List[PrevBox]
    var prev_box_index: PrevBoxIndex
    var retired_boxes: List[Tuple[UInt64, BoxLayout]]
    # --- slot lifecycle: detached counters, staged retire, partial scope and the commit snapshot
    var n_exiting: Int
    var n_parked: Int
    var n_staged: Int
    var staged_retire: List[UInt32]
    var in_partial: Bool
    var partial_scope: List[UInt32]
    var txn_active: Bool  # a commit (full or partial) is open and its snapshot may be restored
    var snap_len: Int
    var snap_state: List[UInt8]
    var snap_keys: List[UInt64]
    var snap_node_idx: List[UInt32]
    var snap_parents: List[UInt32]
    var snap_child_start: List[UInt32]
    var snap_child_len: List[UInt32]
    var snap_dirty: List[Bool]
    var snap_has_ctx: List[Bool]
    var snap_ctx: List[UInt64]
    var snap_cache_flags: List[UInt8]
    var snap_curr_children: List[UInt32]
    var snap_dead_children: Int
    var snap_key_map: Dict[UInt64, UInt32]
    var snap_free: List[UInt32]
    var snap_live: Int
    var snap_exiting: Int
    var snap_parked: Int
    var snap_staged: Int
    var snap_boxes_clean: Bool
    var snap_grid_infos: Dict[UInt64, DetailedGridInfo]
    var uniform_undo_keys: List[UInt64]  # uniform-grid entries touched inside the open commit (upstream uniform_grid_undo)
    var uniform_undo_vals: List[Optional[UniformGridCache]]  # their value before the first touch; None = absent
    var style_undo_idx: List[UInt32]  # styles overwritten inside the open commit (restored on abort)
    var style_undo: List[LayoutStyle]

    def __init__(out self):
        self.styles = List[LayoutStyle]()
        self.meta = List[SlotMeta]()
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
        self.leaf_measure = None
        self.leaf_observer = None
        self.leaf_layout = None
        self.box_written_slots = List[UInt64]()
        self.boxes_clean = False
        self.prev_boxes = List[PrevBox]()
        self.prev_box_index = PrevBoxIndex()
        self.retired_boxes = List[Tuple[UInt64, BoxLayout]]()
        self.n_exiting = 0
        self.n_parked = 0
        self.n_staged = 0
        self.staged_retire = List[UInt32]()
        self.in_partial = False
        self.partial_scope = List[UInt32]()
        self.txn_active = False
        self.snap_len = 0
        self.snap_state = List[UInt8]()
        self.snap_keys = List[UInt64]()
        self.snap_node_idx = List[UInt32]()
        self.snap_parents = List[UInt32]()
        self.snap_child_start = List[UInt32]()
        self.snap_child_len = List[UInt32]()
        self.snap_dirty = List[Bool]()
        self.snap_has_ctx = List[Bool]()
        self.snap_ctx = List[UInt64]()
        self.snap_cache_flags = List[UInt8]()
        self.snap_curr_children = List[UInt32]()
        self.snap_dead_children = 0
        self.snap_key_map = Dict[UInt64, UInt32]()
        self.snap_free = List[UInt32]()
        self.snap_live = 0
        self.snap_exiting = 0
        self.snap_parked = 0
        self.snap_staged = 0
        self.snap_boxes_clean = False
        self.snap_grid_infos = Dict[UInt64, DetailedGridInfo]()
        self.uniform_undo_keys = List[UInt64]()
        self.uniform_undo_vals = List[Optional[UniformGridCache]]()
        self.style_undo_idx = List[UInt32]()
        self.style_undo = List[LayoutStyle]()

    def set_leaf_observer(mut self, var f: LeafObserver):
        """Installs an observer called once per leaf closure call (cache misses only, as upstream)."""
        self.leaf_observer = Optional[LeafObserver](f^)

    def clear_leaf_observer(mut self):
        self.leaf_observer = None

    def set_leaf_layout(mut self, var f: LeafLayout):
        """Installs a leaf closure that may return the whole output; caches are kept (as for the observer)."""
        self.leaf_layout = Optional[LeafLayout](f^)

    def clear_leaf_layout(mut self):
        self.leaf_layout = None

    # ------------------------------------------------- box-written tracking (prev.rs)
    def mark_new_box_written(mut self, idx: Int):
        """Marks a freshly pushed slot written without logging a previous box (prev.rs line 180)."""
        if not self.boxes_clean:
            return
        var word = idx >> 6
        while len(self.box_written_slots) <= word:
            self.box_written_slots.append(0)
        self.box_written_slots[word] |= UInt64(1) << UInt64(idx & 63)

    def mark_box_written(mut self, idx: Int):
        """Marks `idx` written since the last `clear_box_written`, logging its prior box on the first write."""
        if not self.boxes_clean:
            return
        var word = idx >> 6
        while len(self.box_written_slots) <= word:
            self.box_written_slots.append(0)
        var bit = UInt64(1) << UInt64(idx & 63)
        if (self.box_written_slots[word] & bit) == 0:
            self.box_written_slots[word] |= bit
            if idx < len(self.boxes):
                self.prev_box_index.record(UInt32(idx), len(self.prev_boxes))
                self.prev_boxes.append(PrevBox(UInt32(idx), self.boxes[idx]))

    def write_box(mut self, idx: Int, next: BoxLayout):
        """`set_box_layout_precomputed` (cull.rs line 224): writes and logs only a bit-different box."""
        if not box_bit_eq(self.boxes[idx], next):
            self.mark_box_written(idx)
            self.boxes[idx] = next

    def clear_box_layout(mut self, idx: Int):
        """`clear_box_layout` (query.rs line 130), without the uniform-grid eviction."""
        if not box_bit_eq(self.boxes[idx], BoxLayout.zero()):
            self.mark_box_written(idx)
            self.boxes[idx] = BoxLayout.zero()

    def set_box_x(mut self, idx: Int, next_x: Float32):
        """`set_box_x` (query.rs line 146)."""
        if bitcast[DType.uint32](self.boxes[idx].x) != bitcast[DType.uint32](next_x):
            self.mark_box_written(idx)
            self.boxes[idx].x = next_x

    def record_retired_slot(mut self, key: UInt64, slot_id: UInt32):
        """Snapshots a retiring slot's pre-commit box keyed by `key` (prev.rs line 225)."""
        if not self.boxes_clean:
            return
        var prev = self.prev_box_layout(SlotId(slot_id))
        self.mark_box_written(Int(slot_id))
        if key != 0:
            self.retired_boxes.append((key, prev))

    def clear_box_written(mut self):
        for i in range(len(self.box_written_slots)):
            self.box_written_slots[i] = 0
        self.boxes_clean = True
        self.prev_boxes.clear()
        self.retired_boxes.clear()

    def restore_prev_boxes(mut self):
        """Restores every slot overwritten since `clear_box_written` to its saved box (prev.rs line 252)."""
        for i in range(len(self.prev_boxes)):
            var e = self.prev_boxes[i]
            if Int(e.slot) < len(self.boxes):
                self.boxes[Int(e.slot)] = e.box
        self.clear_box_written()

    def boxes_clean_since_apply(self) -> Bool:
        return self.boxes_clean

    def has_any_box_written(self) -> Bool:
        for w in self.box_written_slots:
            if w != 0:
                return True
        return False

    def is_box_written(self, slot: SlotId) -> Bool:
        if not self.boxes_clean:
            return True
        var idx = slot.idx()
        var word = idx >> 6
        if word >= len(self.box_written_slots):
            return False
        return (self.box_written_slots[word] & (UInt64(1) << UInt64(idx & 63))) != 0

    def box_written_words(self) -> List[UInt64]:
        """Copy of upstream `box_written_slots()` (the bitset words)."""
        return self.box_written_slots.copy()

    def try_box_layout(self, id: SlotId) -> BoxLayout:
        if id.idx() < len(self.boxes):
            return self.boxes[id.idx()]
        return BoxLayout.zero()

    def prev_box_layout(self, slot: SlotId) -> BoxLayout:
        """The box `slot` had before its first write since `clear_box_written`, else its current box."""
        if not self.boxes_clean or not self.is_box_written(slot):
            return self.try_box_layout(slot)
        return lookup_prev(self.prev_boxes, self.prev_box_index, slot.id)

    def prev_boxes_cursor(self) -> PrevBoxesCursor[origin_of(self)]:
        return PrevBoxesCursor(Pointer(to=self))

    def has_retired_boxes(self) -> Bool:
        return len(self.retired_boxes) > 0

    def retired_box(self, key: UInt64) -> Optional[BoxLayout]:
        """First snapshot recorded for `key` (upstream sorts stably and dedups, keeping the first)."""
        if key == 0:
            return None
        for i in range(len(self.retired_boxes)):
            if self.retired_boxes[i][0] == key:
                return self.retired_boxes[i][1]
        return None

    def clear_all_caches(mut self):
        for i in range(len(self.styles)):
            self.cache.clear(i)

    def set_scroll_cull_targets(mut self, var targets: List[ScrollCullTarget]):
        """Arms culling; the auto-height memo is dropped because target nodes are excluded from the walk."""
        for i in range(len(self.height_mono)):
            self.height_mono[i] = 0
        self.scroll_cull_targets = targets^

    def clear_scroll_cull_targets(mut self):
        """Disarms culling (query.rs line 537); the auto-height memo is dropped as in `set_scroll_cull_targets`."""
        for i in range(len(self.height_mono)):
            self.height_mono[i] = 0
        self.scroll_cull_targets.clear()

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

    def set_leaf_measure(mut self, var f: LeafMeasure):
        """Installs an erased measure called for every leaf registered with a measure context.

        Does not clear caches, as upstream: the measure is a per-call argument there, and caches are
        only invalidated by dirty marks (`sync_node`, `set_style_and_mark_ancestors`, `mark_all_dirty`)."""
        self.leaf_measure = Optional[LeafMeasure](f^)

    def clear_leaf_measure(mut self):
        """Removes the erased measure. Caches are kept, as in `set_leaf_measure`."""
        self.leaf_measure = None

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

    def last_computed_nodes(self) -> Int:
        """Nodes computed (cache misses) by the last `compute_layout` / `compute_subtree_layout` (mod.rs line 673)."""
        return self.last_computed

    def reset_computed_nodes(mut self):
        self.total_computed = 0

    def total_computed_nodes(self) -> Int:
        return self.total_computed

    def overflow_uniform_grids_for_subtree(mut self, sub: UInt32):
        """Steps every cached uniform grid inside `sub` (excluding `sub`) and on its ancestor chain to
        `Overflow` (`overflow_uniform_grids_for_subtree`, mod.rs line 615)."""
        if len(self.uniform_grids) == 0:
            return
        var stack = List[UInt32]()
        var cur = sub
        while True:
            var ci = Int(cur)
            if ci < len(self.child_len):
                var s = Int(self.child_start[ci])
                for k in range(Int(self.child_len[ci])):
                    var child = self.curr_children[s + k]
                    if child == sub:
                        continue
                    self._step_uniform_overflow(child)
                    if Int(child) < len(self.child_len) and self.child_len[Int(child)] != 0:
                        stack.append(child)
            if len(stack) == 0:
                break
            cur = stack.pop()
        cur = sub
        for _ in range(len(self.parents)):
            if Int(cur) >= len(self.parents):
                break
            var parent = self.parents[Int(cur)]
            if parent == NO_SLOT or parent == sub:
                break
            self._step_uniform_overflow(parent)
            cur = parent

    def _step_uniform_overflow(mut self, slot: UInt32):
        var k = UInt64(slot)
        var r = self.uniform_grids.get(k)
        if not r:
            return
        self._journal_uniform(k)
        var ug = r.value().copy()
        ug.dirty.step(UniformDirtyEvent.overflow())
        self.uniform_grids[k] = ug^

    def slot_of_key(self, key: UInt64) -> Optional[SlotId]:
        var r = self.key_map.get(key)
        if r:
            return SlotId(r.value())
        return None

    def is_slot_mounted(self, slot: SlotId) -> Bool:
        return self.state[slot.idx()] == STATE_MOUNTED

    def clear(mut self):
        self.styles.clear()
        self.meta.clear()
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
        self.box_written_slots.clear()
        self.boxes_clean = False
        self.prev_boxes.clear()
        self.prev_box_index.release()
        self.retired_boxes.clear()
        self.n_exiting = 0
        self.n_parked = 0
        self.n_staged = 0
        self.staged_retire.clear()
        self.in_partial = False
        self.partial_scope.clear()
        self._end_txn()

    def stats(self) -> StorageStats:
        return StorageStats(
            len(self.styles), self.live, len(self.free_slots), len(self.curr_children), self.dead_children
        )

    def _alloc_slot(mut self, key: UInt64) -> SlotId:
        var id: UInt32
        if len(self.free_slots) > 0:
            id = self.free_slots.pop()
            self.mark_box_written(Int(id))
            self.boxes[Int(id)] = BoxLayout.zero()
        else:
            id = UInt32(len(self.styles))
            self.styles.append(LayoutStyle())
            self.meta.append(SlotMeta.empty())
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
            self.mark_new_box_written(Int(id))
        self.key_map[key] = id
        self.keys[Int(id)] = key
        self.live += 1
        return SlotId(id)

    def _retire_slot(mut self, id: UInt32):
        """Frees a resident, unmounted slot (`UNMOUNTED` -> free list)."""
        self._release_body(id)
        self.live -= 1

    def _release_body(mut self, id: UInt32):
        """Frees the slot's key, box, style and children. The caller fixes `live` and the detached counters."""
        var i = Int(id)
        self.record_retired_slot(self.keys[i], id)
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
        self._sync_meta(i)
        self.cache.clear(i)
        self.cache_flags[i] = 255
        if len(self.grid_infos) > 0:
            var _ = self.grid_infos.pop(UInt64(id), DetailedGridInfo())
        self.remove_uniform_grid(UInt64(id))
        self.free_slots.append(id)

    # ------------------------------------------------------------- commit
    def begin_commit(mut self):
        """Starts a full flatten: every mounted slot becomes unmounted until `sync_node` visits it.

        Takes the commit snapshot that `abort_full_commit` restores (see `_begin_txn`)."""
        self._begin_txn()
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
        var is_new = not r
        var style_chg = False
        var kids_chg = False
        var meas_chg = False
        if r:
            slot = SlotId(r.value())
            var i = slot.idx()
            if self._is_detached(self.state[i]):
                # resurrected from EXITING / PARKED: it counts as live again and is always dirty
                self.live += 1
                changed = True
            self._set_state(i, STATE_MOUNTED)
            self.node_idx[i] = node_idx
            if not self.styles[i].same_as(style):
                changed = True
                style_chg = True
            if self.has_ctx[i] != has_measure or (has_measure and self.ctx[i] != measure):
                changed = True
                meas_chg = True
            if force_measure_dirty:
                changed = True
                meas_chg = True
            var old_start = Int(self.child_start[i])
            var old_len = Int(self.child_len[i])
            var kids_changed = old_len != child_len
            if not kids_changed:
                for k in range(child_len):
                    if self.curr_children[old_start + k] != self.child_scratch[child_mark + k]:
                        kids_changed = True
                        break
            kids_chg = kids_changed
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
        if not is_new and self.dirty[i]:
            # pre-mutated since the last commit (`set_style_and_mark_ancestors` / `mark_dirty_and_ancestors`)
            changed = True
        self.has_ctx[i] = has_measure
        self.ctx[i] = measure
        self.dirty[i] = changed
        if changed:
            self.cache.clear(i)
            self.cache_flags[i] = 255
        var cs = Int(self.child_start[i])
        for k in range(Int(self.child_len[i])):
            self.parents[Int(self.curr_children[cs + k])] = slot.id
        self._reconcile_uniform_parent(
            UInt32(i), is_new, style_chg, kids_chg, meas_chg, children_dirty, style.display() != Display.Grid
        )
        self._journal_style(i)
        self.styles[i] = style^
        self._sync_meta(i)
        self.child_scratch.shrink(child_mark)
        return SyncResult(slot, changed)

    def _reconcile_uniform_parent(
        mut self,
        slot: UInt32,
        is_new: Bool,
        style_chg: Bool,
        kids_chg: Bool,
        meas_chg: Bool,
        children_dirty: Bool,
        not_grid: Bool,
    ):
        """Upstream commit.rs Live reconcile (line 684): a cached uniform grid survives a child change when
        the container itself is unchanged, and each changed child's ordinal is marked dirty. Children have
        already been synced, so `dirty[child]` holds this commit's result for them."""
        if len(self.uniform_grids) == 0:
            return
        var key = UInt64(slot)
        if key not in self.uniform_grids:
            return
        var i = Int(slot)
        if is_new or style_chg or kids_chg or meas_chg or not_grid or self.child_len[i] == 0:
            self.remove_uniform_grid(key)
            return
        var cs = Int(self.child_start[i])
        var n = Int(self.child_len[i])
        var dirty_ords = List[UInt32]()
        var any_oof = False
        for k in range(n):
            var c = Int(self.curr_children[cs + k])
            if self.dirty[c]:
                dirty_ords.append(UInt32(k))
                if self.styles[c].position().is_out_of_flow():
                    any_oof = True
        if any_oof:
            self.remove_uniform_grid(key)
            return
        if len(dirty_ords) == 0 and not children_dirty:
            return
        var got = self.uniform_grids.get(key)
        if not got:
            return
        self._journal_uniform(key)
        var ug = got.value().copy()
        if len(dirty_ords) > 0:
            for o in dirty_ords:
                ug.dirty.step(UniformDirtyEvent.mark_child(o))
        else:
            ug.dirty.step(UniformDirtyEvent.overflow())
        self.uniform_grids[key] = ug^

    def finish_flatten(mut self):
        """Ends the flatten phase (all `sync_node` calls done). Closes the commit snapshot, so an abort
        is only possible before this call. Unvisited slots are retired by `end_commit`."""
        self.child_scratch.clear()
        self.stage_unvisited_retire()
        self.commit_staged_retire()
        self.clear_dirty()

    def end_commit(mut self, mut root: SlotId):
        """Retires every slot that was not visited this commit (it returns to the free list), then
        compacts a sparse store (upstream `end_commit` = `finish_flatten` + `compact_with_root`)."""
        self.end_commit_without_compaction()
        if len(self.state) > 64 and self.live * 4 <= len(self.state):
            _ = self.compact_with_remap_table(root, False)

    def end_commit_without_compaction(mut self):
        """The retire half of `end_commit` (upstream `finish_flatten` alone): slots keep their indices."""
        for i in range(len(self.state)):
            if self.state[i] == STATE_UNMOUNTED:
                self._retire_slot(UInt32(i))
        # the commit's dirty results are consumed; only mutations after this point mark a slot dirty again
        self.clear_dirty()
        self.in_commit = False
        self._end_txn()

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

    # ------------------------------------------------- per-slot SlotMeta (upstream slot.rs)
    def _sync_meta(mut self, i: Int):
        """Rewrites the style mask of `meta[i]` from `styles[i]`. Every write to `styles` calls this, so
        `meta[i].style_flags()` equals `encode_style_flags(style_flags_mask(styles[i]))` (upstream
        `debug_assert_style_flags`). Other `SlotMeta` bits are not used by this port."""
        self.meta[i].set_style_flags(encode_style_flags(style_flags_mask(self.styles[i])))

    def _sync_all_meta(mut self):
        for i in range(len(self.styles)):
            self._sync_meta(i)

    def slot_meta_synced(self) -> Bool:
        """The sync check: one `SlotMeta` per slot, each with the style mask of its current style."""
        if len(self.meta) != len(self.styles):
            return False
        for i in range(len(self.styles)):
            if self.meta[i].style_flags() != encode_style_flags(style_flags_mask(self.styles[i])):
                return False
        return True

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

    def _journal_uniform(mut self, key: UInt64):
        """Saves `uniform_grids[key]` (or its absence) before the first in-commit touch, so an abort restores it.

        Upstream `record_uniform_grid_undo` / `record_uniform_grid_existing` (partial.rs line 325). Keys at or
        above `snap_len` are slots created in the commit; abort drops them, so they are not journaled."""
        if not self.txn_active or key >= UInt64(self.snap_len):
            return
        self.uniform_undo_keys.append(key)
        var r = self.uniform_grids.get(key)
        if r:
            self.uniform_undo_vals.append(Optional[UniformGridCache](r.value().copy()))
        else:
            self.uniform_undo_vals.append(Optional[UniformGridCache]())

    def insert_uniform_grid(mut self, key: UInt64, var cache: UniformGridCache):
        """`LayoutStore::insert_uniform_grid` (partial.rs line 364)."""
        self._journal_uniform(key)
        self.uniform_grids[key] = cache^

    def remove_uniform_grid(mut self, key: UInt64):
        """`LayoutStore::remove_uniform_grid` (partial.rs line 373)."""
        if key in self.uniform_grids:
            self._journal_uniform(key)
            try:
                _ = self.uniform_grids.pop(key)
            except:
                pass

    def invalidate_uniform_grid_ancestor_slot(mut self, slot: UInt32, is_oof: Bool) raises:
        """Drops the entry for an out-of-flow ancestor, or steps an in-flow one to `Overflow` (partial.rs line 377)."""
        self._journal_uniform(UInt64(slot))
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
            var r = self.uniform_grids.get(k)
            if not r:
                continue
            self._journal_uniform(k)
            var ug = r.value().copy()
            ug.dirty.step(UniformDirtyEvent.overflow())
            self.uniform_grids[k] = ug^

    def set_style_and_mark_ancestors(mut self, id: SlotId, var style: LayoutStyle):
        """Replaces the style of `id`, drops its uniform entry and clears its cache and its ancestors'.

        Upstream `set_style_and_mark_ancestors` (query.rs line 324) with the ancestor chain walked through
        `parents`, since the store's parent links are the ancestor list."""
        self.styles[id.idx()] = style^
        self._sync_meta(id.idx())
        self.cache_flags[id.idx()] = 255
        self.remove_uniform_grid(UInt64(id.id))
        self.mark_dirty_and_ancestors(id)

    def restore_style_after_subtree(mut self, id: SlotId, var style: LayoutStyle):
        """Like `set_style_and_mark_ancestors` for a style that is being restored, not changed: the ancestors keep their cache.

        Ported subset of `store/query.rs` line 386."""
        # TODO(S16): full-commit undo journal (needs S6/S13)
        # TODO(S16): invalidate_cull_column_slot (needs S10)
        var i = id.idx()
        self._journal_style(i)
        self.styles[i] = style^
        self._sync_meta(i)
        self.cache_flags[i] = 255
        clear_hidden_cleared(self.meta, i)
        self.remove_uniform_grid(UInt64(id.id))
        if len(self.grid_infos) > 0 and self.styles[i].display() != Display.Grid:
            var _ = self.grid_infos.pop(UInt64(id.id), DetailedGridInfo())
        self.cache.invalidate_for_style_restore(i)

    def set_style_and_mark_ancestors(mut self, id: SlotId, var style: LayoutStyle, ancestors: List[SlotId]):
        """Upstream signature (query.rs line 324): replaces the style, drops `id`'s uniform entry and clears the
        caches of `id` and the listed `ancestors`. An out-of-flow style drops an ancestor's uniform entry."""
        var is_oof = style.position().is_out_of_flow()
        self._journal_style(id.idx())
        self.styles[id.idx()] = style^
        self._sync_meta(id.idx())
        self.cache_flags[id.idx()] = 255
        self.remove_uniform_grid(UInt64(id.id))
        if len(self.grid_infos) > 0 and self.styles[id.idx()].display() != Display.Grid:
            var _ = self.grid_infos.pop(UInt64(id.id), DetailedGridInfo())
        self._mark_dirty_and_ancestors_list(id, ancestors, is_oof, True)
        self.mark_box_written(id.idx())

    def mark_dirty_and_ancestors(mut self, id: SlotId, ancestors: List[SlotId]):
        """Upstream signature (query.rs line 414): clears `id` and each listed ancestor, stopping at the
        first ancestor that was already empty when no uniform grid is tracked. Only the ancestors get the
        commit-dirty flag: `id` keeps its style and children, so the next `sync_node` does not report it."""
        self._mark_dirty_and_ancestors_list(id, ancestors, False, False)

    def _mark_dirty_and_ancestors_list(mut self, id: SlotId, ancestors: List[SlotId], is_oof: Bool, self_dirty: Bool):
        if self_dirty:
            # the style was written before this call, so `sync_node` cannot see the change; the flag carries it
            self.dirty[id.idx()] = True
        self.cache.clear(id.idx())
        var tracking = len(self.uniform_grids) > 0
        if tracking:
            try:
                self.invalidate_uniform_grid_ancestor_slot(id.id, False)
            except:
                pass
        for a in ancestors:
            var ai = a.idx()
            var was_empty = self.cache.is_empty(ai)
            self.dirty[ai] = True
            self.cache.clear(ai)
            if tracking:
                try:
                    self.invalidate_uniform_grid_ancestor_slot(a.id, is_oof)
                except:
                    pass
            elif was_empty:
                break

    def clear_slot_cache(mut self, id: SlotId):
        """Drops `id`'s cached layout and steps every uniform grid to `Overflow` (query.rs line 447)."""
        if id.idx() < len(self.cache.nodes):
            self.cache.clear(id.idx())
        self.overflow_uniform_grids(None)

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

    # ------------------------------------------- slot lifecycle (upstream store/lifecycle.rs, partial.rs, splice.rs, trim.rs)
    # Deviation: upstream undoes an aborted commit with journals of every mutation. Here `_begin_txn`
    # copies the per-slot arrays, the key map, the free list and the detached counters, and
    # `_abort_txn` restores them. Only style writes are journaled (`_journal_style`), because styles
    # are the large per-slot values. Boxes use the existing `prev_boxes` log. The copy is O(slots) per
    # commit; a journal would remove it.

    def _is_detached(self, st: UInt8) -> Bool:
        return st == STATE_EXITING or st == STATE_PARKED or st == STATE_PARKED_STAGED

    def _set_state(mut self, idx: Int, new: UInt8):
        """Writes `state[idx]` and keeps the detached counters in step. `live` is adjusted by the caller."""
        var old = self.state[idx]
        if old == new:
            return
        if old == STATE_EXITING:
            self.n_exiting -= 1
        elif old == STATE_PARKED:
            self.n_parked -= 1
        elif old == STATE_PARKED_STAGED:
            self.n_staged -= 1
        if new == STATE_EXITING:
            self.n_exiting += 1
        elif new == STATE_PARKED:
            self.n_parked += 1
        elif new == STATE_PARKED_STAGED:
            self.n_staged += 1
        self.state[idx] = new

    def _journal_style(mut self, idx: Int):
        """Saves `styles[idx]` before an in-commit overwrite, so an abort can put it back."""
        if self.txn_active and idx < self.snap_len:
            self.style_undo_idx.append(UInt32(idx))
            self.style_undo.append(self.styles[idx].copy())

    def _begin_txn(mut self):
        self.snap_len = len(self.state)
        self.snap_state = self.state.copy()
        self.snap_keys = self.keys.copy()
        self.snap_node_idx = self.node_idx.copy()
        self.snap_parents = self.parents.copy()
        self.snap_child_start = self.child_start.copy()
        self.snap_child_len = self.child_len.copy()
        self.snap_dirty = self.dirty.copy()
        self.snap_has_ctx = self.has_ctx.copy()
        self.snap_ctx = self.ctx.copy()
        self.snap_cache_flags = self.cache_flags.copy()
        self.snap_curr_children = self.curr_children.copy()
        self.snap_dead_children = self.dead_children
        self.snap_key_map = self.key_map.copy()
        self.snap_free = self.free_slots.copy()
        self.snap_live = self.live
        self.snap_exiting = self.n_exiting
        self.snap_parked = self.n_parked
        self.snap_staged = self.n_staged
        self.snap_boxes_clean = self.boxes_clean
        self.snap_grid_infos = self.grid_infos.copy()
        self.uniform_undo_keys.clear()
        self.uniform_undo_vals.clear()
        self.style_undo_idx.clear()
        self.style_undo.clear()
        self.txn_active = True

    def _end_txn(mut self):
        """Closes the open commit: its snapshot can no longer be restored."""
        self.txn_active = False
        self.style_undo_idx.clear()
        self.style_undo.clear()
        self.snap_state = List[UInt8]()
        self.snap_keys = List[UInt64]()
        self.snap_node_idx = List[UInt32]()
        self.snap_parents = List[UInt32]()
        self.snap_child_start = List[UInt32]()
        self.snap_child_len = List[UInt32]()
        self.snap_dirty = List[Bool]()
        self.snap_has_ctx = List[Bool]()
        self.snap_ctx = List[UInt64]()
        self.snap_cache_flags = List[UInt8]()
        self.snap_curr_children = List[UInt32]()
        self.snap_free = List[UInt32]()
        self.snap_key_map = Dict[UInt64, UInt32]()
        self.snap_grid_infos = Dict[UInt64, DetailedGridInfo]()
        self.uniform_undo_keys.clear()
        self.uniform_undo_vals.clear()

    def _abort_txn(mut self):
        """Restores the snapshot taken by `_begin_txn`: slots appended in the commit are dropped,
        retired and resurrected slots return to their old state, and every cache is cleared."""
        var n = self.snap_len
        for j in range(len(self.style_undo_idx) - 1, -1, -1):
            var idx = Int(self.style_undo_idx[j])
            if idx < n and idx < len(self.styles):
                self.styles[idx] = self.style_undo[j].copy()
        self.state = self.snap_state.copy()
        self.keys = self.snap_keys.copy()
        self.node_idx = self.snap_node_idx.copy()
        self.parents = self.snap_parents.copy()
        self.child_start = self.snap_child_start.copy()
        self.child_len = self.snap_child_len.copy()
        self.dirty = self.snap_dirty.copy()
        self.has_ctx = self.snap_has_ctx.copy()
        self.ctx = self.snap_ctx.copy()
        self.cache_flags = self.snap_cache_flags.copy()
        self.curr_children = self.snap_curr_children.copy()
        self.dead_children = self.snap_dead_children
        self.key_map = self.snap_key_map.copy()
        self.free_slots = self.snap_free.copy()
        self.live = self.snap_live
        self.n_exiting = self.snap_exiting
        self.n_parked = self.snap_parked
        self.n_staged = self.snap_staged
        self.grid_infos = self.snap_grid_infos.copy()
        self._replay_uniform_undo(n)
        self._truncate_slots(n)
        self._sync_all_meta()  # styles restored from the undo log above
        self.clear_all_caches()
        # boxes: `restore_prev_boxes` puts back every box logged since the last `clear_box_written`
        self.restore_prev_boxes()
        self.boxes_clean = self.snap_boxes_clean
        self.staged_retire.clear()
        self.partial_scope.clear()
        self.in_partial = False
        self.in_commit = False
        self._end_txn()

    def _replay_uniform_undo(mut self, n: Int):
        """Replays the uniform-grid journal in reverse (so the earliest saved value wins; upstream
        `replay_uniform_grid_undo`), then drops entries for slots at `n` and above, which the commit created."""
        for j in range(len(self.uniform_undo_keys) - 1, -1, -1):
            var k = self.uniform_undo_keys[j]
            var v = self.uniform_undo_vals[j].copy()
            if v:
                self.uniform_grids[k] = v.value().copy()
            elif k in self.uniform_grids:
                try:
                    _ = self.uniform_grids.pop(k)
                except:
                    pass
        self.uniform_undo_keys.clear()
        self.uniform_undo_vals.clear()
        var stale = List[UInt64]()
        for k in self.uniform_grids.keys():
            if k >= UInt64(n):
                stale.append(k)
        for k in stale:
            try:
                _ = self.uniform_grids.pop(k)
            except:
                pass

    def _truncate_slots(mut self, n: Int):
        """Drops every per-slot entry at index `n` and above (their cache blocks are released)."""
        for i in range(n, len(self.cache.nodes)):
            self.cache.clear(i)
        _shrink_to(self.cache.nodes, n)
        _shrink_to(self.cache.finals, n)
        _shrink_to(self.styles, n)
        _shrink_to(self.meta, n)
        _shrink_to(self.boxes, n)
        _shrink_to(self.final_overflow, n)
        _shrink_to(self.final_baseline, n)
        _shrink_to(self.child_start, n)
        _shrink_to(self.child_len, n)
        _shrink_to(self.parents, n)
        _shrink_to(self.keys, n)
        _shrink_to(self.node_idx, n)
        _shrink_to(self.has_ctx, n)
        _shrink_to(self.ctx, n)
        _shrink_to(self.state, n)
        _shrink_to(self.dirty, n)
        _shrink_to(self.cache_flags, n)
        _shrink_to(self.height_mono, n)

    def _map_slot(self, table: List[UInt32], old: UInt64) -> UInt32:
        if Int(old) < len(table):
            return table[Int(old)]
        return NO_SLOT

    def _remap_side(mut self, table: List[UInt32], new_len: Int):
        """Moves the slot-indexed side tables through `table` (old slot -> new slot, `NO_SLOT` = dropped)."""
        self.scroll_cull_targets.clear()
        self.height_mono.clear()
        for _ in range(new_len):
            self.height_mono.append(0)
        var gi = Dict[UInt64, DetailedGridInfo]()
        var gkeys = List[UInt64]()
        for k in self.grid_infos.keys():
            gkeys.append(k)
        for k in gkeys:
            var t = self._map_slot(table, k)
            if t != NO_SLOT:
                var r = self.grid_infos.get(k)
                if r:
                    gi[UInt64(t)] = r.value().copy()
        self.grid_infos = gi^
        var ug = Dict[UInt64, UniformGridCache]()
        var ukeys = List[UInt64]()
        for k in self.uniform_grids.keys():
            ukeys.append(k)
        for k in ukeys:
            var t = self._map_slot(table, k)
            if t != NO_SLOT:
                var r = self.uniform_grids.get(k)
                if r:
                    ug[UInt64(t)] = r.value().copy()
        self.uniform_grids = ug^
        var np = List[PrevBox]()
        for e in self.prev_boxes:
            var t = self._map_slot(table, UInt64(e.slot))
            if t != NO_SLOT:
                np.append(PrevBox(t, e.box))
        self.prev_boxes = np^
        self.prev_box_index.release()
        for j in range(len(self.prev_boxes)):
            self.prev_box_index.record(self.prev_boxes[j].slot, j)
        var words = List[UInt64]()
        for _ in range((new_len + 63) >> 6):
            words.append(0)
        for idx in range(len(table)):
            var word = idx >> 6
            if word >= len(self.box_written_slots):
                break
            if (self.box_written_slots[word] & (UInt64(1) << UInt64(idx & 63))) != 0:
                var t = self._map_slot(table, UInt64(idx))
                if t != NO_SLOT:
                    words[Int(t) >> 6] |= UInt64(1) << UInt64(Int(t) & 63)
        self.box_written_slots = words^

    def _compact(mut self, remap_mounted_node_idx: Bool) -> List[UInt32]:
        """Packs the live slots (not free) to the front in index order and returns the remap table
        (old slot -> new slot, `NO_SLOT` for free slots). An empty table means nothing ran."""
        var n = len(self.state)
        var table = List[UInt32]()
        if n == 0:
            return table^
        var new_len = 0
        for i in range(n):
            if self.state[i] == STATE_FREE:
                table.append(NO_SLOT)
            else:
                table.append(UInt32(new_len))
                new_len += 1
        # children arena: rebuilt from the surviving slots, child ids remapped, dead spans dropped
        var fresh = List[UInt32]()
        var new_cs = List[UInt32]()
        var new_cl = List[UInt32]()
        for i in range(n):
            if table[i] == NO_SLOT:
                continue
            var s = Int(self.child_start[i])
            var c = Int(self.child_len[i])
            var start = len(fresh)
            for k in range(c):
                var ch = self.curr_children[s + k]
                if Int(ch) < n and table[Int(ch)] != NO_SLOT:
                    fresh.append(table[Int(ch)])
            new_cs.append(UInt32(start))
            new_cl.append(UInt32(len(fresh) - start))
        # slot arrays: move each survivor down (table is monotone, so the forward pass never overwrites a
        # slot it still needs)
        for i in range(n):
            var t = Int(table[i]) if table[i] != NO_SLOT else -1
            if t < 0 or t == i:
                continue
            self.styles[t] = self.styles[i].copy()
            self.meta[t] = self.meta[i]
            self.boxes[t] = self.boxes[i].copy()
            self.final_overflow[t] = self.final_overflow[i].copy()
            self.final_baseline[t] = self.final_baseline[i].copy()
            self.parents[t] = self.parents[i]
            self.keys[t] = self.keys[i]
            self.node_idx[t] = self.node_idx[i]
            self.has_ctx[t] = self.has_ctx[i]
            self.ctx[t] = self.ctx[i]
            self.state[t] = self.state[i]
            self.dirty[t] = self.dirty[i]
            self.cache_flags[t] = self.cache_flags[i]
        self.clear_all_caches()
        self._truncate_slots(new_len)
        for k in range(new_len):
            var p = self.parents[k]
            self.parents[k] = self._map_slot(table, UInt64(p)) if p != NO_SLOT else NO_SLOT
            if remap_mounted_node_idx and self.state[k] == STATE_MOUNTED:
                self.node_idx[k] = UInt32(k)
        self.child_start = new_cs^
        self.child_len = new_cl^
        self.curr_children = fresh^
        self.dead_children = 0
        self.key_map = Dict[UInt64, UInt32]()
        for k in range(new_len):
            self.key_map[UInt64(self.keys[k])] = UInt32(k)
        self.free_slots.clear()
        self._remap_side(table, new_len)
        # upstream compaction rebuilds uniform-grid state from scratch (caches were cleared above)
        self.uniform_grids = Dict[UInt64, UniformGridCache]()
        return table^

    def alloc_slot_for_key(mut self, key: UInt64) -> SlotId:
        """Returns the slot bound to `key`, or allocates one (free list first). New slots are mounted,
        empty, and identity-indexed (`node_idx = slot`)."""
        var r = self.key_map.get(key)
        if r:
            return SlotId(r.value())
        var slot = self._alloc_slot(key)
        var i = slot.idx()
        self.state[i] = STATE_MOUNTED
        self.node_idx[i] = slot.id
        return slot

    def exiting_count(self) -> Int:
        return self.n_exiting

    def parked_count(self) -> Int:
        return self.n_parked

    def staged_parked_count(self) -> Int:
        return self.n_staged

    def resident_count(self) -> Int:
        """Live slots plus the detached ones (exiting, parked and staged-parked)."""
        return self.live + self.n_exiting + self.n_parked + self.n_staged

    def is_slot_exiting(self, slot: SlotId) -> Bool:
        var i = slot.idx()
        if i < 0 or i >= len(self.state):
            return False
        return self.state[i] == STATE_EXITING

    def mark_slot_exiting(mut self, slot: SlotId):
        """Marks a resident slot EXITING: its key and box stay, its style and cache are released.
        Out-of-range, free and already-exiting slots are no-ops."""
        var i = slot.idx()
        if i < 0 or i >= len(self.state):
            return
        var prev = self.state[i]
        if prev == STATE_FREE or prev == STATE_EXITING:
            return
        if prev == STATE_MOUNTED or prev == STATE_UNMOUNTED:
            self.live -= 1
        self._journal_style(i)
        self.styles[i] = LayoutStyle()
        self._sync_meta(i)
        self.cache.clear(i)
        self.cache_flags[i] = 255
        self._set_state(i, STATE_EXITING)

    def mounted_style(self, key: UInt64, id: SlotId) -> Optional[LayoutStyle]:
        """The style of `id` when it is mounted under `key`, else None."""
        var r = self.key_map.get(key)
        if not r or r.value() != id.id:
            return None
        if self.state[id.idx()] != STATE_MOUNTED:
            return None
        return self.styles[id.idx()].copy()

    def mounted_node_index(self, key: UInt64) -> Optional[Int]:
        """The `node_idx` of the mounted slot bound to `key`, else None."""
        var r = self.key_map.get(key)
        if not r:
            return None
        var i = Int(r.value())
        if self.state[i] != STATE_MOUNTED:
            return None
        return Int(self.node_idx[i])

    def set_node_idx(mut self, slot: SlotId, node_idx: UInt32):
        """Sets `node_idx` and mounts the slot (a detached slot becomes live again)."""
        var i = slot.idx()
        if i < 0 or i >= len(self.state):
            return
        if self._is_detached(self.state[i]):
            self.live += 1
        self._set_state(i, STATE_MOUNTED)
        self.node_idx[i] = node_idx

    def release_exiting_slots(mut self, items: List[Tuple[UInt64, SlotId]]):
        """Frees each listed slot that is EXITING and still bound to the listed key. Anything else is ignored."""
        if self.n_exiting == 0 and self.n_parked == 0 and self.n_staged == 0:
            return
        for item in items:
            var key = item[0]
            var i = Int(item[1].id)
            if i >= len(self.state):
                continue
            if self.state[i] != STATE_EXITING or self.keys[i] != key:
                continue
            self._set_state(i, STATE_FREE)
            self._release_body(UInt32(i))

    def compact_slots_with_remap(mut self) -> List[Tuple[UInt32, UInt32]]:
        """Packs every resident slot to `0..resident_count()` and returns the `(old, new)` pairs that moved."""
        var table = self._compact(False)
        var moves = List[Tuple[UInt32, UInt32]]()
        for i in range(len(table)):
            var t = table[i]
            if t != NO_SLOT and t != UInt32(i):
                moves.append((UInt32(i), t))
        return moves^

    def compact_with_remap_table(mut self, mut root: SlotId, remap_mounted_node_idx: Bool) -> List[UInt32]:
        """Packs the slots and returns the remap table (empty when the store had no slots). `root` follows its slot."""
        var table = self._compact(remap_mounted_node_idx)
        if len(table) > 0 and Int(root.id) < len(table):
            root = SlotId(table[Int(root.id)])
        return table^

    def trim_with_remap_table(mut self, idle_rest: Bool, mut root: SlotId, remap_mounted_node_idx: Bool) -> List[UInt32]:
        """Compacts when the store holds free slots (their trailing run is then dropped). Returns the
        remap table, or an empty one when nothing ran."""
        _ = idle_rest
        if len(self.free_slots) == 0:
            return List[UInt32]()
        return self.compact_with_remap_table(root, remap_mounted_node_idx)

    def trim_in_place(mut self, idle_rest: Bool):
        """Drops the trailing run of free slots without moving any slot (a trailing EXITING slot is kept)."""
        _ = idle_rest
        var n = len(self.state)
        var new_n = n
        while new_n > 0 and self.state[new_n - 1] == STATE_FREE:
            new_n -= 1
        if new_n == n:
            return
        var table = List[UInt32]()
        for i in range(n):
            table.append(UInt32(i) if i < new_n else NO_SLOT)
        var kept = List[UInt32]()
        for f in self.free_slots:
            if Int(f) < new_n:
                kept.append(f)
        self.free_slots = kept^
        self._truncate_slots(new_n)
        self._remap_side(table, new_n)

    def begin_partial_commit(mut self, dirty: List[SlotId]):
        """Opens a partial flatten: only the listed mounted slots become unmounted. `finish_partial_commit`
        retires the ones that are still unmounted; `abort_partial_commit` restores the snapshot."""
        self._begin_txn()
        self.in_partial = True
        self.partial_scope.clear()
        for s in dirty:
            var i = s.idx()
            if i < 0 or i >= len(self.state) or self.state[i] != STATE_MOUNTED:
                continue
            self.state[i] = STATE_UNMOUNTED
            self.partial_scope.append(s.id)

    def finish_partial_commit(mut self):
        var scope = self.partial_scope.copy()
        self.partial_scope.clear()
        self.in_partial = False
        for s in scope:
            var i = Int(s)
            if i < len(self.state) and self.state[i] == STATE_UNMOUNTED:
                self._retire_slot(s)
        self._end_txn()

    def abort_partial_commit(mut self):
        self._abort_txn()

    def stage_unvisited_retire(mut self):
        """Queues every unmounted slot for retirement without freeing it yet."""
        self.staged_retire.clear()
        for i in range(len(self.state)):
            if self.state[i] == STATE_UNMOUNTED:
                self.staged_retire.append(UInt32(i))

    def staged_retire_slots(self) -> List[UInt32]:
        return self.staged_retire.copy()

    def commit_staged_retire(mut self):
        """Frees the slots queued by `stage_unvisited_retire` that are still unmounted, then closes the commit."""
        var pending = self.staged_retire.copy()
        self.staged_retire.clear()
        for s in pending:
            var i = Int(s)
            if i < len(self.state) and self.state[i] == STATE_UNMOUNTED:
                self._retire_slot(s)
        self._end_txn()

    def abort_full_commit(mut self):
        """Undoes the open full commit (see `_abort_txn`): staged retirements are dropped too."""
        self._abort_txn()

    def restore_and_clear_prev_boxes(mut self):
        """Restores every box written since `clear_box_written`, invalidating the caches of those slots
        and their ancestors first so a retry cannot hit a cache built from the discarded boxes."""
        for e in self.prev_boxes:
            var idx = Int(e.slot)
            if idx >= len(self.state) or idx >= len(self.cache.nodes):
                continue
            self.cache.clear(idx)
            var p = self.parents[idx]
            while p != NO_SLOT and Int(p) < len(self.cache.nodes):
                if self.cache.is_empty(Int(p)):
                    break
                self.cache.clear(Int(p))
                p = self.parents[Int(p)]
        self.restore_prev_boxes()

    def stage_park_slots(mut self, slots: List[SlotId]):
        """Detaches unmounted slots as parked-staged: their key and style stay, their live and cache state go."""
        for s in slots:
            var i = s.idx()
            if i < 0 or i >= len(self.state) or self.state[i] != STATE_UNMOUNTED:
                continue
            self.live -= 1
            self._set_state(i, STATE_PARKED_STAGED)
            self.cache.clear(i)
            self.cache_flags[i] = 255

    def commit_staged_park_slots(mut self, slots: List[SlotId]):
        for s in slots:
            var i = s.idx()
            if i >= 0 and i < len(self.state) and self.state[i] == STATE_PARKED_STAGED:
                self._set_state(i, STATE_PARKED)

    def unpark_slots_identity(mut self, slots: List[SlotId]):
        """Mounts parked slots again with identity `node_idx` (`node_idx = slot`)."""
        for s in slots:
            var i = s.idx()
            if i < 0 or i >= len(self.state) or self.state[i] != STATE_PARKED:
                continue
            self._set_state(i, STATE_MOUNTED)
            self.live += 1
            self.node_idx[i] = s.id
            self.dirty[i] = True

    def reuse_slots_identity(mut self, slots: List[SlotId]):
        """Re-mounts unmounted slots of the open commit with identity `node_idx`."""
        for s in slots:
            var i = s.idx()
            if i < 0 or i >= len(self.state) or self.state[i] != STATE_UNMOUNTED:
                continue
            self.state[i] = STATE_MOUNTED
            self.node_idx[i] = s.id

    def reuse_slot(mut self, slot: SlotId, node_idx: UInt32):
        """Re-mounts one resident slot of the open commit with an explicit `node_idx` (upstream `reuse_slot`).
        Free and detached slots are ignored; the caller must reuse through `sync_node` or `set_node_idx` for those."""
        var i = slot.idx()
        if i < 0 or i >= len(self.state):
            return
        var st = self.state[i]
        if st != STATE_UNMOUNTED and st != STATE_MOUNTED:
            return
        self.state[i] = STATE_MOUNTED
        self.node_idx[i] = node_idx

    def is_slot_parked(self, key: UInt64, slot: SlotId) -> Bool:
        """True when `slot` is bound to `key` and parked (upstream `is_slot_parked`, query.rs line 43)."""
        var r = self.key_map.get(key)
        if not r or r.value() != slot.id:
            return False
        return self.state[slot.idx()] == STATE_PARKED

    def release_parked_slots(mut self, items: List[Tuple[UInt64, SlotId]]):
        """Frees each listed slot that is PARKED and still bound to the listed key. Anything else is ignored."""
        if self.n_parked == 0:
            return
        for item in items:
            var key = item[0]
            var i = Int(item[1].id)
            if i >= len(self.state):
                continue
            if self.state[i] != STATE_PARKED or self.keys[i] != key:
                continue
            self._set_state(i, STATE_FREE)
            self._release_body(UInt32(i))

    def mark_all_dirty(mut self):
        """Marks every slot dirty so the next layout recomputes it (upstream `mark_all_dirty`)."""
        for i in range(len(self.dirty)):
            self.dirty[i] = True
        self.clear_all_caches()

def _shrink_to[T: Copyable & Deinitable](mut v: List[T], n: Int):
    if len(v) > n:
        v.shrink(n)

