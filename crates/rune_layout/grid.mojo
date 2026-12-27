# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/grid/{auto_place,track,place,measure}.rs, scratch/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Grid building blocks that do not recurse into the solver: track/item state, `repeat()` expansion,
sparse/dense auto-placement over an occupancy bitmap, track alignment, and the §11.7 fr / maximize helpers.

Upstream keeps these in shared scratch arenas addressed by `(base, end)` ranges; here each grid pass owns
plain `List`s, which keeps nested grids reentrant under recursion. The "axis" parameter is a `Bool`:
`True` is the inline (column) axis, `False` the block (row) axis.
"""
from std.math import floor, ceil, inf
from rune_layout.geom import Opt, Size, Rect, Line, Point, Sz, OSz, Rc, AvailableSpace, fopt, fnn, fz, is_finite
from rune_layout.length import (
    Len,
    LenSize,
    LenRect,
    GridTrack,
    TrackTag,
    GridPlacement,
    GridPlacementKind,
    TrackDef,
    AutoRepeatMode,
    MAX_GRID_TRACKS,
)
from rune_layout.types import (
    Display,
    Overflow,
    Contain,
    BoxSizing,
    Position,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
    GridAutoFlow,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.helpers import apply_alignment_fallback, compute_alignment_offset
from rune_layout.aspect import resolve_grid_child_sizing

comptime UNPLACED = 65535
comptime INF: Float32 = inf[DType.float32]()


def _cl(v: Int, lo: Int, hi: Int) -> Int:
    return max(min(v, hi), lo)


# ------------------------------------------------------------------------------ state
@fieldwise_init
struct GridTrackState(Copyable, ImplicitlyCopyable):
    """Resolved grid track entry (gutter at even indices, content track at odd indices)."""

    var min: Len
    var max: Len
    var base_size: Float32
    var growth_limit: Float32
    var planned_increase: Float32
    var incurred_increase: Float32
    var infinitely_growable: Bool
    var is_gutter: Bool
    var is_collapsed: Bool
    var offset: Float32

    @staticmethod
    def gutter(size: Len) -> GridTrackState:
        return GridTrackState(size, size, 0.0, 0.0, 0.0, 0.0, False, True, False, 0.0)

    @staticmethod
    def track(min: Len, max: Len) -> GridTrackState:
        return GridTrackState(min, max, 0.0, INF, 0.0, 0.0, False, False, False, 0.0)

    def is_flexible(self) -> Bool:
        return self.max.is_fr()

    def flex_factor(self) -> Float32:
        if self.max.is_fr():
            return max(self.max.value, 0.0)
        return 0.0

    def has_intrinsic_min(self) -> Bool:
        return (not self.is_gutter) and self.min.is_intrinsic()

    def has_intrinsic_max(self) -> Bool:
        return (not self.is_gutter) and self.max.is_intrinsic()

    def has_intrinsic(self) -> Bool:
        return self.has_intrinsic_min() or self.has_intrinsic_max()

    def fit_content_limit(self, axis_inner: Opt) -> Opt:
        if self.max.tag == 5:  # FIT_CONTENT_PX_TAG
            return Opt.of(max(self.max.value, 0.0))
        if self.max.tag == 6:  # FIT_CONTENT_PERCENT_TAG
            if axis_inner.s:
                return Opt.of(max(self.max.value * axis_inner.v, 0.0))
            return Opt.none()
        return Opt.none()


@fieldwise_init
struct GridItemState(Copyable, ImplicitlyCopyable):
    """Placed CSS Grid item (supports arbitrary multi-spans)."""

    var slot: SlotId
    var order: Int
    var css_order: Int32
    var col_start: Int
    var col_end: Int
    var row_start: Int
    var row_end: Int
    var row_place: Line[GridPlacement]
    var col_place: Line[GridPlacement]
    var size: LenSize
    var min_size: LenSize
    var max_size: LenSize
    var aspect_ratio: Opt
    var padding: LenRect
    var border: LenRect
    var margin: LenRect
    var ov_x: Overflow
    var ov_y: Overflow
    var contain: Contain
    var scrollbar_width: Float32
    var box_sizing: BoxSizing
    var position: Position
    var justify_self: AlignItems
    var align_self: AlignItems
    var min_content_cache: OSz
    var max_content_cache: OSz
    var minimum_cache: OSz
    var cache_other_size: OSz
    var baseline: Opt
    var y_position: Float32

    def col_span(self) -> Int:
        return max(self.col_end - self.col_start, 1)

    def row_span(self) -> Int:
        return max(self.row_end - self.row_start, 1)

    def span_on(self, inl: Bool) -> Int:
        return self.col_span() if inl else self.row_span()

    def cell_range(self, inl: Bool) -> Tuple[Int, Int]:
        if inl:
            return (self.col_start, self.col_end)
        return (self.row_start, self.row_end)

    def overflow_on(self, inl: Bool) -> Overflow:
        return self.ov_x if inl else self.ov_y

    def invalidate_axis_cache(mut self, inl: Bool, other_size: Opt):
        var cur = osz_get(self.cache_other_size, inl)
        var same = (cur.s == other_size.s) and ((not cur.s) or cur.v == other_size.v)
        if not same:
            osz_set(self.cache_other_size, inl, other_size)
            osz_set(self.min_content_cache, inl, Opt.none())
            osz_set(self.max_content_cache, inl, Opt.none())
            osz_set(self.minimum_cache, inl, Opt.none())


def osz_get(s: OSz, inl: Bool) -> Opt:
    return s.width if inl else s.height


def osz_set(mut s: OSz, inl: Bool, v: Opt):
    if inl:
        s.width = v
    else:
        s.height = v


def sz_get(s: Sz, inl: Bool) -> Float32:
    return s.width if inl else s.height


def len_get(s: LenSize, inl: Bool) -> Len:
    return s.width if inl else s.height


def osz_from_axes(inl: Bool, main: Opt, other: Opt) -> OSz:
    if inl:
        return OSz(main, other)
    return OSz(other, main)


# ------------------------------------------------------------------------------ expansion
struct ExpTracks(Copyable):
    """Borrowed-or-repeated explicit track sequence for one axis: `kind` 0 empty, 1 list, 2 repeat."""

    var kind: Int
    var tracks: List[GridTrack]
    var track: GridTrack
    var count: Int

    def __init__(out self):
        self.kind = 0
        self.tracks = List[GridTrack]()
        self.track = GridTrack.auto()
        self.count = 0

    @staticmethod
    def repeated(track: GridTrack, count: Int) -> ExpTracks:
        var e = ExpTracks()
        e.kind = 2
        e.track = track
        e.count = count
        return e^

    def len(self) -> Int:
        if self.kind == 0:
            return 0
        if self.kind == 1:
            return len(self.tracks)
        return self.count

    def get(self, i: Int) -> GridTrack:
        if self.kind == 1:
            return self.tracks[i]
        return self.track

    def truncate(mut self, max_len: Int):
        if self.kind == 1:
            if len(self.tracks) > max_len:
                var t = List[GridTrack]()
                for i in range(max_len):
                    t.append(self.tracks[i])
                self.tracks = t^
        elif self.kind == 2:
            self.count = min(self.count, max_len)


def expand_axis(
    has_def: Bool, def_: TrackDef, inner_size: Opt, min_inner: Opt, max_inner: Opt, gap: Float32
) -> Tuple[ExpTracks, Bool]:
    """Expands a `TrackDef` into explicit tracks, computing the repeat count for `auto-fit` / `auto-fill`."""
    var out = ExpTracks()
    if not has_def:
        return (out^, False)
    match def_:
        case TrackDef.Explicit(tracks):
            var n = min(len(tracks), MAX_GRID_TRACKS)
            out.kind = 1
            for i in range(n):
                out.tracks.append(tracks[i])
            return (out^, False)
        case TrackDef.AutoRepeat(a):
            var track_min = a.min_px if (is_finite(a.min_px) and a.min_px > 0.0) else Float32(0.0)
            var count_min = max(track_min, 1.0)
            var stride = max(count_min + max(gap, 0.0), 1.0)
            var count = 1
            var avail = inner_size.or_(max_inner)
            if avail.s:
                if is_finite(avail.v):
                    var q = floor((avail.v + max(gap, 0.0)) / stride)
                    count = Int(min(max(q, 1.0), 1.0e9))
                else:
                    count = 1
            elif min_inner.s:
                if is_finite(min_inner.v):
                    var q = ceil((min_inner.v + max(gap, 0.0)) / stride)
                    count = Int(min(max(q, 1.0), 1.0e9))
                else:
                    count = 1
            out.kind = 2
            out.track = GridTrack.from_min_share(track_min, a.share)
            out.count = min(count, MAX_GRID_TRACKS)
            return (out^, a.mode == AutoRepeatMode.AutoFit)


# ------------------------------------------------------------------------------ definite placement
def _clamp_signed_interval(s0: Int, e0: Int) -> Tuple[Int, Int]:
    var e = _cl(e0, -MAX_GRID_TRACKS + 1, MAX_GRID_TRACKS)
    var s = _cl(s0, -MAX_GRID_TRACKS, e - 1)
    return (s, e)


def _clamp_cell_range(s: Int, e: Int, min_line: Int) -> Tuple[Int, Int]:
    var raw_start = s - min_line
    var raw_end = e - min_line
    var end = _cl(raw_end, 1, MAX_GRID_TRACKS)
    var start = _cl(raw_start, 0, end - 1)
    return (start, end)


def _resolve_line(v: Int, explicit_count: Int) -> Int:
    if v > 0:
        return v - 1
    if v < 0:
        return explicit_count + 1 + v
    return 0


@fieldwise_init
struct AxisDef(Copyable, ImplicitlyCopyable):
    var has: Bool
    var s: Int
    var e: Int


def resolve_definite_axis(p: Line[GridPlacement], explicit_count0: Int) -> AxisDef:
    """Resolves a CSS Grid line placement against `explicit_count` explicit tracks (None when auto-placed)."""
    var explicit_count = _cl(explicit_count0, 0, MAX_GRID_TRACKS)
    var none = AxisDef(False, 0, 0)
    var a = p.start
    var b = p.end
    var s: Int
    var e: Int
    if a.kind == GridPlacementKind.Line and b.kind == GridPlacementKind.Line:
        var s0 = _resolve_line(Int(a.value), explicit_count)
        var e0 = _resolve_line(Int(b.value), explicit_count)
        if s0 == e0:
            s = s0
            e = s0 + 1
        elif s0 < e0:
            s = s0
            e = e0
        else:
            s = e0
            e = s0
    elif a.kind == GridPlacementKind.Line and b.kind == GridPlacementKind.Span:
        s = _resolve_line(Int(a.value), explicit_count)
        e = s + _cl(Int(b.value), 1, MAX_GRID_TRACKS)
    elif a.kind == GridPlacementKind.Span and b.kind == GridPlacementKind.Line:
        e = _resolve_line(Int(b.value), explicit_count)
        s = e - _cl(Int(a.value), 1, MAX_GRID_TRACKS)
    elif a.kind == GridPlacementKind.Line and b.kind == GridPlacementKind.Auto:
        s = _resolve_line(Int(a.value), explicit_count)
        e = s + 1
    elif a.kind == GridPlacementKind.Auto and b.kind == GridPlacementKind.Line:
        e = _resolve_line(Int(b.value), explicit_count)
        s = e - 1
    else:
        return none
    var r = _clamp_signed_interval(s, e)
    return AxisDef(True, r[0], r[1])


def span_of(p: Line[GridPlacement]) -> Int:
    if p.start.kind == GridPlacementKind.Span:
        return _cl(Int(p.start.value), 1, MAX_GRID_TRACKS)
    if p.end.kind == GridPlacementKind.Span:
        return _cl(Int(p.end.value), 1, MAX_GRID_TRACKS)
    return 1


# ------------------------------------------------------------------------------ occupancy
struct Occupancy(Movable):
    """Dynamic 2D occupancy grid (`primary` = row when row-flow, col when col-flow); flat byte per cell."""

    var bits: List[UInt8]
    var stride: Int
    var rows: Int

    def __init__(out self, cols: Int, rows: Int):
        self.stride = _cl(cols, 1, MAX_GRID_TRACKS)
        self.rows = min(rows, MAX_GRID_TRACKS)
        self.bits = List[UInt8]()
        for _ in range(self.stride * self.rows):
            self.bits.append(0)

    def ensure(mut self, need_cols0: Int, need_rows0: Int):
        var need_cols = min(need_cols0, MAX_GRID_TRACKS)
        var need_rows = min(need_rows0, MAX_GRID_TRACKS)
        if need_cols > self.stride:
            var old_stride = self.stride
            var old_rows = self.rows
            var new_stride = min(max(need_cols, old_stride * 2), MAX_GRID_TRACKS)
            var new_rows = max(old_rows, need_rows)
            var nb = List[UInt8]()
            for _ in range(new_stride * new_rows):
                nb.append(0)
            for r in range(old_rows):
                for c in range(old_stride):
                    nb[r * new_stride + c] = self.bits[r * old_stride + c]
            self.bits = nb^
            self.stride = new_stride
            self.rows = new_rows
        elif need_rows > self.rows:
            self.rows = need_rows
            for _ in range(self.stride * self.rows - len(self.bits)):
                self.bits.append(0)

    def is_free(self, c0: Int, c1: Int, r0: Int, r1: Int) -> Bool:
        var c_end = min(c1, self.stride)
        var r_end = min(r1, self.rows)
        if c0 >= c_end or r0 >= r_end:
            return True
        for r in range(r0, r_end):
            var base = r * self.stride
            for c in range(c0, c_end):
                if self.bits[base + c] != 0:
                    return False
        return True

    def mark(mut self, c0: Int, c1: Int, r0: Int, r1: Int):
        if c0 >= c1 or r0 >= r1:
            return
        self.ensure(c1, r1)
        var c_end = min(c1, self.stride)
        var r_end = min(r1, self.rows)
        if c0 < c_end:
            for r in range(r0, r_end):
                for c in range(c0, c_end):
                    self.bits[r * self.stride + c] = 1

    def next_free_in_row(self, r: Int, start_c: Int, limit_c: Int) -> Int:
        """Smallest free column in `start_c..limit_c` for row `r` (or `limit_c` if all are occupied)."""
        if start_c >= limit_c or r >= self.rows or start_c >= self.stride:
            return min(start_c, limit_c)
        var base = r * self.stride
        var end = base + min(limit_c, self.stride)
        var i = base + start_c
        while i < end:
            if self.bits[i] == 0:
                return i - base
            i += 1
        return end - base

    def find_free_col(self, c0: Int, max_c: Int, sp_c: Int, r0: Int, r1: Int) -> Int:
        var c = c0
        while c < max_c:
            c = self.next_free_in_row(r0, c, max_c)
            if c >= max_c or (sp_c == 1 and r1 == r0 + 1) or self.is_free(c, c + sp_c, r0, r1):
                break
            c += 1
        return c

    def is_row_full(self, r: Int, limit_c: Int) -> Bool:
        if limit_c == 0:
            return True
        if r < self.rows and limit_c <= self.stride:
            for c in range(limit_c):
                if self.bits[r * self.stride + c] == 0:
                    return False
            return True
        return False

    def advance_col_free(self, mut cf: List[Int], c_lo: Int, c_hi: Int, r_lo: Int, r_hi: Int):
        """Advances `col_first_free` after marking; skips `r0 > col_first_free[c]` so interior holes stay reachable."""
        var c0 = c_lo
        var c_end = min(c_hi, self.stride)
        var r0 = r_lo
        var r_end = min(r_hi, self.rows)
        if c0 >= c_end or r0 >= r_end:
            return
        if r0 == 0 and len(cf) < c_end:
            for _ in range(c_end - len(cf)):
                cf.append(0)
        for c in range(c0, min(c_end, len(cf))):
            if r0 > cf[c]:
                continue
            var r = max(cf[c], r_end)
            while r < self.rows and self.bits[r * self.stride + c] != 0:
                r += 1
            cf[c] = r

    def sync_open(
        self, mut cur: Int, mut lim: Int, target: Int, span_lo: Int, span_hi: Int, use_cf: Bool, cf: List[Int]
    ):
        if target > lim:
            cur = 0
            lim = target
        var pos = cur
        if not (pos >= span_lo and pos < span_hi):
            return
        var cap = self.stride if use_cf else self.rows
        while cur < cap:
            var full: Bool
            if use_cf:
                full = (cf[cur] if cur < len(cf) else 0) >= lim
            else:
                full = self.is_row_full(cur, lim)
            if not full:
                break
            cur += 1


# ------------------------------------------------------------------------------ placement
@fieldwise_init
struct PlacedGrid(Movable):
    var items: List[GridItemState]
    var cols: List[GridTrackState]
    var rows: List[GridTrackState]
    var col_neg_implicit: Int
    var col_explicit: Int
    var col_count: Int
    var row_neg_implicit: Int
    var row_explicit: Int
    var row_count: Int


def _col_floor(col_free: List[Int], c0: Int, c1: Int) -> Int:
    var m = 0
    var hi = min(c1, len(col_free))
    var i = c0
    while i < hi:
        m = max(m, col_free[i])
        i += 1
    return m


def _set_locked(mut cursors: List[Int], idx: Int, val: Int):
    while len(cursors) <= idx:
        cursors.append(0)
    cursors[idx] = val


def _place_item(
    mut occ: Occupancy,
    mut cursors: List[Int],
    dense: Bool,
    mut item: GridItemState,
    mut tot_c: Int,
    mut tot_r: Int,
    c0: Int,
    c1: Int,
    r0: Int,
    r1: Int,
):
    occ.mark(c0, c1, r0, r1)
    if dense:
        occ.advance_col_free(cursors, c0, c1, r0, r1)
    item.col_start = c0
    item.col_end = c1
    item.row_start = r0
    item.row_end = r1
    tot_c = max(tot_c, c1)
    tot_r = max(tot_r, r1)


def _push_track_vec(
    mut dst: List[GridTrackState],
    total: Int,
    neg: Int,
    explicit: ExpTracks,
    auto_tracks: List[GridTrack],
    gap: Len,
):
    dst.append(GridTrackState.gutter(Len.zero()))
    var auto_len = len(auto_tracks)
    var explicit_len = explicit.len()
    for i in range(total):
        var signed = i - neg
        var def_: GridTrack
        if signed >= 0 and signed < explicit_len:
            def_ = explicit.get(signed)
        elif auto_len > 0:
            var idx: Int
            if signed < 0:
                idx = ((signed % auto_len) + auto_len) % auto_len
            else:
                idx = (((signed - explicit_len) % auto_len) + auto_len) % auto_len
            def_ = auto_tracks[idx]
        else:
            def_ = GridTrack.auto()
        dst.append(GridTrackState.track(def_.min_raw(), def_.max_raw()))
        dst.append(GridTrackState.gutter(gap if i + 1 < total else Len.zero()))


@fieldwise_init
struct _Def(Copyable, ImplicitlyCopyable):
    var c: AxisDef
    var r: AxisDef


def _matches_fixed_track(track: GridTrack, length: Float32) -> Bool:
    return (
        track.min_tag == TrackTag.Fixed
        and track.max_tag == TrackTag.Fixed
        and track.min_val == length
        and track.max_val == length
    )


def _uniform_axis(explicit: ExpTracks, auto_tracks: List[GridTrack], total: Int) -> Bool:
    var explicit_count = explicit.len()
    if explicit_count == 0 and len(auto_tracks) == 0:
        return False
    var first = explicit.get(0) if explicit_count > 0 else auto_tracks[0]
    var length = first.min_val
    if not is_finite(length) or length < 0.0:
        return False
    for i in range(explicit_count):
        if not _matches_fixed_track(explicit.get(i), length):
            return False
    if total > explicit_count:
        if len(auto_tracks) == 0:
            return False
        for i in range(len(auto_tracks)):
            if not _matches_fixed_track(auto_tracks[i], length):
                return False
    return True


def _uniform_grid_placement(
    mut items: List[GridItemState],
    cols: ExpTracks,
    rows: ExpTracks,
    auto_cols: List[GridTrack],
    auto_rows: List[GridTrack],
    flow: GridAutoFlow,
) -> Tuple[Int, Int]:
    """Assigns cells directly when fixed tracks and unit auto placements give an unbroken sequence."""
    var count = len(items)
    var ncols = cols.len()
    var nrows = rows.len()
    var is_row = flow.is_row()
    var wrap = ncols if is_row else nrows
    if count == 0 or wrap == 0 or flow.is_dense():
        return (0, 0)
    var needed = (count - 1) // wrap + 1
    if needed > MAX_GRID_TRACKS:
        return (0, 0)
    if is_row:
        nrows = max(nrows, needed)
    else:
        ncols = max(ncols, needed)
    if not _uniform_axis(cols, auto_cols, ncols) or not _uniform_axis(rows, auto_rows, nrows):
        return (0, 0)
    for i in range(count):
        ref item = items[i]
        if (
            item.row_place.start.kind != GridPlacementKind.Auto
            or item.row_place.end.kind != GridPlacementKind.Auto
            or item.col_place.start.kind != GridPlacementKind.Auto
            or item.col_place.end.kind != GridPlacementKind.Auto
        ):
            return (0, 0)
    for i in range(count):
        var major = i // wrap
        var minor = i % wrap
        ref item = items[i]
        item.col_start = minor if is_row else major
        item.row_start = major if is_row else minor
        item.col_end = item.col_start + 1
        item.row_end = item.row_start + 1
    return (ncols, nrows)


def collect_and_place(
    store: LayoutStore,
    node: SlotId,
    var exp_cols: ExpTracks,
    var exp_rows: ExpTracks,
    auto_cols: List[GridTrack],
    auto_rows: List[GridTrack],
    flow: GridAutoFlow,
    col_gap: Len,
    row_gap: Len,
) -> PlacedGrid:
    """Collects in-flow grid items, runs CSS Grid §8.5 auto-placement, and emits alternating gutter/content tracks."""
    var c_start = Int(store.child_start[node.idx()])
    var count = Int(store.child_len[node.idx()])
    var align_items = store.styles[node.idx()].align_items()
    var justify_items = store.styles[node.idx()].justify_items()
    var items = List[GridItemState]()
    var any_order = False
    for order in range(count):
        var child = SlotId(store.curr_children[c_start + order])
        ref cs = store.styles[child.idx()]
        if cs.position().is_out_of_flow() or cs.display() == Display.None_:
            continue
        var sizing = resolve_grid_child_sizing(cs)
        var css_order = cs.order()
        if css_order != 0:
            any_order = True
        var js = cs.justify_self()
        var als = cs.align_self()
        var justify_self = js.v if js.s else justify_items
        var align_self = als.v if als.s else align_items
        items.append(
            GridItemState(
                child,
                order,
                css_order,
                UNPLACED,
                UNPLACED,
                UNPLACED,
                UNPLACED,
                cs.grid_row,
                cs.grid_column,
                sizing.size,
                sizing.min_size,
                sizing.max_size,
                sizing.aspect_ratio,
                cs.padding(),
                cs.border(),
                cs.margin(),
                cs.overflow_x,
                cs.overflow_y,
                cs.contain(),
                cs.scrollbar_width(),
                cs.box_sizing(),
                cs.position(),
                AlignItems(justify_self.keyword, justify_self.safety),
                AlignItems(align_self.keyword, align_self.safety),
                OSz(Opt.none(), Opt.none()),
                OSz(Opt.none(), Opt.none()),
                OSz(Opt.none(), Opt.none()),
                OSz(Opt.none(), Opt.none()),
                Opt.none(),
                0.0,
            )
        )
    if any_order:
        # stable insertion sort by (css_order, original index)
        for i in range(1, len(items)):
            var j = i
            while j > 0 and items[j - 1].css_order > items[j].css_order:
                var tmp = items[j - 1]
                items[j - 1] = items[j]
                items[j] = tmp
                j -= 1

    exp_cols.truncate(MAX_GRID_TRACKS)
    exp_rows.truncate(MAX_GRID_TRACKS)
    var n_exp_cols = exp_cols.len()
    var n_exp_rows = exp_rows.len()
    var uniform = _uniform_grid_placement(items, exp_cols, exp_rows, auto_cols, auto_rows, flow)
    if uniform[0] > 0:
        var cols = List[GridTrackState]()
        var rows = List[GridTrackState]()
        _push_track_vec(cols, uniform[0], 0, exp_cols, auto_cols, col_gap)
        _push_track_vec(rows, uniform[1], 0, exp_rows, auto_rows, row_gap)
        return PlacedGrid(items^, cols^, rows^, 0, n_exp_cols, uniform[0], 0, n_exp_rows, uniform[1])

    var min_c = 0
    var max_c = max(n_exp_cols, 0)
    var min_r = 0
    var max_r = max(n_exp_rows, 0)

    var defs = List[_Def]()
    var max_col_span = 1
    var max_row_span = 1
    for k in range(len(items)):
        var dc = resolve_definite_axis(items[k].col_place, n_exp_cols)
        var dr = resolve_definite_axis(items[k].row_place, n_exp_rows)
        if dc.has:
            min_c = min(min_c, dc.s)
            max_c = max(max_c, dc.e)
        else:
            max_col_span = max(max_col_span, span_of(items[k].col_place))
        if dr.has:
            min_r = min(min_r, dr.s)
            max_r = max(max_r, dr.e)
        else:
            max_row_span = max(max_row_span, span_of(items[k].row_place))
        defs.append(_Def(dc, dr))

    var neg_c = _cl(-min_c, 0, MAX_GRID_TRACKS)
    var neg_r = _cl(-min_r, 0, MAX_GRID_TRACKS)
    var span_c = _cl(max_c - min_c, 0, MAX_GRID_TRACKS)
    var span_r = _cl(max_r - min_r, 0, MAX_GRID_TRACKS)
    var tot_c = min(max(span_c, max_col_span if len(items) > 0 else 0), MAX_GRID_TRACKS)
    var tot_r = min(max(span_r, max_row_span if len(items) > 0 else 0), MAX_GRID_TRACKS)
    var is_row = flow.is_row()
    var is_dense = flow.is_dense()
    if len(items) > 0 and is_row and tot_c == 0:
        tot_c = 1
    if len(items) > 0 and (not is_row) and tot_r == 0:
        tot_r = 1

    var cursors = List[Int]()
    var occ = Occupancy(max(tot_c, 1), max(tot_r, 1))
    var no_cf = List[Int]()

    # Step 1: items with definite position on both axes.
    for k in range(len(items)):
        if defs[k].c.has and defs[k].r.has:
            var cr = _clamp_cell_range(defs[k].c.s, defs[k].c.e, min_c)
            var rr = _clamp_cell_range(defs[k].r.s, defs[k].r.e, min_r)
            _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, cr[0], cr[1], rr[0], rr[1])

    # Step 2: items locked to the primary axis (row in row-flow, col in col-flow).
    for k in range(len(items)):
        if items[k].col_start != UNPLACED:
            continue
        if is_row:
            if defs[k].r.has:
                var rr = _clamp_cell_range(defs[k].r.s, defs[k].r.e, min_r)
                var r0 = rr[0]
                var r1 = rr[1]
                var sp = span_of(items[k].col_place)
                var max_c_pos = MAX_GRID_TRACKS - sp
                var c0 = 0
                if not is_dense:
                    c0 = min(cursors[r0] if r0 < len(cursors) else 0, max_c_pos)
                var c = occ.find_free_col(c0, max_c_pos, sp, r0, r1)
                _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, c, c + sp, r0, r1)
                if not is_dense:
                    _set_locked(cursors, r0, c + sp)
        elif defs[k].c.has:
            var cr = _clamp_cell_range(defs[k].c.s, defs[k].c.e, min_c)
            var c0 = cr[0]
            var c1 = cr[1]
            var sp = span_of(items[k].row_place)
            var max_r_pos = MAX_GRID_TRACKS - sp
            var r0: Int
            if is_dense:
                r0 = _col_floor(cursors, c0, c1)
            else:
                r0 = cursors[c0] if c0 < len(cursors) else 0
            var r = min(r0, max_r_pos)
            while r < max_r_pos and not occ.is_free(c0, c1, r, r + sp):
                r += 1
            _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, c0, c1, r, r + sp)
            if not is_dense:
                _set_locked(cursors, c0, r + sp)

    # Step 3: remaining auto-placed items (and secondary-axis-locked items).
    var cur_r = 0
    var cur_c = 0
    var first_open_row = 0
    var row_limit = tot_c
    var first_open_col = 0
    var col_limit = tot_r
    if is_dense and is_row:
        occ.sync_open(first_open_row, row_limit, tot_c, 0, occ.rows, False, no_cf)
    elif is_dense:
        occ.sync_open(first_open_col, col_limit, tot_r, 0, occ.stride, True, cursors)
    for k in range(len(items)):
        if items[k].col_start != UNPLACED:
            continue
        var sp_c = span_of(items[k].col_place)
        var sp_r = span_of(items[k].row_place)
        if is_row:
            var minor_limit = min(max(tot_c, sp_c), MAX_GRID_TRACKS)
            var max_r_pos = MAX_GRID_TRACKS - sp_r
            if defs[k].c.has:
                var cr = _clamp_cell_range(defs[k].c.s, defs[k].c.e, min_c)
                var c0 = cr[0]
                var c1 = cr[1]
                if is_dense:
                    cur_r = _col_floor(cursors, c0, c1)
                elif c0 < cur_c:
                    cur_r = cur_r + 1
                cur_r = min(cur_r, max_r_pos)
                while cur_r < max_r_pos and not occ.is_free(c0, c1, cur_r, cur_r + sp_r):
                    cur_r += 1
                _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, c0, c1, cur_r, cur_r + sp_r)
                cur_c = c1
            else:
                if is_dense:
                    cur_r = first_open_row if minor_limit <= row_limit else 0
                    cur_c = 0
                var max_c_start = minor_limit - sp_c
                while True:
                    if cur_c > max_c_start:
                        cur_c = 0
                        cur_r = cur_r + 1
                    if cur_r > max_r_pos:
                        cur_r = max_r_pos
                        cur_c = 0
                        break
                    cur_c = occ.next_free_in_row(cur_r, cur_c, max_c_start + 1)
                    if cur_c > max_c_start:
                        continue
                    if (sp_c == 1 and sp_r == 1) or occ.is_free(cur_c, cur_c + sp_c, cur_r, cur_r + sp_r):
                        break
                    cur_c += 1
                _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, cur_c, cur_c + sp_c, cur_r, cur_r + sp_r)
                cur_c += sp_c
            if is_dense:
                occ.sync_open(first_open_row, row_limit, tot_c, cur_r, cur_r + sp_r, False, no_cf)
        else:
            var minor_limit = min(max(tot_r, sp_r), MAX_GRID_TRACKS)
            var max_c_pos = MAX_GRID_TRACKS - sp_c
            if defs[k].r.has:
                var rr = _clamp_cell_range(defs[k].r.s, defs[k].r.e, min_r)
                var r0 = rr[0]
                var r1 = rr[1]
                if is_dense:
                    cur_c = first_open_col if r1 <= col_limit else 0
                elif r0 < cur_r:
                    cur_c = cur_c + 1
                cur_c = occ.find_free_col(min(cur_c, max_c_pos), max_c_pos, sp_c, r0, r1)
                _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, cur_c, cur_c + sp_c, r0, r1)
                cur_r = r1
            else:
                if is_dense:
                    cur_r = 0
                    cur_c = first_open_col if minor_limit <= col_limit else 0
                var max_r_start = minor_limit - sp_r
                while True:
                    if cur_r > max_r_start:
                        cur_r = 0
                        cur_c = cur_c + 1
                    if cur_c > max_c_pos:
                        cur_c = max_c_pos
                        cur_r = 0
                        break
                    if is_dense and cur_r == 0:
                        cur_r = _col_floor(cursors, cur_c, cur_c + sp_c)
                        if cur_r > max_r_start:
                            continue
                    if (is_dense and sp_c == 1 and sp_r == 1) or occ.is_free(cur_c, cur_c + sp_c, cur_r, cur_r + sp_r):
                        break
                    cur_r += 1
                _place_item(occ, cursors, is_dense, items[k], tot_c, tot_r, cur_c, cur_c + sp_c, cur_r, cur_r + sp_r)
                cur_r += sp_r
            if is_dense:
                occ.sync_open(first_open_col, col_limit, tot_r, cur_c, cur_c + sp_c, True, cursors)

    var cols = List[GridTrackState]()
    var rows = List[GridTrackState]()
    _push_track_vec(cols, tot_c, neg_c, exp_cols, auto_cols, col_gap)
    _push_track_vec(rows, tot_r, neg_r, exp_rows, auto_rows, row_gap)
    return PlacedGrid(items^, cols^, rows^, neg_c, exp_cols.len(), tot_c, neg_r, exp_rows.len(), tot_r)


# ------------------------------------------------------------------------------ track helpers
def definite_value(raw: Len, parent: Opt) -> Opt:
    return raw.resolve_to_option(parent)


def definite_finite(raw: Len, parent: Opt) -> Opt:
    var v = definite_value(raw, parent)
    if v.s and is_finite(v.v):
        return Opt.of(max(v.v, 0.0))
    return Opt.none()


def finite_flex(t: GridTrackState) -> Float32:
    var f = t.flex_factor()
    if is_finite(f) and f > 0.0:
        return f
    return 0.0


def expansion_available_space(inl: Bool, inner: Opt, avail: AvailableSpace) -> AvailableSpace:
    """Maps expansion space so indefinite axes size to content, not definite parent space (§11.7-§11.8)."""
    if inner.s:
        return AvailableSpace.definite(inner.v)
    if inl and avail.is_min_content():
        return AvailableSpace.min_content()
    return AvailableSpace.max_content()


def item_spans_flex(tracks: List[GridTrackState], c0: Int, c1: Int) -> Bool:
    for c in range(c0, c1):
        ref t = tracks[2 * c + 1]
        if (not t.is_collapsed) and (not t.is_gutter) and t.is_flexible():
            return True
    return False


def min_behaves_as_auto(mn: Len, axis_inner: Opt) -> Bool:
    return mn.is_auto() or ((not axis_inner.s) and mn.uses_percentage())


def max_behaves_as_auto(mx: Len, axis_inner: Opt) -> Bool:
    return mx.is_auto() or ((not axis_inner.s) and mx.uses_percentage())


def definite_limit(t: GridTrackState, axis_inner: Opt, include_fit_content: Bool) -> Opt:
    var raw = definite_finite(t.max, axis_inner)
    if not raw.s and include_fit_content:
        var f = t.fit_content_limit(axis_inner)
        if f.s and is_finite(f.v):
            raw = f
    if not raw.s:
        return Opt.none()
    var lo = definite_finite(t.min, axis_inner)
    return Opt.of(max(raw.v, lo.v) if lo.s else raw.v)


def spanned_track_limit(tracks: List[GridTrackState], c0: Int, c1: Int, axis_inner: Opt, include_fit: Bool) -> Opt:
    if c0 >= c1:
        return Opt.of(0.0)
    var sum = Float32(0.0)
    for i in range(2 * c0 + 1, 2 * c1):
        ref t = tracks[i]
        if t.is_collapsed:
            continue
        if t.is_gutter:
            sum += t.base_size
        else:
            var l = definite_limit(t, axis_inner, include_fit)
            if not l.s:
                return Opt.none()
            sum += l.v
    if is_finite(sum):
        return Opt.of(sum)
    return Opt.none()


def track_affected(t: GridTrackState, substep: Int, axis_inner: Opt, spans_flex: Bool) -> Bool:
    if spans_flex and ((not t.is_flexible()) or substep >= 3):
        return False
    if substep == 0:
        return min_behaves_as_auto(t.min, axis_inner) or t.min.is_min_content() or t.min.is_max_content()
    if substep == 1:
        return t.min.is_min_content() or t.min.is_max_content()
    if substep == 2:
        return t.min.is_max_content()
    if substep == 3:
        return (
            t.max.is_min_content()
            or t.max.is_max_content()
            or max_behaves_as_auto(t.max, axis_inner)
            or t.max.is_fit_content()
        )
    return t.max.is_max_content() or max_behaves_as_auto(t.max, axis_inner) or t.max.is_fit_content()


def track_headroom(
    t: GridTrackState, substep: Int, updates_max: Bool, axis_inner: Opt, item_is_scroll: Bool, beyond_limits: Bool
) -> Float32:
    var fl = t.fit_content_limit(axis_inner)
    var fit_lim = fl if (fl.s and is_finite(fl.v)) else Opt.none()
    if updates_max:
        if substep == 4 or item_is_scroll:
            var cur = t.growth_limit if is_finite(t.growth_limit) else t.base_size
            if fit_lim.s:
                return max(fit_lim.v - cur, 0.0)
            return INF
        return INF
    var scroll_cap = fit_lim if item_is_scroll else Opt.none()
    var cap: Opt
    if beyond_limits:
        cap = scroll_cap
    elif is_finite(t.growth_limit):
        cap = Opt.of(min(t.growth_limit, scroll_cap.v) if scroll_cap.s else t.growth_limit)
    else:
        cap = scroll_cap
    if cap.s:
        return max(cap.v - t.base_size, 0.0)
    return INF


def _include(
    t: GridTrackState, mode: Int, substep: Int, axis_inner: Opt, spans_flex: Bool, updates_max: Bool, prefer_intrinsic_max: Bool
) -> Bool:
    if mode == 0:
        return track_affected(t, substep, axis_inner, spans_flex) and (
            (not updates_max) or (not is_finite(t.growth_limit)) or t.infinitely_growable
        )
    return track_affected(t, substep, axis_inner, spans_flex) and (
        (not prefer_intrinsic_max) or t.has_intrinsic_max() or max_behaves_as_auto(t.max, axis_inner)
    )


def distribute_extra(
    mut tracks: List[GridTrackState],
    c0: Int,
    c1: Int,
    substep: Int,
    extra: Float32,
    updates_max: Bool,
    axis_inner: Opt,
    spans_flex: Bool,
    item_is_scroll: Bool,
):
    var remaining = extra
    for c in range(c0, c1):
        tracks[2 * c + 1].incurred_increase = 0.0
    remaining = _distribute(tracks, c0, c1, remaining, substep, updates_max, axis_inner, spans_flex, item_is_scroll, 0, False)
    if is_finite(remaining) and remaining > 1e-4:
        var prefer_intrinsic_max = False
        if not updates_max:
            for c in range(c0, c1):
                ref t = tracks[2 * c + 1]
                if (
                    (not t.is_collapsed)
                    and track_affected(t, substep, axis_inner, spans_flex)
                    and (t.has_intrinsic_max() or max_behaves_as_auto(t.max, axis_inner))
                ):
                    prefer_intrinsic_max = True
        _ = _distribute(
            tracks, c0, c1, remaining, substep, updates_max, axis_inner, spans_flex, item_is_scroll, 1, prefer_intrinsic_max
        )
    for c in range(c0, c1):
        if tracks[2 * c + 1].incurred_increase > tracks[2 * c + 1].planned_increase:
            tracks[2 * c + 1].planned_increase = tracks[2 * c + 1].incurred_increase


def _distribute(
    mut tracks: List[GridTrackState],
    c0: Int,
    c1: Int,
    remaining0: Float32,
    substep: Int,
    updates_max: Bool,
    axis_inner: Opt,
    spans_flex: Bool,
    item_is_scroll: Bool,
    mode: Int,
    prefer_intrinsic_max: Bool,
) -> Float32:
    var remaining = remaining0
    var max_iters = len(tracks) + 1
    var beyond = mode == 1
    for _ in range(max_iters):
        if (not is_finite(remaining)) or remaining <= 1e-4:
            break
        var active = 0
        var flex_sum = Float32(0.0)
        for c in range(c0, c1):
            ref t = tracks[2 * c + 1]
            if (not t.is_collapsed) and _include(t, mode, substep, axis_inner, spans_flex, updates_max, prefer_intrinsic_max):
                var cap = track_headroom(t, substep, updates_max, axis_inner, item_is_scroll, beyond)
                if cap > t.incurred_increase + 1e-4:
                    active += 1
                    if spans_flex:
                        flex_sum += finite_flex(t)
        if active == 0:
            break
        var use_flex = spans_flex and is_finite(flex_sum) and flex_sum > 0.0
        var spent = Float32(0.0)
        var any_clamped = False
        for c in range(c0, c1):
            var i = 2 * c + 1
            if tracks[i].is_collapsed:
                continue
            if not _include(tracks[i], mode, substep, axis_inner, spans_flex, updates_max, prefer_intrinsic_max):
                continue
            var cap = track_headroom(tracks[i], substep, updates_max, axis_inner, item_is_scroll, beyond)
            if cap > tracks[i].incurred_increase + 1e-4:
                var share: Float32
                if use_flex:
                    var f = finite_flex(tracks[i])
                    if f <= 0.0:
                        continue
                    share = remaining * (f / flex_sum)
                else:
                    share = remaining / Float32(active)
                if not is_finite(share):
                    continue
                var room = max(cap - tracks[i].incurred_increase, 0.0)
                if share >= room:
                    any_clamped = True
                    tracks[i].incurred_increase = cap
                    spent += room
                else:
                    tracks[i].incurred_increase += share
                    spent += share
        remaining -= spent
        if (not any_clamped) or remaining <= 1e-4 or spent <= 1e-5:
            break
    return remaining


def sum_base(tracks: List[GridTrackState]) -> Float32:
    var s = Float32(0.0)
    for i in range(len(tracks)):
        s += tracks[i].base_size
    return s


def compute_free_space(avail: AvailableSpace, used: Float32) -> Float32:
    if avail.is_max_content():
        return INF
    if avail.is_min_content():
        return 0.0
    return avail.v - used


def maximize_tracks(mut tracks: List[GridTrackState], avail: AvailableSpace):
    var used = sum_base(tracks)
    var free = compute_free_space(avail, used)
    if free == INF:
        for i in range(len(tracks)):
            if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and is_finite(tracks[i].growth_limit):
                tracks[i].base_size = tracks[i].growth_limit
        return
    if (not is_finite(free)) or free <= 0.0:
        return
    var frozen = List[UInt8]()
    for _ in range(len(tracks)):
        frozen.append(0)
    while True:
        var count = 0
        for i in range(len(tracks)):
            ref t = tracks[i]
            if (
                (not t.is_gutter)
                and (not t.is_collapsed)
                and (not t.is_flexible())
                and frozen[i] == 0
                and t.growth_limit > t.base_size + 1e-4
            ):
                count += 1
        if count == 0 or free <= 1e-4:
            break
        var share = free / Float32(count)
        var any_clamped = False
        var spent = Float32(0.0)
        for i in range(len(tracks)):
            if (
                (not tracks[i].is_gutter)
                and (not tracks[i].is_collapsed)
                and (not tracks[i].is_flexible())
                and frozen[i] == 0
                and tracks[i].growth_limit > tracks[i].base_size + 1e-4
            ):
                var cap = tracks[i].growth_limit - tracks[i].base_size
                if share >= cap:
                    tracks[i].base_size = tracks[i].growth_limit
                    frozen[i] = 1
                    spent += cap
                    any_clamped = True
                else:
                    tracks[i].base_size += share
                    spent += share
        free -= spent
        if not any_clamped:
            break


def find_fr_size(tracks: List[GridTrackState], lo: Int, hi: Int, space: Float32) -> Float32:
    """CSS Grid §11.7.1 `Find the Size of an fr` over `tracks[lo..hi]`."""
    if (not is_finite(space)) or space <= 0.0:
        return 0.0
    var n = hi - lo
    var frozen = List[UInt8]()
    for _ in range(n):
        frozen.append(0)
    for i in range(n):
        ref t = tracks[lo + i]
        if t.is_gutter or t.is_collapsed or (not t.is_flexible()) or finite_flex(t) == 0.0:
            frozen[i] = 1
    while True:
        var leftover = space
        var flex_sum = Float32(0.0)
        for i in range(n):
            ref t = tracks[lo + i]
            if frozen[i] != 0:
                leftover -= t.base_size
            else:
                flex_sum += finite_flex(t)
        if (not is_finite(flex_sum)) or flex_sum <= 0.0 or (not is_finite(leftover)) or leftover <= 0.0:
            return 0.0
        var hyp = leftover / max(flex_sum, 1.0)
        if (not is_finite(hyp)) or hyp <= 0.0:
            return 0.0
        var any_new = False
        for i in range(n):
            ref t = tracks[lo + i]
            if frozen[i] == 0 and finite_flex(t) * hyp < t.base_size:
                frozen[i] = 1
                any_new = True
        if not any_new:
            return hyp


def expand_flexible_tracks(
    mut tracks: List[GridTrackState],
    items: List[GridItemState],
    inl: Bool,
    avail: AvailableSpace,
    axis_min_size: Opt,
    axis_max_size: Opt,
):
    var any_flex = False
    for i in range(len(tracks)):
        if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and tracks[i].is_flexible():
            any_flex = True
    if not any_flex:
        return
    var fr_size: Float32
    if avail.is_definite():
        var avail_px = avail.v
        if not is_finite(avail_px):
            fr_size = 0.0
        else:
            var used = sum_base(tracks)
            if avail_px - used <= 0.0:
                fr_size = 0.0
            else:
                fr_size = find_fr_size(tracks, 0, len(tracks), avail_px)
    elif avail.is_min_content():
        fr_size = 0.0
    else:
        var fr = Float32(0.0)
        var first = True
        for i in range(len(tracks)):
            ref t = tracks[i]
            if (not t.is_gutter) and (not t.is_collapsed) and t.is_flexible():
                var f = finite_flex(t)
                var v = t.base_size / f if f > 1.0 else t.base_size
                if first or v > fr:
                    fr = v
                first = False
        for k in range(len(items)):
            var cr = items[k].cell_range(inl)
            var c0 = cr[0]
            var c1 = cr[1]
            var has_flex = False
            for i in range(2 * c0 + 1, 2 * c1):
                ref t = tracks[i]
                if (not t.is_gutter) and (not t.is_collapsed) and t.is_flexible():
                    has_flex = True
            if not has_flex:
                continue
            var max_c = osz_get(items[k].max_content_cache, inl)
            if max_c.s:
                fr = max(fr, find_fr_size(tracks, 2 * c0 + 1, 2 * c1, max_c.v))
        var hyp = Float32(0.0)
        for i in range(len(tracks)):
            ref t = tracks[i]
            if (not t.is_gutter) and (not t.is_collapsed) and t.is_flexible():
                hyp += max(t.base_size, finite_flex(t) * fr)
            else:
                hyp += t.base_size
        var min_s = max(axis_min_size.v if (axis_min_size.s and is_finite(axis_min_size.v)) else Float32(0.0), 0.0)
        var max_s = INF
        if axis_max_size.s and is_finite(axis_max_size.v):
            max_s = max(axis_max_size.v, min_s)
        if hyp < min_s:
            fr_size = find_fr_size(tracks, 0, len(tracks), min_s)
        elif hyp > max_s:
            fr_size = find_fr_size(tracks, 0, len(tracks), max_s)
        else:
            fr_size = fr
    for i in range(len(tracks)):
        if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and tracks[i].is_flexible():
            var grown = finite_flex(tracks[i]) * fr_size
            if is_finite(grown):
                tracks[i].base_size = max(tracks[i].base_size, grown)
            tracks[i].growth_limit = tracks[i].base_size


def stretch_auto_tracks(
    mut tracks: List[GridTrackState], axis_min_size: Opt, expand_avail: AvailableSpace, align: AlignContent
):
    if not (align.keyword == AlignContentKeyword.Normal or align.keyword == AlignContentKeyword.Stretch):
        return
    var used = sum_base(tracks)
    var free: Float32
    if expand_avail.is_definite():
        free = compute_free_space(expand_avail, used)
    else:
        free = (axis_min_size.v - used) if axis_min_size.s else Float32(0.0)
    if (not is_finite(free)) or free <= 0.0:
        return
    var count = 0
    for i in range(len(tracks)):
        if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and tracks[i].max.is_auto():
            count += 1
    if count == 0:
        return
    var add = free / Float32(count)
    for i in range(len(tracks)):
        if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and tracks[i].max.is_auto():
            tracks[i].base_size += add
            tracks[i].growth_limit = tracks[i].base_size


def collapse_empty_auto_fit(
    mut tracks: List[GridTrackState], items: List[GridItemState], inl: Bool, r_lo: Int, r_hi: Int
):
    """Collapses empty `auto-fit` tracks inside `r_lo..r_hi` (never implicit tracks outside)."""
    var count = min(len(tracks) // 2, MAX_GRID_TRACKS)
    var r_start = min(r_lo, count)
    var r_end = min(r_hi, count)
    if r_start >= r_end:
        return
    var occupied = List[Bool]()
    for _ in range(count):
        occupied.append(False)
    for k in range(len(items)):
        var cr = items[k].cell_range(inl)
        for c in range(cr[0], min(cr[1], count)):
            occupied[c] = True
    var seen_kept = r_start > 0
    for c in range(r_start, r_end):
        if not occupied[c]:
            tracks[2 * c + 1].is_collapsed = True
            tracks[2 * c + 1].base_size = 0.0
            tracks[2 * c + 1].growth_limit = 0.0
            var g_idx = 2 * c + 2 if not seen_kept else 2 * c
            tracks[g_idx].is_collapsed = True
            tracks[g_idx].base_size = 0.0
            tracks[g_idx].growth_limit = 0.0
        else:
            seen_kept = True


def align_tracks(mut tracks: List[GridTrackState], origin: Float32, inner_size: Float32, align: AlignContent):
    """Computes `offset` for every track entry using `align` (`justify-content` / `align-content`)."""
    var total_used = sum_base(tracks)
    var raw_free = inner_size - total_used
    var free = raw_free if is_finite(raw_free) else Float32(0.0)
    var non_collapsed = 0
    for i in range(len(tracks)):
        if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed):
            non_collapsed += 1
    var eff = align
    if align.keyword == AlignContentKeyword.Normal:
        eff = AlignContent.new(AlignContentKeyword.Start)
    var mode = apply_alignment_fallback(free, non_collapsed, eff)
    var pos = origin if is_finite(origin) else Float32(0.0)
    var content_idx = 0
    var pending_gap = Float32(0.0)
    for i in range(len(tracks)):
        if tracks[i].is_collapsed:
            tracks[i].offset = pos
            continue
        if tracks[i].is_gutter:
            tracks[i].offset = pos
            pending_gap += tracks[i].base_size
        else:
            var delta = compute_alignment_offset(free, non_collapsed, pending_gap, mode, False, content_idx == 0)
            pos += delta
            tracks[i].offset = pos
            pos += tracks[i].base_size
            pending_gap = 0.0
            content_idx += 1
