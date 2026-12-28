# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/scratch/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stack-indexed scratch arenas for iterative layout passes: `SolverScratch`, the flex/grid/OOF/height
memo arenas and their peak counters, plus the `FlexLineRange` record and the packed-bit masks.

Not ported here: `FrameStacks` (see frames.mojo), the `OptF32` NaN-box (the Mojo port uses `Opt`, no NaN
sentinels), the process-wide gauge hook (`set_scratch_gauge_hook`, `heap_bytes`, `sync_gauge`) and
`sort_by_order_keys`, which takes a closure and a sort function pointer (Mojo 1.3 has no closures here)."""
from rune_layout.geom import Rc
from rune_layout.types import OofCandidate
from rune_layout.solver import FlexItem
from rune_layout.fastpath import FastChild
from rune_layout.grid import GridTrackState, GridItemState
from rune_layout.scratch.frames import shrink_scratch_vec

# Packed `auto_height` memo bits (0..2 def=false, 2..4 def=true, 4..6 two_pass_kdef_invariant_row).
comptime AUTO_HEIGHT_MASK: UInt8 = 0x3F
# Shift and mask of the 2-bit `subtree_height_monotonic` memo (bits 6..8).
comptime HEIGHT_MONO_SHIFT: UInt8 = 6
comptime HEIGHT_MONO_MASK: UInt8 = 0xC0
# Maximum item count whose CSS `order` sort keys stay on the stack without touching `order_keys`.
comptime STACK_ORDER_KEYS = 32


@fieldwise_init
struct FlexLineRange(Copyable, ImplicitlyCopyable):
    """Contiguous sub-range of `SolverScratch.flex_items` forming one flex line."""

    var start: UInt32
    var end: UInt32
    var cross_size: Float32
    var offset_cross: Float32


@fieldwise_init
struct OptSpan(Copyable, ImplicitlyCopyable):
    """Rust `Option<(i32, i32)>` for a grid line definition."""

    var present: Bool
    var a: Int32
    var b: Int32


@fieldwise_init
struct GridDefPair(Copyable, ImplicitlyCopyable):
    var row: OptSpan
    var col: OptSpan


struct SolverScratch(Movable):
    """Stack-indexed scratch arenas shared across iterative layout passes."""

    var hidden_stack: List[UInt32]
    var flex_items: List[FlexItem]
    var flex_lines: List[FlexLineRange]
    var flex_unfrozen: List[UInt32]
    # LIFO of validated `FastChild` records shared across nested fast_col / fast_row frames.
    var fast_children: List[FastChild]
    var order_keys: List[Tuple[UInt64, UInt32]]
    # Packed per-slot memo; see the AUTO_HEIGHT_MASK / HEIGHT_MONO_* comments above.
    var height_mono: List[UInt8]
    var height_mono_stack: List[Tuple[UInt32, UInt32]]
    var auto_height_stack: List[Tuple[UInt32, UInt32]]
    var grid_cols: List[GridTrackState]
    var grid_rows: List[GridTrackState]
    var grid_items: List[GridItemState]
    var grid_occ: List[UInt64]
    var grid_defs: List[GridDefPair]
    var grid_cursors: List[Int]
    var grid_baselines: List[Float32]
    var grid_frozen: List[UInt8]
    var oof_list: List[OofCandidate]
    var uniform_contribs: List[Tuple[UInt32, Rc]]
    var uniform_dirty_indices: List[UInt32]
    var peak_flex_items: Int
    var peak_flex_lines: Int
    var peak_flex_unfrozen: Int
    var peak_fast_children: Int
    var peak_order_keys: Int
    var peak_height_mono: Int
    var peak_grid_cols: Int
    var peak_grid_rows: Int
    var peak_grid_items: Int
    var peak_grid_occ: Int
    var peak_grid_defs: Int
    var peak_grid_cursors: Int
    var peak_oof: Int

    def __init__(out self):
        self.hidden_stack = List[UInt32]()
        self.flex_items = List[FlexItem]()
        self.flex_lines = List[FlexLineRange]()
        self.flex_unfrozen = List[UInt32]()
        self.fast_children = List[FastChild]()
        self.order_keys = List[Tuple[UInt64, UInt32]]()
        self.height_mono = List[UInt8]()
        self.height_mono_stack = List[Tuple[UInt32, UInt32]]()
        self.auto_height_stack = List[Tuple[UInt32, UInt32]]()
        self.grid_cols = List[GridTrackState]()
        self.grid_rows = List[GridTrackState]()
        self.grid_items = List[GridItemState]()
        self.grid_occ = List[UInt64]()
        self.grid_defs = List[GridDefPair]()
        self.grid_cursors = List[Int]()
        self.grid_baselines = List[Float32]()
        self.grid_frozen = List[UInt8]()
        self.oof_list = List[OofCandidate]()
        self.uniform_contribs = List[Tuple[UInt32, Rc]]()
        self.uniform_dirty_indices = List[UInt32]()
        self.peak_flex_items = 0
        self.peak_flex_lines = 0
        self.peak_flex_unfrozen = 0
        self.peak_fast_children = 0
        self.peak_order_keys = 0
        self.peak_height_mono = 0
        self.peak_grid_cols = 0
        self.peak_grid_rows = 0
        self.peak_grid_items = 0
        self.peak_grid_occ = 0
        self.peak_grid_defs = 0
        self.peak_grid_cursors = 0
        self.peak_oof = 0

    def clear_transient(mut self):
        self.hidden_stack.clear()
        self.flex_items.clear()
        self.flex_lines.clear()
        self.flex_unfrozen.clear()
        self.fast_children.clear()
        self.order_keys.clear()
        self.height_mono_stack.clear()
        self.auto_height_stack.clear()
        self.grid_cols.clear()
        self.grid_rows.clear()
        self.grid_items.clear()
        self.grid_occ.clear()
        self.grid_defs.clear()
        self.grid_cursors.clear()
        self.grid_baselines.clear()
        self.grid_frozen.clear()
        self.uniform_contribs.clear()
        self.uniform_dirty_indices.clear()
        self.oof_list.clear()

    def note_flex_peaks(mut self):
        self.peak_flex_items = max(self.peak_flex_items, len(self.flex_items))
        self.peak_flex_lines = max(self.peak_flex_lines, len(self.flex_lines))
        self.peak_flex_unfrozen = max(self.peak_flex_unfrozen, len(self.flex_unfrozen))
        self.peak_order_keys = max(self.peak_order_keys, len(self.order_keys))

    def note_fast_children_peak(mut self):
        self.peak_fast_children = max(self.peak_fast_children, len(self.fast_children))

    def note_grid_peaks(mut self):
        self.peak_grid_cols = max(self.peak_grid_cols, len(self.grid_cols))
        self.peak_grid_rows = max(self.peak_grid_rows, len(self.grid_rows))
        self.peak_grid_items = max(self.peak_grid_items, len(self.grid_items))
        self.peak_grid_occ = max(self.peak_grid_occ, len(self.grid_occ))
        self.peak_grid_defs = max(self.peak_grid_defs, len(self.grid_defs))
        self.peak_grid_cursors = max(self.peak_grid_cursors, len(self.grid_cursors))
        self.peak_order_keys = max(self.peak_order_keys, len(self.order_keys))

    def note_oof_peak(mut self):
        self.peak_oof = max(self.peak_oof, len(self.oof_list))

    def trim(mut self, idle_rest: Bool):
        """Idle trim: `idle_rest` drops every arena; otherwise each arena keeps about twice its peak."""
        if idle_rest:
            self = SolverScratch()
            return
        self.hidden_stack.clear()
        self.height_mono_stack.clear()
        self.auto_height_stack.clear()
        self.grid_baselines.clear()
        self.grid_frozen.clear()
        self.uniform_contribs.clear()
        self.uniform_dirty_indices.clear()
        shrink_scratch_vec(self.flex_items, self.peak_flex_items, 64)
        shrink_scratch_vec(self.flex_lines, self.peak_flex_lines, 16)
        shrink_scratch_vec(self.flex_unfrozen, self.peak_flex_unfrozen, 32)
        shrink_scratch_vec(self.fast_children, self.peak_fast_children, 64)
        shrink_scratch_vec(self.order_keys, self.peak_order_keys, 16)
        if len(self.height_mono) == 0:
            shrink_scratch_vec(self.height_mono, self.peak_height_mono, 64)
        shrink_scratch_vec(self.grid_cols, self.peak_grid_cols, 32)
        shrink_scratch_vec(self.grid_rows, self.peak_grid_rows, 32)
        shrink_scratch_vec(self.grid_items, self.peak_grid_items, 64)
        shrink_scratch_vec(self.grid_occ, self.peak_grid_occ, 16)
        shrink_scratch_vec(self.grid_defs, self.peak_grid_defs, 64)
        shrink_scratch_vec(self.grid_cursors, self.peak_grid_cursors, 32)
        shrink_scratch_vec(self.oof_list, self.peak_oof, 16)
