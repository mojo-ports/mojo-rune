# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/{partial,trim}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Undo journals and the capacity helper shared by the partial-commit, full-commit and trim steps (60.10).

Ported: `shrink_vec` (trim.rs line 24), `PartialSlotUndo`, `PartialCacheUndo`, `FullCommitUndo` and
`PartialCommitLog` (partial.rs), including the `uniform_grid_undo` journal in both (S8, uses
`UniformGridCache` from store/uniform.mojo). Not ported yet: the `begin` / `clear` / `trim` / `heap_bytes`
methods (they come with the partial and full commit steps, S9 and S13). `DetailedLayoutInfo::None` has no
form here, so a grid-info undo entry records absence with `GridInfoUndo.present`.
"""
from rune_layout.style import LayoutStyle
from rune_layout.types import BoxLayout, DetailedGridInfo
from rune_layout.cache import NodeCache, FinalOut, MeasEntry
from rune_layout.store.slot import SlotMeta
from rune_layout.store.uniform import UniformGridCache


def shrink_vec[T: Copyable & Deinitable](mut v: List[T], idle_rest: Bool, cap: Int):
    """`trim::shrink_vec`. Mojo has no in-place capacity shrink, so a smaller list is built and swapped in.

    Idle: an empty list drops its buffer, a non-empty one is trimmed to its length.
    Active: a list above `cap` is trimmed to `max(len, cap)`."""
    var n = len(v)
    var target: Int
    if idle_rest:
        if n == 0:
            if v.capacity() > 0:
                v = List[T]()
            return
        if v.capacity() <= n:
            return
        target = n
    else:
        if v.capacity() <= cap:
            return
        target = max(n, cap)
    var fresh = List[T]()
    fresh.reserve(target)
    for i in range(n):
        fresh.append(v[i].copy())
    v = fresh^


@fieldwise_init
struct PartialSlotUndo(Copyable):
    var slot: UInt32
    var node_idx: UInt32
    var meta: SlotMeta
    var leaf_hash: UInt64
    var born_commit: UInt32
    var state: UInt8


struct PartialCacheUndo(Copyable):
    """One slot's cache snapshot: its inline node entry, final entry, overflow block contents and box."""

    var slot: UInt32
    var node: NodeCache
    var final_out: FinalOut
    var pool_block: List[MeasEntry]  # empty when the node had no overflow block
    var box: BoxLayout

    def __init__(out self, slot: UInt32, node: NodeCache, var final_out: FinalOut, var pool_block: List[MeasEntry], box: BoxLayout):
        self.slot = slot
        self.node = node
        self.final_out = final_out^
        self.pool_block = pool_block^
        self.box = box


@fieldwise_init
struct GridInfoUndo(Copyable):
    """Undo record for one `grid_infos` key. `present == False` means the key was absent before the change."""

    var key: UInt64
    var present: Bool
    var info: DetailedGridInfo


struct FullCommitUndo(Copyable):
    """Minimal rollback state for a full flattening pass aborted via `abort_full_commit` (S13)."""

    var saved_meta_len: Int
    var saved_curr_children_len: Int
    var saved_dead_children: Int
    var saved_mutated_slots_len: Int
    var saved_adopted_parked: Bool
    var saved_has_custom_node_idx: Bool
    var state_undo: List[Tuple[UInt32, UInt8]]
    var slot_undo: List[PartialSlotUndo]
    var parent_undo: List[Tuple[UInt32, UInt32]]
    var style_undo: List[Tuple[UInt32, LayoutStyle]]
    var child_undo: List[Tuple[UInt32, UInt32]]
    var grid_info_undo: List[GridInfoUndo]
    var uniform_grid_undo: List[Tuple[UInt64, Optional[UniformGridCache]]]
    var deferred_child_frees: List[Tuple[UInt32, UInt32]]
    var popped_child_frees: List[Tuple[UInt8, UInt32]]

    def __init__(out self):
        self.saved_meta_len = 0
        self.saved_curr_children_len = 0
        self.saved_dead_children = 0
        self.saved_mutated_slots_len = 0
        self.saved_adopted_parked = False
        self.saved_has_custom_node_idx = False
        self.state_undo = List[Tuple[UInt32, UInt8]]()
        self.slot_undo = List[PartialSlotUndo]()
        self.parent_undo = List[Tuple[UInt32, UInt32]]()
        self.style_undo = List[Tuple[UInt32, LayoutStyle]]()
        self.child_undo = List[Tuple[UInt32, UInt32]]()
        self.grid_info_undo = List[GridInfoUndo]()
        self.uniform_grid_undo = List[Tuple[UInt64, Optional[UniformGridCache]]]()
        self.deferred_child_frees = List[Tuple[UInt32, UInt32]]()
        self.popped_child_frees = List[Tuple[UInt8, UInt32]]()


struct PartialCommitLog(Copyable):
    """Reusable undo journal and scope list for the partial flattening phase (S9)."""

    var saved_commit_gen: UInt32
    var commit_gen_wrapped: Bool
    var saved_prev_live: Int
    var saved_visited_existing: Int
    var saved_curr_children_len: Int
    var saved_mutated_slots_len: Int
    var saved_dead_children: Int
    var saved_parked_count: Int
    var saved_staged_parked_count: Int
    var saved_exiting_count: Int
    var saved_adopted_parked: Bool
    var saved_has_custom_node_idx: Bool
    var saved_meta_len: Int
    var saved_dense_len: Int
    var saved_committed_free_len: Int
    var saved_reclaim_floor: Optional[UInt32]
    var saved_zero_key_slot: Optional[UInt32]
    var saved_boxes_clean: Bool
    var saved_box_written_len: Int
    var saved_prev_boxes_len: Int
    var saved_retired_boxes_len: Int
    var saved_retired_boxes_sorted: Bool
    var box_written_undo: List[Tuple[Int, UInt64]]
    var scope: List[UInt32]
    var slot_undo: List[PartialSlotUndo]
    var parent_undo: List[Tuple[UInt32, UInt32]]
    var style_undo: List[Tuple[UInt32, LayoutStyle]]
    var child_undo: List[Tuple[UInt32, UInt32]]
    var cache_undo: List[PartialCacheUndo]
    var grid_info_undo: List[GridInfoUndo]
    var uniform_grid_undo: List[Tuple[UInt64, Optional[UniformGridCache]]]
    var deferred_overflow_releases: List[UInt32]
    var deferred_child_frees: List[Tuple[UInt32, UInt32]]
    var born_slots: List[UInt32]
    var reused_free_slots: List[UInt32]

    def __init__(out self):
        self.saved_commit_gen = 0
        self.commit_gen_wrapped = False
        self.saved_prev_live = 0
        self.saved_visited_existing = 0
        self.saved_curr_children_len = 0
        self.saved_mutated_slots_len = 0
        self.saved_dead_children = 0
        self.saved_parked_count = 0
        self.saved_staged_parked_count = 0
        self.saved_exiting_count = 0
        self.saved_adopted_parked = False
        self.saved_has_custom_node_idx = False
        self.saved_meta_len = 0
        self.saved_dense_len = 0
        self.saved_committed_free_len = 0
        self.saved_reclaim_floor = None
        self.saved_zero_key_slot = None
        self.saved_boxes_clean = False
        self.saved_box_written_len = 0
        self.saved_prev_boxes_len = 0
        self.saved_retired_boxes_len = 0
        self.saved_retired_boxes_sorted = False
        self.box_written_undo = List[Tuple[Int, UInt64]]()
        self.scope = List[UInt32]()
        self.slot_undo = List[PartialSlotUndo]()
        self.parent_undo = List[Tuple[UInt32, UInt32]]()
        self.style_undo = List[Tuple[UInt32, LayoutStyle]]()
        self.child_undo = List[Tuple[UInt32, UInt32]]()
        self.cache_undo = List[PartialCacheUndo]()
        self.grid_info_undo = List[GridInfoUndo]()
        self.uniform_grid_undo = List[Tuple[UInt64, Optional[UniformGridCache]]]()
        self.deferred_overflow_releases = List[UInt32]()
        self.deferred_child_frees = List[Tuple[UInt32, UInt32]]()
        self.born_slots = List[UInt32]()
        self.reused_free_slots = List[UInt32]()
