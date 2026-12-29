# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/uniform.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Uniform fixed-track CSS Grid cache and the O(dirty) dirty-cell tracking state machine (upstream store/uniform.rs).

Ported in full: `UniformDirtyState` (Rust enum with data, as a tag plus fields), `UniformDirtyEvent`,
`UniformGridSig`, `OverflowEdges` (`new`, `push_full`, `apply_incremental`), `UniformGridCache`
(`prevalidated`, `reset_prevalidated`, `heap_bytes`), `rect_bits`, `inspect_uniform_axis`,
`inspect_uniform_auto`, `is_uniform_grid_container`, `is_uniform_grid_child` and
`invalidate_uniform_grid_ancestor`.

Representation notes:
- Rust `Option<u32>` holder entries are `Int` with -1 for `None` (orders are u32, so -1 is free).
- Rust `Option<(usize, f32)>` results are `UniformAxis` (`ok` False stands for `None`).
- Rust `Option<&[u32]>` is `Optional[List[UInt32]]`.
- The `KeyMap` is `Dict[UInt64, UniformGridCache]`, keyed by slot id, as in store/tables.mojo.
"""
from std.memory import bitcast
from rune_layout.geom import Opt, Rc, rc_union, is_finite
from rune_layout.length import GridTrack, GridPlacementKind, TrackDef, TrackTag
from rune_layout.style import LayoutStyle
from rune_layout.types import AlignItems, AlignContent, BoxSizing, Direction, Display, GridAutoFlow, Position

comptime MAX_UNIFORM_GRID_DIRTY: Int = 64  # upstream `MAX_UNIFORM_GRID_DIRTY`
comptime _U32_MAX: UInt32 = 0xFFFFFFFF


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _sat_add(a: UInt32, b: UInt32) -> UInt32:
    var s = a + b
    return s if s >= a else _U32_MAX


def _sat_sub(a: UInt32, b: UInt32) -> UInt32:
    return a - b if a > b else UInt32(0)


def _align_items_eq(a: AlignItems, b: AlignItems) -> Bool:
    return a.keyword == b.keyword and a.safety == b.safety


def _align_content_eq(a: AlignContent, b: AlignContent) -> Bool:
    return a.keyword == b.keyword and a.safety == b.safety


def _bits4_eq(a: List[UInt32], b: List[UInt32]) -> Bool:
    for i in range(4):
        if a[i] != b[i]:
            return False
    return True


def _edge_of(r: Rc, e: Int) -> Float32:
    """Edge `e` in upstream order: 0 left, 1 top, 2 right, 3 bottom."""
    if e == 0:
        return r.left
    if e == 1:
        return r.top
    if e == 2:
        return r.right
    return r.bottom


enum UniformDirtyTag(Copyable, ImplicitlyCopyable):
    """Variant tag of upstream `UniformDirtyState`."""

    case Clean
    case Dirty
    case Prevalidated
    case Overflow


@fieldwise_init
struct UniformDirtyEvent(Copyable, ImplicitlyCopyable):
    """Upstream `UniformDirtyEvent`: `MarkChild(idx)` or `Overflow`."""

    var is_overflow: Bool
    var ordinal: UInt32

    @staticmethod
    def mark_child(idx: UInt32) -> UniformDirtyEvent:
        return UniformDirtyEvent(False, idx)

    @staticmethod
    def overflow() -> UniformDirtyEvent:
        return UniformDirtyEvent(True, UInt32(0))


struct UniformDirtyState(Copyable):
    """Explicit state machine tracking which direct child ordinals dirtied since the last full solve.

    Fields `len`, `validated`, `mask` and `indices` are meaningful only when `tag == Dirty`. `Prevalidated`
    means all direct children passed uniform validation (during `ComputeSize`), so a later `PerformLayout`
    may skip re-scanning them but must still run a full uniform pass, because the cached layout outputs
    are not populated. Upstream `Default` is `Clean`.
    """

    var tag: UniformDirtyTag
    var len: Int
    var validated: Bool
    var mask: UInt64
    var indices: List[UInt32]

    def __init__(out self):
        self.tag = UniformDirtyTag.Clean
        self.len = 0
        self.validated = False
        self.mask = 0
        self.indices = List[UInt32](length=MAX_UNIFORM_GRID_DIRTY, fill=UInt32(0))

    @staticmethod
    def prevalidated_state() -> UniformDirtyState:
        var s = UniformDirtyState()
        s.tag = UniformDirtyTag.Prevalidated
        return s^

    def step(mut self, event: UniformDirtyEvent):
        if event.is_overflow:
            self.tag = UniformDirtyTag.Overflow
            return
        var idx = event.ordinal
        if self.tag == UniformDirtyTag.Overflow:
            return
        # A `Prevalidated` entry carries no cached `PerformLayout` output, so any dirty child must
        # drop to `Overflow` rather than entering `Dirty` incremental mode.
        if self.tag == UniformDirtyTag.Prevalidated:
            self.tag = UniformDirtyTag.Overflow
            return
        if self.tag == UniformDirtyTag.Clean:
            self.tag = UniformDirtyTag.Dirty
            self.len = 1
            self.validated = False
            self.mask = UInt64(1) << UInt64(idx & UInt32(63))
            self.indices = List[UInt32](length=MAX_UNIFORM_GRID_DIRTY, fill=UInt32(0))
            self.indices[0] = idx
            return
        # Dirty. Clear `validated` before deduplicating: the same ordinal may be re-dirtied across
        # commits after changing to a non-uniform style.
        self.validated = False
        var n = self.len
        var bit = UInt64(1) << UInt64(idx & UInt32(63))
        if (self.mask & bit) != 0:
            for i in range(n):
                if self.indices[i] == idx:
                    return
        if n >= MAX_UNIFORM_GRID_DIRTY:
            self.tag = UniformDirtyTag.Overflow
        else:
            self.mask = self.mask | bit
            self.indices[n] = idx
            self.len = n + 1

    def dirty_slice(self) -> Optional[List[UInt32]]:
        """Dirty ordinals: an empty list when `Clean`, `None` when `Prevalidated` or `Overflow`."""
        if self.tag == UniformDirtyTag.Clean:
            return Optional[List[UInt32]](List[UInt32]())
        if self.tag == UniformDirtyTag.Dirty:
            var out = List[UInt32](capacity=self.len)
            for i in range(self.len):
                out.append(self.indices[i])
            return Optional[List[UInt32]](out^)
        return None

    def is_prevalidated(self) -> Bool:
        return self.tag == UniformDirtyTag.Prevalidated

    def all_children_validated(self) -> Bool:
        if self.tag == UniformDirtyTag.Clean or self.tag == UniformDirtyTag.Prevalidated:
            return True
        return self.tag == UniformDirtyTag.Dirty and self.validated

    def mark_validated(mut self):
        if self.tag == UniformDirtyTag.Clean or self.tag == UniformDirtyTag.Prevalidated:
            return
        if self.tag == UniformDirtyTag.Dirty:
            self.validated = True
            return
        self.tag = UniformDirtyTag.Prevalidated

    def __eq__(self, other: Self) -> Bool:
        """Derived `PartialEq`: non-`Dirty` variants compare by tag; `Dirty` compares every field."""
        if not (self.tag == other.tag):
            return False
        if self.tag != UniformDirtyTag.Dirty:
            return True
        if self.len != other.len or self.validated != other.validated or self.mask != other.mask:
            return False
        for i in range(MAX_UNIFORM_GRID_DIRTY):
            if self.indices[i] != other.indices[i]:
                return False
        return True


@fieldwise_init
struct UniformGridSig(Copyable):
    """Container signature validating whether a cached uniform grid layout can be incrementally updated."""

    var child_count: Int
    var cols: UInt32
    var rows: UInt32
    var col_w_bits: UInt32
    var row_h_bits: UInt32
    var gap_w_bits: UInt32
    var gap_h_bits: UInt32
    var pad_bits: List[UInt32]
    var border_bits: List[UInt32]
    var outer_w_bits: UInt32
    var outer_h_bits: UInt32
    var align_items: AlignItems
    var justify_items: AlignItems
    var align_content: AlignContent
    var justify_content: AlignContent
    var flow: GridAutoFlow

    def __eq__(self, other: Self) -> Bool:
        return (
            self.child_count == other.child_count
            and self.cols == other.cols
            and self.rows == other.rows
            and self.col_w_bits == other.col_w_bits
            and self.row_h_bits == other.row_h_bits
            and self.gap_w_bits == other.gap_w_bits
            and self.gap_h_bits == other.gap_h_bits
            and _bits4_eq(self.pad_bits, other.pad_bits)
            and _bits4_eq(self.border_bits, other.border_bits)
            and self.outer_w_bits == other.outer_w_bits
            and self.outer_h_bits == other.outer_h_bits
            and _align_items_eq(self.align_items, other.align_items)
            and _align_items_eq(self.justify_items, other.justify_items)
            and _align_content_eq(self.align_content, other.align_content)
            and _align_content_eq(self.justify_content, other.justify_content)
            and self.flow == other.flow
        )


@fieldwise_init
struct OverflowEdges(Copyable):
    """Tracks extreme scrollable overflow edges with holder multiplicity, so incremental uniform-grid
    updates can detect when a dirty cell shrinks an active boundary and request a full rescan."""

    var rect: Rc
    var count: List[UInt32]
    var holder: List[Int]  # -1 stands for upstream `None`
    var finite: Bool

    @staticmethod
    def new() -> OverflowEdges:
        return OverflowEdges(
            Rc(0.0, 0.0, 0.0, 0.0),
            List[UInt32](length=4, fill=_U32_MAX),
            List[Int](length=4, fill=-1),
            True,
        )

    def _edge_value(self, e: Int) -> Float32:
        return _edge_of(self.rect, e)

    def _set_edge_value(mut self, e: Int, v: Float32):
        if e == 0:
            self.rect.left = v
        elif e == 1:
            self.rect.top = v
        elif e == 2:
            self.rect.right = v
        else:
            self.rect.bottom = v

    def _record_edge(mut self, e: Int, order: UInt32, val: Float32, is_min: Bool):
        var cur = self._edge_value(e)
        if (is_min and val < cur) or ((not is_min) and val > cur):
            self._set_edge_value(e, val)
            self.count[e] = 1
            self.holder[e] = Int(order)
        elif _bits(val) == _bits(cur) and self.count[e] != _U32_MAX:
            self.count[e] = _sat_add(self.count[e], 1)
            if self.holder[e] < 0:
                self.holder[e] = Int(order)

    def push_full(mut self, order: UInt32, contrib: Rc):
        if not (
            is_finite(contrib.left) and is_finite(contrib.top) and is_finite(contrib.right) and is_finite(contrib.bottom)
        ):
            self.rect = rc_union(self.rect, contrib)
            self.finite = False
            return
        self._record_edge(0, order, contrib.left, True)
        self._record_edge(1, order, contrib.top, True)
        self._record_edge(2, order, contrib.right, False)
        self._record_edge(3, order, contrib.bottom, False)

    def apply_incremental(mut self, dirty: List[Tuple[UInt32, Rc]]) -> Bool:
        """Applies deduplicated `(order, contrib)` updates. Returns `False` if any boundary cannot be
        proven non-shrinking (or became non-finite), signalling the caller to run a full scan."""
        if len(dirty) == 0:
            return True
        var nxt = self.copy()
        for e in range(4):
            var is_min = e < 2
            var cur = nxt._edge_value(e)
            var cur_bits = _bits(cur)
            var best_val: Float32 = 0.0
            var best_count: UInt32 = 0
            var best_first: UInt32 = 0
            var misses: UInt32 = 0
            var dirty_match_set = False
            var dirty_match: UInt32 = 0
            var holder_hit = False
            var holder_touched = False
            for i in range(len(dirty)):
                var ord = dirty[i][0]
                var val = _edge_of(dirty[i][1], e)
                if not is_finite(val):
                    return False
                if nxt.holder[e] == Int(ord):
                    holder_touched = True
                    if _bits(val) == cur_bits:
                        holder_hit = True
                if (is_min and val < cur) or ((not is_min) and val > cur):
                    if best_count == 0 or (is_min and val < best_val) or ((not is_min) and val > best_val):
                        best_val = val
                        best_count = 1
                        best_first = ord
                    elif _bits(val) == _bits(best_val):
                        best_count = _sat_add(best_count, 1)
                elif _bits(val) == cur_bits:
                    if not dirty_match_set:
                        dirty_match_set = True
                        dirty_match = ord
                else:
                    misses = _sat_add(misses, 1)
            if best_count > 0:
                nxt._set_edge_value(e, best_val)
                nxt.count[e] = best_count
                nxt.holder[e] = Int(best_first)
            elif nxt.count[e] == _U32_MAX:
                pass  # Pinned at +0.0 by Rect::ZERO.
            elif nxt.holder[e] >= 0 and ((not holder_touched) or holder_hit):
                var c = _sat_sub(nxt.count[e], misses)
                nxt.count[e] = c if c > 1 else UInt32(1)
            elif dirty_match_set:
                var c = _sat_sub(nxt.count[e], misses)
                nxt.count[e] = c if c > 1 else UInt32(1)
                nxt.holder[e] = Int(dirty_match)
            else:
                var rem = _sat_sub(nxt.count[e], misses)
                if rem == 0:
                    return False
                nxt.count[e] = rem
                nxt.holder[e] = -1
        self = nxt^
        return True

    def __eq__(self, other: Self) -> Bool:
        for e in range(4):
            if _bits(_edge_of(self.rect, e)) != _bits(_edge_of(other.rect, e)):
                return False
            if self.count[e] != other.count[e] or self.holder[e] != other.holder[e]:
                return False
        return self.finite == other.finite


@fieldwise_init
struct UniformGridCache(Copyable):
    """Cached layout state for a uniform fixed-track CSS Grid container."""

    var sig: UniformGridSig
    var col_origin: Float32
    var row_origin: Float32
    var col_step: Float32
    var row_step: Float32
    var first_baseline: Opt
    var overflow: OverflowEdges
    var is_scroll_container: Bool
    var dirty: UniformDirtyState

    @staticmethod
    def prevalidated(sig: UniformGridSig) -> UniformGridCache:
        """Child-proof-only entry from `ComputeSize`, with `overflow.finite = False` so it can never be
        mistaken for a cached `PerformLayout` result."""
        var overflow = OverflowEdges.new()
        overflow.finite = False
        return UniformGridCache(
            sig^,
            0.0,
            0.0,
            0.0,
            0.0,
            Opt.none(),
            overflow^,
            False,
            UniformDirtyState.prevalidated_state(),
        )

    def reset_prevalidated(mut self, sig: UniformGridSig):
        """Replaces an invalidated entry with a `ComputeSize` child-proof-only marker."""
        self.sig = sig
        self.overflow.finite = False
        self.dirty = UniformDirtyState.prevalidated_state()

    def heap_bytes(self) -> Int:
        return 0


def rect_bits(r: Rc) -> List[UInt32]:
    """Bit patterns of a rect in upstream order: left, right, top, bottom."""
    var out = List[UInt32](length=4, fill=UInt32(0))
    out[0] = _bits(r.left)
    out[1] = _bits(r.right)
    out[2] = _bits(r.top)
    out[3] = _bits(r.bottom)
    return out^


struct UniformAxis(Copyable, ImplicitlyCopyable):
    """Result of an axis or auto-track inspection.

    `ok` False: upstream `None` (must bail out). `ok` True and `uniform` False: upstream `Some(None)`
    (absent or empty; may fall back to uniform `auto_rows`/`auto_cols`). `ok` and `uniform` True:
    upstream `Some(Some((count, px)))`."""

    var ok: Bool
    var uniform: Bool
    var count: Int
    var px: Float32

    def __init__(out self, ok: Bool, uniform: Bool, count: Int, px: Float32):
        self.ok = ok
        self.uniform = uniform
        self.count = count
        self.px = px


def _fixed_length(t: GridTrack) -> Opt:
    """Upstream `GridTrack::fixed_length`."""
    if (
        t.min_tag == TrackTag.Fixed
        and t.max_tag == TrackTag.Fixed
        and is_finite(t.min_val)
        and is_finite(t.max_val)
        and t.min_val >= 0.0
        and t.max_val == t.min_val
    ):
        return Opt.of(t.min_val)
    return Opt.none()


def _inspect_tracks(tracks: List[GridTrack]) -> UniformAxis:
    if len(tracks) == 0:
        return UniformAxis(True, False, 0, 0.0)
    var first = _fixed_length(tracks[0])
    if not first.s:
        return UniformAxis(False, False, 0, 0.0)
    for i in range(1, len(tracks)):
        var f = _fixed_length(tracks[i])
        if not (f.s and f.v == first.v):
            return UniformAxis(False, False, 0, 0.0)
    return UniformAxis(True, True, len(tracks), first.v)


def inspect_uniform_axis(has_def: Bool, def_: TrackDef) -> UniformAxis:
    """Inspects an explicit grid axis template. `has_def` False means the template is absent (`None`)."""
    if not has_def:
        return UniformAxis(True, False, 0, 0.0)
    match def_:
        case TrackDef.Explicit(tracks):
            return _inspect_tracks(tracks)
        case TrackDef.AutoRepeat(_):
            return UniformAxis(False, False, 0, 0.0)


def inspect_uniform_auto(auto: List[GridTrack]) -> UniformAxis:
    """Inspects the implicit `auto_rows` / `auto_cols` tracks. `count` is `len(auto)` when uniform."""
    return _inspect_tracks(auto)


def is_uniform_grid_container(style: LayoutStyle) -> Bool:
    return (
        style.display() == Display.Grid
        and style.direction() == Direction.Ltr
        and style.box_sizing() == BoxSizing.BorderBox
        and (not style.aspect_ratio().s)
        and style.scrollbar_width() == 0.0
        and (not style.grid_auto_flow().is_dense())
    )


def is_uniform_grid_child(style: LayoutStyle) -> Bool:
    var pos = style.position()
    return (
        style.display() != Display.None_
        and (not pos.is_out_of_flow())
        and (pos == Position.Static or pos == Position.Relative)
        and style.order() == 0
        and (not style.aspect_ratio().s)
        and style.grid_row.start.kind == GridPlacementKind.Auto
        and style.grid_row.end.kind == GridPlacementKind.Auto
        and style.grid_column.start.kind == GridPlacementKind.Auto
        and style.grid_column.end.kind == GridPlacementKind.Auto
    )


def invalidate_uniform_grid_ancestor(mut uniform_grids: Dict[UInt64, UniformGridCache], slot: UInt32, is_oof: Bool) raises:
    """Drops the entry for an out-of-flow ancestor, or steps an in-flow ancestor's dirty state to `Overflow`."""
    var key = UInt64(slot)
    if key not in uniform_grids:
        return
    if is_oof:
        _ = uniform_grids.pop(key)
    else:
        var ug = uniform_grids[key].copy()
        ug.dirty.step(UniformDirtyEvent.overflow())
        uniform_grids[key] = ug^
