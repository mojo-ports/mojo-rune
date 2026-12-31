# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/solver/{mod,root,leaf,block}.rs and flex/*.rs, grid/*.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The layout solver: entry point, leaf, Block / FlowRoot, Flexbox and CSS Grid algorithms.

Upstream drives an explicit heap work stack (resumable state machines) to keep the OS stack O(1).
The Mojo port expresses the same algorithms as direct recursion over `SlotId`s. Nothing else in
the data layout depends on that choice (the store is still SoA arenas of `UInt32` handles).
Ported: grid, aspect-ratio overrides, out-of-flow positioning, scrollable overflow, whole rows.
Ported: the per-node layout cache (cache.mojo: final entry + 16 ComputeSize buckets, parent-size masking,
clamped-width canonicalization) and the FlexFitMin phase (`compute_flex_fit`).
Not ported: the `fast_row` / `fast_col` / `cull` / `auto_height` / `uniform` optimizations (they are
optimizations over the generic path; in rare cases upstream's fast paths give different results, see
golden/scenes_known_mismatch.txt).
"""
from std.math import inf, floor
from std.memory import bitcast, Pointer
from rune_layout.cache import key_from_input, CacheKey
from rune_layout.geom import (
    Opt,
    Opt2,
    Size,
    Rect,
    Line,
    Point,
    Sz,
    OSz,
    Rc,
    BSz,
    ASz,
    AvailableSpace,
    fmax_o,
    fmin_o,
    fclamp_o,
    fadd_o,
    fsub_o,
    fnn,
    fz,
    fopt,
    is_finite,
    osz_none,
    osz_or,
    osz_maxo,
    osz_max,
    osz_add,
    osz_sub,
    osz_clamp,
    osz_finite,
    apply_aspect_ratio,
    rc_sum_axes,
    rc_sum_h,
    rc_sum_v,
    rc_add,
    rc_union,
    asz_max_content,
    asz_min_content,
    sanitize_available_space,
)
from rune_layout.length import (
    Len,
    LenSize,
    LenRect,
    GridTrack,
    TrackDef,
    MAX_GRID_TRACKS,
    TrackTag,
    GridPlacement,
    GridPlacementKind,
    GridTemplateComponent,
    GridTemplateRepetition,
    RepetitionCount,
    RepetitionKind,
    AutoRepeatMode,
    AutoRepeatDef,
    resolve_rect_or_zero,
    resolve_size,
    FIT_CONTENT_PX_TAG,
    FIT_CONTENT_PERCENT_TAG,
    FIT_CONTENT_KEYWORD_TAG,
    MIN_CONTENT_TAG,
    MAX_CONTENT_TAG,
    STRETCH_TAG,
)
from rune_layout.types import (
    Display,
    Position,
    Overflow,
    BoxSizing,
    Direction,
    TextAlign,
    Contain,
    AlignItems,
    AlignItemsKeyword,
    AlignmentSafety,
    AlignContent,
    AlignContentKeyword,
    FlexDirection,
    FlexWrap,
    GridAutoFlow,
    RunMode,
    SizingMode,
    RequestedAxis,
    CollapsibleMarginSet,
    LayoutInput,
    LayoutOutput,
    BoxLayout,
    OofCandidate,
    AxisStaticPosition,
    AxisStaticAlign,
    AxisStaticEdge,
    DetailedGridInfo,
    DetailedGridTracksInfo,
    DetailedGridItemsInfo,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, NO_SLOT, ScrollCullResult, MeasureArgs, LeafCall
from rune_layout.store.uniform import (
    MAX_UNIFORM_GRID_DIRTY,
    OverflowEdges,
    UniformDirtyState,
    UniformGridCache,
    UniformGridSig,
    rect_bits,
)
from rune_layout.aspect import resolve_container_size_and_ratio, resolve_flex_child_sizing, round_len
from rune_layout.grid import (
    GridTrackState,
    GridItemState,
    ExpTracks,
    expand_axis,
    collect_and_place,
    osz_get,
    osz_set,
    len_get,
    osz_from_axes,
    definite_value,
    definite_finite,
    finite_flex,
    expansion_available_space,
    item_spans_flex,
    min_behaves_as_auto,
    track_affected,
    spanned_track_limit,
    distribute_extra,
    maximize_tracks,
    expand_flexible_tracks,
    stretch_auto_tracks,
    collapse_empty_auto_fit,
    align_tracks,
    sum_base,
)
from rune_layout.fastpath import (
    FastChild,
    FastBox,
    EXTREME_LAYOUT_COORD,
    resolve_fast_child,
    resolve_fast_box,
    resolved_fast_main,
    fast_child_margins_safe,
    fast_child_is_extreme,
    fast_cross_offset,
    cross_pos_is_finite,
    finalize_fast_grow,
    record_fast_child,
    auto_height_child_safe,
    two_pass_kdef_invariant_row,
    style_ignores_parent_height,
    subtree_height_monotonic,
    node_height_monotonic,
    is_normal,
    is_finite_rect,
    size_opt_is_finite,
    is_finite_non_neg_rect,
    opt_is_finite,
)
from rune_layout.helpers import (
    resolve_self_alignment_safety,
    apply_alignment_fallback,
    compute_alignment_offset,
    compute_scrollable_overflow_contribution,
)

comptime INF: Float32 = inf[DType.float32]()


# --------------------------------------------------------------------------- helpers
def _lc(a: Float32, b: Float32) -> Float32:
    return a


def finite_rect_non_neg(r: Rc) -> Rc:
    return Rc(fnn(r.left), fnn(r.right), fnn(r.top), fnn(r.bottom))


def finite_rect(r: Rc) -> Rc:
    return Rc(fz(r.left), fz(r.right), fz(r.top), fz(r.bottom))


def finite_sum_axes(r: Rc) -> Sz:
    return Sz(fnn(r.left + r.right), fnn(r.top + r.bottom))


def finite_size_non_neg(s: Sz) -> Sz:
    return Sz(fnn(s.width), fnn(s.height))


def sanitize_min_max(mn: OSz, mx: OSz) -> Tuple[OSz, OSz]:
    var lo = osz_finite(mn)
    var hi0 = osz_finite(mx)
    var hw = hi0.width
    if lo.width.s and hi0.width.s:
        hw = Opt.of(max(hi0.width.v, lo.width.v))
    var hh = hi0.height
    if lo.height.s and hi0.height.s:
        hh = Opt.of(max(hi0.height.v, lo.height.v))
    return (lo, OSz(hw, hh))


def mk_input(
    known: OSz,
    kd_def: BSz,
    parent: OSz,
    avail: ASz,
    sizing: SizingMode,
    axis: RequestedAxis,
    run: RunMode,
) -> LayoutInput:
    return LayoutInput(known, kd_def, parent, avail, sizing, axis, run, Line[Bool](False, False))


def clear_box(mut store: LayoutStore, idx: Int):
    store.clear_box_layout(idx)
    store.cache.clear(idx)


def clear_hidden_subtree(mut store: LayoutStore, root: SlotId):
    var stack = List[UInt32]()
    stack.append(root.id)
    while len(stack) > 0:
        var s = stack.pop()
        var i = Int(s)
        clear_box(store, i)
        var cs = Int(store.child_start[i])
        for k in range(Int(store.child_len[i])):
            stack.append(store.curr_children[cs + k])


def set_box_layout(
    mut store: LayoutStore,
    idx: Int,
    x: Float32,
    y: Float32,
    size: Sz,
    padding: Rc,
    border: Rc,
):
    store.write_box(idx, BoxLayout(
        x,
        y,
        size.width,
        size.height,
        _inset_side(padding.left, border.left),
        _inset_side(padding.top, border.top),
        _inset_side(padding.right, border.right),
        _inset_side(padding.bottom, border.bottom),
    ))


def _inset_side(padding: Float32, border: Float32) -> Float32:
    var p = max(padding, 0.0) if is_finite(padding) else Float32(0.0)
    var b = max(border, 0.0) if is_finite(border) else Float32(0.0)
    var s = p + b
    return s if is_finite(s) else Float32.max_finite


# ---------------------------------------------------------------- entry points
comptime NO_CTX_MEASURE: UInt64 = UInt64.max
"""`MeasureArgs.ctx` passed to the installed leaf measure for a leaf without a measure context (upstream
`ctx == None`). Node indices are `UInt32`, so no real context can equal it."""


def measure_leaf_size(
    store: LayoutStore, slot: SlotId, known: OSz, avail: ASz, run_mode: RunMode, axis: RequestedAxis
) -> Sz:
    """Leaf measure. With an installed `leaf_measure`, every leaf is measured by it: leaves with a context
    get that context, contextless leaves get `NO_CTX_MEASURE` (upstream's `compute_leaf_layout` closure runs
    for both). Otherwise a context leaf uses its fixed size from `set_measure_size` (zero for contextless)."""
    var i = slot.idx()
    if store.leaf_measure:
        var c = store.ctx[i] if store.has_ctx[i] else NO_CTX_MEASURE
        return store.leaf_measure.value()(MeasureArgs(c, known, avail, run_mode, axis))
    if store.has_ctx[i]:
        var c = Int(store.ctx[i])
        if c < len(store.measure_tab):
            var t = store.measure_tab[c]
            if t.width != Float32.max:
                return t
        var r = store.measure_w.get(store.ctx[i])
        var h = store.measure_h.get(store.ctx[i])
        if r and h:
            return Sz(r.value(), h.value())
    return Sz(0.0, 0.0)


def root_layout_input(store: LayoutStore, root: SlotId, available_space: ASz) -> LayoutInput:
    ref st = store.styles[root.idx()]
    var avail = ASz(sanitize_available_space(available_space.width), sanitize_available_space(available_space.height))
    var parent_size = osz_finite(OSz(avail.width.into_option(), avail.height.into_option()))
    var padding = finite_rect_non_neg(resolve_rect_or_zero(st.padding(), parent_size.width))
    var border = finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_size.width))
    var pb_sum = finite_sum_axes(finite_rect_non_neg(rc_add(padding, border)))
    var adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var rr = resolve_container_size_and_ratio(st, parent_size, osz_none(), SizingMode.InherentSize)
    var raw = rr[0]
    var ratio = rr[1]
    var mn = resolve_size(st.min_size(), parent_size)
    var mx = resolve_size(st.max_size(), parent_size)
    var mm = sanitize_min_max(
        osz_add(apply_aspect_ratio(osz_finite(mn), ratio), adj), osz_add(apply_aspect_ratio(osz_finite(mx), ratio), adj)
    )
    var style_size = osz_max(
        osz_clamp(
            osz_add(apply_aspect_ratio(osz_finite(resolve_size(raw, parent_size)), ratio), adj), mm[0], mm[1]
        ),
        pb_sum,
    )
    var margin = finite_rect(resolve_rect_or_zero(st.margin(), parent_size.width))
    var margin_w = fz(margin.left + margin.right)
    var margin_h = fz(margin.top + margin.bottom)
    var av = ASz(
        sanitize_available_space(avail.width.subf(margin_w).maxf(0.0)),
        sanitize_available_space(avail.height.subf(margin_h).maxf(0.0)),
    )
    return LayoutInput(
        style_size,
        BSz(style_size.width.s, style_size.height.s),
        parent_size,
        av,
        SizingMode.InherentSize,
        RequestedAxis.Both,
        RunMode.PerformLayout,
        Line[Bool](False, False),
    )


def compute_layout(mut store: LayoutStore, root: SlotId, available_space: ASz):
    """Lays out the tree under `root` and writes a `BoxLayout` for every visited slot."""
    var input = root_layout_input(store, root, available_space)
    store.last_computed = 0
    store.height_mono.clear()
    var out = compute_child_layout_ex(store, root, input, True, False)
    var idx = root.idx()
    var parent_w = fopt(available_space.width.into_option())
    ref st = store.styles[idx]
    var padding = finite_rect_non_neg(resolve_rect_or_zero(st.padding(), parent_w))
    var border = finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_w))
    set_box_layout(store, idx, 0.0, 0.0, finite_size_non_neg(out.size), padding, border)
    store.total_computed += store.last_computed


# --------------------------------------------------------------- out-of-flow
def _oof_resolves_here(cand: OofCandidate, is_root: Bool, cb_pos: Position, cb_contain: Contain) -> Bool:
    if cand.position == Position.Absolute:
        return is_root or cb_pos != Position.Static or cb_contain.establishes_containing_block()
    if cand.position == Position.Fixed:
        return is_root or cb_contain.establishes_containing_block()
    return False


def _oof_layout_input(run_mode: RunMode, known: OSz, cb_size: Sz, avail: ASz) -> LayoutInput:
    return LayoutInput(
        known,
        BSz(True, True),
        OSz(Opt.of(cb_size.width), Opt.of(cb_size.height)),
        avail,
        SizingMode.ContentSize,
        RequestedAxis.Both,
        run_mode,
        Line[Bool](False, False),
    )


def _resolve_axis_pos(
    area0: Line[Float32],
    size0: Float32,
    inset_start: Opt,
    inset_end: Opt,
    margin_start: Len,
    margin_end: Len,
    cb_width0: Float32,
    sp: AxisStaticPosition,
) -> Tuple[Float32, Float32, Float32]:
    var a_start = fz(area0.start)
    var a_end = fz(area0.end)
    var size = fnn(size0)
    var cb_width = fnn(cb_width0)
    var il = fopt(inset_start)
    var ir = fopt(inset_end)
    var m_start = fopt(margin_start.resolve_to_option(Opt.of(cb_width)))
    var m_end = fopt(margin_end.resolve_to_option(Opt.of(cb_width)))
    var cb_len = fnn(a_end - a_start)
    if il.s and ir.s:
        var non_auto = fz(m_start.unwrap_or(0.0) + m_end.unwrap_or(0.0))
        var free = fz(cb_len - size - il.v - ir.v - non_auto)
        var ms: Float32
        var me: Float32
        if m_start.s and m_end.s:
            ms = m_start.v
            me = m_end.v
        elif m_end.s:
            ms = free
            me = m_end.v
        elif m_start.s:
            ms = m_start.v
            me = free
        elif free >= 0.0:
            ms = free * 0.5
            me = free * 0.5
        else:
            ms = 0.0
            me = free
        return (fz(a_start + il.v + ms), ms, me)
    var ms2 = m_start.unwrap_or(0.0)
    var me2 = m_end.unwrap_or(0.0)
    if il.s:
        return (fz(a_start + il.v + ms2), ms2, me2)
    if ir.s:
        return (fz(a_end - ir.v - me2 - size), ms2, me2)
    var sa_s = fz(sp.area.start)
    var sa_e = fz(sp.area.end)
    var free2 = fz((sa_e - sa_s) - (size + ms2 + me2))
    var edge: AxisStaticEdge
    if sp.align.safety == AlignmentSafety.Safe and free2 < 0.0:
        edge = sp.align.fallback
    else:
        edge = sp.align.keyword
    var pos: Float32
    if edge == AxisStaticEdge.Start:
        pos = sa_s + ms2
    elif edge == AxisStaticEdge.Center:
        pos = sa_s + free2 * 0.5 + ms2
    else:
        pos = sa_e - me2 - size
    return (fz(pos), ms2, me2)


def _resolve_grid_axis_area(
    positions: List[Line[Float32]], neg: Int, exp: Int, placement: Line[GridPlacement], cb_start: Float32, cb_end: Float32
) -> Tuple[Float32, Float32]:
    var total = len(positions)
    if total == 0:
        return (cb_start, cb_end)
    var a = placement.start
    var b = placement.end
    var a_line = Opt.none()  # track-line index (isize) when a is a Line
    var b_line = Opt.none()
    if a.kind == GridPlacementKind.Line and a.value != 0:
        a_line = Opt.of(Float32(neg + Int(a.value) - 1 if a.value > 0 else neg + exp + 1 + Int(a.value)))
    if b.kind == GridPlacementKind.Line and b.value != 0:
        b_line = Opt.of(Float32(neg + Int(b.value) - 1 if b.value > 0 else neg + exp + 1 + Int(b.value)))
    var a_kind = a.kind
    var b_kind = b.kind
    if a_kind == GridPlacementKind.Line and b_kind == GridPlacementKind.Line:
        if a_line.s and b_line.s:
            var s_ = Int(a_line.v)
            var e_ = Int(b_line.v)
            var lo = s_ if s_ <= e_ else e_
            var hi = e_ if s_ <= e_ else s_
            return (_grid_coord(positions, lo, False, cb_start, cb_end), _grid_coord(positions, hi, True, cb_start, cb_end))
        if a_line.s:
            return (_grid_coord(positions, Int(a_line.v), False, cb_start, cb_end), cb_end)
        if b_line.s:
            return (cb_start, _grid_coord(positions, Int(b_line.v), True, cb_start, cb_end))
        return (cb_start, cb_end)
    if a_kind == GridPlacementKind.Line and b_kind == GridPlacementKind.Span:
        if a_line.s:
            var s2 = Int(a_line.v)
            var n = max(Int(b.value), 1)
            return (_grid_coord(positions, s2, False, cb_start, cb_end), _grid_coord(positions, s2 + n, True, cb_start, cb_end))
        return (cb_start, cb_end)
    if a_kind == GridPlacementKind.Span and b_kind == GridPlacementKind.Line:
        if b_line.s:
            var e2 = Int(b_line.v)
            var n2 = max(Int(a.value), 1)
            return (_grid_coord(positions, e2 - n2, False, cb_start, cb_end), _grid_coord(positions, e2, True, cb_start, cb_end))
        return (cb_start, cb_end)
    if a_kind == GridPlacementKind.Line and b_kind == GridPlacementKind.Auto:
        if a_line.s:
            return (_grid_coord(positions, Int(a_line.v), False, cb_start, cb_end), cb_end)
        return (cb_start, cb_end)
    if a_kind == GridPlacementKind.Auto and b_kind == GridPlacementKind.Line:
        if b_line.s:
            return (cb_start, _grid_coord(positions, Int(b_line.v), True, cb_start, cb_end))
        return (cb_start, cb_end)
    return (cb_start, cb_end)


def _grid_coord(positions: List[Line[Float32]], idx: Int, is_end: Bool, cb_start: Float32, cb_end: Float32) -> Float32:
    var total = len(positions)
    if idx <= 0:
        return positions[0].start
    if idx >= total:
        return positions[total - 1].end
    if is_end:
        return positions[idx - 1].end
    return positions[idx].start



def oof_pass(
    mut store: LayoutStore, container: SlotId, parent_width0: Opt, is_root: Bool, var out: LayoutOutput
) -> LayoutOutput:
    """Places out-of-flow candidates whose containing block is `container` (CSS Position 3)."""
    if len(out.oof_candidates) == 0:
        return out^
    var ci = container.idx()
    var parent_width = fopt(parent_width0)
    ref st = store.styles[ci]
    var cb_pos = st.position()
    var cb_contain = st.contain()
    var cb_border = finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_width))
    var cb_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var cb_border_sum = finite_sum_axes(cb_border)
    var area_size: Sz
    var area_off_x: Float32
    var area_off_y: Float32
    if out.has_pos_area:
        area_size = out.pos_area_size
        area_off_x = out.pos_area_x
        area_off_y = out.pos_area_y
    else:
        area_size = Sz(out.size.width - cb_border_sum.width, out.size.height - cb_border_sum.height)
        area_off_x = cb_border.left
        area_off_y = cb_border.top
    area_size = finite_size_non_neg(area_size)
    var ox = fz(area_off_x)
    var oy = fz(area_off_y)
    var area0 = Rc(ox, fz(ox + area_size.width), oy, fz(oy + area_size.height))
    var list = List[OofCandidate]()
    var remaining = List[OofCandidate]()
    for k in range(len(out.oof_candidates)):
        var cand = out.oof_candidates[k]
        if _oof_resolves_here(cand, is_root, cb_pos, cb_contain):
            list.append(cand)
        else:
            remaining.append(cand)
    out.oof_candidates = remaining^
    if len(list) == 0:
        return out^
    var cursor = 0
    while cursor < len(list):
        var cand = list[cursor]
        var child = SlotId(cand.node)
        ref cs = Pointer(to=store.styles[child.idx()]).unsafe_origin_cast[MutAnyOrigin]()[]
        var area = area0
        if out.has_grid_info:
            var gc = cs.grid_column
            var gr = cs.grid_row
            if (not gc.start.is_auto()) or (not gc.end.is_auto()):
                var lr = _resolve_grid_axis_area(out.grid_col_pos, out.grid_col_neg, out.grid_col_exp, gc, area0.left, area0.right)
                if is_finite(lr[0]) and is_finite(lr[1]) and lr[1] >= lr[0]:
                    area.left = lr[0]
                    area.right = lr[1]
            if (not gr.start.is_auto()) or (not gr.end.is_auto()):
                var tb = _resolve_grid_axis_area(out.grid_row_pos, out.grid_row_neg, out.grid_row_exp, gr, area0.top, area0.bottom)
                if is_finite(tb[0]) and is_finite(tb[1]) and tb[1] >= tb[0]:
                    area.top = tb[0]
                    area.bottom = tb[1]
        var cb_size = Sz(fnn(area.right - area.left), fnn(area.bottom - area.top))
        var cb_o = OSz(Opt.of(cb_size.width), Opt.of(cb_size.height))
        var pad = finite_rect_non_neg(resolve_rect_or_zero(cs.padding(), Opt.of(cb_size.width)))
        var border = finite_rect_non_neg(resolve_rect_or_zero(cs.border(), Opt.of(cb_size.width)))
        var pb = finite_sum_axes(finite_rect_non_neg(rc_add(pad, border)))
        var is_content_box = cs.box_sizing() == BoxSizing.ContentBox
        var adj = pb if is_content_box else Sz(0.0, 0.0)
        var rr = resolve_container_size_and_ratio(cs, cb_o, osz_none(), SizingMode.InherentSize)
        var raw_size = rr[0]
        var ratio = rr[1]
        var pb_floor = Sz(0.0, 0.0) if is_content_box else pb
        var mm_in = sanitize_min_max(
            osz_max(osz_finite(resolve_size(cs.min_size(), cb_o)), pb_floor),
            osz_max(osz_finite(resolve_size(cs.max_size(), cb_o)), pb_floor),
        )
        var mm_raw = sanitize_min_max(
            osz_add(apply_aspect_ratio(mm_in[0], ratio), adj), osz_add(apply_aspect_ratio(mm_in[1], ratio), adj)
        )
        var min_sz = osz_max(osz_or(mm_raw[0], OSz(Opt.of(pb.width), Opt.of(pb.height))), pb)
        var max_w = mm_raw[1].width
        if max_w.s:
            max_w = Opt.of(max(max_w.v, min_sz.width.v) if min_sz.width.s else max_w.v)
        var max_h = mm_raw[1].height
        if max_h.s:
            max_h = Opt.of(max(max_h.v, min_sz.height.v) if min_sz.height.s else max_h.v)
        var max_sz = OSz(max_w, max_h)
        var style_sz = osz_finite(osz_add(osz_finite(resolve_size(raw_size, cb_o)), adj))
        var ins = cs.inset()
        var il = fopt(ins.left.resolve_to_option(Opt.of(cb_size.width)))
        var ir = fopt(ins.right.resolve_to_option(Opt.of(cb_size.width)))
        var it_ = fopt(ins.top.resolve_to_option(Opt.of(cb_size.height)))
        var ib = fopt(ins.bottom.resolve_to_option(Opt.of(cb_size.height)))
        var m = finite_rect(resolve_rect_or_zero(cs.margin(), Opt.of(cb_size.width)))
        var m_h = fz(m.left + m.right)
        var m_v = fz(m.top + m.bottom)
        if (not style_sz.width.s) and il.s and ir.s:
            style_sz.width = Opt.of(fnn(cb_size.width - il.v - ir.v - m_h))
        if (not style_sz.height.s) and it_.s and ib.s:
            style_sz.height = Opt.of(fnn(cb_size.height - it_.v - ib.v - m_v))
        if ratio.s:
            if style_sz.width.s and not style_sz.height.s:
                var cw = max(fclamp_o(style_sz.width.v, min_sz.width, max_sz.width), pb.width)
                var basis = fnn(cw - pb.width) if is_content_box else cw
                var transferred = basis / ratio.v
                if is_finite(transferred):
                    var h = transferred + pb.height if is_content_box else transferred
                    if is_finite(h):
                        style_sz.height = Opt.of(h)
            elif style_sz.height.s and not style_sz.width.s:
                var ch = max(fclamp_o(style_sz.height.v, min_sz.height, max_sz.height), pb.height)
                var basis2 = fnn(ch - pb.height) if is_content_box else ch
                var transferred2 = basis2 * ratio.v
                if is_finite(transferred2):
                    var w = transferred2 + pb.width if is_content_box else transferred2
                    if is_finite(w):
                        style_sz.width = Opt.of(w)
        var known = osz_clamp(style_sz, min_sz, max_sz)
        var avail_w = fclamp_o(
            known.width.unwrap_or(fnn(cb_size.width - il.unwrap_or(0.0) - ir.unwrap_or(0.0) - m_h)),
            min_sz.width,
            max_sz.width,
        )
        var avail_h = fclamp_o(
            known.height.unwrap_or(fnn(cb_size.height - it_.unwrap_or(0.0) - ib.unwrap_or(0.0) - m_v)),
            min_sz.height,
            max_sz.height,
        )
        var avail = ASz(AvailableSpace.definite(avail_w), AvailableSpace.definite(avail_h))
        var size: Sz
        var c_out: LayoutOutput
        if known.width.s and known.height.s:
            size = _sz_clamp(Sz(known.width.v, known.height.v), min_sz, max_sz)
        else:
            var minp = _oof_layout_input(RunMode.ComputeSize, known, cb_size, avail)
            var mo = compute_child_layout_ex(store, child, minp, False, False)
            var measured = finite_size_non_neg(mo.size)
            size = _sz_clamp(_osz_unwrap_or(known, measured), min_sz, max_sz)
        var inp = _oof_layout_input(RunMode.PerformLayout, OSz(Opt.of(size.width), Opt.of(size.height)), cb_size, avail)
        c_out = compute_child_layout_ex(store, child, inp, False, False)
        var cb_w = cb_size.width
        var cb_h = cb_size.height
        var raw_m = cs.margin()
        var xr = _resolve_axis_pos(
            Line[Float32](area.left, area.right),
            size.width,
            ins.left.resolve_to_option(Opt.of(cb_w)),
            ins.right.resolve_to_option(Opt.of(cb_w)),
            raw_m.left,
            raw_m.right,
            cb_w,
            cand.sx,
        )
        var yr = _resolve_axis_pos(
            Line[Float32](area.top, area.bottom),
            size.height,
            ins.top.resolve_to_option(Opt.of(cb_h)),
            ins.bottom.resolve_to_option(Opt.of(cb_h)),
            raw_m.top,
            raw_m.bottom,
            cb_w,
            cand.sy,
        )
        var child_overflow = finite_rect(c_out.scrollable_overflow_rect)
        set_box_layout(store, child.idx(), xr[0], yr[0], size, pad, border)
        var contrib = compute_scrollable_overflow_contribution(
            Point[Float32](fz(xr[0] - cb_border.left), fz(yr[0] - cb_border.top)),
            size,
            child_overflow,
            cs.overflow_x,
            cs.overflow_y,
            cs.contain(),
            cb_scroll,
        )
        for n in range(len(c_out.oof_candidates)):
            var nc = c_out.oof_candidates[n]
            nc.translate(xr[0], yr[0])
            if _oof_resolves_here(nc, is_root, cb_pos, cb_contain):
                list.append(nc)
            else:
                out.oof_candidates.append(nc)
        out.scrollable_overflow_rect = finite_rect(rc_union(out.scrollable_overflow_rect, contrib))
        cursor += 1
    return out^



def apply_whole_rows_round(var out: LayoutOutput, input: LayoutInput, rnd: Bool) -> LayoutOutput:
    var is_compute = False
    match input.run_mode:
        case RunMode.ComputeSize:
            is_compute = True
        case _:
            pass
    if rnd and (is_compute or (not input.known_dimensions.height.s) or input.known_dimensions.height.v == floor(input.known_dimensions.height.v)):
        out.size.height = floor(out.size.height + 0.5)
    return out^


def eval_child(mut store: LayoutStore, slot: SlotId, input: LayoutInput, rnd: Bool) -> LayoutOutput:
    return apply_whole_rows_round(compute_child_layout(store, slot, input), input, rnd)


def compute_child_layout(mut store: LayoutStore, slot: SlotId, input: LayoutInput) -> LayoutOutput:
    return compute_child_layout_ex(store, slot, input, False, False)


def fit_content_row_limit(st: LayoutStyle, inputs: LayoutInput) -> Opt:
    """Port of solver/mod.rs fit_content_row_limit: avail width for auto-width flex rows."""
    var d = st.flex_direction()
    if not (d == FlexDirection.Row or d == FlexDirection.RowReverse) or inputs.known_dimensions.width.s:
        return Opt.none()
    if not inputs.available_space.width.is_definite():
        return Opt.none()
    var avail_w = inputs.available_space.width.v
    if inputs.sizing_mode == SizingMode.InherentSize:
        var w = st.size().width
        if not (w.is_auto() or w.is_fit_content() or (w.is_percent() and not inputs.parent_size.width.s)):
            return Opt.none()
        var h = st.size().height
        var h_def = inputs.known_dimensions.height.s or h.is_length() or (
            h.is_percent() and inputs.parent_size.height.s
        )
        if st.aspect_ratio().s and h_def:
            return Opt.none()
    return Opt.of(avail_w)


def compute_flex_fit(mut store: LayoutStore, slot: SlotId, input: LayoutInput) -> LayoutOutput:
    """compute_flex plus upstream's FlexFitMin phase (auto-width row clamped to max(avail, min-content))."""
    var lim = fit_content_row_limit(store.styles[slot.idx()], input)
    var out = compute_flex(store, slot, input)
    if not lim.s or not (out.size.width > lim.v):
        return out^
    var min_in = input
    min_in.run_mode = RunMode.ComputeSize
    min_in.axis = RequestedAxis.Horizontal
    min_in.available_space = ASz(AvailableSpace.min_content(), input.available_space.height)
    var min_w = compute_flex(store, slot, min_in).size.width
    var clamped_w = min(out.size.width, max(lim.v, min_w))
    if not (clamped_w < out.size.width):
        return out^
    if input.run_mode == RunMode.ComputeSize and input.axis == RequestedAxis.Horizontal:
        return LayoutOutput.from_outer_size(Sz(clamped_w, 0.0))
    var cin = input
    cin.known_dimensions = OSz(Opt.of(clamped_w), input.known_dimensions.height)
    cin.known_dimensions_are_definite = BSz(True, input.known_dimensions_are_definite.height)
    return compute_flex(store, slot, cin)


comptime CACHE_IGNORE_PW: UInt8 = 1
comptime CACHE_IGNORE_PH: UInt8 = 2
comptime CACHE_MAY_CLAMP_PW: UInt8 = 4


def _rect_has_pct(r: LenRect) -> Bool:
    return (
        r.left.uses_percentage()
        or r.right.uses_percentage()
        or r.top.uses_percentage()
        or r.bottom.uses_percentage()
    )


def compute_style_cache_flags(st: LayoutStyle) -> UInt8:
    """Port of `LayoutStyle::compute_style_flags` (cache-key masking bits)."""
    var size = st.size()
    var mn = st.min_size()
    var mx = st.max_size()
    var pad_pct = _rect_has_pct(st.padding())
    var bm_w_ok = not st.aspect_ratio().s and not _rect_has_pct(st.border()) and not _rect_has_pct(st.margin())
    var other_w_pct = mn.width.uses_percentage() or mx.width.uses_percentage() or pad_pct
    var flags: UInt8 = 0
    if not size.width.uses_percentage() and not other_w_pct and bm_w_ok:
        flags |= CACHE_IGNORE_PW
    elif size.width.is_percent() and not other_w_pct and mx.width.is_length() and bm_w_ok:
        flags |= CACHE_MAY_CLAMP_PW
    if (
        not size.height.uses_percentage()
        and not mn.height.uses_percentage()
        and not mx.height.uses_percentage()
        and not st.aspect_ratio().s
    ):
        flags |= CACHE_IGNORE_PH
    return flags


def _next_up(x: Float32) -> Float32:
    """`f32::next_up` for finite non-negative x."""
    return bitcast[DType.float32](bitcast[DType.uint32](x) + UInt32(1))


def canonical_clamped_width(st: LayoutStyle, parent_w: Opt, avail_w: Opt) -> Tuple[Bool, Float32, Opt]:
    """Port of `LayoutStyle::canonical_clamped_width`: (some, canon_parent_w, clamped_avail_w)."""
    var none_r = (False, Float32(0.0), Opt.none())
    var size = st.size()
    var mx = st.max_size()
    if not size.width.is_percent() or not mx.width.is_length():
        return none_r
    var pct = size.width.value
    var max_w = mx.width.value
    if not (pct - pct == 0.0) or pct <= 0.0 or not (max_w - max_w == 0.0) or max_w < 0.0:
        return none_r
    if max_w == 0.0:
        max_w = 0.0
    var min_w = st.min_size().width.resolve_to_option(Opt.none())
    if min_w.s and (not (min_w.v - min_w.v == 0.0) or min_w.v > max_w):
        return none_r
    if not parent_w.s:
        return none_r
    var pw = parent_w.v
    if not (pw - pw == 0.0) or pw < 0.0:
        return none_r
    var resolved = pct * pw
    if not (resolved - resolved == 0.0) or resolved < max_w:
        return none_r
    var outer_cap = max_w
    if st.box_sizing() == BoxSizing.ContentBox:
        var pad = st.padding()
        var border = st.border()
        var pl = pad.left.value
        var pr = pad.right.value
        var bl = border.left.value
        var br = border.right.value
        if pl < 0.0 or pr < 0.0 or bl < 0.0 or br < 0.0:
            return none_r
        var pb_w = pl + pr + bl + br
        var cap = max_w + pb_w
        if not (pb_w - pb_w == 0.0) or not (cap - cap == 0.0) or not ((resolved + pb_w) - (resolved + pb_w) == 0.0):
            return none_r
        outer_cap = cap
    var canon: Float32
    if pct == 1.0:
        canon = max_w
    else:
        var c = max_w / pct
        if pct * c < max_w:
            c = _next_up(c)
        if not (c - c == 0.0) or c < 0.0:
            return none_r
        var c_res = pct * c
        if not (c_res - c_res == 0.0) or c_res < max_w:
            return none_r
        canon = c
    if canon == 0.0:
        canon = 0.0
    var clamped = Opt.none()
    if avail_w.s and (avail_w.v - avail_w.v == 0.0) and avail_w.v >= outer_cap:
        clamped = Opt.of(outer_cap)
    return (True, canon, clamped)


def apply_clamped_width(st: LayoutStyle, input: LayoutInput) -> LayoutInput:
    var avail_w = Opt.none()
    if (
        input.available_space.width.is_definite()
        and input.sizing_mode == SizingMode.InherentSize
        and not input.known_dimensions.width.s
    ):
        avail_w = Opt.of(input.available_space.width.v)
    var r = canonical_clamped_width(st, input.parent_size.width, avail_w)
    var clamped = input
    if r[0]:
        clamped.parent_size.width = Opt.of(r[1])
        if r[2].s:
            clamped.available_space.width = AvailableSpace.definite(r[2].v)
    return clamped


def _node_cache_flags(mut store: LayoutStore, idx: Int, input: LayoutInput) -> UInt8:
    if store.child_len[idx] == 0:
        return 0
    var f = store.cache_flags[idx]
    if f == 255:
        f = compute_style_cache_flags(store.styles[idx])
        store.cache_flags[idx] = f
    if not input.parent_size.width.s:
        f &= ~CACHE_MAY_CLAMP_PW
    return f


def cache_lookup(mut store: LayoutStore, idx: Int, input: LayoutInput) -> Optional[LayoutOutput]:
    var flags = _node_cache_flags(store, idx, input)
    var ih = (flags & CACHE_IGNORE_PH) != 0
    if (flags & CACHE_MAY_CLAMP_PW) != 0:
        var clamped = apply_clamped_width(store.styles[idx], input)
        return store.cache.get(idx, clamped, False, ih)
    return store.cache.get(idx, input, (flags & CACHE_IGNORE_PW) != 0, ih)


def cache_lookup_into(mut store: LayoutStore, idx: Int, input: LayoutInput, mut out: LayoutOutput) -> Bool:
    var flags = _node_cache_flags(store, idx, input)
    var ih = (flags & CACHE_IGNORE_PH) != 0
    if (flags & CACHE_MAY_CLAMP_PW) != 0:
        var clamped = apply_clamped_width(store.styles[idx], input)
        return store.cache.get_into(idx, clamped, False, ih, out)
    return store.cache.get_into(idx, input, (flags & CACHE_IGNORE_PW) != 0, ih, out)


def cache_put(mut store: LayoutStore, idx: Int, input: LayoutInput, result: LayoutOutput):
    if input.run_mode == RunMode.PerformHiddenLayout:
        return
    var flags = _node_cache_flags(store, idx, input)
    var ih = (flags & CACHE_IGNORE_PH) != 0
    if (flags & CACHE_MAY_CLAMP_PW) != 0:
        var clamped = apply_clamped_width(store.styles[idx], input)
        store.cache.store(idx, clamped, result, False, ih)
    else:
        store.cache.store(idx, input, result, (flags & CACHE_IGNORE_PW) != 0, ih)


def compute_child_layout_ex(
    mut store: LayoutStore, slot: SlotId, input: LayoutInput, is_root: Bool, was_oof: Bool
) -> LayoutOutput:
    var idx = slot.idx()
    match input.run_mode:
        case RunMode.PerformHiddenLayout:
            clear_hidden_subtree(store, slot)
            return LayoutOutput.hidden()
        case _:
            pass
    var flags = _node_cache_flags(store, idx, input)
    var ih = (flags & CACHE_IGNORE_PH) != 0
    var key_in = input
    var ipw = (flags & CACHE_IGNORE_PW) != 0
    if (flags & CACHE_MAY_CLAMP_PW) != 0:
        key_in = apply_clamped_width(store.styles[idx], input)
        ipw = False
    var key = key_from_input(key_in, ipw, ih)
    var hit = LayoutOutput.from_outer_size(Sz(0.0, 0.0))
    if store.cache.get_into_key(idx, key_in, key, hit):
        return hit^
    var disp = store.styles[idx].display()
    var suppress_baseline = store.styles[idx].contain().suppresses_baseline()
    store.last_computed += 1
    var out: LayoutOutput
    if disp == Display.None_:
        clear_hidden_subtree(store, slot)
        var hid = LayoutOutput.hidden()
        cache_put(store, idx, input, hid)
        return hid^
    if store.child_len[idx] == 0:
        var call = LeafCall(
            store.has_ctx[idx], UInt64(store.node_idx[idx]), input.run_mode, input.axis, input.known_dimensions, input.available_space
        )
        if store.leaf_observer:
            _ = store.leaf_observer.value()(call)
        var custom: Optional[LayoutOutput] = None
        if store.leaf_layout:
            custom = store.leaf_layout.value()(call)
        if custom:
            out = custom.take()
            # Upstream `eval_leaf`: `out.baselines.first = out.baselines.first.filter(|b| !b.is_nan())`.
            if out.first_baseline.s and out.first_baseline.v != out.first_baseline.v:
                out.first_baseline = Opt.none()
        else:
            var fo = LayoutOutput.from_outer_size(Sz(0.0, 0.0))
            if try_leaf_fast(store, slot, input, fo):
                out = fo^
            else:
                out = compute_leaf(store, slot, input)
    else:
        match disp:
            case Display.Flex:
                out = compute_flex_fit(store, slot, input)
            case Display.Grid:
                out = compute_grid(store, slot, input)
            case Display.Block | Display.FlowRoot:
                out = compute_block(store, slot, input)
            case Display.None_:
                out = LayoutOutput.hidden()
    if suppress_baseline:
        out.first_baseline = Opt.none()
    elif out.first_baseline.s and out.first_baseline.v != out.first_baseline.v:
        out.first_baseline = Opt.none()  # upstream finish_output / eval_leaf: NaN baseline filtered
    if input.run_mode == RunMode.PerformLayout and (not was_oof) and len(out.oof_candidates) > 0:
        out = oof_pass(store, slot, input.parent_size.width, is_root, out^)
    if input.run_mode == RunMode.PerformLayout:
        store.final_overflow[idx] = out.scrollable_overflow_rect
        store.final_baseline[idx] = out.first_baseline
    if input.run_mode != RunMode.PerformHiddenLayout:
        store.cache.store_key(idx, key_in, key, out)
    return out^


# ------------------------------------------------------------------------ leaf
def leaf_collapsible_margins(
    st: LayoutStyle,
    parent_size: OSz,
    collapsible: Line[Bool],
    pb_h: Float32,
    height: Float32,
) -> Tuple[CollapsibleMarginSet, CollapsibleMarginSet, Bool]:
    if not collapsible.start and not collapsible.end:
        return (CollapsibleMarginSet.zero(), CollapsibleMarginSet.zero(), False)
    var m = resolve_rect_or_zero(st.margin(), parent_size.width)
    var top = CollapsibleMarginSet.from_margin(m.top) if collapsible.start else CollapsibleMarginSet.zero()
    var bottom = CollapsibleMarginSet.from_margin(m.bottom) if collapsible.end else CollapsibleMarginSet.zero()
    var through = (
        collapsible.start
        and collapsible.end
        and pb_h == 0.0
        and height == 0.0
        and st.display() != Display.FlowRoot
        and not st.contain().establishes_containing_block()
        and not st.overflow_x.is_scroll_container()
        and not st.overflow_y.is_scroll_container()
    )
    return (top, bottom, through)


def _zero_len_rect(r: LenRect) -> Bool:
    return (
        r.left.is_length() and r.left.value == 0.0
        and r.right.is_length() and r.right.value == 0.0
        and r.top.is_length() and r.top.value == 0.0
        and r.bottom.is_length() and r.bottom.value == 0.0
    )


def try_leaf_fast(store: LayoutStore, slot: SlotId, inputs: LayoutInput, mut out: LayoutOutput) -> Bool:
    """Port of upstream `compute_leaf_layout`'s plain-leaf fast path (leaf.rs:29-82).

    Upstream gates on `is_inline_only()` (no cold style tier); here the equivalent field checks:
    ContentSize, no collapsible margins, finite known width, zero padding and border, no scroll
    container, no aspect ratio. Returns False to fall back to `compute_leaf`.
    """
    if inputs.sizing_mode != SizingMode.ContentSize:
        return False
    if inputs.vertical_margins_are_collapsible.start or inputs.vertical_margins_are_collapsible.end:
        return False
    var raw_w = inputs.known_dimensions.width
    if not raw_w.s or not is_finite(raw_w.v):
        return False
    ref st = store.styles[slot.idx()]
    if st.aspect_ratio().s or st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container():
        return False
    if not _zero_len_rect(st.pad) or not _zero_len_rect(st.bor):
        return False
    var w = max(raw_w.v, Float32(0.0))
    var raw_kh = fopt(inputs.known_dimensions.height)
    var kh = Opt.of(max(raw_kh.v, Float32(0.0))) if raw_kh.s else Opt.none()
    var known_for_measure: OSz
    match inputs.run_mode:
        case RunMode.ComputeSize:
            if kh.s:
                out.size = Sz(w, kh.v)
                return True
            if inputs.axis == RequestedAxis.Horizontal:
                out.size = Sz(w, 0.0)
                return True
            known_for_measure = OSz(Opt.of(raw_w.v), raw_kh)
        case RunMode.PerformLayout:
            known_for_measure = osz_none()
        case RunMode.PerformHiddenLayout:
            return True
    var avail_h: AvailableSpace
    if kh.s:
        avail_h = AvailableSpace.definite(kh.v)
    else:
        var ah = inputs.available_space.height
        if ah.kind == 0:
            avail_h = AvailableSpace.definite(max(ah.v, Float32(0.0))) if is_finite(ah.v) else AvailableSpace.max_content()
        else:
            avail_h = ah
    var measured = finite_size_non_neg(
        measure_leaf_size(
            store,
            slot,
            known_for_measure,
            ASz(AvailableSpace.definite(w), avail_h),
            inputs.run_mode,
            inputs.axis,
        )
    )
    var resolved_h = kh.v if kh.s else measured.height
    out.size = Sz(w, resolved_h)
    out.scrollable_overflow_rect = Rc(0.0, max(w, measured.width), 0.0, max(resolved_h, measured.height))
    return True


def compute_leaf(mut store: LayoutStore, slot: SlotId, inputs: LayoutInput) -> LayoutOutput:
    ref st = store.styles[slot.idx()]
    var known_dimensions = osz_finite(inputs.known_dimensions)
    var parent_size = osz_finite(inputs.parent_size)
    var available_space = ASz(
        sanitize_available_space(inputs.available_space.width), sanitize_available_space(inputs.available_space.height)
    )
    var padding = finite_rect_non_neg(resolve_rect_or_zero(st.padding(), parent_size.width))
    var border = finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_size.width))
    var pb_rect = finite_rect_non_neg(rc_add(padding, border))
    var pb_sum = finite_sum_axes(pb_rect)
    var is_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var sw = fnn(st.scrollbar_width())
    var gutter_x = sw if st.overflow_y == Overflow.Scroll else Float32(0.0)
    var gutter_y = sw if st.overflow_x == Overflow.Scroll else Float32(0.0)
    var content_inset = pb_rect
    content_inset.bottom = fnn(content_inset.bottom + gutter_y)
    match st.direction():
        case Direction.Ltr:
            content_inset.right = fnn(content_inset.right + gutter_x)
        case Direction.Rtl:
            content_inset.left = fnn(content_inset.left + gutter_x)
    var inset_sum = finite_sum_axes(content_inset)

    var style_size = osz_none()
    var min_size = osz_none()
    var max_size = osz_none()
    var aspect_ratio = Opt.none()
    var box_adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    match inputs.sizing_mode:
        case SizingMode.InherentSize:
            var rr = resolve_container_size_and_ratio(st, parent_size, known_dimensions, inputs.sizing_mode)
            var raw_size = rr[0]
            aspect_ratio = rr[1]
            var mm = sanitize_min_max(
                osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.min_size(), parent_size)), aspect_ratio), box_adj),
                osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.max_size(), parent_size)), aspect_ratio), box_adj),
            )
            min_size = mm[0]
            max_size = mm[1]
            style_size = osz_clamp(
                osz_finite(
                    osz_add(
                        apply_aspect_ratio(osz_finite(resolve_size(raw_size, parent_size)), aspect_ratio), box_adj
                    )
                ),
                min_size,
                max_size,
            )
        case SizingMode.ContentSize:
            var ar = st.aspect_ratio()
            if ar.s and is_finite(ar.v) and ar.v > 0.0:
                if known_dimensions.width.s and not known_dimensions.height.s:
                    var basis = fnn(max(known_dimensions.width.v, pb_sum.width) - box_adj.width)
                    style_size = OSz(Opt.none(), fopt(Opt.of(basis / ar.v + box_adj.height)))
                elif known_dimensions.height.s and not known_dimensions.width.s:
                    var basis = fnn(max(known_dimensions.height.v, pb_sum.height) - box_adj.height)
                    style_size = OSz(fopt(Opt.of(basis * ar.v + box_adj.width)), Opt.none())
    var known = osz_max(
        osz_clamp(
            osz_finite(apply_aspect_ratio(osz_or(known_dimensions, style_size), aspect_ratio)),
            min_size,
            max_size,
        ),
        pb_sum,
    )
    var margins = leaf_collapsible_margins(
        st, parent_size, inputs.vertical_margins_are_collapsible, pb_sum.height, known.height.unwrap_or(0.0)
    )
    var run_compute = False
    match inputs.run_mode:
        case RunMode.ComputeSize:
            run_compute = True
        case _:
            pass
    if run_compute and not margins[2]:
        match inputs.axis:
            case RequestedAxis.Horizontal:
                if known.width.s and known.height.s:
                    return LayoutOutput.from_outer_size(Sz(known.width.v, known.height.v))
                if known.width.s:
                    return LayoutOutput.from_outer_size(Sz(known.width.v, 0.0))
            case RequestedAxis.Vertical:
                if known.width.s and known.height.s:
                    return LayoutOutput.from_outer_size(Sz(known.width.v, known.height.v))
                if known.height.s and not known.width.s:
                    return LayoutOutput.from_outer_size(Sz(0.0, known.height.v))
            case RequestedAxis.Both:
                if known.width.s and known.height.s:
                    return LayoutOutput.from_outer_size(Sz(known.width.v, known.height.v))

    var known_for_measure: OSz
    match inputs.run_mode:
        case RunMode.ComputeSize:
            known_for_measure = known_dimensions
        case RunMode.PerformLayout:
            known_for_measure = osz_none()
        case RunMode.PerformHiddenLayout:
            return LayoutOutput.hidden()
    var aw = AvailableSpace.definite(known.width.v) if known.width.s else available_space.width
    var ah = AvailableSpace.definite(known.height.v) if known.height.s else available_space.height
    var avail = ASz(
        sanitize_available_space(aw.clampo(min_size.width, max_size.width).subf(inset_sum.width).maxf(0.0)),
        sanitize_available_space(ah.clampo(min_size.height, max_size.height).subf(inset_sum.height).maxf(0.0)),
    )
    var measured = finite_size_non_neg(measure_leaf_size(store, slot, known_for_measure, avail, inputs.run_mode, inputs.axis))
    var measured_outer = Sz(
        known.width.v if known.width.s else fnn(measured.width + inset_sum.width),
        known.height.v if known.height.s else fnn(measured.height + inset_sum.height),
    )
    var rw = known.width
    if not rw.s and known.height.s and aspect_ratio.s:
        rw = fopt(Opt.of(measured_outer.height * aspect_ratio.v))
    var rh = known.height
    if not rh.s and known.width.s and aspect_ratio.s:
        rh = fopt(Opt.of(measured_outer.width / aspect_ratio.v))
    var res = osz_clamp(
        OSz(Opt.of(rw.unwrap_or(measured_outer.width)), Opt.of(rh.unwrap_or(measured_outer.height))),
        min_size,
        max_size,
    )
    var resolved = Sz(max(res.width.v, pb_sum.width), max(res.height.v, pb_sum.height))
    var cm = leaf_collapsible_margins(
        st, parent_size, inputs.vertical_margins_are_collapsible, pb_sum.height, resolved.height
    )
    var pad_sum = finite_sum_axes(padding)
    var content = Sz(
        max(resolved.width, fnn(measured.width + pad_sum.width)),
        max(resolved.height, fnn(measured.height + pad_sum.height)),
    )
    if is_scroll:
        content = Sz(fnn(measured.width + pad_sum.width), fnn(measured.height + pad_sum.height))
    var out = LayoutOutput.from_sizes_and_baselines(
        resolved, Rc(0.0, content.width, 0.0, content.height), Opt.none()
    )
    out.top_margin = margins[0]
    out.bottom_margin = margins[1]
    out.margins_can_collapse_through = cm[2] and measured.height == 0.0
    return out^


# ----------------------------------------------------------------------- block
@fieldwise_init
struct DeferredAlign(Copyable, ImplicitlyCopyable):
    var slot_idx: Int
    var center: Bool
    var child_outer_w: Float32
    var applied_extra_x: Float32
    var child_overflow: Rc
    var child_size: Sz
    var ov_x: Overflow
    var ov_y: Overflow
    var contain: Contain
    var oof_start: Int
    var oof_end: Int


def compute_block(mut store: LayoutStore, slot: SlotId, input0: LayoutInput) -> LayoutOutput:
    var idx = slot.idx()
    ref st = store.styles[idx]
    var parent_size = osz_finite(input0.parent_size)
    var known_dimensions = osz_finite(input0.known_dimensions)
    var available_space = ASz(
        sanitize_available_space(input0.available_space.width), sanitize_available_space(input0.available_space.height)
    )
    var input = LayoutInput(
        known_dimensions,
        input0.known_dimensions_are_definite,
        parent_size,
        available_space,
        input0.sizing_mode,
        input0.axis,
        input0.run_mode,
        input0.vertical_margins_are_collapsible,
    )
    var padding = finite_rect_non_neg(resolve_rect_or_zero(st.padding(), parent_size.width))
    var border = finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_size.width))
    var pb_rect = finite_rect_non_neg(rc_add(padding, border))
    var pb_sum = finite_sum_axes(pb_rect)
    var adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var rr = resolve_container_size_and_ratio(st, parent_size, known_dimensions, input.sizing_mode)
    var eff_size = rr[0]
    var ratio = rr[1]
    var mm = sanitize_min_max(
        osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.min_size(), parent_size)), ratio), adj),
        osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.max_size(), parent_size)), ratio), adj),
    )
    var min_size = mm[0]
    var max_size = mm[1]
    var style_sz = osz_none()
    match input.sizing_mode:
        case SizingMode.InherentSize:
            style_sz = osz_clamp(
                osz_finite(
                    osz_add(apply_aspect_ratio(osz_finite(resolve_size(eff_size, parent_size)), ratio), adj)
                ),
                min_size,
                max_size,
            )
        case SizingMode.ContentSize:
            pass
    var known = osz_or(known_dimensions, osz_max(style_sz, pb_sum))
    var is_compute = False
    match input.run_mode:
        case RunMode.ComputeSize:
            is_compute = True
        case _:
            pass
    if (
        is_compute
        and not input.vertical_margins_are_collapsible.start
        and not input.vertical_margins_are_collapsible.end
    ):
        var both = known.width.s and known.height.s
        if both:
            return LayoutOutput.from_outer_size(Sz(known.width.v, known.height.v))
        match input.axis:
            case RequestedAxis.Horizontal:
                if known.width.s:
                    return LayoutOutput.from_outer_size(Sz(known.width.v, 0.0))
            case RequestedAxis.Vertical:
                if known.height.s and not known.width.s:
                    return LayoutOutput.from_outer_size(Sz(0.0, known.height.v))
            case RequestedAxis.Both:
                pass
    var is_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var sw = fnn(st.scrollbar_width())
    var content_inset = pb_rect
    if st.overflow_y == Overflow.Scroll:
        match st.direction():
            case Direction.Ltr:
                content_inset.right = fnn(content_inset.right + sw)
            case Direction.Rtl:
                content_inset.left = fnn(content_inset.left + sw)
    if st.overflow_x == Overflow.Scroll:
        content_inset.bottom = fnn(content_inset.bottom + sw)
    var inset_sum = finite_sum_axes(content_inset)
    var known_w = known.width
    var known_h = known.height
    var inner_w = Opt.none()
    if known_w.s:
        inner_w = Opt.of(max(known_w.v - inset_sum.width, 0.0))
    var avail_w = (
        AvailableSpace.definite(max(known_w.v - inset_sum.width, 0.0)) if known_w.s else input.available_space.width.subf(
            inset_sum.width
        ).maxf(0.0)
    )
    avail_w = avail_w.clampo(min_size.width.subf(inset_sum.width), max_size.width.subf(inset_sum.width)).maxf(0.0)
    var avail_h = (
        AvailableSpace.definite(max(known_h.v - inset_sum.height, 0.0)) if known_h.s else input.available_space.height.subf(
            inset_sum.height
        ).maxf(0.0)
    )
    var avail_inner = ASz(sanitize_available_space(avail_w), sanitize_available_space(avail_h))
    var establishes_bfc = (
        st.display() == Display.FlowRoot
        or is_scroll
        or st.contain().establishes_containing_block()
        or (not input.vertical_margins_are_collapsible.start and not input.vertical_margins_are_collapsible.end)
    )
    var text_align = st.text_align()
    var is_perform = False
    match input.run_mode:
        case RunMode.PerformLayout:
            is_perform = True
        case _:
            pass
    var y = content_inset.top
    var max_child_w = Float32(0.0)
    var first_baseline = Opt.none()
    var first_margin_set = CollapsibleMarginSet.zero()
    var active_margin = CollapsibleMarginSet.zero()
    var all_collapsed_through = True
    var deferred = List[DeferredAlign]()
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var oof_cands = List[OofCandidate]()
    var oof_indices = List[Int]()
    var cstart = Int(store.child_start[idx])
    var ccount = Int(store.child_len[idx])
    for cursor in range(ccount):
        var child = SlotId(store.curr_children[cstart + cursor])
        var ci = child.idx()
        ref cs = Pointer(to=store.styles[ci]).unsafe_origin_cast[MutAnyOrigin]()[]
        var disp = cs.display()
        var pos = cs.position()
        if disp == Display.None_:
            if is_perform:
                clear_hidden_subtree(store, child)
            continue
        if pos.is_out_of_flow():
            if is_perform:
                var ox = content_inset.left
                var oy = fz(y + fz(active_margin.resolve()))
                if not inner_w.s:
                    oof_indices.append(len(oof_cands))
                oof_cands.append(
                    OofCandidate(
                        child.id,
                        UInt32(cursor),
                        pos,
                        AxisStaticPosition(
                            Line[Float32](ox, fz(ox + inner_w.unwrap_or(0.0))),
                            AxisStaticAlign.from_keyword(AxisStaticEdge.Start),
                        ),
                        AxisStaticPosition(
                            Line[Float32](oy, oy),
                            AxisStaticAlign.from_keyword(AxisStaticEdge.Start),
                        ),
                    )
                )
            continue
        var parent_w = fopt(inner_w.or_(avail_inner.width.into_option()))
        var parent_h = Opt.none()
        if known_h.s:
            parent_h = fopt(Opt.of(fnn(known_h.v - fnn(rc_sum_v(content_inset)))))
        var margin = finite_rect(resolve_rect_or_zero(cs.margin(), parent_w))
        var pad = finite_rect_non_neg(resolve_rect_or_zero(cs.padding(), parent_w))
        var cborder = finite_rect_non_neg(resolve_rect_or_zero(cs.border(), parent_w))
        var raw_m = cs.margin()
        var is_block_child = disp == Display.Block or disp == Display.FlowRoot
        var rel_x = Float32(0.0)
        var rel_y = Float32(0.0)
        if pos == Position.Relative:
            var ins = cs.inset()
            var ix = fopt(ins.left.resolve_to_option(parent_w))
            if not ix.s:
                var r = fopt(ins.right.resolve_to_option(parent_w))
                if r.s:
                    ix = Opt.of(-r.v)
            rel_x = ix.unwrap_or(0.0)
            var iy = fopt(ins.top.resolve_to_option(parent_h))
            if not iy.s:
                var b = fopt(ins.bottom.resolve_to_option(parent_h))
                if b.s:
                    iy = Opt.of(-b.v)
            rel_y = iy.unwrap_or(0.0)
        var margin_h = fz(margin.left + margin.right)

        var c_pb = finite_sum_axes(finite_rect_non_neg(rc_add(pad, cborder)))
        var c_adj = c_pb if cs.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
        var csize = cs.size()
        var c_known_w = fopt(fopt(csize.width.resolve_to_option(parent_w)).addf(c_adj.width))
        if (not c_known_w.s) and csize.width.is_auto() and (not cs.is_replaced()) and inner_w.s:
            c_known_w = Opt.of(fnn(inner_w.v - margin_h))
        var cmm = sanitize_min_max(
            OSz(
                fopt(cs.min_size().width.resolve_to_option(parent_w)).addf(c_adj.width),
                fopt(cs.min_size().height.resolve_to_option(parent_h)).addf(c_adj.height),
            ),
            OSz(
                fopt(cs.max_size().width.resolve_to_option(parent_w)).addf(c_adj.width),
                fopt(cs.max_size().height.resolve_to_option(parent_h)).addf(c_adj.height),
            ),
        )
        c_known_w = c_known_w.clampo(cmm[0].width, cmm[1].width).maxf(c_pb.width)
        var c_known_h = (
            fopt(fopt(csize.height.resolve_to_option(parent_h)).addf(c_adj.height))
            .clampo(cmm[0].height, cmm[1].height)
            .maxf(c_pb.height)
        )
        var c_avail_w = AvailableSpace.definite(c_known_w.v) if c_known_w.s else sanitize_available_space(
            avail_inner.width.subf(margin_h).maxf(0.0)
        )
        var c_input = LayoutInput(
            OSz(c_known_w, c_known_h),
            BSz(c_known_w.s, c_known_h.s),
            OSz(inner_w, parent_h),
            ASz(c_avail_w, avail_inner.height),
            SizingMode.InherentSize,
            RequestedAxis.Both,
            input.run_mode,
            Line[Bool](is_block_child, is_block_child),
        )
        var co = compute_child_layout(store, child, c_input)

        co.size = finite_size_non_neg(co.size)
        co.first_baseline = fopt(co.first_baseline)
        var tm = CollapsibleMarginSet(fnn(co.top_margin.positive), min(fz(co.top_margin.negative), 0.0))
        var bm = CollapsibleMarginSet(fnn(co.bottom_margin.positive), min(fz(co.bottom_margin.negative), 0.0))
        var child_top = tm.collapse_with_margin(margin.top) if is_block_child else CollapsibleMarginSet.from_margin(
            margin.top
        )
        var child_bottom = bm.collapse_with_margin(margin.bottom) if is_block_child else CollapsibleMarginSet.from_margin(
            margin.bottom
        )
        var collapses_through = is_block_child and co.margins_can_collapse_through
        var can_collapse_top = (
            (not establishes_bfc)
            and input.vertical_margins_are_collapsible.start
            and padding.top == 0.0
            and border.top == 0.0
        )
        var child_y: Float32
        if all_collapsed_through:
            var combined = active_margin.collapse_with_set(child_top)
            if can_collapse_top:
                first_margin_set = combined
                child_y = y
            else:
                child_y = fz(y + fz(combined.resolve()))
        else:
            child_y = fz(y + fz(active_margin.collapse_with_set(child_top).resolve()))

        var child_outer_w = fz(co.size.width + margin_h)
        max_child_w = max(max_child_w, child_outer_w)
        var container_inner_w = inner_w.unwrap_or(max_child_w)
        var free_x = fnn(container_inner_w - child_outer_w)
        var ml = margin.left
        var has_align = False
        var align_center = False
        var applied_extra_x = Float32(0.0)
        if raw_m.left.is_auto() and raw_m.right.is_auto():
            var extra = free_x * 0.5
            ml = extra
            has_align = True
            align_center = True
            applied_extra_x = extra
        elif raw_m.left.is_auto():
            ml = free_x
            has_align = True
            align_center = False
            applied_extra_x = free_x
        elif raw_m.right.is_auto():
            pass
        else:
            match text_align:
                case TextAlign.LegacyCenter:
                    var extra = free_x * 0.5
                    ml = fz(margin.left + extra)
                    has_align = True
                    align_center = True
                    applied_extra_x = extra
                case TextAlign.LegacyRight:
                    ml = fz(margin.left + free_x)
                    has_align = True
                    align_center = False
                    applied_extra_x = free_x
                case _:
                    pass
        var child_x = fz(content_inset.left + ml)
        var loc_x = fz(child_x + rel_x)
        var loc_y = fz(child_y + rel_y)

        if (not first_baseline.s) and not collapses_through:
            first_baseline = fopt(Opt.of(child_y + co.first_baseline.unwrap_or(co.size.height)))

        if is_perform:
            set_box_layout(store, ci, loc_x, loc_y, co.size, pad, cborder)
            var oof_start = len(oof_cands)
            for n in range(len(co.oof_candidates)):
                var cand = co.oof_candidates[n]
                cand.translate(loc_x, loc_y)
                oof_cands.append(cand)
            var oof_end = len(oof_cands)
            if (not inner_w.s) and has_align:
                deferred.append(
                    DeferredAlign(
                        ci, align_center, child_outer_w, applied_extra_x,
                        co.scrollable_overflow_rect, co.size, cs.overflow_x, cs.overflow_y, cs.contain(),
                        oof_start, oof_end,
                    )
                )
            else:
                overflow_rect = rc_union(
                    overflow_rect,
                    compute_scrollable_overflow_contribution(
                        Point[Float32](fz(loc_x - border.left), fz(loc_y - border.top)),
                        co.size, co.scrollable_overflow_rect, cs.overflow_x, cs.overflow_y, cs.contain(), is_scroll,
                    ),
                )

        if collapses_through:
            active_margin = active_margin.collapse_with_set(child_top).collapse_with_set(child_bottom)
        else:
            all_collapsed_through = False
            y = fz(child_y + co.size.height)
            active_margin = child_bottom

    var can_collapse_bottom = (
        (not establishes_bfc)
        and input.vertical_margins_are_collapsible.end
        and padding.bottom == 0.0
        and border.bottom == 0.0
        and not known_h.s
    )
    var trailing = Float32(0.0) if can_collapse_bottom else fz(active_margin.resolve())
    var content_h = fz((y - content_inset.top) + trailing)
    var inset_w = fnn(rc_sum_h(content_inset))
    var inset_h = fnn(rc_sum_v(content_inset))
    var outer_w = max(
        fclamp_o(known_w.unwrap_or(fnn(max_child_w + inset_w)), min_size.width, max_size.width), pb_sum.width
    )
    var outer_h = max(
        fclamp_o(known_h.unwrap_or(fnn(content_h + inset_h)), min_size.height, max_size.height), pb_sum.height
    )
    if (not inner_w.s) and is_perform and (len(deferred) > 0 or len(oof_indices) > 0):
        var final_inner_w = max(outer_w - inset_w, 0.0)
        var end_x = fz(content_inset.left + final_inner_w)
        for q in range(len(oof_indices)):
            var cq = oof_cands[oof_indices[q]]
            cq.sx.area = Line[Float32](cq.sx.area.start, end_x)
            oof_cands[oof_indices[q]] = cq
        for k in range(len(deferred)):
            var rec = deferred[k]
            var final_free_x = fnn(final_inner_w - rec.child_outer_w)
            var target_extra_x = final_free_x * 0.5 if rec.center else final_free_x
            var dx = target_extra_x - rec.applied_extra_x
            if dx != 0.0 and is_finite(dx):
                store.set_box_x(rec.slot_idx, fz(store.boxes[rec.slot_idx].x + dx))
                for q in range(rec.oof_start, rec.oof_end):
                    var cq = oof_cands[q]
                    cq.sx.area = Line[Float32](fz(cq.sx.area.start + dx), fz(cq.sx.area.end + dx))
                    oof_cands[q] = cq
            var bx = store.boxes[rec.slot_idx]
            overflow_rect = rc_union(
                overflow_rect,
                compute_scrollable_overflow_contribution(
                    Point[Float32](fz(bx.x - border.left), fz(bx.y - border.top)),
                    rec.child_size, rec.child_overflow, rec.ov_x, rec.ov_y, rec.contain, is_scroll,
                ),
            )
    var size = Sz(outer_w, outer_h)
    var out = LayoutOutput.from_sizes_and_baselines(
        size, rc_union(finite_rect(overflow_rect), Rc(0.0, outer_w, 0.0, outer_h)), first_baseline
    )
    out.top_margin = first_margin_set
    out.bottom_margin = active_margin if can_collapse_bottom else CollapsibleMarginSet.zero()
    out.margins_can_collapse_through = (
        (not establishes_bfc) and all_collapsed_through and pb_sum.height == 0.0 and outer_h == 0.0
    )
    out.oof_candidates = oof_cands^
    out.has_pos_area = True
    out.pos_area_size = Sz(fnn(size.width - fnn(rc_sum_h(border))), fnn(size.height - fnn(rc_sum_v(border))))
    out.pos_area_x = border.left
    out.pos_area_y = border.top
    return out^


# ------------------------------------------------------------------------ flex
def main_ax[T: ImplicitlyCopyable & Deinitable](s: Size[T], row: Bool) -> T:
    return s.width if row else s.height


def cross_ax[T: ImplicitlyCopyable & Deinitable](s: Size[T], row: Bool) -> T:
    return s.height if row else s.width


def set_main[T: ImplicitlyCopyable & Deinitable](mut s: Size[T], row: Bool, v: T):
    if row:
        s.width = v
    else:
        s.height = v


def set_cross[T: ImplicitlyCopyable & Deinitable](mut s: Size[T], row: Bool, v: T):
    if row:
        s.height = v
    else:
        s.width = v


def r_main_start[T: ImplicitlyCopyable & Deinitable](r: Rect[T], row: Bool) -> T:
    return r.left if row else r.top


def r_main_end[T: ImplicitlyCopyable & Deinitable](r: Rect[T], row: Bool) -> T:
    return r.right if row else r.bottom


def r_cross_start[T: ImplicitlyCopyable & Deinitable](r: Rect[T], row: Bool) -> T:
    return r.top if row else r.left


def r_cross_end[T: ImplicitlyCopyable & Deinitable](r: Rect[T], row: Bool) -> T:
    return r.bottom if row else r.right


def r_main_sum(r: Rc, row: Bool) -> Float32:
    return (r.left + r.right) if row else (r.top + r.bottom)


def r_cross_sum(r: Rc, row: Bool) -> Float32:
    return (r.top + r.bottom) if row else (r.left + r.right)


def axis_of(row: Bool) -> RequestedAxis:
    return RequestedAxis.Horizontal if row else RequestedAxis.Vertical


def sum_axis_gaps(gap: Float32, n: Int) -> Float32:
    return Float32(0.0) if n <= 1 else gap * Float32(n - 1)


def asz_with_main(a: ASz, row: Bool, v: AvailableSpace) -> ASz:
    if row:
        return ASz(v, a.height)
    return ASz(a.width, v)


def asz_with_cross(a: ASz, row: Bool, v: AvailableSpace) -> ASz:
    if row:
        return ASz(a.width, v)
    return ASz(v, a.height)


def osz_with_main(a: OSz, row: Bool, v: Opt) -> OSz:
    if row:
        return OSz(v, a.height)
    return OSz(a.width, v)


def osz_with_cross(a: OSz, row: Bool, v: Opt) -> OSz:
    if row:
        return OSz(a.width, v)
    return OSz(v, a.height)


def resolve_normal_alignment(a: AlignItems) -> AlignItems:
    if a.keyword == AlignItemsKeyword.Normal:
        return AlignItems.new(AlignItemsKeyword.Stretch)
    return a


@fieldwise_init
struct SizingKw(Copyable, ImplicitlyCopyable):
    """kind: 0 = None, 1 = Measure(avail), 2 = Exact(v)."""

    var kind: Int
    var avail: AvailableSpace
    var v: Float32


def resolve_sizing_keyword(style: Len, stretch: Opt, pct_basis: Opt) -> SizingKw:
    var none = SizingKw(0, AvailableSpace.max_content(), 0.0)
    if style.tag == MIN_CONTENT_TAG:
        return SizingKw(1, AvailableSpace.min_content(), 0.0)
    if style.tag == MAX_CONTENT_TAG:
        return SizingKw(1, AvailableSpace.max_content(), 0.0)
    if style.tag == FIT_CONTENT_PX_TAG:
        return SizingKw(1, AvailableSpace.definite(style.value), 0.0)
    if style.tag == FIT_CONTENT_PERCENT_TAG:
        if pct_basis.s:
            return SizingKw(1, AvailableSpace.definite(pct_basis.v * style.value), 0.0)
        return none
    if style.tag == FIT_CONTENT_KEYWORD_TAG:
        if stretch.s:
            return SizingKw(1, AvailableSpace.definite(stretch.v), 0.0)
        return none
    if style.tag == STRETCH_TAG:
        if stretch.s:
            return SizingKw(2, AvailableSpace.max_content(), stretch.v)
        return none
    return none


@fieldwise_init
struct FlexItem(Copyable, ImplicitlyCopyable):
    var slot: SlotId
    var order: Int
    var css_order: Int32
    var size: OSz
    var size_style: LenSize
    var flex_basis_style: Len
    var min_size: OSz
    var max_size: OSz
    var aspect: Opt
    var rel: Sz
    var margin: Rc
    var margin_auto: Rect[Bool]
    var padding: Rc
    var border: Rc
    var align_self: AlignItems
    var ov_x: Overflow
    var ov_y: Overflow
    var flex_grow: Float32
    var flex_shrink: Float32
    var flex_basis: Float32
    var inner_flex_basis: Float32
    var violation: Float32
    var resolved_min: Float32
    var min_lazy: Bool
    var hyp_inner: Sz
    var hyp_outer: Sz
    var target: Sz
    var outer_target: Sz
    var content_flex_fraction: Float32
    var baseline: Float32
    var offset_main: Float32
    var offset_cross: Float32
    var frozen: Bool
    var basis_definite: Bool
    var content_box: Bool
    var child_count: Int

    def is_scroll_container(self) -> Bool:
        return self.ov_x.is_scroll_container() or self.ov_y.is_scroll_container()

    def participates_in_baseline(self, row: Bool) -> Bool:
        return (
            self.align_self.keyword == AlignItemsKeyword.Baseline
            and not r_cross_start(self.margin_auto, row)
            and not r_cross_end(self.margin_auto, row)
        )


@fieldwise_init
struct FlexLine(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var cross_size: Float32
    var offset_cross: Float32


@fieldwise_init
struct AlgoConstants(Copyable, ImplicitlyCopyable):
    var dir: FlexDirection
    var layout_direction: Direction
    var is_row: Bool
    var is_column: Bool
    var is_wrap: Bool
    var is_wrap_reverse: Bool
    var min_size: OSz
    var max_size: OSz
    var border: Rc
    var content_box_inset: Rc
    var gutter_x: Float32
    var gutter_y: Float32
    var is_scroll_container: Bool
    var gap: Sz
    var align_items: AlignItems
    var align_content: AlignContent
    var justify_content: AlignContent
    var node_outer_size: OSz
    var node_inner_size: OSz
    var known_main_size_is_definite: Bool
    var has_definite_main_size: Bool
    var has_definite_cross_size: Bool
    var cross_axis_available_space_is_definite: Bool
    var container_size: Sz
    var inner_container_size: Sz
    var whole_col: Bool


def item_known_dimension_definiteness(c: AlgoConstants, it: FlexItem) -> BSz:
    var row = c.is_row
    var main_def = c.has_definite_main_size or it.basis_definite
    var has_auto = r_cross_start(it.margin_auto, row) or r_cross_end(it.margin_auto, row)
    var cross_sz = cross_ax(it.size_style, row)
    var stretched = (not has_auto) and (
        cross_sz.is_stretch() or (it.align_self.keyword == AlignItemsKeyword.Stretch and cross_sz.is_auto())
    )
    var cross_def = (
        stretched
        or cross_ax(it.size, row).s
        or ((not c.is_row) and c.cross_axis_available_space_is_definite)
    )
    var out = BSz(True, True)
    set_main(out, row, main_def)
    set_cross(out, row, cross_def)
    return out


def stretched_cross_size(
    c: AlgoConstants,
    align_self: AlignItems,
    cross_style: Len,
    margin_auto: Rect[Bool],
    margin_cross: Float32,
    min_cross: Opt,
    max_cross: Opt,
) -> Opt:
    var row = c.is_row
    var cross_parent = cross_ax(c.node_inner_size, row)
    if not cross_parent.s:
        return Opt.none()
    if (
        c.is_wrap
        or (not c.has_definite_cross_size)
        or align_self.keyword != AlignItemsKeyword.Stretch
        or not (cross_style.is_auto() or cross_style.is_stretch())
        or r_cross_start(margin_auto, row)
        or r_cross_end(margin_auto, row)
    ):
        return Opt.none()
    return Opt.of(fclamp_o(max(cross_parent.v - margin_cross, 0.0), min_cross, max_cross))


@fieldwise_init
struct CrossDims(Copyable, ImplicitlyCopyable):
    var t_min: OSz
    var t_max: OSz
    var cross_avail: AvailableSpace
    var ckd: OSz
    var cross_def: Bool


def child_cross_avail_and_known_dims(
    c: AlgoConstants,
    avail: ASz,
    size: OSz,
    size_style: LenSize,
    min_size: OSz,
    max_size: OSz,
    aspect: Opt,
    align_self: AlignItems,
    margin: Rc,
    margin_auto: Rect[Bool],
) -> CrossDims:
    var row = c.is_row
    var cross_parent = cross_ax(c.node_inner_size, row)
    var t_min = apply_aspect_ratio(min_size, aspect)
    var t_max = apply_aspect_ratio(max_size, aspect)
    var min_c = cross_ax(t_min, row)
    var max_c = cross_ax(t_max, row)
    var av = cross_ax(avail, row)
    var cross_avail: AvailableSpace
    if av.kind == 0:
        cross_avail = AvailableSpace.definite(
            fclamp_o(max(cross_parent.unwrap_or(av.v) - r_cross_sum(margin, row), 0.0), min_c, max_c)
        )
    elif av.kind == 1:
        cross_avail = AvailableSpace.definite(min_c.v) if min_c.s else AvailableSpace.min_content()
    else:
        cross_avail = AvailableSpace.definite(max_c.v) if max_c.s else AvailableSpace.max_content()
    var cross_def = cross_ax(size, row).s
    var ckd = osz_with_main(size, row, Opt.none())
    var cc = cross_ax(ckd, row).clampo(min_c, max_c)
    ckd = osz_with_cross(ckd, row, cc)
    if not cc.s:
        var st = stretched_cross_size(
            c, align_self, cross_ax(size_style, row), margin_auto, r_cross_sum(margin, row), min_c, max_c
        )
        if st.s:
            ckd = osz_with_cross(ckd, row, st)
            cross_def = True
    return CrossDims(t_min, t_max, cross_avail, ckd, cross_def)


def measure_input(known: OSz, parent: OSz, avail: ASz, sizing: SizingMode, axis: RequestedAxis) -> LayoutInput:
    return LayoutInput(
        known,
        BSz(True, True),
        parent,
        avail,
        sizing,
        axis,
        RunMode.ComputeSize,
        Line[Bool](False, False),
    )


@fieldwise_init
struct FlexMetrics(Copyable, ImplicitlyCopyable):
    var padding: Rc
    var border: Rc
    var pb_sum: Sz
    var adj: Sz
    var min_size: OSz
    var max_size: OSz
    var ov_x: Overflow
    var ov_y: Overflow
    var scrollbar_width: Float32
    var direction: Direction
    var aspect_ratio: Opt
    var eff_size: LenSize


def resolve_flex_box_metrics(st: LayoutStyle, input: LayoutInput) -> FlexMetrics:
    var parent_size = input.parent_size
    var padding = resolve_rect_or_zero(st.padding(), parent_size.width)
    var raw_aspect = st.aspect_ratio()
    var ratio = Opt.none()
    if raw_aspect.s and is_finite(raw_aspect.v) and raw_aspect.v > 0.0:
        ratio = raw_aspect
    var eff_size = LenSize(Len.auto(), Len.auto())
    match input.sizing_mode:
        case SizingMode.InherentSize:
            var rr = resolve_container_size_and_ratio(st, parent_size, input.known_dimensions, input.sizing_mode)
            eff_size = rr[0]
            ratio = rr[1]
        case SizingMode.ContentSize:
            pass
    var border = resolve_rect_or_zero(st.border(), parent_size.width)
    # Upstream flex/mod.rs: padding.sum_axes() + border.sum_axes() (the rounding order differs from (padding + border).sum_axes()).
    var pb_pad = rc_sum_axes(padding)
    var pb_bor = rc_sum_axes(border)
    var pb_sum = Sz(pb_pad.width + pb_bor.width, pb_pad.height + pb_bor.height)
    var adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    return FlexMetrics(
        padding,
        border,
        pb_sum,
        adj,
        osz_add(apply_aspect_ratio(resolve_size(st.min_size(), parent_size), ratio), adj),
        osz_add(apply_aspect_ratio(resolve_size(st.max_size(), parent_size), ratio), adj),
        st.overflow_x,
        st.overflow_y,
        st.scrollbar_width(),
        st.direction(),
        ratio,
        eff_size,
    )


def compute_constants(
    st: LayoutStyle, m: FlexMetrics, known: OSz, kd_def: BSz, available_space: ASz
) -> AlgoConstants:
    var dir = st.flex_direction()
    var is_row = dir.is_row()
    var wrap = st.flex_wrap()
    var align_items = resolve_normal_alignment(st.align_items())
    var align_content = st.align_content()
    if align_content.keyword == AlignContentKeyword.Normal:
        align_content = AlignContent.new(AlignContentKeyword.Stretch)
    var justify_content = st.justify_content()
    if justify_content.keyword == AlignContentKeyword.Normal:
        justify_content = AlignContent.new(AlignContentKeyword.FlexStart)
    var sw = m.scrollbar_width
    var gutter_x = sw if m.ov_y == Overflow.Scroll else Float32(0.0)
    var gutter_y = sw if m.ov_x == Overflow.Scroll else Float32(0.0)
    var is_scroll_container = m.ov_x.is_scroll_container() or m.ov_y.is_scroll_container()
    var inset = rc_add(m.padding, m.border)
    inset.bottom += gutter_y
    match m.direction:
        case Direction.Ltr:
            inset.right += gutter_x
        case Direction.Rtl:
            inset.left += gutter_x
    var node_inner = osz_sub(known, rc_sum_axes(inset))
    var known_main_def = main_ax(kd_def, is_row)
    var has_def_main = known_main_def and main_ax(known, is_row).s
    var has_def_cross = cross_ax(kd_def, is_row) and cross_ax(known, is_row).s
    var cross_avail_def = has_def_cross or cross_ax(available_space, is_row).is_definite()
    var gap_ctx = OSz(node_inner.width.or_(Opt.of(0.0)), node_inner.height.or_(Opt.of(0.0)))
    var gap = Sz(
        st.gap().width.resolve_or_zero(gap_ctx.width),
        st.gap().height.resolve_or_zero(gap_ctx.height),
    )
    return AlgoConstants(
        dir,
        m.direction,
        is_row,
        not is_row,
        wrap != FlexWrap.NoWrap,
        wrap == FlexWrap.WrapReverse,
        m.min_size,
        m.max_size,
        m.border,
        inset,
        gutter_x,
        gutter_y,
        is_scroll_container,
        gap,
        align_items,
        align_content,
        justify_content,
        known,
        node_inner,
        known_main_def,
        has_def_main,
        has_def_cross,
        cross_avail_def,
        Sz(0.0, 0.0),
        Sz(0.0, 0.0),
        st.whole_rows_column(),
    )


def determine_available_space(known: OSz, outer: ASz, c: AlgoConstants) -> ASz:
    var iw = rc_sum_h(c.content_box_inset)
    var ih = rc_sum_v(c.content_box_inset)
    var w = AvailableSpace.definite(max(known.width.v - iw, 0.0)) if known.width.s else outer.width.subf(iw).maxf(0.0)
    var h = AvailableSpace.definite(max(known.height.v - ih, 0.0)) if known.height.s else outer.height.subf(ih).maxf(
        0.0
    )
    return ASz(w, h)


def generate_anonymous_flex_items(
    mut store: LayoutStore, node: SlotId, c: AlgoConstants, parent_input: LayoutInput
) -> List[FlexItem]:
    var items = List[FlexItem](capacity=Int(store.child_len[node.idx()]))
    var row = c.is_row
    var pct_res = c.node_inner_size
    if not c.known_main_size_is_definite:
        pct_res = osz_with_main(pct_res, row, Opt.none())
    var cstart = Int(store.child_start[node.idx()])
    var count = Int(store.child_len[node.idx()])
    var any_order = False
    for index in range(count):
        var child = SlotId(store.curr_children[cstart + index])
        ref cs = store.styles[child.idx()]
        if cs.position().is_out_of_flow() or cs.display() == Display.None_:
            continue
        var padding = resolve_rect_or_zero(cs.padding(), c.node_inner_size.width)
        var border = resolve_rect_or_zero(cs.border(), c.node_inner_size.width)
        var pb_sum = rc_sum_axes(rc_add(padding, border))
        var content_box = cs.box_sizing() == BoxSizing.ContentBox
        var adj = pb_sum if content_box else Sz(0.0, 0.0)
        var rel = Sz(0.0, 0.0)
        if cs.position() == Position.Relative:
            var ins = cs.inset()
            var il = ins.left.resolve_to_option(c.node_inner_size.width)
            var ir = ins.right.resolve_to_option(c.node_inner_size.width)
            var it_ = ins.top.resolve_to_option(c.node_inner_size.height)
            var ib = ins.bottom.resolve_to_option(c.node_inner_size.height)
            var neg_r = Opt.of(-ir.v) if ir.s else Opt.none()
            var neg_b = Opt.of(-ib.v) if ib.s else Opt.none()
            var neg_l = Opt.of(-il.v) if il.s else Opt.none()
            var mainv: Float32
            var crossv: Float32
            if c.is_row and c.layout_direction.is_rtl():
                mainv = ir.or_(neg_l).unwrap_or(0.0)
            elif row:
                mainv = il.or_(neg_r).unwrap_or(0.0)
            else:
                mainv = it_.or_(neg_b).unwrap_or(0.0)
            if c.is_column and c.layout_direction.is_rtl():
                crossv = neg_r.or_(il).unwrap_or(0.0)
            elif row:
                crossv = it_.or_(neg_b).unwrap_or(0.0)
            else:
                crossv = il.or_(neg_r).unwrap_or(0.0)
            if row:
                rel = Sz(mainv, crossv)
            else:
                rel = Sz(crossv, mainv)
        var css_order = cs.order()
        if css_order != 0:
            any_order = True
        var sizing = resolve_flex_child_sizing(row, store.styles[node.idx()], parent_input, cs, c.whole_col)
        var csize = sizing.size
        var ratio = sizing.aspect_ratio
        var size = osz_add(apply_aspect_ratio(resolve_size(csize, pct_res), ratio), adj)
        var margin_len = cs.margin()
        var margin_auto = Rect[Bool](
            margin_len.left.is_auto(), margin_len.right.is_auto(), margin_len.top.is_auto(), margin_len.bottom.is_auto()
        )
        var aself = resolve_normal_alignment(cs.align_self().v if cs.align_self().s else c.align_items)
        aself = aself.resolve_self_relative(cs.direction(), c.layout_direction, c.is_column)
        items.append(
            FlexItem(
                child,
                index,
                css_order,
                size,
                csize,
                sizing.flex_basis,
                osz_add(resolve_size(sizing.min_size, pct_res), adj),
                osz_add(resolve_size(sizing.max_size, pct_res), adj),
                ratio,
                rel,
                resolve_rect_or_zero(margin_len, c.node_inner_size.width),
                margin_auto,
                padding,
                border,
                aself,
                cs.overflow_x,
                cs.overflow_y,
                cs.flex_grow(),
                cs.flex_shrink(),
                0.0,
                0.0,
                0.0,
                0.0,
                False,
                Sz(0.0, 0.0),
                Sz(0.0, 0.0),
                Sz(0.0, 0.0),
                Sz(0.0, 0.0),
                0.0,
                0.0,
                0.0,
                0.0,
                False,
                False,
                content_box,
                Int(store.child_len[child.idx()]),
            )
        )
    if any_order:
        # stable insertion sort by css order
        for i in range(1, len(items)):
            var j = i
            while j > 0 and items[j - 1].css_order > items[j].css_order:
                var tmp = items[j - 1]
                items[j - 1] = items[j]
                items[j] = tmp
                j -= 1
    return items^


def overflow_auto_min_main(it: FlexItem, row: Bool) -> Opt:
    var ov = it.ov_x if row else it.ov_y
    return Opt.of(0.0) if ov.is_scroll_container() else Opt.none()


def flex_base_sizes(
    mut store: LayoutStore,
    mut items: List[FlexItem],
    c: AlgoConstants,
    avail: ASz,
):
    var row = c.is_row
    var main_is_row = row
    var child_parent = osz_with_cross(osz_none(), row, cross_ax(c.node_inner_size, row))
    var pct_main = main_ax(c.node_inner_size, row) if c.known_main_size_is_definite else Opt.none()
    for idx in range(len(items)):
        ref it = items[idx]
        var cd = child_cross_avail_and_known_dims(
            c, avail, it.size, it.size_style, it.min_size, it.max_size, it.aspect, it.align_self, it.margin, it.margin_auto
        )
        var pb_main = r_main_sum(rc_add(it.padding, it.border), row)
        var adj = pb_main if it.content_box else Float32(0.0)
        var fb_style = it.flex_basis_style
        var fb_res = fb_style.resolve_to_option(pct_main).addf(adj)
        var definite = False
        var measured_avail = Opt2[AvailableSpace](AvailableSpace.max_content(), False)
        var resolved_now = Opt.none()
        var main_sz = main_ax(it.size, row)
        var stretch = pct_main.subf(r_main_sum(it.margin, row)).maxf(0.0)
        var kw_avail = Opt2[AvailableSpace](AvailableSpace.max_content(), False)
        var done = False
        if fb_style.is_content():
            pass
        elif fb_style.is_sizing_keyword():
            var kw = resolve_sizing_keyword(fb_style, stretch, pct_main)
            if kw.kind == 2:
                definite = True
                resolved_now = Opt.of(kw.v)
                done = True
            elif kw.kind == 1:
                kw_avail = Opt2[AvailableSpace](kw.avail, True)
        else:
            var fb_opt = fb_res.or_(main_sz if fb_style.is_auto() else Opt.none())
            if fb_opt.s:
                definite = True
                resolved_now = fb_opt
                done = True
            elif fb_style.is_auto():
                var kw = resolve_sizing_keyword(main_ax(it.size_style, row), stretch, pct_main)
                if kw.kind == 2:
                    definite = True
                    resolved_now = Opt.of(kw.v)
                    done = True
                elif kw.kind == 1:
                    kw_avail = Opt2[AvailableSpace](kw.avail, True)
        if (not done) and cd.cross_def and it.aspect.s and cross_ax(cd.ckd, row).s:
            definite = True
            var cross = cross_ax(cd.ckd, row).v
            resolved_now = Opt.of(cross * it.aspect.v if row else cross / it.aspect.v)
            done = True
        var main_avail = AvailableSpace.max_content()
        if not done:
            if kw_avail.s:
                main_avail = kw_avail.v
            elif main_ax(avail, row).is_min_content():
                main_avail = AvailableSpace.min_content()
            else:
                main_avail = AvailableSpace.max_content()
            measured_avail = Opt2[AvailableSpace](main_avail, True)
        var raw_flex_basis: Float32
        if resolved_now.s:
            raw_flex_basis = resolved_now.v
        else:
            var c_avail = asz_with_cross(asz_with_main(asz_max_content(), row, main_avail), row, cd.cross_avail)
            var inp = measure_input(cd.ckd, child_parent, c_avail, SizingMode.ContentSize, axis_of(main_is_row))
            var out = eval_child(store, it.slot, inp, c.whole_col)
            raw_flex_basis = main_ax(out.size, row)
        var flex_basis = max(raw_flex_basis, pb_main)
        var style_min_main = main_ax(it.min_size, row).or_(overflow_auto_min_main(it, row))
        var t_max_main = main_ax(cd.t_max, row)
        var size_main = main_ax(it.size, row)
        var resolved_min = Float32(0.0)
        var lazy = False
        if style_min_main.s:
            resolved_min = style_min_main.v
        elif measured_avail.s and measured_avail.v.is_min_content():
            resolved_min = max(fmin_o(fmin_o(raw_flex_basis, size_main), t_max_main), pb_main)
        elif c.has_definite_main_size and (
            (size_main.s and size_main.v <= flex_basis)
            or (
                measured_avail.s
                and measured_avail.v.is_max_content()
                and (not it.aspect.s)
                and is_finite(flex_basis)
                and ((not t_max_main.s) or t_max_main.v >= flex_basis)
                and (
                    it.child_count == 0
                    or (
                        c.is_column
                        and (not c.whole_col)
                        and store.styles[it.slot.idx()].display() == Display.Flex
                        and store.styles[it.slot.idx()].flex_wrap() == FlexWrap.NoWrap
                        and (not store.styles[it.slot.idx()].aspect_ratio().s)
                        and subtree_height_monotonic(store, it.slot.idx())
                    )
                )
            )
        ):
            lazy = True
        else:
            var c_avail2 = asz_with_cross(asz_min_content(), row, cd.cross_avail)
            var inp2 = measure_input(cd.ckd, child_parent, c_avail2, SizingMode.ContentSize, axis_of(main_is_row))
            var out2 = eval_child(store, it.slot, inp2, c.whole_col)
            resolved_min = max(fmin_o(fmin_o(main_ax(out2.size, row), size_main), t_max_main), pb_main)
        var t_min_main = main_ax(cd.t_min, row)
        var hyp_min: Float32
        if lazy:
            hyp_min = fmax_o(pb_main, t_min_main)
        else:
            hyp_min = max(fmax_o(resolved_min, t_min_main), pb_main)
        var hyp_inner = fclamp_o(flex_basis, Opt.of(hyp_min), t_max_main)
        items[idx].basis_definite = definite
        items[idx].flex_basis = flex_basis
        items[idx].inner_flex_basis = flex_basis - pb_main
        items[idx].resolved_min = resolved_min
        items[idx].min_lazy = lazy
        set_main(items[idx].hyp_inner, row, hyp_inner)
        set_main(items[idx].hyp_outer, row, hyp_inner + r_main_sum(it.margin, row))


comptime FLEX_WRAP_SLACK: Float32 = 1.0 / 256.0
"""Upstream flex/basis.rs FLEX_WRAP_SLACK: line-breaking tolerance so a line that fits at max-content does not wrap on rounding."""


def collect_flex_lines(c: AlgoConstants, avail: ASz, items: List[FlexItem]) -> List[FlexLine]:
    var lines = List[FlexLine]()
    var row = c.is_row
    var n = len(items)
    if (not c.is_wrap) or (not c.known_main_size_is_definite):
        lines.append(FlexLine(0, n, 0.0, 0.0))
        return lines^
    var max_main = main_ax(c.max_size, row)
    var main_avail: AvailableSpace
    var am = main_ax(avail, row)
    if max_main.s:
        var a = am.into_option().unwrap_or(max_main.v)
        if not c.has_definite_main_size:
            a = min(a, max_main.v)
        a = fmax_o(a, main_ax(c.min_size, row))
        main_avail = AvailableSpace.definite(a)
    elif (not c.is_row) and (not c.has_definite_main_size) and am.is_definite():
        main_avail = AvailableSpace.max_content()
    else:
        main_avail = am
    if main_avail.is_max_content():
        lines.append(FlexLine(0, n, 0.0, 0.0))
    elif main_avail.is_min_content():
        for i in range(n):
            lines.append(FlexLine(i, i + 1, 0.0, 0.0))
    else:
        var limit = main_avail.v + FLEX_WRAP_SLACK
        var gap = main_ax(c.gap, row)
        var cursor = 0
        while cursor < n:
            var items_main = Float32(0.0)
            var end = n
            for idx in range(cursor, n):
                items_main += main_ax(items[idx].hyp_outer, row)
                var length = items_main + sum_axis_gaps(gap, idx - cursor + 1)
                if length > limit and idx != cursor:
                    end = idx
                    break
            lines.append(FlexLine(cursor, end, 0.0, 0.0))
            cursor = end
    return lines^


def longest_line_basis(items: List[FlexItem], lines: List[FlexLine], row: Bool, gap: Float32) -> Float32:
    var best = Float32(0.0)
    var first = True
    for li in range(len(lines)):
        ref line = lines[li]
        var total = Float32(0.0)
        for k in range(line.start, line.end):
            ref it = items[k]
            var pb = r_main_sum(rc_add(it.padding, it.border), row)
            var mm = r_main_sum(it.margin, row)
            var v: Float32
            if it.basis_definite:
                v = max(fmax_o(it.flex_basis, main_ax(it.min_size, row)) + mm, pb)
            else:
                v = max(fclamp_o(it.flex_basis, main_ax(it.min_size, row), main_ax(it.max_size, row)), pb) + mm
            total += v
        total += sum_axis_gaps(gap, line.end - line.start)
        if first or total > best:
            best = total
            first = False
    return best


def commit_outer_main(mut c: AlgoConstants, raw_outer: Float32):
    var row = c.is_row
    var main_inset = r_main_sum(c.content_box_inset, row)
    var gutter = c.gutter_x if row else c.gutter_y
    var outer = max(fclamp_o(raw_outer, main_ax(c.min_size, row), main_ax(c.max_size, row)), main_inset - gutter)
    var inner = max(outer - main_inset, 0.0)
    set_main(c.container_size, row, outer)
    set_main(c.inner_container_size, row, inner)
    set_main(c.node_inner_size, row, Opt.of(inner))


def compute_flex_fraction(diff: Float32, flex_grow: Float32, flex_shrink: Float32, inner_flex_basis: Float32) -> Float32:
    if diff > 0.0:
        return diff / max(Float32(1.0), flex_grow)
    if diff < 0.0:
        var d = max(Float32(1.0), flex_shrink) * inner_flex_basis
        return Float32(0.0) if d == 0.0 else diff / d
    return 0.0


def flex_fraction_delta(flex_grow: Float32, flex_shrink: Float32, inner_flex_basis: Float32, ff: Float32) -> Float32:
    if ff > 0.0:
        return max(Float32(1.0), flex_grow) * ff
    if ff < 0.0:
        return max(Float32(1.0), flex_shrink) * inner_flex_basis * ff
    return 0.0


def try_resolve_container_main_sync(
    items: List[FlexItem], lines: List[FlexLine], mut c: AlgoConstants, avail: ASz
) -> Bool:
    var row = c.is_row
    var main_inset = r_main_sum(c.content_box_inset, row)
    var am = main_ax(avail, row)
    var raw_outer: Float32
    if am.is_definite():
        var longest = longest_line_basis(items, lines, row, main_ax(c.gap, row))
        var sz = longest + main_inset
        raw_outer = max(sz, am.v) if len(lines) > 1 else sz
    elif am.is_min_content() and c.is_wrap:
        raw_outer = longest_line_basis(items, lines, row, main_ax(c.gap, row)) + main_inset
    else:
        return False
    commit_outer_main(c, raw_outer)
    return True


def step_container_main_size(
    mut store: LayoutStore,
    mut items: List[FlexItem],
    lines: List[FlexLine],
    mut c: AlgoConstants,
    avail: ASz,
):
    var row = c.is_row
    var child_parent_node = c.node_inner_size
    var main_size = Float32(0.0)
    for li in range(len(lines)):
        ref line = lines[li]
        for idx in range(line.start, line.end):
            ref it = items[idx]
            var style_min = main_ax(it.min_size, row)
            var style_pref = main_ax(it.size, row)
            var style_max = main_ax(it.max_size, row)
            var fb = it.flex_basis
            var fb_def = it.basis_definite
            var ifb = it.inner_flex_basis
            var fg = it.flex_grow
            var fs = it.flex_shrink
            var rmin = -INF if it.min_lazy else it.resolved_min
            var mm = r_main_sum(it.margin, row)
            var pb = r_main_sum(rc_add(it.padding, it.border), row)
            var is_scroll = it.is_scroll_container()
            var mc = r_cross_sum(it.margin, row)
            var contrib: Float32
            var clamp_b = Opt.of(max(fb, style_pref.v) if style_pref.s else fb) if row else Opt.of(fb)
            var fb_min = clamp_b if fs == 0.0 else Opt.none()
            var fb_max = clamp_b if fg == 0.0 else Opt.none()
            var min_m_o = style_min.maxo(fb_min).or_(fb_min)
            var min_m = max(min_m_o.unwrap_or(rmin), rmin)
            var max_m_o = style_max.mino(fb_max).or_(fb_max)
            var max_m = max_m_o.unwrap_or(INF)
            var arm: Int
            if style_pref.s and (max_m <= min_m or max_m <= style_pref.v):
                arm = 1
            elif max_m <= min_m:
                arm = 2
            elif is_scroll:
                arm = 3
            elif style_pref.s:
                arm = 4
            else:
                arm = 5
            if arm == 1:
                var pref = max(min(style_pref.v, max_m), min_m)
                contrib = (pref if fb_def else max(fclamp_o(pref, style_min, style_max), pb)) + mm
            elif arm == 2:
                contrib = (min_m if fb_def else max(fclamp_o(min_m, style_min, style_max), pb)) + mm
            elif arm == 3:
                contrib = (fmax_o(fb, style_min) if fb_def else max(fclamp_o(fb, style_min, style_max), pb)) + mm
            elif arm == 4:
                var inner = max(style_pref.v, pb)
                if row:
                    contrib = fclamp_o(inner + mm, style_min, style_max)
                else:
                    contrib = fclamp_o(max(inner, fb) + mm, style_min, style_max)
            else:
                var cross_parent = cross_ax(c.node_inner_size, row)
                var av = cross_ax(avail, row)
                var cross_avail = av
                if av.is_definite():
                    cross_avail = AvailableSpace.definite(max(cross_parent.unwrap_or(av.v) - mc, 0.0))
                cross_avail = cross_avail.clampo(cross_ax(it.min_size, row), cross_ax(it.max_size, row))
                var c_avail = asz_with_cross(avail, row, cross_avail)
                var ckd = osz_with_main(it.size, row, Opt.none())
                var tmin = apply_aspect_ratio(it.min_size, it.aspect)
                var tmax = apply_aspect_ratio(it.max_size, it.aspect)
                ckd = osz_with_cross(ckd, row, cross_ax(ckd, row).clampo(cross_ax(tmin, row), cross_ax(tmax, row)))
                if not cross_ax(ckd, row).s:
                    var stv = stretched_cross_size(
                        c,
                        it.align_self,
                        cross_ax(it.size_style, row),
                        it.margin_auto,
                        mc,
                        cross_ax(tmin, row),
                        cross_ax(tmax, row),
                    )
                    if stv.s:
                        ckd = osz_with_cross(ckd, row, stv)
                var inp = measure_input(ckd, c.node_inner_size, c_avail, SizingMode.ContentSize, axis_of(row))
                var out = eval_child(store, it.slot, inp, c.whole_col)
                var measured = main_ax(out.size, row)
                var cck = cross_ax(ckd, row)
                var transferred = Opt.none()
                if it.aspect.s and cck.s:
                    transferred = Opt.of(cck.v * it.aspect.v if row else cck.v / it.aspect.v)
                var inner = fmax_o(measured, transferred)
                if row:
                    contrib = fclamp_o(inner + mm, style_min, style_max)
                else:
                    contrib = fclamp_o(max(inner, fb) + mm, style_min, style_max)
            items[idx].content_flex_fraction = compute_flex_fraction(contrib - fb, fg, fs, ifb)
        var sum = Float32(0.0)
        for idx in range(line.start, line.end):
            ref it = items[idx]
            var dc = flex_fraction_delta(it.flex_grow, it.flex_shrink, it.inner_flex_basis, it.content_flex_fraction)
            var sz = it.flex_basis + dc
            set_main(items[idx].outer_target, row, sz)
            set_main(items[idx].target, row, sz)
            sum += sz
        main_size = max(main_size, sum + sum_axis_gaps(main_ax(c.gap, row), line.end - line.start))
    var raw = main_size + r_main_sum(c.content_box_inset, row)
    commit_outer_main(c, raw)
    _ = child_parent_node


def finish_container_main_size(store: LayoutStore, node: SlotId, mut c: AlgoConstants):
    var row = c.is_row
    var inner_main = main_ax(c.inner_container_size, row)
    set_main(c.node_inner_size, row, Opt.of(inner_main))
    set_main(c.node_outer_size, row, Opt.of(main_ax(c.container_size, row)))
    var g = store.styles[node.idx()].gap()
    var new_gap = (g.width if row else g.height).resolve_to_option(Opt.of(inner_main)).unwrap_or(0.0)
    set_main(c.gap, row, new_gap)


def resolve_flexible_lengths(
    mut store: LayoutStore, mut items: List[FlexItem], lines: List[FlexLine], c: AlgoConstants, avail: ASz
):
    var row = c.is_row
    var child_parent = osz_with_cross(osz_none(), row, cross_ax(c.node_inner_size, row))
    for li in range(len(lines)):
        ref line = lines[li]
        var ls = line.start
        var le = line.end
        var gap = sum_axis_gaps(main_ax(c.gap, row), le - ls)
        var hyp_sum = Float32(0.0)
        for k in range(ls, le):
            hyp_sum += main_ax(items[k].hyp_outer, row)
        var uff = gap + hyp_sum
        var target_inner = main_ax(c.node_inner_size, row).unwrap_or(0.0)
        var g = uff < target_inner
        var sh = uff > target_inner
        var exact = (not g) and (not sh)
        for k in range(ls, le):
            var inner_t = main_ax(items[k].hyp_inner, row)
            set_main(items[k].target, row, inner_t)
            ref it = items[k]
            if (
                exact
                or (it.flex_grow == 0.0 and it.flex_shrink == 0.0)
                or (g and it.flex_basis > inner_t)
                or (sh and it.flex_basis < inner_t)
            ):
                items[k].frozen = True
                set_main(items[k].outer_target, row, inner_t + r_main_sum(it.margin, row))
        if exact:
            continue
        var used_sum = Float32(0.0)
        for k in range(ls, le):
            ref it = items[k]
            if it.frozen:
                used_sum += main_ax(it.outer_target, row)
            else:
                used_sum += it.flex_basis + r_main_sum(it.margin, row)
        var used = gap + used_sum
        var used_flex_factor = uff
        var initial_free_space = main_ax(c.node_inner_size, row).subf(used).unwrap_or(0.0)
        var total_violation = Float32(0.0)
        var first_iter = True
        var unfrozen = List[Int](capacity=le - ls)
        while True:
            if not first_iter:
                for u in range(len(unfrozen)):
                    var k = unfrozen[u]
                    if total_violation > 0.0:
                        items[k].frozen = items[k].violation > 0.0
                    elif total_violation < 0.0:
                        items[k].frozen = items[k].violation < 0.0
                    else:
                        items[k].frozen = True
            first_iter = False
            unfrozen.clear()
            var used_items = Float32(0.0)
            var sum_g = Float32(0.0)
            var sum_s = Float32(0.0)
            for k in range(ls, le):
                ref it = items[k]
                if it.frozen:
                    used_items += main_ax(it.outer_target, row)
                else:
                    used_items += it.flex_basis + r_main_sum(it.margin, row)
                    sum_g += it.flex_grow
                    sum_s += it.flex_shrink
                    unfrozen.append(k)
            if len(unfrozen) == 0:
                break
            var used2 = gap + used_items
            var free: Float32
            var ni = main_ax(c.node_inner_size, row)
            if g and sum_g < 1.0:
                free = fmin_o(initial_free_space * sum_g, ni.subf(used2))
            elif sh and sum_s < 1.0:
                free = fmax_o(initial_free_space * sum_s, ni.subf(used2))
            else:
                free = ni.subf(used2).unwrap_or(used_flex_factor - used2)
            if is_normal(free):
                if g and sum_g > 0.0:
                    for u in range(len(unfrozen)):
                        var k = unfrozen[u]
                        set_main(items[k].target, row, items[k].flex_basis + free * (items[k].flex_grow / sum_g))
                elif sh and sum_s > 0.0:
                    var sum_scaled = Float32(0.0)
                    for u in range(len(unfrozen)):
                        var k = unfrozen[u]
                        sum_scaled += items[k].inner_flex_basis * items[k].flex_shrink
                    if sum_scaled > 0.0:
                        for u in range(len(unfrozen)):
                            var k = unfrozen[u]
                            set_main(
                                items[k].target,
                                row,
                                items[k].flex_basis
                                + free * (items[k].inner_flex_basis * items[k].flex_shrink / sum_scaled),
                            )
            total_violation = 0.0
            for u in range(len(unfrozen)):
                var k = unfrozen[u]
                ref it = items[k]
                var target_main = main_ax(it.target, row)
                var min_main = it.resolved_min
                var max_main = main_ax(it.max_size, row)
                var fb = it.flex_basis
                var pb_main = r_main_sum(rc_add(it.padding, it.border), row)
                if it.min_lazy:
                    if fmin_o(target_main, max_main) < fb:
                        var cd = child_cross_avail_and_known_dims(
                            c,
                            avail,
                            it.size,
                            it.size_style,
                            it.min_size,
                            it.max_size,
                            it.aspect,
                            it.align_self,
                            it.margin,
                            it.margin_auto,
                        )
                        var inp = measure_input(
                            cd.ckd,
                            child_parent,
                            asz_with_cross(asz_min_content(), row, cd.cross_avail),
                            SizingMode.ContentSize,
                            axis_of(row),
                        )
                        var out = eval_child(store, it.slot, inp, c.whole_col)
                        min_main = max(
                            fmin_o(fmin_o(main_ax(out.size, row), main_ax(it.size, row)), main_ax(cd.t_max, row)),
                            pb_main,
                        )
                        items[k].resolved_min = min_main
                        items[k].min_lazy = False
                    else:
                        min_main = pb_main
                var clamped = max(fclamp_o(target_main, Opt.of(min_main), max_main), 0.0)
                items[k].violation = clamped - target_main
                set_main(items[k].target, row, clamped)
                set_main(items[k].outer_target, row, clamped + r_main_sum(it.margin, row))
                total_violation += items[k].violation


def can_remeasure_clamped_cross(c: AlgoConstants, it: FlexItem) -> Bool:
    var row = c.is_row
    if (
        (not c.is_column)
        or c.is_wrap
        or it.basis_definite
        or main_ax(it.size, row).s
        or cross_ax(it.size, row).s
        or main_ax(it.size_style, row).is_sizing_keyword()
    ):
        return False
    var t_min_c = cross_ax(apply_aspect_ratio(it.min_size, it.aspect), row)
    var t_max_c = cross_ax(apply_aspect_ratio(it.max_size, it.aspect), row)
    if not (t_max_c.s and is_finite(t_max_c.v) and ((not t_min_c.s) or t_max_c.v > t_min_c.v)):
        return False
    var st = stretched_cross_size(
        c,
        it.align_self,
        cross_ax(it.size_style, row),
        it.margin_auto,
        r_cross_sum(it.margin, row),
        t_min_c,
        t_max_c,
    )
    return not st.s


def _can_remeasure_any(items: List[FlexItem], c: AlgoConstants, cross_remeasured: Bool) -> Bool:
    """The `!cross_remeasured && column && !wrap && any item can remeasure` guard of `maybe_return_main_only`."""
    if cross_remeasured or (not c.is_column) or c.is_wrap:
        return False
    for k in range(len(items)):
        if can_remeasure_clamped_cross(c, items[k]):
            return True
    return False


def apply_remeasured_main(c: AlgoConstants, mut it: FlexItem, new_raw_main: Float32, new_min_main: Opt) -> Bool:
    var row = c.is_row
    var pb_main = r_main_sum(rc_add(it.padding, it.border), row)
    var mm = r_main_sum(it.margin, row)
    var new_fb = max(new_raw_main, pb_main)
    var new_ifb = new_fb - pb_main
    var style_min = main_ax(it.min_size, row)
    var style_max = main_ax(it.max_size, row)
    var t_min_m = main_ax(apply_aspect_ratio(it.min_size, it.aspect), row)
    var t_max_m = main_ax(apply_aspect_ratio(it.max_size, it.aspect), row)
    var style_min_main = style_min.or_(overflow_auto_min_main(it, row))
    var resolved_min: Float32
    if style_min_main.s:
        resolved_min = style_min_main.v
    else:
        resolved_min = max(
            fmin_o(fmin_o(new_min_main.unwrap_or(new_fb), main_ax(it.size, row)), t_max_m),
            pb_main,
        )
    var hyp_min = max(fmax_o(resolved_min, t_min_m), pb_main)
    var hyp_inner = fclamp_o(new_fb, Opt.of(hyp_min), t_max_m)
    var min_changed: Bool
    if it.min_lazy:
        min_changed = resolved_min > main_ax(it.target, row)
    else:
        min_changed = resolved_min != it.resolved_min
    var changed = new_fb != it.flex_basis or min_changed or hyp_inner != main_ax(it.hyp_inner, row)
    it.flex_basis = new_fb
    it.inner_flex_basis = new_ifb
    it.resolved_min = resolved_min
    it.min_lazy = False
    set_main(it.hyp_inner, row, hyp_inner)
    set_main(it.hyp_outer, row, hyp_inner + mm)
    if not c.has_definite_main_size:
        var fb_min = Opt.of(new_fb) if it.flex_shrink == 0.0 else Opt.none()
        var fb_max = Opt.of(new_fb) if it.flex_grow == 0.0 else Opt.none()
        var min_m = max(style_min.maxo(fb_min).or_(fb_min).unwrap_or(resolved_min), resolved_min)
        var max_m = style_max.mino(fb_max).or_(fb_max).unwrap_or(INF)
        var contrib: Float32
        if max_m <= min_m:
            contrib = max(fclamp_o(min_m, style_min, style_max), pb_main) + mm
        elif it.is_scroll_container():
            contrib = max(fclamp_o(new_fb, style_min, style_max), pb_main) + mm
        else:
            contrib = fclamp_o(new_fb + mm, style_min, style_max)
        it.content_flex_fraction = compute_flex_fraction(contrib - new_fb, it.flex_grow, it.flex_shrink, new_ifb)
    return changed


def finish_remeasure_main(
    mut store: LayoutStore,
    mut items: List[FlexItem],
    c: AlgoConstants,
    is_min_main: Bool,
    idx: Int,
    new_raw_main: Float32,
) -> Bool:
    var row = c.is_row
    var inner_cross = cross_ax(items[idx].hyp_inner, row)
    var style_min_main = main_ax(items[idx].min_size, row).or_(overflow_auto_min_main(items[idx], row))
    var new_min_main = Opt.none()
    if style_min_main.s:
        pass
    elif is_min_main:
        new_min_main = Opt.of(new_raw_main)
    else:
        var child_parent = osz_with_cross(osz_none(), row, cross_ax(c.node_inner_size, row))
        var ckd = osz_with_cross(osz_none(), row, Opt.of(inner_cross))
        var c_avail = asz_with_cross(asz_min_content(), row, AvailableSpace.definite(inner_cross))
        var inp = measure_input(ckd, child_parent, c_avail, SizingMode.ContentSize, axis_of(row))
        var out = eval_child(store, items[idx].slot, inp, c.whole_col)
        new_min_main = Opt.of(main_ax(out.size, row))
    return apply_remeasured_main(c, items[idx], new_raw_main, new_min_main)


def recompute_container_main_after_remeasure(
    store: LayoutStore,
    node: SlotId,
    mut items: List[FlexItem],
    lines: List[FlexLine],
    mut c: AlgoConstants,
    avail: ASz,
):
    var row = c.is_row
    var main_inset = r_main_sum(c.content_box_inset, row)
    var g = store.styles[node.idx()].gap()
    var base_gap = (g.width if row else g.height).resolve_to_option(Opt.of(0.0)).unwrap_or(0.0)
    var am = main_ax(avail, row)
    var raw_outer: Float32
    if am.is_definite():
        var sz = longest_line_basis(items, lines, row, base_gap) + main_inset
        raw_outer = max(sz, am.v) if len(lines) > 1 else sz
    elif am.is_min_content() and c.is_wrap:
        raw_outer = longest_line_basis(items, lines, row, base_gap) + main_inset
    else:
        var main_size = Float32(0.0)
        for li in range(len(lines)):
            ref line = lines[li]
            var sum = Float32(0.0)
            for k in range(line.start, line.end):
                ref it = items[k]
                var sz = it.flex_basis + flex_fraction_delta(
                    it.flex_grow, it.flex_shrink, it.inner_flex_basis, it.content_flex_fraction
                )
                set_main(items[k].outer_target, row, sz)
                set_main(items[k].target, row, sz)
                sum += sz
            main_size = max(main_size, sum + sum_axis_gaps(base_gap, line.end - line.start))
        raw_outer = main_size + main_inset
    commit_outer_main(c, raw_outer)


def hypothetical_cross_sizes(
    mut store: LayoutStore,
    mut items: List[FlexItem],
    lines: List[FlexLine],
    c: AlgoConstants,
    avail: ASz,
    input: LayoutInput,
    cross_remeasured: Bool,
) -> Bool:
    var row = c.is_row
    var definite_single_line_cross = (not c.is_wrap) and cross_ax(input.known_dimensions, row).s
    var want_main = not (input.run_mode == RunMode.ComputeSize and input.axis == RequestedAxis.Horizontal)
    var any_main_changed = False
    for li in range(len(lines)):
        ref line = lines[li]
        for idx in range(line.start, line.end):
            ref it = items[idx]
            var pb_cross = r_cross_sum(rc_add(it.padding, it.border), row)
            var mm = r_main_sum(it.margin, row)
            var mc = r_cross_sum(it.margin, row)
            var t_min_c = cross_ax(apply_aspect_ratio(it.min_size, it.aspect), row)
            var t_max_c = cross_ax(apply_aspect_ratio(it.max_size, it.aspect), row)
            var known_def = item_known_dimension_definiteness(c, it)
            var no_auto_cross = (not r_cross_start(it.margin_auto, row)) and (not r_cross_end(it.margin_auto, row))
            var can_remeasure = (not cross_remeasured) and want_main and can_remeasure_clamped_cross(c, it)
            var inner_cross: Float32
            var raw_cross: Float32
            var probed = False
            var child_cross = cross_ax(it.size, row).clampo(t_min_c, t_max_c).maxf(pb_cross)
            if child_cross.s:
                inner_cross = child_cross.v
                raw_cross = child_cross.v
            else:
                var sz_style_cross = cross_ax(it.size_style, row)
                var skip_dead_probe = (
                    definite_single_line_cross
                    and no_auto_cross
                    and (not it.aspect.s)
                    and ((not c.is_row) or (not it.participates_in_baseline(row)))
                    and (
                        sz_style_cross.is_stretch()
                        or (it.align_self.keyword == AlignItemsKeyword.Stretch and sz_style_cross.is_auto())
                    )
                )
                if skip_dead_probe:
                    inner_cross = pb_cross
                    raw_cross = pb_cross
                else:
                    var avail_main = AvailableSpace.definite(max(main_ax(c.container_size, row) - mm, 0.0))
                    var ac = cross_ax(avail, row)
                    var avail_cross = ac
                    if ac.is_definite():
                        avail_cross = AvailableSpace.definite(max(ac.v - mc, 0.0))
                    avail_cross = avail_cross.clampo(t_min_c, t_max_c).maxo(Opt.of(pb_cross))
                    var stretch = cross_ax(c.node_inner_size, row).subf(mc).maxf(0.0)
                    var kw = resolve_sizing_keyword(sz_style_cross, stretch, cross_ax(c.node_inner_size, row))
                    if kw.kind == 1:
                        avail_cross = kw.avail
                    var known: OSz
                    if row:
                        known = OSz(Opt.of(it.target.width), Opt.none())
                    else:
                        known = OSz(Opt.none(), Opt.of(it.target.height))
                    var inp = LayoutInput(
                        known,
                        known_def,
                        c.node_inner_size,
                        ASz(avail_main, avail_cross) if row else ASz(avail_cross, avail_main),
                        SizingMode.ContentSize,
                        RequestedAxis.Vertical if row else RequestedAxis.Horizontal,
                        RunMode.ComputeSize,
                        Line[Bool](False, False),
                    )
                    var out = eval_child(store, it.slot, inp, c.whole_col)
                    raw_cross = cross_ax(out.size, row)
                    inner_cross = max(fclamp_o(raw_cross, t_min_c, t_max_c), pb_cross)
                    probed = True
            set_cross(items[idx].hyp_inner, row, inner_cross)
            set_cross(items[idx].hyp_outer, row, inner_cross + mc)
            if probed and can_remeasure and raw_cross - inner_cross > 1e-4:
                var is_min_main = main_ax(avail, row).is_min_content()
                var main_avail = AvailableSpace.min_content() if is_min_main else AvailableSpace.max_content()
                var child_parent = osz_with_cross(osz_none(), row, cross_ax(c.node_inner_size, row))
                var ckd = osz_with_cross(osz_none(), row, Opt.of(inner_cross))
                var c_avail = asz_with_cross(
                    asz_with_main(asz_max_content(), row, main_avail), row, AvailableSpace.definite(inner_cross)
                )
                var minp = measure_input(ckd, child_parent, c_avail, SizingMode.ContentSize, axis_of(row))
                var mout = eval_child(store, it.slot, minp, c.whole_col)
                if finish_remeasure_main(store, items, c, is_min_main, idx, main_ax(mout.size, row)):
                    any_main_changed = True
    return any_main_changed


def step_children_baselines(
    mut store: LayoutStore,
    mut items: List[FlexItem],
    lines: List[FlexLine],
    c: AlgoConstants,
    avail: ASz,
    input: LayoutInput,
):
    if not c.is_row:
        return
    for li in range(len(lines)):
        ref line = lines[li]
        var cnt = 0
        for k in range(line.start, line.end):
            if items[k].participates_in_baseline(True):
                cnt += 1
        if cnt <= 1:
            continue
        for idx in range(line.start, line.end):
            ref it = items[idx]
            if not it.participates_in_baseline(True):
                continue
            var kdef = item_known_dimension_definiteness(c, it)
            var aw = AvailableSpace.definite(c.container_size.width)
            var ah = avail.height.maybe_set(input.known_dimensions.height)
            var inp = LayoutInput(
                OSz(Opt.of(it.target.width), Opt.of(it.hyp_inner.height)),
                kdef,
                c.node_inner_size,
                ASz(
                    aw.subf(it.margin.left + it.margin.right).maxf(0.0),
                    ah.subf(it.margin.top + it.margin.bottom).maxf(0.0),
                ),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
            var measured = eval_child(store, it.slot, inp, c.whole_col)
            var h = measured.size.height
            var b = measured.first_baseline.unwrap_or(h)
            if it.ov_y.is_scroll_container():
                b = max(min(b, h), 0.0)
            items[idx].baseline = b + it.margin.top


def calculate_cross_size(items: List[FlexItem], mut lines: List[FlexLine], node_size: OSz, c: AlgoConstants):
    var row = c.is_row
    if (not c.is_wrap) and len(lines) > 0 and cross_ax(node_size, row).s:
        var pb = r_cross_sum(c.content_box_inset, row)
        lines[0].cross_size = (
            cross_ax(node_size, row)
            .clampo(cross_ax(c.min_size, row), cross_ax(c.max_size, row))
            .subf(pb)
            .maxf(0.0)
            .unwrap_or(0.0)
        )
    else:
        for li in range(len(lines)):
            ref line = lines[li]
            var max_b = Float32(0.0)
            for k in range(line.start, line.end):
                max_b = max(max_b, items[k].baseline)
            var cs = Float32(0.0)
            for k in range(line.start, line.end):
                ref it = items[k]
                var v: Float32
                if it.participates_in_baseline(row):
                    v = max_b - it.baseline + cross_ax(it.hyp_outer, row)
                else:
                    v = cross_ax(it.hyp_outer, row)
                cs = max(cs, v)
            lines[li].cross_size = cs
        if (not c.is_wrap) and len(lines) > 0:
            var pb = r_cross_sum(c.content_box_inset, row)
            lines[0].cross_size = fclamp_o(
                lines[0].cross_size,
                cross_ax(c.min_size, row).subf(pb),
                cross_ax(c.max_size, row).subf(pb),
            )


def handle_align_content_stretch(mut lines: List[FlexLine], node_size: OSz, c: AlgoConstants):
    var is_stretch = c.align_content.keyword == AlignContentKeyword.Stretch and c.align_content.safety == AlignmentSafety.Default
    if (not is_stretch) or len(lines) == 0:
        return
    var row = c.is_row
    var pb = r_cross_sum(c.content_box_inset, row)
    var min_inner = (
        cross_ax(node_size, row)
        .or_(cross_ax(c.min_size, row))
        .clampo(cross_ax(c.min_size, row), cross_ax(c.max_size, row))
        .subf(pb)
        .maxf(0.0)
        .unwrap_or(0.0)
    )
    var total = Float32(0.0)
    for i in range(len(lines)):
        total += lines[i].cross_size
    total += sum_axis_gaps(cross_ax(c.gap, row), len(lines))
    if total < min_inner:
        var add = (min_inner - total) / Float32(len(lines))
        for i in range(len(lines)):
            lines[i].cross_size += add


def determine_used_cross_size(mut items: List[FlexItem], lines: List[FlexLine], c: AlgoConstants):
    var row = c.is_row
    for li in range(len(lines)):
        ref line = lines[li]
        for k in range(line.start, line.end):
            ref it = items[k]
            var mc = r_cross_sum(it.margin, row)
            var cross_sz = cross_ax(it.size_style, row)
            var stretched = (
                (not r_cross_start(it.margin_auto, row))
                and (not r_cross_end(it.margin_auto, row))
                and (
                    cross_sz.is_stretch()
                    or (it.align_self.keyword == AlignItemsKeyword.Stretch and cross_sz.is_auto())
                )
            )
            var target_c: Float32
            if stretched:
                target_c = fclamp_o(max(line.cross_size - mc, 0.0), cross_ax(it.min_size, row), cross_ax(it.max_size, row))
            else:
                target_c = cross_ax(it.hyp_inner, row)
            set_cross(items[k].target, row, target_c)
            set_cross(items[k].outer_target, row, target_c + mc)


def distribute_remaining_free_space(mut items: List[FlexItem], lines: List[FlexLine], c: AlgoConstants):
    var row = c.is_row
    var rev = c.dir.is_reverse()
    var gap = main_ax(c.gap, row)
    for li in range(len(lines)):
        ref line = lines[li]
        var n = line.end - line.start
        var items_sum = Float32(0.0)
        for k in range(line.start, line.end):
            items_sum += main_ax(items[k].outer_target, row)
        var used = sum_axis_gaps(gap, n) + items_sum
        var free = main_ax(c.inner_container_size, row) - used
        var auto_n = 0
        for k in range(line.start, line.end):
            var ma = items[k].margin_auto
            auto_n += Int(r_main_start(ma, row)) + Int(r_main_end(ma, row))
        if free > 0.0 and auto_n > 0:
            var m = free / Float32(auto_n)
            for k in range(line.start, line.end):
                var ma = items[k].margin_auto
                if r_main_start(ma, row):
                    if row:
                        items[k].margin.left = m
                    else:
                        items[k].margin.top = m
                if r_main_end(ma, row):
                    if row:
                        items[k].margin.right = m
                    else:
                        items[k].margin.bottom = m
            free = 0.0
        var mode = apply_alignment_fallback(free, n, c.justify_content)
        if rev:
            var kk = 0
            for k in range(line.end - 1, line.start - 1, -1):
                items[k].offset_main = compute_alignment_offset(free, n, gap, mode, True, kk == 0)
                kk += 1
        else:
            var kk = 0
            for k in range(line.start, line.end):
                items[k].offset_main = compute_alignment_offset(free, n, gap, mode, False, kk == 0)
                kk += 1


def resolve_cross_axis_auto_margins(mut items: List[FlexItem], lines: List[FlexLine], c: AlgoConstants):
    var row = c.is_row
    var cross_rev = c.is_column and c.layout_direction.is_rtl()
    for li in range(len(lines)):
        ref line = lines[li]
        var max_b = Float32(0.0)
        var max_b2b = Float32(0.0)
        for k in range(line.start, line.end):
            max_b = max(max_b, items[k].baseline)
            if items[k].participates_in_baseline(row):
                max_b2b = max(max_b2b, cross_ax(items[k].outer_target, row) - items[k].baseline)
        for k in range(line.start, line.end):
            ref it = items[k]
            var child_cross = cross_ax(it.outer_target, row)
            var free = line.cross_size - child_cross
            var ma = it.margin_auto
            var cs_auto = r_cross_start(ma, row)
            var ce_auto = r_cross_end(ma, row)
            if cs_auto and ce_auto:
                if row:
                    items[k].margin.top = free * 0.5
                    items[k].margin.bottom = free * 0.5
                else:
                    items[k].margin.left = free * 0.5
                    items[k].margin.right = free * 0.5
            elif cs_auto:
                if row:
                    items[k].margin.top = free
                else:
                    items[k].margin.left = free
            elif ce_auto:
                if row:
                    items[k].margin.bottom = free
                else:
                    items[k].margin.right = free
            else:
                var start_offset = free if cross_rev else Float32(0.0)
                var kw = resolve_self_alignment_safety(it.align_self, free < 0.0)
                var off: Float32
                match kw:
                    case AlignItemsKeyword.Start:
                        off = start_offset
                    case AlignItemsKeyword.FlexStart | AlignItemsKeyword.Stretch:
                        off = free if (c.is_wrap_reverse != cross_rev) else Float32(0.0)
                    case AlignItemsKeyword.End:
                        off = Float32(0.0) if cross_rev else free
                    case AlignItemsKeyword.FlexEnd:
                        off = Float32(0.0) if (c.is_wrap_reverse != cross_rev) else free
                    case AlignItemsKeyword.Center:
                        off = free * 0.5
                    case AlignItemsKeyword.Baseline:
                        if c.is_row:
                            var offset = (
                                line.cross_size - max_b2b - it.baseline
                            ) if c.is_wrap_reverse else (max_b - it.baseline)
                            if it.align_self.is_safe() and (offset < 0.0 or offset + child_cross > line.cross_size):
                                off = start_offset
                            else:
                                off = offset
                        elif c.is_wrap_reverse != (cross_rev and not c.is_wrap):
                            off = free
                        else:
                            off = 0.0
                    case _:
                        off = 0.0
                items[k].offset_cross = off


def determine_container_cross_size(lines: List[FlexLine], node_size: OSz, mut c: AlgoConstants) -> Float32:
    var row = c.is_row
    var total_gap = sum_axis_gaps(cross_ax(c.gap, row), len(lines))
    var total = Float32(0.0)
    for i in range(len(lines)):
        total += lines[i].cross_size
    var pb = r_cross_sum(c.content_box_inset, row)
    var gutter = c.gutter_y if row else c.gutter_x
    var outer = max(
        fclamp_o(
            cross_ax(node_size, row).unwrap_or(total + total_gap + pb),
            cross_ax(c.min_size, row),
            cross_ax(c.max_size, row),
        ),
        pb - gutter,
    )
    set_cross(c.container_size, row, outer)
    set_cross(c.inner_container_size, row, max(outer - pb, 0.0))
    return total


def align_flex_lines_per_align_content(mut lines: List[FlexLine], c: AlgoConstants, total_cross: Float32):
    var row = c.is_row
    var n = len(lines)
    var gap = cross_ax(c.gap, row)
    var free = cross_ax(c.inner_container_size, row) - total_cross - sum_axis_gaps(gap, n)
    var mode = apply_alignment_fallback(free, n, c.align_content)
    if c.is_wrap_reverse:
        var kk = 0
        for i in range(n - 1, -1, -1):
            lines[i].offset_cross = compute_alignment_offset(free, n, gap, mode, True, kk == 0)
            kk += 1
    else:
        for i in range(n):
            lines[i].offset_cross = compute_alignment_offset(free, n, gap, mode, False, i == 0)


def _flex_cross_edge(kw: AlignItemsKeyword, cross_rev: Bool, cross_rtl: Bool) -> AxisStaticEdge:
    if kw == AlignItemsKeyword.Start or kw == AlignItemsKeyword.Baseline:
        return AxisStaticEdge.End if cross_rtl else AxisStaticEdge.Start
    if kw == AlignItemsKeyword.End:
        return AxisStaticEdge.Start if cross_rtl else AxisStaticEdge.End
    if (kw == AlignItemsKeyword.Stretch or kw == AlignItemsKeyword.FlexStart) and not cross_rev:
        return AxisStaticEdge.Start
    if kw == AlignItemsKeyword.FlexEnd and cross_rev:
        return AxisStaticEdge.Start
    if kw == AlignItemsKeyword.Center:
        return AxisStaticEdge.Center
    return AxisStaticEdge.End


def _flex_main_edge(kw: AlignContentKeyword, main_rev: Bool, main_rtl: Bool) -> AxisStaticEdge:
    if (
        (
            kw == AlignContentKeyword.SpaceBetween
            or kw == AlignContentKeyword.Normal
            or kw == AlignContentKeyword.Stretch
            or kw == AlignContentKeyword.FlexStart
        )
        and not main_rev
    ) or (kw == AlignContentKeyword.FlexEnd and main_rev):
        return AxisStaticEdge.Start
    if kw == AlignContentKeyword.Start:
        return AxisStaticEdge.End if main_rtl else AxisStaticEdge.Start
    if kw == AlignContentKeyword.End:
        return AxisStaticEdge.Start if main_rtl else AxisStaticEdge.End
    if kw == AlignContentKeyword.SpaceEvenly or kw == AlignContentKeyword.SpaceAround or kw == AlignContentKeyword.Center:
        return AxisStaticEdge.Center
    return AxisStaticEdge.End


def collect_flex_oof_candidates(
    store: LayoutStore,
    node: SlotId,
    c: AlgoConstants,
    dom_to_item: List[Int],
    item_oofs: List[List[OofCandidate]],
) -> List[OofCandidate]:
    var out = List[OofCandidate]()
    var row = c.is_row
    var dir = c.dir
    var main_rtl = c.is_row and c.layout_direction.is_rtl()
    var cross_rtl = (not c.is_row) and c.layout_direction.is_rtl()
    var main_rev = dir.is_reverse() != main_rtl
    var cross_rev = c.is_wrap_reverse != cross_rtl
    var main_area = Line[Float32](
        r_main_start(c.content_box_inset, row),
        main_ax(c.container_size, row) - r_main_end(c.content_box_inset, row),
    )
    var cross_area = Line[Float32](
        r_cross_start(c.content_box_inset, row),
        cross_ax(c.container_size, row) - r_cross_end(c.content_box_inset, row),
    )
    var cstart = Int(store.child_start[node.idx()])
    var count = Int(store.child_len[node.idx()])
    for order in range(count):
        var child = SlotId(store.curr_children[cstart + order])
        ref cs = store.styles[child.idx()]
        if cs.display() == Display.None_:
            continue
        var pos = cs.position()
        if not pos.is_out_of_flow():
            if len(item_oofs) == 0:
                continue
            var ii = dom_to_item[order]
            if ii >= 0:
                for n in range(len(item_oofs[ii])):
                    out.append(item_oofs[ii][n])
            continue
        var ag = cs.align_self()
        var aself = resolve_normal_alignment(ag.v if ag.s else c.align_items)
        aself = aself.resolve_self_relative(cs.direction(), c.layout_direction, c.is_column)
        var main_e = _flex_main_edge(c.justify_content.keyword, main_rev, main_rtl)
        var main = AxisStaticPosition(main_area, AxisStaticAlign.from_keyword(main_e))
        var cross = AxisStaticPosition(
            cross_area,
            AxisStaticAlign(
                _flex_cross_edge(aself.keyword, cross_rev, cross_rtl),
                aself.safety,
                _flex_cross_edge(resolve_self_alignment_safety(aself, True), cross_rev, cross_rtl),
            ),
        )
        if row:
            out.append(OofCandidate(child.id, UInt32(order), pos, main, cross))
        else:
            out.append(OofCandidate(child.id, UInt32(order), pos, cross, main))
    return out^



# ------------------------------------------------------------------ fast_col (port of flex/fast_col.rs)
def _fc_cross_offset(eff_inner_w: Float32, fc: FastChild) -> Float32:
    return fast_cross_offset(eff_inner_w, fc.cross + (fc.margin.left + fc.margin.right), fc.aself)


def _fc_auto_compute_input(fc: FastChild, inner_w: Opt) -> LayoutInput:
    return LayoutInput(
        OSz(Opt.of(fc.cross), Opt.none()),
        BSz(True, True),
        OSz(inner_w, Opt.none()),
        ASz(AvailableSpace.definite(fc.cross_avail), AvailableSpace.max_content()),
        SizingMode.ContentSize,
        RequestedAxis.Vertical,
        RunMode.ComputeSize,
        Line[Bool](False, False),
    )


def _fc_two_pass_layout_input(
    outer_w: Float32, outer_h: Float32, fixed_inner_h: Opt, fc: FastChild, inner_w: Opt, h_k: Float32
) -> LayoutInput:
    var mh = fc.margin.left + fc.margin.right
    var mv = fc.margin.top + fc.margin.bottom
    return LayoutInput(
        OSz(Opt.of(fc.cross), Opt.of(h_k)),
        BSz(True, fixed_inner_h.s),
        OSz(inner_w, fixed_inner_h),
        ASz(
            AvailableSpace.definite(max(outer_w - mh, 0.0)),
            AvailableSpace.definite(max(outer_h - mv, 0.0)) if fixed_inner_h.s else AvailableSpace.max_content(),
        ),
        SizingMode.ContentSize,
        RequestedAxis.Both,
        RunMode.PerformLayout,
        Line[Bool](False, False),
    )


def _fc_auto_outer_h(total_h: Float32, inset_sum_h: Float32, min_h: Opt, max_h: Opt, gutter_y: Float32) -> Float32:
    return max(fclamp_o(total_h + inset_sum_h, min_h, max_h), inset_sum_h - gutter_y)


def _fc_auto_main_term(child_h: Float32, mv: Float32, avail_main_definite: Bool) -> Float32:
    if avail_main_definite or mv == 0.0:
        return child_h + mv
    var diff = (child_h + mv) - child_h
    if diff > 0.0:
        return child_h + diff
    return child_h


def _fc_child_auto_eligible(
    st: LayoutStyle, fc: FastChild, mh: Float32, mv: Float32, margins_safe: Bool, inner_w: Opt, inset_left: Float32
) -> Bool:
    var box_ok = mv >= 0.0 and fc.scrollbar_width >= 0.0 and fc.non_neg_pb and margins_safe
    return (
        box_ok
        and fc.flex_grow == 0.0
        and (not fc.cross_clamped_to_pb)
        and style_ignores_parent_height(st)
        and fc.aself.keyword != AlignItemsKeyword.Baseline
        and abs(fc.cross) <= EXTREME_LAYOUT_COORD
        and abs(fc.cross + mh) <= EXTREME_LAYOUT_COORD
        and (fc.is_auto_main or (abs(fc.main) <= EXTREME_LAYOUT_COORD and abs(fc.main + mv) <= EXTREME_LAYOUT_COORD))
        and cross_pos_is_finite(
            inset_left, inner_w.unwrap_or(0.0), fc.cross, fc.margin.left, fc.margin.right, fc.aself
        )
    )


def _finish_fast_output(
    outer_w: Float32,
    outer_h: Float32,
    is_scroll: Bool,
    inset: Rc,
    border: Rc,
    gutter_x: Float32,
    gutter_y: Float32,
    var overflow_rect: Rc,
    first_baseline: Opt,
    var oof: List[OofCandidate],
) -> LayoutOutput:
    if is_scroll:
        overflow_rect.right += inset.right - border.right - gutter_x
        overflow_rect.bottom += inset.bottom - border.bottom - gutter_y
    var size = Sz(outer_w, outer_h)
    var abs_l = border.left
    var abs_r = border.right + gutter_x
    var abs_t = border.top
    var abs_b = border.bottom + gutter_y
    var out = LayoutOutput.from_sizes_and_baselines(size, overflow_rect, first_baseline)
    out.oof_candidates = oof^
    out.has_pos_area = True
    out.pos_area_size = Sz(size.width - (abs_l + abs_r), size.height - (abs_t + abs_b))
    out.pos_area_x = abs_l
    out.pos_area_y = abs_t
    return out^


def _fast_col_single(
    mut store: LayoutStore,
    bx: FastBox,
    inputs: LayoutInput,
    whole_rows: Bool,
    auto_eligible: Bool,
    allow_grow: Bool,
    has_known_h: Bool,
    mut result: Optional[LayoutOutput],
) -> Int:
    """0 = Done(None) (generic path), 1 = Done(Some(result)), 2 = Fallback (try the multi-child code)."""
    var child_raw = store.curr_children[bx.c_start]
    var cs_idx = Int(child_raw)
    var child = SlotId(child_raw)
    if store.styles[cs_idx].display() == Display.None_:
        return 2
    var cl = Int(store.child_len[cs_idx])
    var fco = resolve_fast_child(
        store.styles[cs_idx], cl, store.has_ctx[cs_idx], bx.inner_w, bx.main_pct, bx.inner_w, bx.inner_w,
        bx.align_items, True, whole_rows, auto_eligible, allow_grow, False, False,
    )
    if not fco:
        return 0
    var fc = fco.value()
    if (not bx.inner_h.s) and fc.main_clamped:
        return 0
    var known = inputs.known_dimensions
    var mh = fc.margin.left + fc.margin.right
    var mv = fc.margin.top + fc.margin.bottom
    var is_perform = inputs.run_mode == RunMode.PerformLayout
    var is_compute = inputs.run_mode == RunMode.ComputeSize
    if fc.is_auto_main:
        var margins_safe = fast_child_margins_safe(fc, mh, mv)
        if (not auto_eligible) or not _fc_child_auto_eligible(
            store.styles[cs_idx], fc, mh, mv, margins_safe, bx.inner_w, bx.inset.left
        ):
            return 0
        if is_perform and not auto_height_child_safe(store, cs_idx, fc, has_known_h):
            if cl > 0 and two_pass_kdef_invariant_row(store, cs_idx):
                return 2
            return 0
        var outer_w = known.width.v
        var eff_inner_w = bx.inner_w.v
        var fixed_outer_h = (bx.inner_h.v + bx.inset_sum.height) if bx.inner_h.s else Float32(0.0)
        var avail_main_definite = inputs.available_space.height.is_definite()
        if is_compute:
            var inp = _fc_auto_compute_input(fc, bx.inner_w)
            var out = eval_child(store, child, inp, False)
            var total_h = _fc_auto_main_term(max(out.size.height, fc.cpb_main), mv, avail_main_definite)
            var outer_h = _fc_auto_outer_h(total_h, bx.inset_sum.height, bx.raw_min.height, bx.raw_max.height, bx.gutter_y)
            var out_w = Float32(0.0) if inputs.axis == RequestedAxis.Vertical else outer_w
            result = LayoutOutput.from_outer_size(Sz(out_w, outer_h))
            return 1
        var cx = bx.inset.left + _fc_cross_offset(eff_inner_w, fc) + fc.margin.left
        var cy = bx.inset.top + fc.margin.top
        var inp = LayoutInput(
            OSz(Opt.of(fc.cross), Opt.none()),
            BSz(True, False),
            OSz(bx.inner_w, bx.inner_h),
            ASz(AvailableSpace.definite(max(outer_w - mh, 0.0)), AvailableSpace.max_content()),
            SizingMode.ContentSize,
            RequestedAxis.Both,
            RunMode.PerformLayout,
            Line[Bool](False, False),
        )
        var lo = eval_child(store, child, inp, False)
        var outer_h: Float32
        if bx.inner_h.s:
            outer_h = fixed_outer_h
        else:
            var total_h = _fc_auto_main_term(max(lo.size.height, fc.cpb_main), mv, avail_main_definite)
            outer_h = _fc_auto_outer_h(total_h, bx.inset_sum.height, bx.raw_min.height, bx.raw_max.height, bx.gutter_y)
        var oof = List[OofCandidate]()
        var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
        var size = record_fast_child(store, cs_idx, cx, cy, fc, lo, bx.border, bx.is_scroll, oof, overflow_rect)
        var baseline = Opt.of(cy + lo.first_baseline.unwrap_or(size.height))
        result = _finish_fast_output(
            outer_w, outer_h, bx.is_scroll, bx.inset, bx.border, bx.gutter_x, bx.gutter_y, overflow_rect, baseline, oof^
        )
        return 1
    if fc.flex_grow > 0.0 or not bx.inner_w.s:
        return 2
    var total_h = fc.main + mv
    var outer_w = known.width.v
    var outer_h: Float32
    if known.height.s:
        outer_h = known.height.v
    else:
        outer_h = max(fclamp_o(total_h + bx.inset_sum.height, bx.min_sz.height, bx.max_sz.height), bx.pb_sum.height)
    if not is_finite(total_h) or not is_finite(outer_w) or not is_finite(outer_h) or outer_w < bx.inset_sum.width:
        return 0
    if is_compute:
        result = LayoutOutput.from_outer_size(Sz(outer_w, outer_h))
        return 1
    var eff_inner_w = bx.inner_w.v
    var eff_inner_h = bx.inner_h.v if bx.inner_h.s else max(outer_h - bx.inset_sum.height, 0.0)
    var free_main = eff_inner_h - total_h
    if not is_finite(eff_inner_h) or not is_finite(free_main):
        return 0
    var jmode = apply_alignment_fallback(free_main, 1, bx.justify)
    var off_m = compute_alignment_offset(free_main, 1, bx.gap, jmode, False, True)
    var cy = bx.inset.top + off_m + fc.margin.top
    var end_y = bx.inset.top
    end_y += off_m + mv + fc.main
    if (
        not is_finite(off_m)
        or not is_finite(cy)
        or not is_finite(end_y)
        or not cross_pos_is_finite(bx.inset.left, eff_inner_w, fc.cross, fc.margin.left, fc.margin.right, fc.aself)
    ):
        return 0
    var cx = bx.inset.left + _fc_cross_offset(eff_inner_w, fc) + fc.margin.left
    var inp = LayoutInput(
        OSz(Opt.of(fc.cross), Opt.of(fc.main)),
        BSz(True, True),
        OSz(bx.inner_w, Opt.of(eff_inner_h)),
        ASz(
            AvailableSpace.definite(max(outer_w - mh, 0.0)),
            AvailableSpace.definite(max(outer_h - mv, 0.0)),
        ),
        SizingMode.ContentSize,
        RequestedAxis.Both,
        RunMode.PerformLayout,
        Line[Bool](False, False),
    )
    var lo = eval_child(store, child, inp, whole_rows)
    var oof = List[OofCandidate]()
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var size = record_fast_child(store, cs_idx, cx, cy, fc, lo, bx.border, bx.is_scroll, oof, overflow_rect)
    var baseline = Opt.of(cy + lo.first_baseline.unwrap_or(size.height))
    result = _finish_fast_output(
        outer_w, outer_h, bx.is_scroll, bx.inset, bx.border, bx.gutter_x, bx.gutter_y, overflow_rect, baseline, oof^
    )
    return 1


def _fast_col_run_auto(
    mut store: LayoutStore,
    bx: FastBox,
    inputs: LayoutInput,
    fcs: List[FastChild],
    active_count: Int,
    outer_w: Float32,
) -> LayoutOutput:
    var compute_only = inputs.run_mode == RunMode.ComputeSize
    var vertical_only = inputs.axis == RequestedAxis.Vertical
    var avail_main_definite = inputs.available_space.height.is_definite()
    var fixed_inner_h = bx.inner_h
    var outer_h_fixed = (bx.inner_h.v + bx.inset_sum.height) if bx.inner_h.s else Float32(0.0)
    var inner_w = bx.inner_w
    var eff_inner_w = bx.inner_w.v
    var total_h = Float32(0.0)
    var cursor_y = bx.inset.top
    var first_baseline = Opt.none()
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var oof = List[OofCandidate]()
    var active_k = 0
    for k in range(bx.count):
        var child = SlotId(store.curr_children[bx.c_start + k])
        var cs_idx = child.idx()
        if active_count != bx.count and store.styles[cs_idx].display() == Display.None_:
            if not compute_only:
                clear_hidden_subtree(store, child)
            continue
        var fc = fcs[active_k]
        var mv = fc.margin.top + fc.margin.bottom
        if compute_only:
            var child_h: Float32
            if not fc.is_auto_main:
                child_h = fc.main
            else:
                var inp = _fc_auto_compute_input(fc, inner_w)
                var out = eval_child(store, child, inp, False)
                child_h = max(out.size.height, fc.cpb_main)
            total_h += _fc_auto_main_term(child_h, mv, avail_main_definite)
            active_k += 1
            continue
        var off_m = Float32(0.0) if active_k == 0 else bx.gap
        var mh = fc.margin.left + fc.margin.right
        var cx = bx.inset.left + _fc_cross_offset(eff_inner_w, fc) + fc.margin.left
        var cy = cursor_y + off_m + fc.margin.top
        var inp: LayoutInput
        if fc.needs_two_pass:
            var meas_inp = _fc_auto_compute_input(fc, inner_w)
            var mout = eval_child(store, child, meas_inp, False)
            inp = _fc_two_pass_layout_input(
                outer_w, outer_h_fixed, fixed_inner_h, fc, inner_w, max(mout.size.height, fc.cpb_main)
            )
        else:
            var avail_h = AvailableSpace.max_content()
            if (not fc.is_auto_main) and fixed_inner_h.s:
                avail_h = AvailableSpace.definite(max(outer_h_fixed - mv, 0.0))
            inp = LayoutInput(
                OSz(Opt.of(fc.cross), Opt.none() if fc.is_auto_main else Opt.of(fc.main)),
                BSz(True, not fc.is_auto_main),
                OSz(inner_w, fixed_inner_h),
                ASz(AvailableSpace.definite(max(outer_w - mh, 0.0)), avail_h),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
        var lo = eval_child(store, child, inp, False)
        var size = record_fast_child(store, cs_idx, cx, cy, fc, lo, bx.border, bx.is_scroll, oof, overflow_rect)
        if active_k == 0:
            first_baseline = Opt.of(cy + lo.first_baseline.unwrap_or(size.height))
        if not fixed_inner_h.s:
            var child_h = max(size.height, fc.cpb_main) if fc.is_auto_main else fc.main
            total_h += _fc_auto_main_term(child_h, mv, avail_main_definite)
        cursor_y += off_m + mv + size.height
        active_k += 1
    var outer_h: Float32
    if fixed_inner_h.s:
        outer_h = outer_h_fixed
    else:
        var th = total_h + sum_axis_gaps(bx.gap, active_count)
        outer_h = _fc_auto_outer_h(
            th, bx.inset.top + bx.inset.bottom, bx.raw_min.height, bx.raw_max.height, bx.gutter_y
        )
    if compute_only:
        var out_w = Float32(0.0) if vertical_only else outer_w
        return LayoutOutput.from_outer_size(Sz(out_w, outer_h))
    return _finish_fast_output(
        outer_w, outer_h, bx.is_scroll, bx.inset, bx.border, bx.gutter_x, bx.gutter_y, overflow_rect, first_baseline, oof^
    )


def _fast_col_verify_extreme(
    bx: FastBox,
    fcs: List[FastChild],
    active_count: Int,
    eff_inner_w: Float32,
    free_main: Float32,
    jmode: AlignContentKeyword,
    grow_free: Float32,
    total_grow: Float32,
) -> Bool:
    var cursor_y = bx.inset.top
    for active_k in range(active_count):
        var fc = fcs[active_k]
        var main = resolved_fast_main(fc.main, fc.flex_grow, grow_free, total_grow)
        var off_m = compute_alignment_offset(free_main, active_count, bx.gap, jmode, False, active_k == 0)
        var cy = cursor_y + off_m + fc.margin.top
        cursor_y += off_m + (fc.margin.top + fc.margin.bottom) + main
        if (
            not is_finite(off_m)
            or not is_finite(cy)
            or not is_finite(cursor_y)
            or not cross_pos_is_finite(bx.inset.left, eff_inner_w, fc.cross, fc.margin.left, fc.margin.right, fc.aself)
        ):
            return False
    return True


def try_enter_fast_col(
    mut store: LayoutStore, slot: SlotId, inputs: LayoutInput, m: FlexMetrics, whole_rows: Bool
) -> Optional[LayoutOutput]:
    var idx = slot.idx()
    var c_start = Int(store.child_start[idx])
    var count = Int(store.child_len[idx])
    var bxo = resolve_fast_box(
        store.styles[idx], m.padding, m.border, m.min_size, m.max_size, m.ov_x, m.ov_y, m.scrollbar_width,
        m.direction, store.styles[idx].aspect_ratio().s, c_start, count, inputs, True,
    )
    if not bxo:
        return None
    var bx = bxo.value()
    var known = inputs.known_dimensions
    var allow_grow = bx.main_pct.s
    var has_known_h = known.height.s
    var definite_auto_ok = (
        known.height.s and inputs.run_mode == RunMode.PerformLayout and known.height.v <= EXTREME_LAYOUT_COORD
    )
    var jk = bx.justify.keyword
    var auto_eligible = (
        (not whole_rows)
        and ((not has_known_h) or definite_auto_ok)
        and inputs.known_dimensions_are_definite.width
        and bx.sw >= 0.0
        and bx.gap >= 0.0
        and (has_known_h or not inputs.available_space.height.is_min_content())
        and inputs.run_mode != RunMode.PerformHiddenLayout
        and not (inputs.run_mode == RunMode.ComputeSize and inputs.axis == RequestedAxis.Horizontal)
        and (
            inputs.run_mode == RunMode.ComputeSize
            or jk == AlignContentKeyword.FlexStart
            or jk == AlignContentKeyword.Start
        )
        and bx.inset.left <= EXTREME_LAYOUT_COORD
        and bx.inset.top <= EXTREME_LAYOUT_COORD
        and bx.inset_sum.height <= EXTREME_LAYOUT_COORD
        and bx.gap <= EXTREME_LAYOUT_COORD
        and known.width.s
        and known.width.v <= EXTREME_LAYOUT_COORD
        and fclamp_o(known.width.v, bx.raw_min.width, bx.raw_max.width) == known.width.v
        and ((not bx.raw_min.height.s) or abs(bx.raw_min.height.v) <= EXTREME_LAYOUT_COORD)
        and ((not bx.raw_max.height.s) or abs(bx.raw_max.height.v) <= EXTREME_LAYOUT_COORD)
    )
    if count == 1:
        var res = Optional[LayoutOutput]()
        var st = _fast_col_single(store, bx, inputs, whole_rows, auto_eligible, allow_grow, has_known_h, res)
        if st == 0:
            return None
        if st == 1:
            return res^
    return _try_enter_fast_col_multi(store, bx, inputs, whole_rows, auto_eligible, allow_grow, has_known_h)


def _try_enter_fast_col_multi(
    mut store: LayoutStore,
    bx: FastBox,
    inputs: LayoutInput,
    whole_rows: Bool,
    auto_eligible0: Bool,
    allow_grow: Bool,
    has_known_h: Bool,
) -> Optional[LayoutOutput]:
    var auto_eligible = auto_eligible0
    var known = inputs.known_dimensions
    var fcs = List[FastChild]()
    var has_auto_main = False
    var total_h = Float32(0.0)
    var total_grow = Float32(0.0)
    var has_auto_cross_leaf = False
    var max_w = bx.inner_w.unwrap_or(0.0)
    var extreme = (
        bx.inset.left > EXTREME_LAYOUT_COORD
        or bx.inset.top > EXTREME_LAYOUT_COORD
        or abs(bx.gap) > EXTREME_LAYOUT_COORD
    )
    var active_count = 0
    for k in range(bx.count):
        var child_raw = store.curr_children[bx.c_start + k]
        var cs_idx = Int(child_raw)
        if store.styles[cs_idx].display() == Display.None_:
            continue
        var cl = Int(store.child_len[cs_idx])
        var fco = resolve_fast_child(
            store.styles[cs_idx], cl, store.has_ctx[cs_idx], bx.inner_w, bx.main_pct, bx.inner_w, bx.inner_w,
            bx.align_items, True, whole_rows, auto_eligible, allow_grow, False, False,
        )
        if not fco:
            return None
        var fc = fco.value()
        if (not bx.inner_h.s) and fc.main_clamped:
            return None
        var mh = fc.margin.left + fc.margin.right
        var mv = fc.margin.top + fc.margin.bottom
        var margins_safe = fast_child_margins_safe(fc, mh, mv)
        if auto_eligible:
            auto_eligible = _fc_child_auto_eligible(store.styles[cs_idx], fc, mh, mv, margins_safe, bx.inner_w, bx.inset.left)
        if fc.is_auto_main:
            if not auto_eligible:
                return None
            if inputs.run_mode == RunMode.PerformLayout and not auto_height_child_safe(store, cs_idx, fc, has_known_h):
                if cl > 0 and two_pass_kdef_invariant_row(store, cs_idx):
                    fc.needs_two_pass = True
                else:
                    return None
        if fc.is_auto_main:
            has_auto_main = True
        elif has_auto_main and not auto_eligible:
            return None
        total_h += fc.main + mv
        if fc.flex_grow > 0.0:
            total_grow += fc.flex_grow
        has_auto_cross_leaf = has_auto_cross_leaf or fc.unmeasured_auto_cross
        if not bx.inner_w.s:
            max_w = max(max_w, fc.cross + mh)
        extreme = extreme or fast_child_is_extreme(fc, margins_safe, total_h)
        fcs.append(fc)
        active_count += 1
    if has_auto_main:
        var outer_w = known.width.v
        return _fast_col_run_auto(store, bx, inputs, fcs, active_count, outer_w)
    var total_gap = sum_axis_gaps(bx.gap, active_count)
    total_h += total_gap
    if (
        not is_finite(total_h)
        or not is_finite(max_w)
        or (
            total_grow > 0.0
            and (
                has_auto_cross_leaf
                or not is_finite(total_grow)
                or (not bx.inner_h.s)
                or total_h > bx.inner_h.v
                or (
                    (not known.width.s)
                    and inputs.sizing_mode != SizingMode.InherentSize
                    and (bx.raw_min.width.s or bx.raw_max.width.s)
                )
            )
        )
    ):
        return None
    var outer_w: Float32
    if known.width.s:
        outer_w = known.width.v
    else:
        outer_w = max(fclamp_o(max_w + bx.inset_sum.width, bx.min_sz.width, bx.max_sz.width), bx.pb_sum.width)
    var outer_h: Float32
    if known.height.s:
        if total_grow > 0.0:
            outer_h = bx.inner_h.unwrap_or(known.height.v) + bx.inset_sum.height
        else:
            outer_h = known.height.v
    else:
        outer_h = max(fclamp_o(total_h + bx.inset_sum.height, bx.min_sz.height, bx.max_sz.height), bx.pb_sum.height)
    if not is_finite(outer_w) or not is_finite(outer_h) or outer_w < bx.inset_sum.width:
        return None
    if inputs.run_mode == RunMode.ComputeSize:
        return LayoutOutput.from_outer_size(Sz(outer_w, outer_h))
    var eff_inner_w = max(outer_w - bx.inset_sum.width, 0.0)
    var eff_inner_h = bx.inner_h.v if bx.inner_h.s else max(outer_h - bx.inset_sum.height, 0.0)
    if not is_finite(eff_inner_w) or not is_finite(eff_inner_h):
        return None
    var grow_free = Float32(0.0)
    var free_main: Float32
    if total_grow > 0.0:
        var gr = finalize_fast_grow(fcs, active_count, eff_inner_h, total_gap, total_h, total_grow, True, extreme)
        if not gr.ok:
            return None
        grow_free = gr.grow_free
        free_main = gr.free_main
        extreme = gr.extreme
    else:
        free_main = eff_inner_h - total_h
        if not is_finite(free_main):
            return None
    if (not bx.inner_w.s) and has_auto_cross_leaf:
        var has_hidden = active_count != bx.count
        var ak = 0
        for k in range(bx.count):
            var cs_idx = Int(store.curr_children[bx.c_start + k])
            if has_hidden and store.styles[cs_idx].display() == Display.None_:
                continue
            if fcs[ak].unmeasured_auto_cross:
                var upd = resolve_fast_child(
                    store.styles[cs_idx], Int(store.child_len[cs_idx]), store.has_ctx[cs_idx], bx.inner_w,
                    bx.main_pct, bx.inner_w, Opt.of(eff_inner_w), bx.align_items, True, whole_rows, False,
                    total_grow > 0.0, False, False,
                )
                if not upd:
                    return None
                fcs[ak] = upd.value()
            ak += 1
    var jmode = apply_alignment_fallback(free_main, active_count, bx.justify)
    if (
        extreme
        or eff_inner_w > EXTREME_LAYOUT_COORD
        or eff_inner_h > EXTREME_LAYOUT_COORD
        or abs(total_h) > EXTREME_LAYOUT_COORD
        or abs(free_main) > EXTREME_LAYOUT_COORD
    ) and not _fast_col_verify_extreme(bx, fcs, active_count, eff_inner_w, free_main, jmode, grow_free, total_grow):
        return None
    # ---- step_fast_col_fixed
    var cursor_y = bx.inset.top
    var first_baseline = Opt.none()
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var oof = List[OofCandidate]()
    var active_k = 0
    for k in range(bx.count):
        var child = SlotId(store.curr_children[bx.c_start + k])
        var cs_idx = child.idx()
        if active_count != bx.count and store.styles[cs_idx].display() == Display.None_:
            clear_hidden_subtree(store, child)
            continue
        var fc = fcs[active_k]
        var main = resolved_fast_main(fc.main, fc.flex_grow, grow_free, total_grow)
        var off_m = compute_alignment_offset(free_main, active_count, bx.gap, jmode, False, active_k == 0)
        var cx = bx.inset.left + _fc_cross_offset(eff_inner_w, fc) + fc.margin.left
        var cy = cursor_y + off_m + fc.margin.top
        var mh = fc.margin.left + fc.margin.right
        var mv = fc.margin.top + fc.margin.bottom
        var inp = LayoutInput(
            OSz(Opt.of(fc.cross), Opt.of(main)),
            BSz(True, True),
            OSz(bx.inner_w, Opt.of(eff_inner_h)),
            ASz(
                AvailableSpace.definite(max(outer_w - mh, 0.0)),
                AvailableSpace.definite(max(outer_h - mv, 0.0)),
            ),
            SizingMode.ContentSize,
            RequestedAxis.Both,
            RunMode.PerformLayout,
            Line[Bool](False, False),
        )
        var lo = eval_child(store, child, inp, whole_rows)
        var size = record_fast_child(store, cs_idx, cx, cy, fc, lo, bx.border, bx.is_scroll, oof, overflow_rect)
        if active_k == 0:
            first_baseline = Opt.of(cy + lo.first_baseline.unwrap_or(size.height))
        cursor_y += off_m + mv + size.height
        active_k += 1
    return _finish_fast_output(
        outer_w, outer_h, bx.is_scroll, bx.inset, bx.border, bx.gutter_x, bx.gutter_y, overflow_rect, first_baseline, oof^
    )


# ------------------------------------------------------------------ fast_row (port of flex/fast_row.rs + row_cross.rs)
def _fr_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _try_shrink_two_child_row(
    mut store: LayoutStore,
    mut fcs: List[FastChild],
    pair0: Int,
    pair1: Int,
    shrink_active: Int,
    total_gap: Float32,
    iw: Float32,
) -> Opt:
    """Closed-form single-shrink for an overflowing 2-active-child row (`try_shrink_two_child_row`)."""
    if (not is_finite(iw)) or iw < 0.0 or iw > EXTREME_LAYOUT_COORD:
        return Opt.none()
    var s_pos = shrink_active
    var o_pos = 1 - shrink_active
    var fc_s = fcs[s_pos]
    var fc_o = fcs[o_pos]
    var s_idx = pair0 if s_pos == 0 else pair1
    var fs_s = store.styles[s_idx].flex_shrink()
    var min_raw = store.styles[s_idx].min_size().width
    var min_w_s = min_raw.value
    var rects_ok_s = fc_s.non_neg_pb and is_finite_non_neg_rect(fc_s.margin)
    var rects_ok_o = fc_o.non_neg_pb and is_finite_non_neg_rect(fc_o.margin)
    if (
        (not is_finite(fs_s))
        or fs_s < 1.0
        or store.styles[s_idx].flex_grow() != 0.0
        or (not store.styles[s_idx].flex_basis().is_auto())
        or (not min_raw.is_length())
        or (not is_finite(min_w_s))
        or min_w_s < 0.0
        or (not fc_s.flex_shrink_pos)
        or fc_o.flex_shrink_pos
        or (not rects_ok_s)
        or (not rects_ok_o)
    ):
        return Opt.none()
    var mv_o = store.styles[s_idx].size().width.resolve_to_option(Opt.of(iw))
    if not mv_o.s:
        return Opt.none()
    var main_val_s = mv_o.v
    var cmax_s = store.styles[s_idx].max_size().width.resolve_to_option(Opt.of(iw))
    if (not is_finite(main_val_s)) or not opt_is_finite(cmax_s):
        return Opt.none()
    var fb_s = max(main_val_s, fc_s.cpb_main)
    var ifb_s = fb_s - fc_s.cpb_main
    if (
        (not is_finite(fb_s))
        or fb_s > EXTREME_LAYOUT_COORD
        or fb_s < fc_s.main
        or (not is_finite(ifb_s))
        or ifb_s < 0.0
        or not is_finite(ifb_s * fs_s)
    ):
        return Opt.none()
    var mh_s = fc_s.margin.left + fc_s.margin.right
    var outer_o = fc_o.main + (fc_o.margin.left + fc_o.margin.right)
    var free = iw - (total_gap + ((fb_s + mh_s) + outer_o))
    var target = (fb_s + free) if (is_normal(free) and ifb_s > 0.0) else fc_s.main
    if (not is_finite(free)) or not is_finite(target):
        return Opt.none()
    var shrunk_s = max(fclamp_o(target, Opt.of(min_w_s), cmax_s), 0.0)
    var outer_s = shrunk_s + mh_s
    var used_after = total_gap + ((shrunk_s + mh_s) + outer_o)
    if (
        (not is_finite(shrunk_s))
        or shrunk_s > fc_s.main
        or shrunk_s < fc_s.cpb_main
        or shrunk_s > EXTREME_LAYOUT_COORD
        or (not is_finite(outer_s))
        or (not is_finite(used_after))
        or used_after > EXTREME_LAYOUT_COORD
    ):
        return Opt.none()
    fcs[s_pos].main = shrunk_s
    return Opt.of(used_after)


def _fast_row_compute_cross_input(fc: FastChild, eff_inner_w: Float32, outer_w: Float32, row_avail_h: AvailableSpace) -> LayoutInput:
    var mh = fc.margin.left + fc.margin.right
    var mv = fc.margin.top + fc.margin.bottom
    var avail_h = row_avail_h
    if avail_h.kind == 0:
        avail_h = AvailableSpace.definite(max(avail_h.v - mv, 0.0))
    avail_h = avail_h.maxf(fc.cpb_cross)
    return LayoutInput(
        OSz(Opt.of(fc.main), Opt.none()),
        BSz(True, fc.aself.keyword == AlignItemsKeyword.Stretch),
        OSz(Opt.of(eff_inner_w), Opt.none()),
        ASz(AvailableSpace.definite(max(outer_w - mh, 0.0)), avail_h),
        SizingMode.ContentSize,
        RequestedAxis.Vertical,
        RunMode.ComputeSize,
        Line[Bool](False, False),
    )


def _fast_row_run(
    mut store: LayoutStore,
    bx: FastBox,
    mut fcs: List[FastChild],
    active_count: Int,
    measuring_cross: Bool,
    compute_only: Bool,
    row_avail_h: AvailableSpace,
    max_h0: Float32,
    outer_w: Float32,
    outer_h0: Float32,
    eff_inner_w: Float32,
    eff_inner_h0: Float32,
    free_main: Float32,
    grow_free: Float32,
    total_grow: Float32,
    jmode: AlignContentKeyword,
    single_pass_active: Int,
    single_pass_slot: SlotId,
) -> LayoutOutput:
    var max_h = max_h0
    var outer_h = outer_h0
    var eff_inner_h = eff_inner_h0
    var sp_done = False
    var sp_size = Sz(0.0, 0.0)
    var sp_overflow = Rc(0.0, 0.0, 0.0, 0.0)
    var sp_baseline = Opt.none()
    if measuring_cross:
        var active_cursor = 0
        for k in range(bx.count):
            var child = SlotId(store.curr_children[bx.c_start + k])
            if active_count != bx.count and store.styles[child.idx()].display() == Display.None_:
                continue
            if active_cursor == single_pass_active:
                active_cursor += 1
                continue
            var fc = fcs[active_cursor]
            if fc.is_auto_cross or fc.unmeasured_auto_cross:
                var mv = fc.margin.top + fc.margin.bottom
                var inp = _fast_row_compute_cross_input(fc, eff_inner_w, outer_w, row_avail_h)
                var lo = eval_child(store, child, inp, False)
                var hyp_h = max(lo.size.height, fc.cpb_cross)
                fcs[active_cursor].cross = hyp_h
                max_h = max(max_h, hyp_h + mv)
            active_cursor += 1
        if single_pass_active >= 0:
            var fc = fcs[single_pass_active]
            var mv = fc.margin.top + fc.margin.bottom
            var inp = LayoutInput(
                OSz(Opt.of(fc.main), Opt.none()),
                BSz(True, False),
                OSz(Opt.of(eff_inner_w), Opt.none()),
                ASz(
                    AvailableSpace.definite(max(outer_w - (fc.margin.left + fc.margin.right), 0.0)),
                    AvailableSpace.max_content(),
                ),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
            var lo = eval_child(store, single_pass_slot, inp, False)
            var hyp_h = max(lo.size.height, fc.cpb_cross)
            var outer_c = hyp_h + mv
            var stretch_ok = fc.aself.keyword != AlignItemsKeyword.Stretch or _fr_bits(max(outer_c - mv, 0.0)) == _fr_bits(hyp_h)
            fcs[single_pass_active].cross = hyp_h
            if (
                is_finite(hyp_h)
                and is_finite(outer_c)
                and outer_c >= max_h
                and _fr_bits(lo.size.height) == _fr_bits(hyp_h)
                and stretch_ok
                and len(lo.oof_candidates) == 0
            ):
                max_h = outer_c
                sp_done = True
                sp_size = lo.size
                sp_overflow = lo.scrollable_overflow_rect
                sp_baseline = lo.first_baseline
            else:
                max_h = max(max_h, outer_c)
            eff_inner_h = max_h
            outer_h = max(max_h + bx.inset_sum.height, bx.inset_sum.height - bx.gutter_y)
        else:
            eff_inner_h = max_h
            outer_h = max(max_h + bx.inset_sum.height, bx.inset_sum.height - bx.gutter_y)
            if compute_only:
                return LayoutOutput.from_outer_size(Sz(outer_w, outer_h))
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var oof = List[OofCandidate]()
    var child0_baseline = Opt.none()
    var participant_baseline = Opt.none()
    var cursor_x = bx.inset.left
    var active_k = 0
    for k in range(bx.count):
        var child = SlotId(store.curr_children[bx.c_start + k])
        var cs_idx = child.idx()
        if active_count != bx.count and store.styles[cs_idx].display() == Display.None_:
            clear_hidden_subtree(store, child)
            continue
        var fc = fcs[active_k]
        var main = resolved_fast_main(fc.main, fc.flex_grow, grow_free, total_grow)
        var off_m = compute_alignment_offset(free_main, active_count, bx.gap, jmode, False, active_k == 0)
        var mv = fc.margin.top + fc.margin.bottom
        var target_h = fc.cross
        var height_def = True
        if fc.is_auto_cross or fc.unmeasured_auto_cross:
            if fc.aself.keyword == AlignItemsKeyword.Stretch:
                target_h = max(eff_inner_h - mv, 0.0)
                height_def = True
            else:
                height_def = False
        var cx = cursor_x + off_m + fc.margin.left
        var cy = bx.inset.top + fast_cross_offset(eff_inner_h, target_h + mv, fc.aself) + fc.margin.top
        var lo: LayoutOutput
        if sp_done and active_k == single_pass_active:
            lo = LayoutOutput.from_sizes_and_baselines(sp_size, sp_overflow, sp_baseline)
        else:
            var inp = LayoutInput(
                OSz(Opt.of(main), Opt.of(target_h)),
                BSz(True, height_def),
                OSz(Opt.of(eff_inner_w), bx.inner_h),
                ASz(
                    AvailableSpace.definite(max(outer_w - (fc.margin.left + fc.margin.right), 0.0)),
                    AvailableSpace.definite(max(outer_h - mv, 0.0)),
                ),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
            lo = eval_child(store, child, inp, False)
        var size = record_fast_child(store, cs_idx, cx, cy, fc, lo, bx.border, bx.is_scroll, oof, overflow_rect)
        var raw_b = lo.first_baseline.unwrap_or(size.height)
        var eff_b = cy + (max(min(raw_b, size.height), 0.0) if fc.ov_y.is_scroll_container() else raw_b)
        if active_k == 0:
            child0_baseline = Opt.of(eff_b)
        if fc.aself.keyword == AlignItemsKeyword.Baseline and not participant_baseline.s:
            participant_baseline = Opt.of(eff_b)
        cursor_x += off_m + (fc.margin.left + fc.margin.right) + size.width
        active_k += 1
    return _finish_fast_output(
        outer_w,
        outer_h,
        bx.is_scroll,
        bx.inset,
        bx.border,
        bx.gutter_x,
        bx.gutter_y,
        overflow_rect,
        participant_baseline.or_(child0_baseline),
        oof^,
    )


def _verify_fast_row_extreme(
    bx: FastBox,
    fcs: List[FastChild],
    active_count: Int,
    eff_inner_h: Float32,
    free_main: Float32,
    jmode: AlignContentKeyword,
    grow_free: Float32,
    total_grow: Float32,
) -> Bool:
    var cursor_x = bx.inset.left
    for active_k in range(active_count):
        var fc = fcs[active_k]
        var main = resolved_fast_main(fc.main, fc.flex_grow, grow_free, total_grow)
        var off_m = compute_alignment_offset(free_main, active_count, bx.gap, jmode, False, active_k == 0)
        var cx = cursor_x + off_m + fc.margin.left
        cursor_x += off_m + (fc.margin.left + fc.margin.right) + main
        if (
            (not is_finite(off_m))
            or (not is_finite(cx))
            or (not is_finite(cursor_x))
            or not cross_pos_is_finite(bx.inset.top, eff_inner_h, fc.cross, fc.margin.top, fc.margin.bottom, fc.aself)
        ):
            return False
    return True


def try_enter_fast_row(
    mut store: LayoutStore, slot: SlotId, inputs: LayoutInput, m: FlexMetrics
) -> Optional[LayoutOutput]:
    var idx = slot.idx()
    var c_start = Int(store.child_start[idx])
    var count = Int(store.child_len[idx])
    var bxo = resolve_fast_box(
        store.styles[idx], m.padding, m.border, m.min_size, m.max_size, m.ov_x, m.ov_y, m.scrollbar_width,
        m.direction, store.styles[idx].aspect_ratio().s, c_start, count, inputs, False,
    )
    if not bxo:
        return None
    var bx = bxo.value()
    var known = inputs.known_dimensions
    var row_avail_h = inputs.available_space.height.subo(Opt.of(bx.inset_sum.height)).maxf(0.0)
    var ah = inputs.available_space.height
    var ac_kw = store.styles[idx].align_content().keyword
    var auto_cross_eligible = (
        (not bx.inner_h.s)
        and bx.main_pct.s
        and (not bx.raw_min.height.s)
        and (not bx.raw_max.height.s)
        and bx.sw >= 0.0
        and bx.gap >= 0.0
        and inputs.run_mode != RunMode.PerformHiddenLayout
        and not (inputs.run_mode == RunMode.ComputeSize and inputs.axis == RequestedAxis.Horizontal)
        and (
            ac_kw == AlignContentKeyword.Normal
            or ac_kw == AlignContentKeyword.Stretch
            or ac_kw == AlignContentKeyword.Start
            or ac_kw == AlignContentKeyword.FlexStart
        )
        and ((not ah.is_definite()) or (is_finite(ah.v) and ah.v <= EXTREME_LAYOUT_COORD))
        and bx.inset.left <= EXTREME_LAYOUT_COORD
        and bx.inset.top <= EXTREME_LAYOUT_COORD
        and bx.inset_sum.width <= EXTREME_LAYOUT_COORD
        and bx.inset_sum.height <= EXTREME_LAYOUT_COORD
        and bx.gap <= EXTREME_LAYOUT_COORD
        and known.width.s
        and known.width.v <= EXTREME_LAYOUT_COORD
    )
    return _try_enter_fast_row_inner(store, bx, inputs, auto_cross_eligible, row_avail_h)


def _try_enter_fast_row_inner(
    mut store: LayoutStore,
    bx: FastBox,
    inputs: LayoutInput,
    auto_cross_eligible0: Bool,
    row_avail_h: AvailableSpace,
) -> Optional[LayoutOutput]:
    var auto_cross_eligible = auto_cross_eligible0
    var known = inputs.known_dimensions
    var allow_grow = bx.main_pct.s
    var allow_shrink = bx.main_pct.s
    var fcs = List[FastChild]()
    var total_w = Float32(0.0)
    var total_grow = Float32(0.0)
    var has_shrink = False
    var has_auto_cross = False
    var has_auto_cross_leaf = False
    var max_h = Float32(0.0)
    var extreme = (
        bx.inset.left > EXTREME_LAYOUT_COORD
        or bx.inset.top > EXTREME_LAYOUT_COORD
        or abs(bx.gap) > EXTREME_LAYOUT_COORD
    )
    var active_count = 0
    var baseline_cnt = 0
    var shrink_count = 0
    var shrink_active = 0
    var auto_cross_count = 0
    var auto_cross_first_active = 0
    var auto_cross_first_idx = 0
    var auto_cross_container_count = 0
    var auto_cross_container_active = 0
    var auto_cross_container_idx = 0
    var pair0 = 0
    var pair1 = 0
    for k in range(bx.count):
        var cs_idx = Int(store.curr_children[bx.c_start + k])
        if store.styles[cs_idx].display() == Display.None_:
            continue
        var cl = Int(store.child_len[cs_idx])
        var fco = resolve_fast_child(
            store.styles[cs_idx], cl, store.has_ctx[cs_idx], bx.inner_w, bx.main_pct, bx.inner_h, bx.inner_h,
            bx.align_items, False, False, False, allow_grow and not has_shrink,
            allow_shrink and total_grow == 0.0, auto_cross_eligible,
        )
        if not fco:
            return None
        var fc = fco.value()
        var auto_leaf_minmax_auto = (not fc.unmeasured_auto_cross) or (
            store.styles[cs_idx].min_size().height.is_auto() and store.styles[cs_idx].max_size().height.is_auto()
        )
        var is_container = cl > 0
        if (not bx.inner_w.s) and fc.main_clamped:
            return None
        if fc.aself.keyword == AlignItemsKeyword.Baseline:
            baseline_cnt += 1
            if baseline_cnt > 1:
                return None
        var mh = fc.margin.left + fc.margin.right
        var mv = fc.margin.top + fc.margin.bottom
        var margins_safe = fast_child_margins_safe(fc, mh, mv)
        if auto_cross_eligible:
            var box_ok = mv >= 0.0 and fc.scrollbar_width >= 0.0 and fc.non_neg_pb and margins_safe
            auto_cross_eligible = (
                box_ok
                and fc.flex_grow == 0.0
                and fc.aself.keyword != AlignItemsKeyword.Baseline
                and auto_leaf_minmax_auto
                and abs(fc.main) <= EXTREME_LAYOUT_COORD
                and abs(fc.cross) <= EXTREME_LAYOUT_COORD
                and abs(fc.main + mh) <= EXTREME_LAYOUT_COORD
                and abs(fc.cross + mv) <= EXTREME_LAYOUT_COORD
            )
        if fc.is_auto_cross:
            if not auto_cross_eligible:
                return None
            has_auto_cross = True
        elif has_auto_cross and not auto_cross_eligible:
            return None
        total_w += fc.main + mh
        if fc.flex_grow > 0.0:
            total_grow += fc.flex_grow
        has_shrink = has_shrink or fc.flex_shrink_pos
        has_auto_cross_leaf = has_auto_cross_leaf or fc.unmeasured_auto_cross
        if (not bx.inner_h.s) and not fc.is_auto_cross:
            max_h = max(max_h, fc.cross + mv)
        extreme = extreme or fast_child_is_extreme(fc, margins_safe, total_w)
        if fc.is_auto_cross or fc.unmeasured_auto_cross:
            if auto_cross_count == 0:
                auto_cross_first_active = active_count
                auto_cross_first_idx = cs_idx
            auto_cross_count += 1
            if is_container:
                if auto_cross_container_count == 0:
                    auto_cross_container_active = active_count
                    auto_cross_container_idx = cs_idx
                auto_cross_container_count += 1
        if active_count == 0:
            pair0 = cs_idx
        elif active_count == 1:
            pair1 = cs_idx
        if fc.flex_shrink_pos:
            shrink_active = active_count
            shrink_count += 1
        active_count += 1
        var single_shrink_ok = (
            active_count <= 2 and shrink_count == 1 and (not bx.is_scroll) and baseline_cnt == 0 and bx.main_pct.s
        )
        if has_shrink and (
            total_grow > 0.0
            or (
                bx.gap >= 0.0
                and (not single_shrink_ok)
                and bx.inner_w.s
                and total_w + sum_axis_gaps(bx.gap, active_count) > bx.inner_w.v
            )
        ):
            return None
        fcs.append(fc)
    var total_gap = sum_axis_gaps(bx.gap, active_count)
    total_w += total_gap
    if (not is_finite(total_w)) or (not is_finite(max_h)) or (has_shrink and total_grow > 0.0):
        return None
    var did_shrink = False
    if has_shrink and ((not bx.inner_w.s) or total_w > bx.inner_w.v):
        if not (
            bx.main_pct.s
            and active_count == 2
            and shrink_count == 1
            and (not bx.is_scroll)
            and baseline_cnt == 0
            and bx.gap >= 0.0
            and (not extreme)
        ):
            return None
        var sh = _try_shrink_two_child_row(store, fcs, pair0, pair1, shrink_active, total_gap, bx.main_pct.v)
        if not sh.s:
            return None
        total_w = sh.v
        did_shrink = True
    if has_auto_cross:
        if (not auto_cross_eligible) or extreme or total_grow > 0.0 or baseline_cnt > 0 or abs(total_w) > EXTREME_LAYOUT_COORD:
            return None
        var eff_inner_w = bx.inner_w.v
        var outer_w = eff_inner_w + bx.inset_sum.width
        var free_main = eff_inner_w - total_w
        if (not is_finite(outer_w)) or (not is_finite(free_main)) or abs(free_main) > EXTREME_LAYOUT_COORD:
            return None
        var single_pass_active = -1
        var single_pass_slot = SlotId(0)
        if inputs.run_mode == RunMode.PerformLayout and row_avail_h.is_max_content():
            var cand_active = -1
            var cand_idx = 0
            if auto_cross_container_count == 1:
                cand_active = auto_cross_container_active
                cand_idx = auto_cross_container_idx
            elif auto_cross_count == 1:
                cand_active = auto_cross_first_active
                cand_idx = auto_cross_first_idx
            if cand_active >= 0:
                var fc_c = fcs[cand_active]
                var style_ok = style_ignores_parent_height(store.styles[cand_idx]) and node_height_monotonic(
                    store.styles[cand_idx], Int(store.child_len[cand_idx]) > 0
                )
                if style_ok and auto_height_child_safe(
                    store, cand_idx, fc_c, fc_c.aself.keyword == AlignItemsKeyword.Stretch
                ):
                    single_pass_active = cand_active
                    single_pass_slot = SlotId(UInt32(cand_idx))
        var jmode = apply_alignment_fallback(free_main, active_count, bx.justify)
        return _fast_row_run(
            store, bx, fcs, active_count, True, inputs.run_mode == RunMode.ComputeSize, row_avail_h, max_h,
            outer_w, 0.0, eff_inner_w, 0.0, free_main, 0.0, 0.0, jmode, single_pass_active, single_pass_slot,
        )
    if (total_grow > 0.0 or has_shrink) and (
        has_auto_cross_leaf
        or (not is_finite(total_grow))
        or ((not did_shrink) and ((not bx.inner_w.s) or total_w > bx.inner_w.v))
        or (
            (not known.height.s)
            and inputs.sizing_mode != SizingMode.InherentSize
            and (bx.raw_min.height.s or bx.raw_max.height.s)
        )
    ):
        return None
    var outer_w: Float32
    if known.width.s:
        if total_grow > 0.0 or has_shrink:
            outer_w = bx.inner_w.unwrap_or(known.width.v) + bx.inset_sum.width
        else:
            outer_w = known.width.v
    else:
        outer_w = max(fclamp_o(total_w + bx.inset_sum.width, bx.min_sz.width, bx.max_sz.width), bx.pb_sum.width)
    var outer_h: Float32
    if known.height.s:
        outer_h = known.height.v
    else:
        outer_h = max(fclamp_o(max_h + bx.inset_sum.height, bx.min_sz.height, bx.max_sz.height), bx.pb_sum.height)
    if (not is_finite(outer_w)) or (not is_finite(outer_h)) or outer_h < bx.inset_sum.height:
        return None
    if inputs.run_mode == RunMode.ComputeSize:
        return LayoutOutput.from_outer_size(Sz(outer_w, outer_h))
    var eff_inner_w = bx.inner_w.v if bx.inner_w.s else max(outer_w - bx.inset_sum.width, 0.0)
    var eff_inner_h = max(outer_h - bx.inset_sum.height, 0.0)
    if (not is_finite(eff_inner_w)) or not is_finite(eff_inner_h):
        return None
    var grow_free = Float32(0.0)
    var free_main: Float32
    if total_grow > 0.0:
        var gr = finalize_fast_grow(fcs, active_count, eff_inner_w, total_gap, total_w, total_grow, False, extreme)
        if not gr.ok:
            return None
        grow_free = gr.grow_free
        free_main = gr.free_main
        extreme = gr.extreme
    else:
        free_main = eff_inner_w - total_w
        if not is_finite(free_main):
            return None
    if (not bx.inner_h.s) and has_auto_cross_leaf:
        var has_hidden = active_count != bx.count
        var ak = 0
        for k in range(bx.count):
            var cs_idx = Int(store.curr_children[bx.c_start + k])
            if has_hidden and store.styles[cs_idx].display() == Display.None_:
                continue
            if fcs[ak].unmeasured_auto_cross:
                var upd = resolve_fast_child(
                    store.styles[cs_idx], Int(store.child_len[cs_idx]), store.has_ctx[cs_idx], bx.inner_w,
                    bx.main_pct, bx.inner_h, Opt.of(eff_inner_h), bx.align_items, False, False, False,
                    total_grow > 0.0, bx.main_pct.s and total_grow == 0.0, False,
                )
                if not upd:
                    return None
                fcs[ak] = upd.value()
            ak += 1
    var jmode = apply_alignment_fallback(free_main, active_count, bx.justify)
    if (
        extreme
        or eff_inner_w > EXTREME_LAYOUT_COORD
        or eff_inner_h > EXTREME_LAYOUT_COORD
        or abs(total_w) > EXTREME_LAYOUT_COORD
        or abs(free_main) > EXTREME_LAYOUT_COORD
    ) and (
        did_shrink
        or not _verify_fast_row_extreme(bx, fcs, active_count, eff_inner_h, free_main, jmode, grow_free, total_grow)
    ):
        return None
    return _fast_row_run(
        store, bx, fcs, active_count, False, False, AvailableSpace.max_content(), 0.0, outer_w, outer_h,
        eff_inner_w, eff_inner_h, free_main, grow_free, total_grow, jmode, -1, SlotId(0),
    )


# ------------------------------------------------------------------ cull (port of flex/cull.rs)
# Not ported: `CulledColumnCache` / `UniformCulledRun` (a memo of the child scan and a batched write of culled uniform
# rows). The scan runs on every probe and culled rows are written one by one; results are identical.
comptime MIN_SCROLL_CULL_ROWS = 64


@fieldwise_init
struct ResolvedRow(Copyable, ImplicitlyCopyable):
    var cw: Float32
    var ch: Float32
    var pad: Rc
    var border: Rc
    var margin: Rc
    var cov_x: Overflow
    var cov_y: Overflow
    var contain: Contain
    var cx: Float32


@fieldwise_init
struct _FixedV(Copyable, ImplicitlyCopyable):
    var v: Float32
    var pad: Rc
    var border: Rc
    var margin: Rc
    var pb_w: Float32


def _fixed_rect_lp(r: Rect[Len]) -> Optional[Rc]:
    if not (
        r.left.is_length()
        and is_finite(r.left.value)
        and r.right.is_length()
        and is_finite(r.right.value)
        and r.top.is_length()
        and is_finite(r.top.value)
        and r.bottom.is_length()
        and is_finite(r.bottom.value)
    ):
        return None
    return Rc(r.left.value, r.right.value, r.top.value, r.bottom.value)


def _fixed_or_auto_lpa(d: Len) -> Int:
    """0 = auto, 1 = finite length, -1 = reject."""
    if d.is_auto():
        return 0
    if d.is_length() and is_finite(d.value):
        return 1
    return -1


def _resolve_child_fixed_vertical(cs: LayoutStyle, inner_w: Opt, whole_rows: Bool) -> Optional[_FixedV]:
    var pos = cs.position()
    var ins = cs.inset()
    var inset_all_auto = ins.left.is_auto() and ins.right.is_auto() and ins.top.is_auto() and ins.bottom.is_auto()
    if (
        cs.display() == Display.None_
        or not (pos == Position.Static or pos == Position.Relative)
        or (pos == Position.Relative and not inset_all_auto)
        or cs.box_sizing() != BoxSizing.BorderBox
        or cs.direction() != Direction.Ltr
        or cs.aspect_ratio().s
        or cs.order() != 0
        or cs.flex_grow() != 0.0
        or cs.flex_shrink() != 0.0
        or cs.scrollbar_width() != 0.0
    ):
        return None
    var rm = cs.margin()
    if rm.left.is_auto() or rm.right.is_auto() or rm.top.is_auto() or rm.bottom.is_auto():
        return None
    if (not inner_w.s) and ((not rm.top.is_length()) or (not rm.bottom.is_length())):
        return None
    var margin = resolve_rect_or_zero(rm, inner_w)
    var margin_h = margin.left + margin.right
    var margin_v = margin.top + margin.bottom
    if (
        not is_finite_rect(margin)
        or (not is_finite(margin_h))
        or (not is_finite(margin_v))
        or margin.top < 0.0
        or margin.bottom < 0.0
    ):
        return None
    var pad_o = _fixed_rect_lp(cs.padding())
    if not pad_o:
        return None
    var border_o = _fixed_rect_lp(cs.border())
    if not border_o:
        return None
    var pad = pad_o.value()
    var border = border_o.value()
    var pb = rc_sum_axes(rc_add(pad, border))
    if (not is_finite(pb.width)) or not is_finite(pb.height):
        return None
    var sz = cs.size()
    var h_dim = round_len(sz.height) if whole_rows else sz.height
    if not (h_dim.is_length() and is_finite(h_dim.value) and h_dim.value >= 0.0):
        return None
    var v = h_dim.value
    var fb = round_len(cs.flex_basis()) if whole_rows else cs.flex_basis()
    if (not fb.is_auto()) and not (fb.is_length() and fb.value == v):
        return None
    var min_h = round_len(cs.min_size().height) if whole_rows else cs.min_size().height
    var max_h = round_len(cs.max_size().height) if whole_rows else cs.max_size().height
    var mnk = _fixed_or_auto_lpa(min_h)
    var mxk = _fixed_or_auto_lpa(max_h)
    if mnk < 0 or mxk < 0:
        return None
    if (
        v < pb.height
        or (mnk == 1 and min_h.value > v)
        or (mxk == 1 and max_h.value < v)
        or not is_finite(v + margin_v)
    ):
        return None
    return _FixedV(v, pad, border, margin, pb.width)


def _cull_resolve_row(
    cs: LayoutStyle, inner_w: Float32, inset_left: Float32, align_items: AlignItems, whole_rows: Bool
) -> Optional[ResolvedRow]:
    var fvo = _resolve_child_fixed_vertical(cs, Opt.of(inner_w), whole_rows)
    if not fvo:
        return None
    var fv = fvo.value()
    var margin_h = fv.margin.left + fv.margin.right
    var sz = cs.size()
    var ao = cs.align_self()
    var aself = resolve_normal_alignment(ao.v if ao.s else align_items).resolve_self_relative(
        Direction.Ltr, Direction.Ltr, True
    )
    var wr = sz.width.resolve_to_option(Opt.of(inner_w))
    var w: Float32
    if wr.s and is_finite(wr.v):
        w = wr.v
    elif (not wr.s) and sz.width.is_auto() and aself.keyword == AlignItemsKeyword.Stretch:
        w = max(inner_w - margin_h, 0.0)
    else:
        return None
    var min_w = cs.min_size().width.resolve_to_option(Opt.of(inner_w))
    var max_w = cs.max_size().width.resolve_to_option(Opt.of(inner_w))
    if (not opt_is_finite(min_w)) or not opt_is_finite(max_w):
        return None
    var cw = max(fclamp_o(w, min_w, max_w), fv.pb_w)
    if (not is_finite(cw)) or not is_finite(cw + margin_h):
        return None
    var outer = cw + margin_h
    var free_c = inner_w - outer
    if (not is_finite(outer)) or not is_finite(free_c):
        return None
    var off_c = Float32(0.0)
    var kw = resolve_self_alignment_safety(aself, free_c < 0.0)
    if kw == AlignItemsKeyword.End or kw == AlignItemsKeyword.FlexEnd:
        off_c = free_c
    elif kw == AlignItemsKeyword.Center:
        off_c = free_c * 0.5
    var cx = inset_left + off_c + fv.margin.left
    if not is_finite(cx):
        return None
    return ResolvedRow(cw, fv.v, fv.pad, fv.border, fv.margin, cs.overflow_x, cs.overflow_y, cs.contain(), cx)


def _cull_scan(
    store: LayoutStore,
    c_start: Int,
    count: Int,
    gap: Float32,
    inset: Rc,
    inset_h: Float32,
    inner_w_opt: Opt,
    align_items: AlignItems,
    whole_rows: Bool,
) -> Opt:
    """`scan_culled_children`; returns `content_h`, or none when any child is ineligible."""
    var total_h = Float32(0.0)
    var cur_y = inset.top
    for k in range(count):
        var ci = Int(store.curr_children[c_start + k])
        var ch: Float32
        var margin: Rc
        if inner_w_opt.s:
            var r = _cull_resolve_row(store.styles[ci], inner_w_opt.v, inset.left, align_items, whole_rows)
            if not r:
                return Opt.none()
            ch = r.value().ch
            margin = r.value().margin
        else:
            var fv = _resolve_child_fixed_vertical(store.styles[ci], Opt.none(), whole_rows)
            if not fv:
                return Opt.none()
            ch = fv.value().v
            margin = fv.value().margin
        var gap_before = Float32(0.0) if k == 0 else gap
        var row_y = cur_y + gap_before + margin.top
        var row_end = row_y + ch
        var mv = margin.top + margin.bottom
        cur_y += gap_before + mv + ch
        if (not is_finite(row_y)) or (not is_finite(row_end)) or not is_finite(cur_y):
            return Opt.none()
        total_h += ch + mv
    total_h += sum_axis_gaps(gap, count)
    var content_h = total_h + inset_h
    if not is_finite(content_h):
        return Opt.none()
    return Opt.of(content_h)


def _cull_step(
    mut store: LayoutStore,
    target_idx: Int,
    c_start: Int,
    count: Int,
    whole_rows: Bool,
    outer_w: Float32,
    outer_h: Float32,
    inner_w: Float32,
    inset: Rc,
    border: Rc,
    pad: Rc,
    gap: Float32,
    align_items: AlignItems,
    is_scroll: Bool,
    viewport_h: Float32,
    list_top: Float32,
    scroll_y: Float32,
    mat_y0: Float32,
    mat_y1: Float32,
) -> LayoutOutput:
    var y = inset.top
    var active_start = UInt32(0xFFFFFFFF)
    var active_end = UInt32(0)
    var culled_count = UInt32(0)
    var first_baseline = Opt.none()
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var oof = List[OofCandidate]()
    var pin_cursor = 0
    var npins = len(store.scroll_cull_targets[target_idx].pinned_children)
    for k in range(count):
        var child = SlotId(store.curr_children[c_start + k])
        var ci = child.idx()
        var pinned = False
        while pin_cursor < npins:
            var p = store.scroll_cull_targets[target_idx].pinned_children[pin_cursor]
            if Int(p) < k:
                pin_cursor += 1
            else:
                break
        if pin_cursor < npins and Int(store.scroll_cull_targets[target_idx].pinned_children[pin_cursor]) == k:
            pinned = True
        var row = _cull_resolve_row(store.styles[ci], inner_w, inset.left, align_items, whole_rows).value()
        var gap_before = Float32(0.0) if k == 0 else gap
        var row_y = y + gap_before + row.margin.top
        var row_end = row_y + row.ch
        var intersects = row_end >= mat_y0 and row_y <= mat_y1
        var materialize = k == 0 or intersects or pinned
        if materialize:
            var inp = LayoutInput(
                OSz(Opt.of(row.cw), Opt.of(row.ch)),
                BSz(True, True),
                OSz(Opt.of(inner_w), Opt.of(max(outer_h - (inset.top + inset.bottom), 0.0))),
                ASz(
                    AvailableSpace.definite(max(outer_w - (row.margin.left + row.margin.right), 0.0)),
                    AvailableSpace.definite(max(outer_h - (row.margin.top + row.margin.bottom), 0.0)),
                ),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
            var lo = eval_child(store, child, inp, whole_rows)
            if k == 0:
                first_baseline = Opt.of(row_y + lo.first_baseline.unwrap_or(row.ch))
            if intersects:
                active_start = min(active_start, UInt32(k))
                active_end = UInt32(k + 1)
            for n in range(len(lo.oof_candidates)):
                var c = lo.oof_candidates[n]
                c.translate(row.cx, row_y)
                oof.append(c)
            set_box_layout(store, ci, row.cx, row_y, Sz(row.cw, row.ch), row.pad, row.border)
            overflow_rect = rc_union(
                overflow_rect,
                compute_scrollable_overflow_contribution(
                    Point[Float32](row.cx - border.left, row_y - border.top),
                    Sz(row.cw, row.ch),
                    lo.scrollable_overflow_rect,
                    row.cov_x,
                    row.cov_y,
                    row.contain,
                    is_scroll,
                ),
            )
        else:
            culled_count += 1
            set_box_layout(store, ci, row.cx, row_y, Sz(row.cw, row.ch), row.pad, row.border)
            store.cache.clear(ci)
            overflow_rect = rc_union(
                overflow_rect,
                compute_scrollable_overflow_contribution(
                    Point[Float32](row.cx - border.left, row_y - border.top),
                    Sz(row.cw, row.ch),
                    Rc(0.0, 0.0, row.cw, row.ch),
                    row.cov_x,
                    row.cov_y,
                    row.contain,
                    is_scroll,
                ),
            )
        y += gap_before + (row.margin.top + row.margin.bottom) + row.ch
    if is_scroll:
        overflow_rect.right += pad.right
        overflow_rect.bottom += pad.bottom
    var raw_content_h = max(y - inset.top, 0.0) + (inset.top + inset.bottom)
    var content_h = raw_content_h if is_finite(raw_content_h) else Float32.max_finite
    var a_start = UInt32(0) if active_start == UInt32(0xFFFFFFFF) else active_start
    store.scroll_cull_targets[target_idx].has_result = True
    store.scroll_cull_targets[target_idx].result = ScrollCullResult(
        viewport_h, list_top, content_h, scroll_y, mat_y0, mat_y1, a_start, active_end, culled_count
    )
    var size = Sz(outer_w, outer_h)
    var out = LayoutOutput.from_sizes_and_baselines(size, overflow_rect, first_baseline)
    out.oof_candidates = oof^
    out.has_pos_area = True
    out.pos_area_size = Sz(size.width - (border.left + border.right), size.height - (border.top + border.bottom))
    out.pos_area_x = border.left
    out.pos_area_y = border.top
    return out^


def _f64_clamp(x: Float64, lo: Float64, hi: Float64) -> Float64:
    return min(max(x, lo), hi)


def try_enter_culled_column(
    mut store: LayoutStore, slot: SlotId, inputs: LayoutInput, target_idx: Int, whole_rows: Bool
) -> Optional[LayoutOutput]:
    var idx = slot.idx()
    ref st = store.styles[idx]
    var jk = st.justify_content().keyword
    var ack = st.align_content().keyword
    if (
        st.flex_direction() != FlexDirection.Column
        or st.flex_wrap() != FlexWrap.NoWrap
        or st.direction() != Direction.Ltr
        or st.box_sizing() != BoxSizing.BorderBox
        or st.aspect_ratio().s
        or not (
            jk == AlignContentKeyword.Normal
            or jk == AlignContentKeyword.Start
            or jk == AlignContentKeyword.FlexStart
            or jk == AlignContentKeyword.Stretch
        )
    ):
        return None
    if st.scrollbar_width() != 0.0 or not (
        ack == AlignContentKeyword.Normal
        or ack == AlignContentKeyword.Start
        or ack == AlignContentKeyword.FlexStart
        or ack == AlignContentKeyword.Stretch
    ):
        return None
    var gap_raw = st.gap().height
    if not (gap_raw.is_length() and is_finite(gap_raw.value) and gap_raw.value >= 0.0):
        return None
    var gap = gap_raw.value
    var c_start = Int(store.child_start[idx])
    var count = Int(store.child_len[idx])
    if count < MIN_SCROLL_CULL_ROWS:
        return None
    var pad = resolve_rect_or_zero(st.padding(), inputs.parent_size.width)
    var border = resolve_rect_or_zero(st.border(), inputs.parent_size.width)
    if (not is_finite_non_neg_rect(pad)) or not is_finite_non_neg_rect(border):
        return None
    var inset = rc_add(pad, border)
    var inset_sum = rc_sum_axes(inset)
    if (not is_finite(inset_sum.width)) or not is_finite(inset_sum.height):
        return None
    var known = inputs.known_dimensions
    if not size_opt_is_finite(known):
        return None
    var vertical_only = (
        (not known.width.s) and inputs.run_mode == RunMode.ComputeSize and inputs.axis == RequestedAxis.Vertical
    )
    var outer_w_opt: Opt
    if known.width.s and known.width.v >= inset_sum.width:
        outer_w_opt = known.width
    elif (not known.width.s) and vertical_only:
        outer_w_opt = Opt.none()
    else:
        return None
    if vertical_only:
        var raw_pad = st.padding()
        var raw_border = st.border()
        if (
            (not raw_pad.top.is_length())
            or (not raw_pad.bottom.is_length())
            or (not raw_border.top.is_length())
            or (not raw_border.bottom.is_length())
            or (not st.min_size().height.is_auto())
            or (not st.max_size().height.is_auto())
        ):
            return None
    if known.height.s and known.height.v < inset_sum.height:
        return None
    var min_sz = resolve_size(st.min_size(), inputs.parent_size)
    var max_sz = resolve_size(st.max_size(), inputs.parent_size)
    if (not size_opt_is_finite(min_sz)) or not size_opt_is_finite(max_sz):
        return None
    var list_margin_top = st.margin().top.resolve_or_zero(inputs.parent_size.width)
    if not is_finite(list_margin_top):
        return None
    var inner_w_opt = Opt.none()
    if outer_w_opt.s:
        inner_w_opt = Opt.of(max(outer_w_opt.v - inset_sum.width, 0.0))
    var align_items = resolve_normal_alignment(st.align_items())
    var is_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var ch_o = _cull_scan(store, c_start, count, gap, inset, inset_sum.height, inner_w_opt, align_items, whole_rows)
    if not ch_o.s:
        return None
    var content_h = ch_o.v
    var outer_h: Float32
    if known.height.s:
        outer_h = known.height.v
    elif inputs.sizing_mode == SizingMode.InherentSize:
        outer_h = max(fclamp_o(content_h, min_sz.height, max_sz.height), inset_sum.height)
    else:
        outer_h = max(content_h, inset_sum.height)
    if not is_finite(outer_h):
        return None
    if inputs.run_mode == RunMode.ComputeSize:
        return LayoutOutput.from_outer_size(Sz(outer_w_opt.unwrap_or(0.0), outer_h))
    if (not outer_w_opt.s) or not inner_w_opt.s:
        return None
    var outer_w = outer_w_opt.v
    var inner_w = inner_w_opt.v
    var is_direct = store.scroll_cull_targets[target_idx].vp_slot.id == store.scroll_cull_targets[target_idx].list_slot.id
    var vp_h: Float32
    if is_direct:
        vp_h = outer_h
    else:
        var rv = store.scroll_cull_targets[target_idx].resolved_vp_h
        if not rv.s:
            return None
        vp_h = rv.v
    if (not is_finite(vp_h)) or vp_h <= 0.0:
        return None
    var list_top = Float32(0.0) if is_direct else store.scroll_cull_targets[target_idx].vp_top_inset + list_margin_top
    if not is_finite(list_top):
        return None
    var total_content_h = max(content_h, outer_h)
    var max_f32 = Float64(Float32.max_finite)
    var vp_h_f64 = Float64(vp_h)
    var scroll_y: Float32
    var tsy = store.scroll_cull_targets[target_idx].scroll_y
    if store.scroll_cull_targets[target_idx].pinned_bottom:
        scroll_y = Float32(
            _f64_clamp(Float64(list_top) + Float64(total_content_h) - vp_h_f64, 0.0, max_f32)
        )
    elif is_finite(tsy):
        scroll_y = max(tsy, 0.0)
    else:
        scroll_y = 0.0
    var ov = store.scroll_cull_targets[target_idx].overscan_viewports
    var overscan_vp = max(ov, 0.0) if is_finite(ov) else Float32(0.0)
    var overscan = Float32(_f64_clamp(vp_h_f64 * Float64(overscan_vp), vp_h_f64, max_f32))
    var mat_y0 = Float32(_f64_clamp(Float64(scroll_y) - Float64(overscan) - Float64(list_top), 0.0, max_f32))
    var mat_y1 = Float32(
        _f64_clamp(Float64(scroll_y) + vp_h_f64 + Float64(overscan) - Float64(list_top), 0.0, max_f32)
    )
    return _cull_step(
        store, target_idx, c_start, count, whole_rows, outer_w, outer_h, inner_w, inset, border, pad, gap,
        align_items, is_scroll, vp_h, list_top, scroll_y, mat_y0, mat_y1,
    )


def compute_flex(mut store: LayoutStore, slot: SlotId, inputs: LayoutInput) -> LayoutOutput:
    var idx = slot.idx()
    ref st = Pointer(to=store.styles[idx]).unsafe_origin_cast[MutAnyOrigin]()[]
    var metrics = resolve_flex_box_metrics(st, inputs)
    var clamped_style = osz_none()
    match inputs.sizing_mode:
        case SizingMode.InherentSize:
            clamped_style = osz_clamp(
                osz_add(
                    apply_aspect_ratio(resolve_size(metrics.eff_size, inputs.parent_size), metrics.aspect_ratio),
                    metrics.adj,
                ),
                metrics.min_size,
                metrics.max_size,
            )
        case SizingMode.ContentSize:
            pass
    var mm_def_w = Opt.none()
    if metrics.min_size.width.s and metrics.max_size.width.s and metrics.max_size.width.v <= metrics.min_size.width.v:
        mm_def_w = metrics.min_size.width
    var mm_def_h = Opt.none()
    if metrics.min_size.height.s and metrics.max_size.height.s and metrics.max_size.height.v <= metrics.min_size.height.v:
        mm_def_h = metrics.min_size.height
    var mm_def = OSz(mm_def_w, mm_def_h)
    var styled_known = osz_or(inputs.known_dimensions, osz_max(osz_or(mm_def, clamped_style), metrics.pb_sum))
    var is_compute = False
    match inputs.run_mode:
        case RunMode.ComputeSize:
            is_compute = True
        case _:
            pass
    if is_compute:
        var scroll_min_x = (
            (not styled_known.width.s)
            and inputs.available_space.width.is_min_content()
            and metrics.ov_x == Overflow.Scroll
        )
        var scroll_min_y = (
            (not styled_known.height.s)
            and inputs.available_space.height.is_min_content()
            and metrics.ov_y == Overflow.Scroll
        )
        if scroll_min_x or scroll_min_y:
            var sw = max(metrics.scrollbar_width, 0.0) if is_finite(metrics.scrollbar_width) else Float32(0.0)
            if scroll_min_x:
                var gutter_x = sw if metrics.ov_y == Overflow.Scroll else Float32(0.0)
                styled_known.width = Opt.of(
                    max(
                        fclamp_o(metrics.pb_sum.width + gutter_x, metrics.min_size.width, metrics.max_size.width),
                        metrics.pb_sum.width,
                    )
                )
            if scroll_min_y:
                var gutter_y = sw if metrics.ov_x == Overflow.Scroll else Float32(0.0)
                styled_known.height = Opt.of(
                    max(
                        fclamp_o(metrics.pb_sum.height + gutter_y, metrics.min_size.height, metrics.max_size.height),
                        metrics.pb_sum.height,
                    )
                )
        if styled_known.width.s and styled_known.height.s:
            return LayoutOutput.from_outer_size(Sz(styled_known.width.v, styled_known.height.v))
        match inputs.axis:
            case RequestedAxis.Horizontal:
                if styled_known.width.s:
                    return LayoutOutput.from_outer_size(Sz(styled_known.width.v, 0.0))
            case RequestedAxis.Vertical:
                if styled_known.height.s:
                    return LayoutOutput.from_outer_size(Sz(0.0, styled_known.height.v))
            case RequestedAxis.Both:
                pass
    var kd_def = BSz(
        inputs.known_dimensions_are_definite.width or (not inputs.known_dimensions.width.s),
        inputs.known_dimensions_are_definite.height or (not inputs.known_dimensions.height.s),
    )
    var eff_inputs = LayoutInput(
        styled_known,
        kd_def,
        inputs.parent_size,
        inputs.available_space,
        inputs.sizing_mode,
        inputs.axis,
        inputs.run_mode,
        inputs.vertical_margins_are_collapsible,
    )
    var is_cull_target = False
    if len(store.scroll_cull_targets) > 0:
        if inputs.run_mode == RunMode.PerformLayout and styled_known.height.s:
            for ti in range(len(store.scroll_cull_targets)):
                if store.scroll_cull_targets[ti].vp_slot.id == slot.id:
                    store.scroll_cull_targets[ti].resolved_vp_h = styled_known.height
                    store.scroll_cull_targets[ti].vp_top_inset = metrics.padding.top + metrics.border.top
        for ti in range(len(store.scroll_cull_targets)):
            if store.scroll_cull_targets[ti].list_slot.id == slot.id:
                is_cull_target = True
                var culled = try_enter_culled_column(store, slot, eff_inputs, ti, st.whole_rows_column())
                if culled:
                    return culled.take()
                break
    if is_cull_target:
        pass
    elif st.flex_direction() == FlexDirection.Column:
        var fast = try_enter_fast_col(store, slot, eff_inputs, metrics, st.whole_rows_column())
        if fast:
            return fast.take()
    elif st.flex_direction() == FlexDirection.Row:
        var fast_r = try_enter_fast_row(store, slot, eff_inputs, metrics)
        if fast_r:
            return fast_r.take()
    var c = compute_constants(st, metrics, styled_known, kd_def, inputs.available_space)
    var row = c.is_row
    var items = generate_anonymous_flex_items(store, slot, c, inputs)
    var available_space = determine_available_space(styled_known, inputs.available_space, c)

    flex_base_sizes(store, items, c, available_space)
    var lines = collect_flex_lines(c, available_space, items)
    var inner_main = main_ax(c.node_inner_size, row)
    var is_compute_only = is_compute
    var main_req: Bool
    match inputs.axis:
        case RequestedAxis.Horizontal:
            main_req = row
        case RequestedAxis.Vertical:
            main_req = c.is_column
        case RequestedAxis.Both:
            main_req = False
    if inner_main.s:
        var outer = inner_main.v + r_main_sum(c.content_box_inset, row)
        set_main(c.inner_container_size, row, inner_main.v)
        set_main(c.container_size, row, outer)
    elif try_resolve_container_main_sync(items, lines, c, available_space):
        finish_container_main_size(store, slot, c)
    else:
        step_container_main_size(store, items, lines, c, available_space)
        finish_container_main_size(store, slot, c)
    var cross_remeasured = False
    if is_compute_only and main_req and not _can_remeasure_any(items, c, cross_remeasured):
        var out_size = Sz(0.0, 0.0)
        set_main(out_size, row, main_ax(c.container_size, row))
        return LayoutOutput.from_outer_size(out_size)

    resolve_flexible_lengths(store, items, lines, c, available_space)
    var any_main_changed = hypothetical_cross_sizes(store, items, lines, c, available_space, eff_inputs, cross_remeasured)
    if (not cross_remeasured) and any_main_changed:
        cross_remeasured = True
        if not main_ax(eff_inputs.known_dimensions, row).s:
            recompute_container_main_after_remeasure(store, slot, items, lines, c, available_space)
            finish_container_main_size(store, slot, c)
        if is_compute_only and main_req and not _can_remeasure_any(items, c, cross_remeasured):
            var out_size2 = Sz(0.0, 0.0)
            set_main(out_size2, row, main_ax(c.container_size, row))
            return LayoutOutput.from_outer_size(out_size2)
        for ik in range(len(items)):
            items[ik].frozen = False
        resolve_flexible_lengths(store, items, lines, c, available_space)
        _ = hypothetical_cross_sizes(store, items, lines, c, available_space, eff_inputs, cross_remeasured)
    step_children_baselines(store, items, lines, c, available_space, eff_inputs)
    if c.is_column and is_compute_only and inputs.sizing_mode == SizingMode.ContentSize and inputs.axis == RequestedAxis.Horizontal:
        c.min_size = osz_none()
        c.max_size = osz_none()
    calculate_cross_size(items, lines, eff_inputs.known_dimensions, c)
    handle_align_content_stretch(lines, eff_inputs.known_dimensions, c)
    determine_used_cross_size(items, lines, c)
    distribute_remaining_free_space(items, lines, c)
    resolve_cross_axis_auto_margins(items, lines, c)
    var total_line_cross = determine_container_cross_size(lines, eff_inputs.known_dimensions, c)
    if is_compute_only:
        return LayoutOutput.from_outer_size(c.container_size)
    align_flex_lines_per_align_content(lines, c, total_line_cross)

    # ---- final layout pass
    var dir = c.dir
    var is_rtl = c.layout_direction.is_rtl()
    var is_rtl_col = is_rtl and c.is_column
    var is_rtl_row = is_rtl and c.is_row
    var dir_rev = dir.is_reverse()
    var total_offset_cross: Float32
    if c.is_column and is_rtl:
        total_offset_cross = c.container_size.width - r_cross_end(c.content_box_inset, row)
    else:
        total_offset_cross = r_cross_start(c.content_box_inset, row)
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var item_oofs = List[List[OofCandidate]]()  # allocated lazily on the first nested candidate
    var line_count = len(lines)
    for line_step in range(line_count):
        var li = (line_count - 1 - line_step) if c.is_wrap_reverse else line_step
        ref line = lines[li]
        var len_ = line.end - line.start
        var total_offset_main: Float32
        if is_rtl_row:
            total_offset_main = c.container_size.width - r_main_end(c.content_box_inset, row)
        else:
            total_offset_main = r_main_start(c.content_box_inset, row)
        if is_rtl_col:
            total_offset_cross -= line.offset_cross + line.cross_size
        for item_k in range(len_):
            var item_idx = (line.end - 1 - item_k) if dir_rev else (line.start + item_k)
            ref it = items[item_idx]
            var kdef = item_known_dimension_definiteness(c, it)
            var inp = LayoutInput(
                OSz(Opt.of(it.target.width), Opt.of(it.target.height)),
                kdef,
                c.node_inner_size,
                ASz(
                    AvailableSpace.definite(max(c.container_size.width - (it.margin.left + it.margin.right), 0.0)),
                    AvailableSpace.definite(max(c.container_size.height - (it.margin.top + it.margin.bottom), 0.0)),
                ),
                SizingMode.ContentSize,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](False, False),
            )
            var lo = eval_child(store, it.slot, inp, c.whole_col)
            var size = lo.size
            var eff_line_cross = Float32(0.0) if is_rtl_col else line.offset_cross
            var rel_main = main_ax(it.rel, row)
            var rel_cross = cross_ax(it.rel, row)
            var off_m: Float32
            if is_rtl_row:
                off_m = total_offset_main - it.offset_main - r_main_end(it.margin, row) - rel_main - size.width
            else:
                off_m = total_offset_main + it.offset_main + r_main_start(it.margin, row) + rel_main
            var off_c = (
                total_offset_cross + it.offset_cross + eff_line_cross + r_cross_start(it.margin, row) + rel_cross
            )
            var baseline: Float32
            if c.is_row:
                var bc = total_offset_cross + it.offset_cross + eff_line_cross + r_cross_start(it.margin, row)
                var b = lo.first_baseline.unwrap_or(size.height)
                baseline = bc + (max(min(b, size.height), 0.0) if it.ov_y.is_scroll_container() else b)
            else:
                baseline = (
                    total_offset_main + it.offset_main + r_main_start(it.margin, row) + lo.first_baseline.unwrap_or(size.height)
                )
            var loc_x = off_m if row else off_c
            var loc_y = off_c if row else off_m
            set_box_layout(store, it.slot.idx(), loc_x, loc_y, size, it.padding, it.border)
            items[item_idx].baseline = baseline
            if len(lo.oof_candidates) > 0:
                if len(item_oofs) == 0:
                    item_oofs.reserve(len(items))
                    for _ in range(len(items)):
                        item_oofs.append(List[OofCandidate]())
                var nested = lo.oof_candidates.copy()
                for n in range(len(nested)):
                    nested[n].translate(loc_x, loc_y)
                item_oofs[item_idx] = nested^
            var cloc_x: Float32
            if is_rtl:
                cloc_x = c.container_size.width - (loc_x + size.width) - c.border.right
            else:
                cloc_x = loc_x - c.border.left
            overflow_rect = rc_union(
                overflow_rect,
                compute_scrollable_overflow_contribution(
                    Point[Float32](cloc_x, loc_y - c.border.top),
                    size, lo.scrollable_overflow_rect, it.ov_x, it.ov_y,
                    store.styles[it.slot.idx()].contain(), c.is_scroll_container,
                ),
            )
            var advance = it.offset_main + r_main_sum(it.margin, row) + main_ax(size, row)
            if is_rtl_row:
                total_offset_main -= advance
            else:
                total_offset_main += advance
        if not is_rtl_col:
            total_offset_cross += line.offset_cross + line.cross_size

    # ---- finish
    var first_baseline = Opt.none()
    if len(lines) > 0 and len(items) > 0:
        var fl = lines[len(lines) - 1] if c.is_wrap_reverse else lines[0]
        if fl.end > fl.start:
            if c.is_column:
                first_baseline = Opt.of(items[fl.end - 1].baseline if dir.is_reverse() else items[fl.start].baseline)
            else:
                var picked = fl.start
                for k in range(fl.start, fl.end):
                    if items[k].participates_in_baseline(row):
                        picked = k
                        break
                first_baseline = Opt.of(items[picked].baseline)
    # hidden children: clear their subtree boxes
    var cstart = Int(store.child_start[idx])
    for order in range(Int(store.child_len[idx])):
        var child = SlotId(store.curr_children[cstart + order])
        if store.styles[child.idx()].display() == Display.None_:
            clear_hidden_subtree(store, child)
    if c.is_scroll_container:
        if is_rtl:
            overflow_rect.right += c.content_box_inset.left - c.border.left - c.gutter_x
        else:
            overflow_rect.right += c.content_box_inset.right - c.border.right - c.gutter_x
        overflow_rect.bottom += c.content_box_inset.bottom - c.border.bottom - c.gutter_y
    var dom_to_item = List[Int]()
    if len(item_oofs) > 0:
        dom_to_item.reserve(Int(store.child_len[idx]))
        for _ in range(Int(store.child_len[idx])):
            dom_to_item.append(-1)
        for k in range(len(items)):
            dom_to_item[items[k].order] = k
    var out = LayoutOutput.from_sizes_and_baselines(c.container_size, overflow_rect, first_baseline)
    out.oof_candidates = collect_flex_oof_candidates(store, slot, c, dom_to_item, item_oofs)
    var abs_l = c.border.left + (c.gutter_x if is_rtl else Float32(0.0))
    var abs_r = c.border.right + (Float32(0.0) if is_rtl else c.gutter_x)
    var abs_b = c.border.bottom + c.gutter_y
    out.has_pos_area = True
    out.pos_area_size = Sz(c.container_size.width - (abs_l + abs_r), c.container_size.height - (c.border.top + abs_b))
    out.pos_area_x = abs_l
    out.pos_area_y = c.border.top
    return out^


# ------------------------------------------------------------------------- grid
def _grid_axis_sum(r: Rc, inl: Bool) -> Float32:
    return r.left + r.right if inl else r.top + r.bottom


def _osz_unwrap_or(a: OSz, b: Sz) -> Sz:
    return Sz(a.width.unwrap_or(b.width), a.height.unwrap_or(b.height))


def _sz_clamp(a: Sz, mn: OSz, mx: OSz) -> Sz:
    return Sz(fclamp_o(a.width, mn.width, mx.width), fclamp_o(a.height, mn.height, mx.height))


def _rc_fz(r: Rc) -> Rc:
    return Rc(fz(r.left), fz(r.right), fz(r.top), fz(r.bottom))


def _opt_fz(o: Opt) -> Opt:
    if o.s:
        return Opt.of(fz(o.v))
    return o


def _resolve_outer_axis(known: Opt, track_sum0: Float32, inset0: Float32, min_size: Opt, max_size: Opt) -> Float32:
    var inset = fz(inset0)
    var track_sum = fz(track_sum0)
    var content = track_sum + inset
    var fallback = content if is_finite(content) else inset
    var base = known.v if (known.s and is_finite(known.v)) else fallback
    var mn = fopt(min_size)
    var mx = fopt(max_size)
    if mx.s and mn.s:
        mx = Opt.of(max(mx.v, mn.v))
    return max(fclamp_o(base, mn, mx), inset)


def _item_known_dims(item: GridItemState, area0: OSz) -> OSz:
    var area = osz_finite(area0)
    var m = finite_rect(resolve_rect_or_zero(item.margin, area.width))
    var margins = Sz(fz(m.left + m.right), fz(m.top + m.bottom))
    var pad = finite_rect(resolve_rect_or_zero(item.padding, area.width))
    var border = finite_rect(resolve_rect_or_zero(item.border, area.width))
    var pbs = rc_sum_axes(finite_rect(rc_add(pad, border)))
    var pb = Sz(fz(pbs.width), fz(pbs.height))
    var adj = pb if item.box_sizing == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var inherent = osz_finite(osz_add(resolve_size(item.size, area), adj))
    var min_sz = osz_maxo(
        osz_or(osz_finite(osz_add(resolve_size(item.min_size, area), adj)), OSz(Opt.of(pb.width), Opt.of(pb.height))),
        OSz(Opt.of(pb.width), Opt.of(pb.height)),
    )
    var max_sz = osz_finite(osz_add(resolve_size(item.max_size, area), adj))
    var avail = osz_max(osz_sub(area, margins), Sz(0.0, 0.0))
    var js = item.justify_self.keyword
    var asf = item.align_self.keyword
    var stretch_j = js == AlignItemsKeyword.Stretch or js == AlignItemsKeyword.Normal
    var stretch_a = asf == AlignItemsKeyword.Stretch or asf == AlignItemsKeyword.Normal
    var w = inherent.width
    if (not w.s) and (not item.margin.left.is_auto()) and (not item.margin.right.is_auto()) and stretch_j:
        w = avail.width
    var h = inherent.height
    if (not h.s) and (not item.margin.top.is_auto()) and (not item.margin.bottom.is_auto()) and stretch_a:
        h = avail.height
    return osz_clamp(osz_finite(OSz(w, h)), min_sz, max_sz)


def _record_measured(
    mut items: List[GridItemState], idx: Int, inl: Bool, kind: Int, raw_size: Float32, margins: Float32, clamp: Opt
) -> Float32:
    var raw = fz(raw_size)
    if clamp.s:
        raw = min(raw, clamp.v)
    var m = fz(margins)
    var sum = raw + m
    var v = sum if is_finite(sum) else raw
    if kind == 0:
        osz_set(items[idx].minimum_cache, inl, Opt.of(v))
    elif kind == 1:
        osz_set(items[idx].min_content_cache, inl, Opt.of(v))
    else:
        osz_set(items[idx].max_content_cache, inl, Opt.of(v))
    return v


def _finite_add(base: Float32, extra: Float32) -> Float32:
    var s = base + extra
    return s if is_finite(s) else base


def _ensure_measured(
    mut store: LayoutStore,
    mut items: List[GridItemState],
    idx: Int,
    inl: Bool,
    kind: Int,
    other_size: Opt,
    area0: OSz,
    auto_min_is_content: Bool,
    fixed_track_limit: Opt,
) -> Float32:
    """kind: 0 Minimum, 1 MinContent, 2 MaxContent."""
    items[idx].invalidate_axis_cache(inl, other_size)
    var cached: Opt
    if kind == 0:
        cached = osz_get(items[idx].minimum_cache, inl)
    elif kind == 1:
        cached = osz_get(items[idx].min_content_cache, inl)
    else:
        cached = osz_get(items[idx].max_content_cache, inl)
    if cached.s:
        return cached.v
    var item = items[idx]
    var area = osz_finite(area0)
    var margin = finite_rect(resolve_rect_or_zero(item.margin, area.width))
    var margins = fz(_grid_axis_sum(margin, inl))
    var pad = finite_rect(resolve_rect_or_zero(item.padding, area.width))
    var border = finite_rect(resolve_rect_or_zero(item.border, area.width))
    var pbs = rc_sum_axes(finite_rect(rc_add(pad, border)))
    var pb = Sz(fz(pbs.width), fz(pbs.height))
    var pb_axis = pb.width if inl else pb.height
    var adj_size = pb if item.box_sizing == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var adj = adj_size.width if inl else adj_size.height
    var min_style = fopt(len_get(item.min_size, inl).resolve_to_option(osz_get(area, inl)).addf(adj))
    var max_style = fopt(len_get(item.max_size, inl).resolve_to_option(osz_get(area, inl)).addf(adj))
    var pref_all = osz_finite(
        osz_add(apply_aspect_ratio(osz_finite(resolve_size(item.size, area)), item.aspect_ratio), adj_size)
    )
    var pref_style = osz_get(pref_all, inl)
    if pref_style.s:
        var clamped = _finite_add(max(fclamp_o(pref_style.v, min_style, max_style), pb_axis), margins)
        if kind == 0:
            osz_set(items[idx].minimum_cache, inl, Opt.of(clamped))
        elif kind == 1:
            osz_set(items[idx].min_content_cache, inl, Opt.of(clamped))
        else:
            osz_set(items[idx].max_content_cache, inl, Opt.of(clamped))
        return clamped
    var size_dim = len_get(item.size, inl)
    var size_behaves_as_auto = (not size_dim.is_sizing_keyword()) or size_dim.is_stretch()
    if kind == 0 and size_behaves_as_auto:
        if min_style.s:
            var v = _finite_add(max(min_style.v, pb_axis), margins)
            osz_set(items[idx].minimum_cache, inl, Opt.of(v))
            return v
        var is_scroll = item.overflow_on(inl).is_scroll_container()
        if is_scroll or not auto_min_is_content:
            var v = _finite_add(pb_axis, margins)
            osz_set(items[idx].minimum_cache, inl, Opt.of(v))
            return v
    var known = _item_known_dims(item, area)
    osz_set(known, inl, Opt.none())
    var probe_avail = AvailableSpace.min_content() if kind != 2 else AvailableSpace.max_content()
    var other_avail = AvailableSpace.max_content()
    var osv = fopt(other_size)
    if osv.s:
        var om = fz(_grid_axis_sum(margin, not inl))
        other_avail = AvailableSpace.definite(max(_finite_add(osv.v, -om), 0.0))
    var avail = ASz(probe_avail, other_avail) if inl else ASz(other_avail, probe_avail)
    var inp = LayoutInput(
        known,
        BSz(known.width.s, known.height.s),
        area,
        avail,
        SizingMode.InherentSize,
        RequestedAxis.Horizontal if inl else RequestedAxis.Vertical,
        RunMode.ComputeSize,
        Line[Bool](False, False),
    )
    var clamp = Opt.none()
    if kind == 0 and size_behaves_as_auto and fixed_track_limit.s:
        clamp = Opt.of(max(fixed_track_limit.v, pb_axis))
    var out = compute_child_layout(store, item.slot, inp)
    var raw = out.size.width if inl else out.size.height
    return _record_measured(items, idx, inl, kind, raw, margins, clamp)


def _span_other_size(tracks: List[GridTrackState], s: Int, e: Int, use_base: Bool, parent: Opt) -> Opt:
    if s >= e:
        return Opt.of(0.0)
    var sum = Float32(0.0)
    for i in range(2 * s + 1, 2 * e):
        ref t = tracks[i]
        if t.is_collapsed:
            continue
        if t.is_gutter or use_base:
            sum += t.base_size
        else:
            var v = fopt(definite_value(t.max, parent))
            if not v.s:
                return Opt.none()
            sum += max(v.v, 0.0)
    if is_finite(sum):
        return Opt.of(sum)
    return Opt.none()


def _next_intrinsic_stage(
    tracks: List[GridTrackState], items: List[GridItemState], inl: Bool, after_span: Int
) -> Tuple[Int, Int, Bool]:
    """Returns (kind, span, flex_phase): kind 0 = Intrinsic, 1 = MeasureFlex."""
    var has_flex = False
    for i in range(len(tracks)):
        if (not tracks[i].is_collapsed) and (not tracks[i].is_gutter) and tracks[i].is_flexible():
            has_flex = True
    var best = -1
    var any_flex = False
    for k in range(len(items)):
        var cr = items[k].cell_range(inl)
        if has_flex and item_spans_flex(tracks, cr[0], cr[1]):
            any_flex = True
        else:
            var s = items[k].span_on(inl)
            if s > after_span and (best < 0 or s < best):
                best = s
    if best >= 0:
        return (0, best, False)
    if any_flex:
        return (0, 0, True)
    return (1, 0, False)


def _size_tracks(
    mut store: LayoutStore,
    mut items: List[GridItemState],
    mut tracks: List[GridTrackState],
    other_tracks: List[GridTrackState],
    inl: Bool,
    inner_size: OSz,
    avail_space: ASz,
    use_other_base: Bool,
    has_fit: Bool,
    fit_lo: Int,
    fit_hi: Int,
    axis_min_size: Opt,
    axis_max_size: Opt,
    content_align: AlignContent,
):
    """CSS Grid §11 track sizing for one axis (`step_size_tracks`)."""
    var axis_inner = inner_size.width if inl else inner_size.height
    var axis_avail = avail_space.width if inl else avail_space.height
    var expand_avail = expansion_available_space(inl, axis_inner, axis_avail)
    var other_inner = inner_size.height if inl else inner_size.width

    # --- Init
    for i in range(len(tracks)):
        if tracks[i].is_collapsed:
            tracks[i].base_size = 0.0
            tracks[i].growth_limit = 0.0
            continue
        if tracks[i].is_gutter:
            var g = definite_finite(tracks[i].min, axis_inner).unwrap_or(0.0)
            tracks[i].base_size = g
            tracks[i].growth_limit = g
            continue
        tracks[i].base_size = definite_finite(tracks[i].min, axis_inner).unwrap_or(0.0)
        var gl = definite_finite(tracks[i].max, axis_inner)
        if gl.s:
            tracks[i].growth_limit = max(gl.v, tracks[i].base_size)
        else:
            tracks[i].growth_limit = INF
        tracks[i].planned_increase = 0.0
        tracks[i].incurred_increase = 0.0
        tracks[i].infinitely_growable = False
    var has_intrinsic = False
    for i in range(len(tracks)):
        ref t = tracks[i]
        if (not t.is_collapsed) and (not t.is_gutter):
            if t.has_intrinsic() or ((not axis_inner.s) and (t.min.uses_percentage() or t.max.uses_percentage())):
                has_intrinsic = True
    var stage = (1, 0, False)
    if has_intrinsic:
        stage = _next_intrinsic_stage(tracks, items, inl, 0)

    # --- Intrinsic
    while stage[0] == 0:
        var span = stage[1]
        var flex_phase = stage[2]
        var max_substep = 2 if flex_phase else 4
        for substep in range(max_substep + 1):
            var kind = 0 if substep == 0 else (1 if (substep == 1 or substep == 3) else 2)
            var updates_max = substep >= 3
            for cur in range(len(items)):
                var cr = items[cur].cell_range(inl)
                var c0 = cr[0]
                var c1 = cr[1]
                var orr = items[cur].cell_range(not inl)
                var item_span = items[cur].span_on(inl)
                var item_is_scroll = items[cur].overflow_on(inl).is_scroll_container()
                if (not flex_phase) and item_span != span:
                    continue
                if item_spans_flex(tracks, c0, c1) != flex_phase:
                    continue
                var other_sz = _span_other_size(other_tracks, orr[0], orr[1], use_other_base, other_inner)
                var spans_auto_min = False
                var any_affected = False
                for c in range(c0, c1):
                    ref t = tracks[2 * c + 1]
                    if (not t.is_collapsed) and (not t.is_gutter):
                        if min_behaves_as_auto(t.min, axis_inner):
                            spans_auto_min = True
                        if track_affected(t, substep, axis_inner, flex_phase):
                            any_affected = True
                var fixed_limit = Opt.none()
                var full_limit = Opt.none()
                if any_affected and substep == 0:
                    fixed_limit = spanned_track_limit(tracks, c0, c1, axis_inner, False)
                    full_limit = spanned_track_limit(tracks, c0, c1, axis_inner, True)
                if not any_affected:
                    continue
                var auto_min_is_content = spans_auto_min and (item_span == 1 or not flex_phase)
                var area = osz_from_axes(inl, Opt.none(), other_sz)
                var contrib: Float32
                if substep == 0:
                    var min_c = _ensure_measured(
                        store, items, cur, inl, 0, other_sz, area, auto_min_is_content, fixed_limit
                    )
                    if (axis_avail.is_min_content() or axis_avail.is_max_content()) and not item_is_scroll:
                        var mc = _ensure_measured(store, items, cur, inl, 1, other_sz, area, False, Opt.none())
                        var limited_mc = mc
                        if full_limit.s:
                            limited_mc = min(mc, full_limit.v)
                        limited_mc = max(limited_mc, min_c)
                        if flex_phase:
                            var inflex_sum = Float32(0.0)
                            var flex_sum = Float32(0.0)
                            for i in range(2 * c0 + 1, 2 * c1):
                                ref t = tracks[i]
                                if t.is_collapsed:
                                    continue
                                if t.is_gutter or not t.is_flexible():
                                    inflex_sum += t.base_size
                                else:
                                    flex_sum += finite_flex(t)
                            contrib = max(min_c, inflex_sum + max(limited_mc - inflex_sum, 0.0) * min(flex_sum, 1.0))
                        else:
                            contrib = limited_mc
                    else:
                        contrib = min_c
                else:
                    contrib = _ensure_measured(store, items, cur, inl, kind, other_sz, area, False, Opt.none())
                var current = Float32(0.0)
                var eligible = 0
                for i in range(2 * c0 + 1, 2 * c1):
                    ref t = tracks[i]
                    if t.is_collapsed:
                        continue
                    if t.is_gutter:
                        current += t.base_size
                    else:
                        current += t.growth_limit if (updates_max and is_finite(t.growth_limit)) else t.base_size
                        if track_affected(t, substep, axis_inner, flex_phase):
                            eligible += 1
                var extra = max(contrib - current, 0.0) if is_finite(contrib) else Float32(0.0)
                if extra > 0.0 and eligible > 0:
                    distribute_extra(
                        tracks, c0, c1, substep, extra, updates_max, axis_inner, flex_phase, item_is_scroll
                    )
            # commit planned increases for this (phase, span, substep)
            for i in range(len(tracks)):
                if updates_max:
                    if tracks[i].planned_increase > 0.0:
                        if not is_finite(tracks[i].growth_limit):
                            tracks[i].growth_limit = tracks[i].base_size + tracks[i].planned_increase
                            tracks[i].infinitely_growable = substep == 3
                        else:
                            tracks[i].growth_limit += tracks[i].planned_increase
                            if substep != 3:
                                tracks[i].infinitely_growable = False
                        tracks[i].planned_increase = 0.0
                    elif substep == 4:
                        tracks[i].infinitely_growable = False
                elif tracks[i].planned_increase > 0.0:
                    tracks[i].base_size += tracks[i].planned_increase
                    if tracks[i].growth_limit < tracks[i].base_size:
                        tracks[i].growth_limit = tracks[i].base_size
                    tracks[i].planned_increase = 0.0
        if not flex_phase:
            stage = _next_intrinsic_stage(tracks, items, inl, span)
        else:
            stage = (1, 0, False)

    # --- MeasureFlex
    var need_flex = False
    if expand_avail.is_max_content():
        for i in range(len(tracks)):
            if (not tracks[i].is_gutter) and (not tracks[i].is_collapsed) and tracks[i].is_flexible():
                need_flex = True
    if need_flex:
        for cur in range(len(items)):
            var cr = items[cur].cell_range(inl)
            var orr = items[cur].cell_range(not inl)
            var spans_flex = item_spans_flex(tracks, cr[0], cr[1])
            var other_sz = _span_other_size(other_tracks, orr[0], orr[1], use_other_base, other_inner)
            if spans_flex:
                var area = osz_from_axes(inl, Opt.none(), other_sz)
                _ = _ensure_measured(store, items, cur, inl, 2, other_sz, area, False, Opt.none())

    # --- Finalize
    if has_fit:
        collapse_empty_auto_fit(tracks, items, inl, fit_lo, fit_hi)
    for i in range(len(tracks)):
        if (
            (not tracks[i].is_gutter)
            and (not tracks[i].is_collapsed)
            and (not is_finite(tracks[i].growth_limit))
            and (not tracks[i].is_flexible())
        ):
            tracks[i].growth_limit = tracks[i].base_size
    maximize_tracks(tracks, axis_avail)
    expand_flexible_tracks(tracks, items, inl, expand_avail, axis_min_size, axis_max_size)
    stretch_auto_tracks(tracks, axis_min_size, expand_avail, content_align)


def _item_grid_area(cols: List[GridTrackState], rows: List[GridTrackState], item: GridItemState) -> Rc:
    var cs = 2 * item.col_start + 1
    var ce = 2 * max(item.col_end - 1, 0) + 1
    var rs = 2 * item.row_start + 1
    var re = 2 * max(item.row_end - 1, 0) + 1
    var left = cols[cs].offset if cs < len(cols) else Float32(0.0)
    var right = (cols[ce].offset + cols[ce].base_size) if ce < len(cols) else left
    var top = rows[rs].offset if rs < len(rows) else Float32(0.0)
    var bottom = (rows[re].offset + rows[re].base_size) if re < len(rows) else top
    return Rc(left, right, top, bottom)


@fieldwise_init
struct PreparedPlacement(Copyable, ImplicitlyCopyable):
    var area: Rc
    var known: OSz
    var min_size: OSz
    var max_size: OSz
    var padding: Rc
    var border: Rc
    var margin: Rect[Opt]
    var align_h: AlignItems
    var align_v: AlignItems
    var input: LayoutInput


def _prepare_item_placement(item: GridItemState, area: Rc) -> PreparedPlacement:
    var area_size = Sz(max(area.right - area.left, 0.0), max(area.bottom - area.top, 0.0))
    var aw = Opt.of(area_size.width)
    var padding = finite_rect(resolve_rect_or_zero(item.padding, aw))
    var border = finite_rect(resolve_rect_or_zero(item.border, aw))
    var pbs = rc_sum_axes(rc_add(padding, border))
    var pb = Sz(fz(pbs.width), fz(pbs.height))
    var adj = pb if item.box_sizing == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var asz = OSz(Opt.of(area_size.width), Opt.of(area_size.height))
    var inherent = osz_finite(osz_add(resolve_size(item.size, asz), adj))
    var pbo = OSz(Opt.of(pb.width), Opt.of(pb.height))
    var min_size = osz_maxo(osz_or(osz_finite(osz_add(resolve_size(item.min_size, asz), adj)), pbo), pbo)
    var max_size = osz_finite(osz_add(resolve_size(item.max_size, asz), adj))
    var align_h = item.justify_self
    if align_h.keyword == AlignItemsKeyword.Normal:
        align_h = AlignItems.new(AlignItemsKeyword.Start) if inherent.width.s else AlignItems.new(AlignItemsKeyword.Stretch)
    var align_v = item.align_self
    if align_v.keyword == AlignItemsKeyword.Normal:
        align_v = AlignItems.new(AlignItemsKeyword.Start) if inherent.height.s else AlignItems.new(AlignItemsKeyword.Stretch)
    var margin = Rect[Opt](
        _opt_fz(item.margin.left.resolve_to_option(aw)),
        _opt_fz(item.margin.right.resolve_to_option(aw)),
        _opt_fz(item.margin.top.resolve_to_option(aw)),
        _opt_fz(item.margin.bottom.resolve_to_option(aw)),
    )
    var area_minus_m = Sz(
        max(fz(fsub_o(fsub_o(area_size.width, margin.left), margin.right)), 0.0),
        max(fz(fsub_o(fsub_o(area_size.height, margin.top), margin.bottom)), 0.0),
    )
    var width = inherent.width
    if (not width.s) and margin.left.s and margin.right.s and align_h.keyword == AlignItemsKeyword.Stretch:
        width = Opt.of(area_minus_m.width)
    var height = inherent.height
    if (not height.s) and margin.top.s and margin.bottom.s and align_v.keyword == AlignItemsKeyword.Stretch:
        height = Opt.of(area_minus_m.height)
    var known = osz_clamp(osz_finite(apply_aspect_ratio(OSz(width, height), item.aspect_ratio)), min_size, max_size)
    var input = LayoutInput(
        known,
        BSz(True, True),
        asz,
        ASz(AvailableSpace.definite(area_minus_m.width), AvailableSpace.definite(area_minus_m.height)),
        SizingMode.InherentSize,
        RequestedAxis.Both,
        RunMode.PerformLayout,
        Line[Bool](False, False),
    )
    return PreparedPlacement(area, known, min_size, max_size, padding, border, margin, align_h, align_v, input)


@fieldwise_init
struct AxisPlaced(Copyable, ImplicitlyCopyable):
    var with_rel: Float32
    var no_rel: Float32
    var m_start: Float32
    var m_end: Float32


def _align_item_axis(
    area_start: Float32,
    area_end: Float32,
    align: AlignItems,
    resolved_size: Float32,
    position: Position,
    inset_start: Opt,
    inset_end: Opt,
    margin_start: Opt,
    margin_end: Opt,
    baseline_shift: Float32,
) -> AxisPlaced:
    var ms0 = _opt_fz(margin_start)
    var me0 = _opt_fz(margin_end)
    var ist = _opt_fz(inset_start)
    var ien = _opt_fz(inset_end)
    var non_auto = fz(ms0.unwrap_or(0.0) + me0.unwrap_or(0.0))
    var area_len = max(area_end - area_start, 0.0)
    var free = max(fz(area_len - resolved_size - non_auto), 0.0)
    var auto_cnt = (1 if not ms0.s else 0) + (1 if not me0.s else 0)
    var auto_sz = free / Float32(auto_cnt) if auto_cnt > 0 else Float32(0.0)
    var rm_start = ms0.unwrap_or(auto_sz)
    var rm_end = me0.unwrap_or(auto_sz)
    var kw = resolve_self_alignment_safety(align, resolved_size + non_auto > area_len)
    var offset: Float32
    match kw:
        case AlignItemsKeyword.Baseline:
            offset = rm_start + baseline_shift
        case AlignItemsKeyword.Start | AlignItemsKeyword.FlexStart | AlignItemsKeyword.Stretch:
            offset = rm_start
        case AlignItemsKeyword.End | AlignItemsKeyword.FlexEnd:
            offset = area_len - resolved_size - rm_end
        case AlignItemsKeyword.Center:
            offset = (area_len - resolved_size + rm_start - rm_end) * 0.5
        case _:
            offset = rm_start
    var no_rel = area_start + offset
    var with_rel = no_rel
    if position == Position.Relative:
        var rel = ist
        if not rel.s and ien.s:
            rel = Opt.of(-ien.v)
        with_rel = no_rel + rel.unwrap_or(0.0)
    return AxisPlaced(with_rel, no_rel, rm_start, rm_end)


def _grid_child_baseline(first: Opt, height0: Float32, overflow_y: Overflow) -> Float32:
    var height = fz(height0)
    var f = fopt(first)
    if overflow_y.is_scroll_container():
        return max(min(f.unwrap_or(height), height), 0.0)
    return f.unwrap_or(height)


# ------------------------------------------------------------------ uniform grid (port of grid/uniform.rs)
# `try_enter_uniform_grid` keeps the `UniformGridCache` of the store and re-lays out only the dirty ordinals of a
# cached container (the upstream incremental path). The journaled store methods record every cache write.
def _fixed_length(t: GridTrack) -> Opt:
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


def _uniform_inspect_tracks(tracks: List[GridTrack]) -> Int:
    """Returns -1 = bail, 0 = empty, 1 = all share one fixed length (the length is `tracks[0].min_val`)."""
    if len(tracks) == 0:
        return 0
    var first = _fixed_length(tracks[0])
    if not first.s:
        return -1
    for i in range(1, len(tracks)):
        var f = _fixed_length(tracks[i])
        if not (f.s and f.v == first.v):
            return -1
    return 1


def _uniform_inspect_axis(has_def: Bool, def_: TrackDef) -> Int:
    """-1 = bail, 0 = absent/empty, 1 = uniform explicit tracks."""
    if not has_def:
        return 0
    match def_:
        case TrackDef.Explicit(tracks):
            return _uniform_inspect_tracks(tracks)
        case TrackDef.AutoRepeat(_):
            return -1


def _uniform_axis_values(def_: TrackDef) -> Tuple[Int, Float32]:
    match def_:
        case TrackDef.Explicit(tracks):
            return (len(tracks), tracks[0].min_val)
        case TrackDef.AutoRepeat(_):
            return (0, Float32(0.0))


def _is_uniform_grid_child(cs: LayoutStyle) -> Bool:
    var pos = cs.position()
    return (
        cs.display() != Display.None_
        and (not pos.is_out_of_flow())
        and (pos == Position.Static or pos == Position.Relative)
        and cs.order() == 0
        and (not cs.aspect_ratio().s)
        and cs.grid_row.start.kind == GridPlacementKind.Auto
        and cs.grid_row.end.kind == GridPlacementKind.Auto
        and cs.grid_column.start.kind == GridPlacementKind.Auto
        and cs.grid_column.end.kind == GridPlacementKind.Auto
    )


def _is_valid_uniform_child(cs: LayoutStyle) -> Bool:
    if not _is_uniform_grid_child(cs):
        return False
    var a = cs.align_self()
    return not (a.s and a.v.keyword == AlignItemsKeyword.Baseline)


@fieldwise_init
struct _UniformHeader(Copyable, ImplicitlyCopyable):
    var cols: Int
    var rows: Int
    var col_w: Float32
    var row_h: Float32
    var gap_w: Float32
    var gap_h: Float32
    var tracks_w: Float32
    var tracks_h: Float32
    var pad: Rc
    var border: Rc
    var inset: Rc
    var inset_sum: Sz
    var outer_w: Float32
    var outer_h: Float32
    var flow: GridAutoFlow


def _resolve_uniform_header(st: LayoutStyle, inputs: LayoutInput, count: Int) -> Optional[_UniformHeader]:
    if not (
        st.display() == Display.Grid
        and st.direction() == Direction.Ltr
        and st.box_sizing() == BoxSizing.BorderBox
        and (not st.aspect_ratio().s)
        and st.scrollbar_width() == 0.0
        and (not st.grid_auto_flow().is_dense())
    ):
        return None
    if st.grid.is_empty():
        return None
    var flow = st.grid_auto_flow()
    var pad = _rc_fz(resolve_rect_or_zero(st.padding(), inputs.parent_size.width))
    var border = _rc_fz(resolve_rect_or_zero(st.border(), inputs.parent_size.width))
    var inset = _rc_fz(rc_add(pad, border))
    var ins_s = rc_sum_axes(inset)
    var inset_sum = Sz(fz(ins_s.width), fz(ins_s.height))
    var known = inputs.known_dimensions
    var inner_w = Opt.none()
    if known.width.s:
        inner_w = Opt.of(max(known.width.v - inset_sum.width, 0.0))
    var inner_h = Opt.none()
    if known.height.s:
        inner_h = Opt.of(max(known.height.v - inset_sum.height, 0.0))
    var gap_w_raw = st.gap().width
    var gap_h_raw = st.gap().height
    if (gap_w_raw.is_percent() and not inner_w.s) or (gap_h_raw.is_percent() and not inner_h.s):
        return None
    var gap_w = max(gap_w_raw.resolve_or_zero(inner_w), 0.0)
    var gap_h = max(gap_h_raw.resolve_or_zero(inner_h), 0.0)
    var auto_c = _uniform_inspect_tracks(st.grid.auto_cols)
    var auto_r = _uniform_inspect_tracks(st.grid.auto_rows)
    if auto_c < 0 or auto_r < 0:
        return None
    var auto_c_len = st.grid.auto_cols[0].min_val if auto_c == 1 else Float32(0.0)
    var auto_r_len = st.grid.auto_rows[0].min_val if auto_r == 1 else Float32(0.0)
    var cols: Int
    var col_w: Float32
    var rows: Int
    var row_h: Float32
    if flow.is_row():
        var ax = _uniform_inspect_axis(st.grid.has_cols, st.grid.cols)
        if ax != 1:
            return None
        var cv = _uniform_axis_values(st.grid.cols)
        cols = min(cv[0], MAX_GRID_TRACKS)
        col_w = cv[1]
        var needed_r = (count + cols - 1) // cols
        var axr = _uniform_inspect_axis(st.grid.has_rows, st.grid.rows)
        if axr < 0:
            return None
        if axr == 1:
            var rv = _uniform_axis_values(st.grid.rows)
            var r = min(rv[0], MAX_GRID_TRACKS)
            if r >= needed_r:
                rows = r
                row_h = rv[1]
            elif auto_r == 1 and auto_r_len == rv[1]:
                rows = needed_r
                row_h = rv[1]
            else:
                return None
        else:
            if auto_r != 1:
                return None
            rows = needed_r
            row_h = auto_r_len
    else:
        var axr0 = _uniform_inspect_axis(st.grid.has_rows, st.grid.rows)
        if axr0 != 1:
            return None
        var rv0 = _uniform_axis_values(st.grid.rows)
        rows = min(rv0[0], MAX_GRID_TRACKS)
        row_h = rv0[1]
        var needed_c = (count + rows - 1) // rows
        var axc = _uniform_inspect_axis(st.grid.has_cols, st.grid.cols)
        if axc < 0:
            return None
        if axc == 1:
            var cv0 = _uniform_axis_values(st.grid.cols)
            var c = min(cv0[0], MAX_GRID_TRACKS)
            if c >= needed_c:
                cols = c
                col_w = cv0[1]
            elif auto_c == 1 and auto_c_len == cv0[1]:
                cols = needed_c
                col_w = cv0[1]
            else:
                return None
        else:
            if auto_c != 1:
                return None
            cols = needed_c
            col_w = auto_c_len
    var tracks_w = Float32(cols) * col_w + sum_axis_gaps(gap_w, cols)
    var tracks_h = Float32(rows) * row_h + sum_axis_gaps(gap_h, rows)
    var min_sz = resolve_size(st.min_size(), inputs.parent_size)
    var max_sz = resolve_size(st.max_size(), inputs.parent_size)
    var outer_w = _resolve_outer_axis(known.width, tracks_w, inset_sum.width, min_sz.width, max_sz.width)
    var outer_h = _resolve_outer_axis(known.height, tracks_h, inset_sum.height, min_sz.height, max_sz.height)
    return _UniformHeader(
        cols, rows, col_w, row_h, gap_w, gap_h, tracks_w, tracks_h, pad, border, inset, inset_sum, outer_w, outer_h, flow
    )


def _is_uniform_align(a: AlignContent) -> Bool:
    var k = a.keyword
    return not (
        k == AlignContentKeyword.SpaceBetween
        or k == AlignContentKeyword.SpaceAround
        or k == AlignContentKeyword.SpaceEvenly
    )


def _uniform_sig(hdr: _UniformHeader, st: LayoutStyle, count: Int) -> UniformGridSig:
    """The cache signature (upstream `UniformHeader.sig`): every input that shapes the cells and the outer size."""
    return UniformGridSig(
        count,
        UInt32(hdr.cols),
        UInt32(hdr.rows),
        bitcast[DType.uint32](hdr.col_w),
        bitcast[DType.uint32](hdr.row_h),
        bitcast[DType.uint32](hdr.gap_w),
        bitcast[DType.uint32](hdr.gap_h),
        rect_bits(hdr.pad),
        rect_bits(hdr.border),
        bitcast[DType.uint32](hdr.outer_w),
        bitcast[DType.uint32](hdr.outer_h),
        st.align_items(),
        st.justify_items(),
        st.align_content(),
        st.justify_content(),
        hdr.flow,
    )


def _uniform_cell(
    mut store: LayoutStore,
    ord: Int,
    child: SlotId,
    hdr: _UniformHeader,
    col_origin: Float32,
    row_origin: Float32,
    justify_items: AlignItems,
    align_items: AlignItems,
    is_scroll: Bool,
    mut oof: List[OofCandidate],
) -> Tuple[Rc, Opt]:
    """Lays out one grid item in its track area and places its box (upstream `step_uniform_grid` cell body).

    Returns the item's scrollable overflow contribution and, for `ord == 0`, the first baseline (else None)."""
    var col: Int
    var row: Int
    if hdr.flow.is_row():
        col = ord % hdr.cols
        row = ord // hdr.cols
    else:
        col = ord // hdr.rows
        row = ord % hdr.rows
    var col_w = hdr.col_w
    var row_h = hdr.row_h
    var col_step = hdr.col_w + hdr.gap_w
    var row_step = hdr.row_h + hdr.gap_h
    var left = col_origin + Float32(col) * col_step
    var top = row_origin + Float32(row) * row_step
    var right = col_origin + Float32(col) * col_step + col_w
    var bottom = row_origin + Float32(row) * row_step + row_h
    var area_ctx = OSz(Opt.of(col_w), Opt.of(row_h))
    var ci = child.idx()
    var cs = store.styles[ci].copy()
    var cpad = _rc_fz(resolve_rect_or_zero(cs.padding(), Opt.of(col_w)))
    var cborder = _rc_fz(resolve_rect_or_zero(cs.border(), Opt.of(col_w)))
    var pbs = rc_sum_axes(rc_add(cpad, cborder))
    var pb = Sz(fz(pbs.width), fz(pbs.height))
    var adj = pb if cs.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var inh = osz_finite(osz_add(resolve_size(cs.size(), area_ctx), adj))
    var min_sz = osz_max(
        osz_or(osz_finite(osz_add(resolve_size(cs.min_size(), area_ctx), adj)), OSz(Opt.of(pb.width), Opt.of(pb.height))),
        pb,
    )
    var max_sz = osz_finite(osz_add(resolve_size(cs.max_size(), area_ctx), adj))
    var jso = cs.justify_self()
    var js = jso.v if jso.s else justify_items
    var aso = cs.align_self()
    var as_ = aso.v if aso.s else align_items
    var ah = js
    if js.keyword == AlignItemsKeyword.Normal:
        ah = AlignItems.new(AlignItemsKeyword.Start) if inh.width.s else AlignItems.new(AlignItemsKeyword.Stretch)
    var av = as_
    if as_.keyword == AlignItemsKeyword.Normal:
        av = AlignItems.new(AlignItemsKeyword.Start) if inh.height.s else AlignItems.new(AlignItemsKeyword.Stretch)
    var m = cs.margin()
    var ml = _opt_fz(m.left.resolve_to_option(Opt.of(col_w)))
    var mr = _opt_fz(m.right.resolve_to_option(Opt.of(col_w)))
    var mt = _opt_fz(m.top.resolve_to_option(Opt.of(col_w)))
    var mb = _opt_fz(m.bottom.resolve_to_option(Opt.of(col_w)))
    var amw_raw = Opt.of(col_w).subo(ml).subo(mr)
    var amw = max(fz(amw_raw.v), 0.0)
    var amh_raw = Opt.of(row_h).subo(mt).subo(mb)
    var amh = max(fz(amh_raw.v), 0.0)
    var w = inh.width
    if not w.s:
        if ml.s and mr.s and ah.keyword == AlignItemsKeyword.Stretch:
            w = Opt.of(amw)
    var h = inh.height
    if not h.s:
        if mt.s and mb.s and av.keyword == AlignItemsKeyword.Stretch:
            h = Opt.of(amh)
    var known = osz_clamp(osz_finite(OSz(w, h)), min_sz, max_sz)
    var ins = cs.inset()
    var ih_l = _opt_fz(ins.left.resolve_to_option(Opt.of(col_w)))
    var ih_r = _opt_fz(ins.right.resolve_to_option(Opt.of(col_w)))
    var iv_t = _opt_fz(ins.top.resolve_to_option(Opt.of(row_h)))
    var iv_b = _opt_fz(ins.bottom.resolve_to_option(Opt.of(row_h)))
    var inp = LayoutInput(
        known,
        BSz(True, True),
        area_ctx,
        ASz(
            AvailableSpace.definite(amw),
            AvailableSpace.definite(amh),
        ),
        SizingMode.InherentSize,
        RequestedAxis.Both,
        RunMode.PerformLayout,
        Line[Bool](False, False),
    )
    var lo = compute_child_layout(store, child, inp)
    var lo_sz = Sz(fz(lo.size.width), fz(lo.size.height))
    var sz = _sz_clamp(_osz_unwrap_or(known, lo_sz), min_sz, max_sz)
    var cpos = cs.position()
    var xp = _align_item_axis(left, right, ah, sz.width, cpos, ih_l, ih_r, ml, mr, 0.0)
    var yp = _align_item_axis(top, bottom, av, sz.height, cpos, iv_t, iv_b, mt, mb, 0.0)
    var baseline = Opt.none()
    if ord == 0:
        baseline = Opt.of(yp.no_rel + _grid_child_baseline(lo.first_baseline, sz.height, cs.overflow_y))
    for n in range(len(lo.oof_candidates)):
        var oc = lo.oof_candidates[n]
        oc.translate(xp.with_rel, yp.with_rel)
        oof.append(oc)
    set_box_layout(store, ci, xp.with_rel, yp.with_rel, sz, cpad, cborder)
    var contrib = compute_scrollable_overflow_contribution(
        Point[Float32](xp.with_rel - hdr.border.left, yp.with_rel - hdr.border.top),
        sz,
        lo.scrollable_overflow_rect,
        cs.overflow_x,
        cs.overflow_y,
        cs.contain(),
        is_scroll,
    )
    return (contrib, baseline)


def try_enter_uniform_grid(mut store: LayoutStore, slot: SlotId, inputs: LayoutInput) -> Optional[LayoutOutput]:
    """`inputs.known_dimensions` is already `known_outer`. None = fall back to the general grid.

    Port of upstream `try_enter_uniform_grid` (grid/uniform.rs) with its `UniformGridCache`. A `PerformLayout`
    whose entry has the same signature and a dirty set (`Clean` or `Dirty`) lays out only the dirty ordinals and
    applies them to the stored overflow edges; a rejected edge update falls back to a full pass. Every other case
    runs the full pass and stores a fresh entry when no item is out of flow and the overflow is finite. Every
    store write goes through the journaled store methods, so an aborted commit restores the entry."""
    var idx = slot.idx()
    var key = UInt64(idx)
    var c_start = Int(store.child_start[idx])
    var count = Int(store.child_len[idx])
    if count == 0:
        return None
    var is_compute = inputs.run_mode == RunMode.ComputeSize
    var st = store.styles[idx].copy()
    var hdro = _resolve_uniform_header(st, inputs, count)
    if not hdro:
        store.remove_uniform_grid(key)
        return None
    var hdr = hdro.value()
    for k in range(count):
        if not _is_valid_uniform_child(store.styles[Int(store.curr_children[c_start + k])]):
            store.remove_uniform_grid(key)
            return None
    if is_compute:
        # Upstream keeps a child-proof-only entry here; this port drops it, so the next PerformLayout runs in full.
        store.remove_uniform_grid(key)
        return LayoutOutput.from_outer_size(Sz(hdr.outer_w, hdr.outer_h))

    # Bail out on space-between/around/evenly (step != track + gap) or baseline alignment.
    if (
        (not _is_uniform_align(st.align_content()))
        or (not _is_uniform_align(st.justify_content()))
        or st.align_items().keyword == AlignItemsKeyword.Baseline
    ):
        store.remove_uniform_grid(key)
        return None

    var sig = _uniform_sig(hdr, st, count)
    var have = store.uniform_grids.get(key)
    var use_cache = False
    var dirty_ords = List[UInt32]()
    if have:
        var ug = have.value().copy()
        if ug.sig == sig and ug.overflow.finite:
            var ds = ug.dirty.dirty_slice()
            if ds and len(ds.value()) <= MAX_UNIFORM_GRID_DIRTY:
                dirty_ords = ds.value().copy()
                use_cache = True

    var jc = st.justify_content()
    if jc.keyword == AlignContentKeyword.Normal:
        jc = AlignContent.new(AlignContentKeyword.Start)
    var ac = st.align_content()
    if ac.keyword == AlignContentKeyword.Normal:
        ac = AlignContent.new(AlignContentKeyword.Start)
    var eff_iw = max(hdr.outer_w - hdr.inset_sum.width, 0.0)
    var eff_ih = max(hdr.outer_h - hdr.inset_sum.height, 0.0)
    var fw = eff_iw - hdr.tracks_w
    var fh = eff_ih - hdr.tracks_h
    var col_origin = hdr.inset.left + compute_alignment_offset(
        fw, hdr.cols, 0.0, apply_alignment_fallback(fw, hdr.cols, jc), False, True
    )
    var row_origin = hdr.inset.top + compute_alignment_offset(
        fh, hdr.rows, 0.0, apply_alignment_fallback(fh, hdr.rows, ac), False, True
    )
    var col_step = hdr.col_w + hdr.gap_w
    var row_step = hdr.row_h + hdr.gap_h
    var is_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var justify_items = st.justify_items()
    var align_items = st.align_items()
    var oof = List[OofCandidate]()
    var first_baseline = Opt.none()
    var ovf = OverflowEdges.new()
    var done = False
    if use_cache:
        var ug = have.value().copy()
        var contribs = List[Tuple[UInt32, Rc]]()
        var first = ug.first_baseline
        for d in range(len(dirty_ords)):
            var ord = Int(dirty_ords[d])
            if ord >= count:
                use_cache = False
                break
            var child = SlotId(store.curr_children[c_start + ord])
            var r = _uniform_cell(
                store, ord, child, hdr, col_origin, row_origin, justify_items, align_items, is_scroll, oof
            )
            contribs.append((dirty_ords[d], r[0]))
            if ord == 0:
                first = r[1]
        if use_cache:
            var cand = ug.overflow.copy()
            if cand.apply_incremental(contribs):
                ovf = cand^
                first_baseline = first
                done = True
        if not done:
            oof = List[OofCandidate]()
    if not done:
        for ord in range(count):
            var child = SlotId(store.curr_children[c_start + ord])
            var r = _uniform_cell(
                store, ord, child, hdr, col_origin, row_origin, justify_items, align_items, is_scroll, oof
            )
            ovf.push_full(UInt32(ord), r[0])
            if ord == 0:
                first_baseline = r[1]

    var ov_rect = ovf.rect
    if is_scroll:
        ov_rect.right += hdr.pad.right
        ov_rect.bottom += hdr.pad.bottom
    if len(oof) == 0 and ovf.finite:
        store.insert_uniform_grid(
            key,
            UniformGridCache(
                sig^, col_origin, row_origin, col_step, row_step, first_baseline, ovf.copy(), is_scroll, UniformDirtyState()
            ),
        )
    else:
        store.remove_uniform_grid(key)
    var size = Sz(hdr.outer_w, hdr.outer_h)
    var out = LayoutOutput.from_sizes_and_baselines(size, ov_rect, first_baseline)
    out.oof_candidates = oof^
    out.has_pos_area = True
    out.pos_area_size = Sz(size.width - (hdr.border.left + hdr.border.right), size.height - (hdr.border.top + hdr.border.bottom))
    out.pos_area_x = hdr.border.left
    out.pos_area_y = hdr.border.top
    return out^


def _fill_detailed_grid_tracks(
    mut out: DetailedGridTracksInfo, ts: List[GridTrackState], neg: Int, exp: Int, total: Int
):
    """One axis of `place::fill_detailed_grid_info`: counts, then one (start, end) per content track."""
    out.negative_implicit_tracks = UInt16(min(neg, 65535))
    out.explicit_tracks = UInt16(min(exp, 65535))
    out.positive_implicit_tracks = UInt16(min(max(total - neg - exp, 0), 65535))
    out.positions = List[Line[Float32]]()
    out.collapsed_tracks = List[Tuple[Int, Int]]()
    for c in range(total):
        var t = ts[2 * c + 1]
        out.positions.append(Line[Float32](t.offset, t.offset + t.base_size))
        if t.is_collapsed:
            out.collapsed_tracks.append((c, c + 1))


def _fill_detailed_grid_info(
    mut dst: DetailedGridInfo,
    cols: List[GridTrackState],
    rows: List[GridTrackState],
    items: List[GridItemState],
    col_neg: Int,
    col_exp: Int,
    col_count: Int,
    row_neg: Int,
    row_exp: Int,
    row_count: Int,
):
    """Port of `grid/place.rs::fill_detailed_grid_info`. Item lines are 1-based, as in CSS."""
    _fill_detailed_grid_tracks(dst.columns, cols, col_neg, col_exp, col_count)
    _fill_detailed_grid_tracks(dst.rows, rows, row_neg, row_exp, row_count)
    dst.items = List[DetailedGridItemsInfo]()
    for it in items:
        var e = DetailedGridItemsInfo()
        e.row_start = UInt16(min(it.row_start + 1, 65535))
        e.row_end = UInt16(min(it.row_end + 1, 65535))
        e.column_start = UInt16(min(it.col_start + 1, 65535))
        e.column_end = UInt16(min(it.col_end + 1, 65535))
        dst.items.append(e)


def compute_grid(mut store: LayoutStore, slot: SlotId, inputs: LayoutInput) -> LayoutOutput:
    var idx = slot.idx()
    ref st = Pointer(to=store.styles[idx]).unsafe_origin_cast[MutAnyOrigin]()[]
    # ---- enter_grid
    var rs = resolve_container_size_and_ratio(st, inputs.parent_size, inputs.known_dimensions, inputs.sizing_mode)
    var eff_size = rs[0]
    var ratio = rs[1]
    var padding = finite_rect(resolve_rect_or_zero(st.padding(), inputs.parent_size.width))
    var border = finite_rect(resolve_rect_or_zero(st.border(), inputs.parent_size.width))
    var pbs = rc_sum_axes(rc_add(padding, border))
    var pb_sum = Sz(fz(pbs.width), fz(pbs.height))
    var adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var min_size = osz_finite(
        osz_add(apply_aspect_ratio(resolve_size(st.min_size(), inputs.parent_size), ratio), adj)
    )
    var max_size = osz_finite(
        osz_add(apply_aspect_ratio(resolve_size(st.max_size(), inputs.parent_size), ratio), adj)
    )
    var clamped_style = osz_none()
    if inputs.sizing_mode == SizingMode.InherentSize:
        clamped_style = osz_clamp(
            osz_finite(osz_add(apply_aspect_ratio(resolve_size(eff_size, inputs.parent_size), ratio), adj)),
            min_size,
            max_size,
        )
    var mm_def_w = Opt.none()
    if min_size.width.s and max_size.width.s and max_size.width.v <= min_size.width.v:
        mm_def_w = min_size.width
    var mm_def_h = Opt.none()
    if min_size.height.s and max_size.height.s and max_size.height.v <= min_size.height.v:
        mm_def_h = min_size.height
    var known_outer = osz_or(
        osz_finite(inputs.known_dimensions), osz_max(osz_or(OSz(mm_def_w, mm_def_h), clamped_style), pb_sum)
    )
    if inputs.run_mode == RunMode.ComputeSize:
        if known_outer.width.s and known_outer.height.s:
            return LayoutOutput.from_outer_size(Sz(known_outer.width.v, known_outer.height.v))
        if inputs.axis == RequestedAxis.Horizontal and known_outer.width.s:
            return LayoutOutput.from_outer_size(Sz(known_outer.width.v, 0.0))
        if inputs.axis == RequestedAxis.Vertical and known_outer.height.s:
            return LayoutOutput.from_outer_size(Sz(0.0, known_outer.height.v))

    var uni_inputs = inputs
    uni_inputs.known_dimensions = known_outer
    var uni = try_enter_uniform_grid(store, slot, uni_inputs)
    if uni:
        return uni.take()

    var is_scroll = st.overflow_x.is_scroll_container() or st.overflow_y.is_scroll_container()
    var sw = fnn(st.scrollbar_width())
    var direction = st.direction()
    var gutter_x = sw if st.overflow_y == Overflow.Scroll else Float32(0.0)
    var gutter_y = sw if st.overflow_x == Overflow.Scroll else Float32(0.0)
    var content_inset = Rc(
        fz(padding.left + border.left),
        fz(padding.right + border.right),
        fz(padding.top + border.top),
        fz(padding.bottom + border.bottom),
    )
    content_inset.bottom = fz(content_inset.bottom + gutter_y)
    match direction:
        case Direction.Ltr:
            content_inset.right = fz(content_inset.right + gutter_x)
        case Direction.Rtl:
            content_inset.left = fz(content_inset.left + gutter_x)
    var align_content = st.align_content()
    var justify_content = st.justify_content()

    # ---- enter_general_grid
    var ins_s = rc_sum_axes(content_inset)
    var inset_sum = Sz(fz(ins_s.width), fz(ins_s.height))
    var inner_size = osz_max(osz_sub(known_outer, inset_sum), Sz(0.0, 0.0))
    var aw: AvailableSpace
    if known_outer.width.s:
        aw = AvailableSpace.definite(max(known_outer.width.v - inset_sum.width, 0.0))
    else:
        aw = inputs.available_space.width.subf(inset_sum.width).maxf(0.0)
    aw = aw.clampo(min_size.width.subf(inset_sum.width), max_size.width.subf(inset_sum.width))
    var ah: AvailableSpace
    if known_outer.height.s:
        ah = AvailableSpace.definite(max(known_outer.height.v - inset_sum.height, 0.0))
    else:
        ah = inputs.available_space.height.subf(inset_sum.height).maxf(0.0)
    ah = ah.clampo(min_size.height.subf(inset_sum.height), max_size.height.subf(inset_sum.height))
    var avail_space = ASz(aw, ah)
    var gap_style = st.gap()
    var flow = st.grid_auto_flow()
    var col_gap_px = max(gap_style.width.resolve_or_zero(inner_size.width.or_(avail_space.width.into_option())), 0.0)
    var row_gap_px = max(gap_style.height.resolve_or_zero(inner_size.height.or_(avail_space.height.into_option())), 0.0)
    var ec = expand_axis(
        st.grid.has_cols,
        st.grid.cols,
        inner_size.width,
        min_size.width.subf(inset_sum.width),
        max_size.width.subf(inset_sum.width).or_(avail_space.width.into_option()),
        col_gap_px,
    )
    var er = expand_axis(
        st.grid.has_rows,
        st.grid.rows,
        inner_size.height,
        min_size.height.subf(inset_sum.height),
        max_size.height.subf(inset_sum.height).or_(avail_space.height.into_option()),
        row_gap_px,
    )
    var col_auto_fit = ec[1]
    var row_auto_fit = er[1]
    var placed = collect_and_place(
        store, slot, ec[0].copy(), er[0].copy(), st.grid.auto_cols, st.grid.auto_rows, flow, gap_style.width, gap_style.height
    )
    var items = placed.items.copy()
    var cols = placed.cols.copy()
    var rows = placed.rows.copy()
    var col_neg = placed.col_neg_implicit
    var col_explicit = placed.col_explicit
    var row_neg = placed.row_neg_implicit
    var row_explicit = placed.row_explicit
    var row_count = placed.row_count

    var is_compute = inputs.run_mode == RunMode.ComputeSize
    var input_axis = inputs.axis
    var inset_h = content_inset.left + content_inset.right
    var ps = 0
    var inl = True
    var use_other_base = False
    var saved_col_sum = Float32(0.0)
    var col_range_lo = col_neg
    var row_range_lo = row_neg
    while True:
        if inl:
            _size_tracks(
                store,
                items,
                cols,
                rows,
                True,
                inner_size,
                avail_space,
                use_other_base,
                col_auto_fit,
                col_range_lo,
                col_range_lo + col_explicit,
                min_size.width.subf(_grid_axis_sum(content_inset, True)),
                max_size.width.subf(_grid_axis_sum(content_inset, True)),
                justify_content,
            )
            var col_sum = sum_base(cols)
            if is_compute and input_axis == RequestedAxis.Horizontal:
                var w = _resolve_outer_axis(known_outer.width, col_sum, inset_h, min_size.width, max_size.width)
                return LayoutOutput.from_outer_size(Sz(w, 0.0))
            if ps == 1 and abs(col_sum - saved_col_sum) <= 1e-3:
                break
            inl = False
            use_other_base = True
            saved_col_sum = col_sum
        else:
            _size_tracks(
                store,
                items,
                rows,
                cols,
                False,
                inner_size,
                avail_space,
                use_other_base,
                row_auto_fit,
                row_range_lo,
                row_range_lo + row_explicit,
                min_size.height.subf(_grid_axis_sum(content_inset, False)),
                max_size.height.subf(_grid_axis_sum(content_inset, False)),
                align_content,
            )
            var need_recol = False
            if ps == 0:
                var any_intr = False
                for i in range(len(cols)):
                    if (not cols[i].is_gutter) and cols[i].has_intrinsic():
                        any_intr = True
                var any_ar = False
                for k in range(len(items)):
                    if items[k].aspect_ratio.s:
                        any_ar = True
                need_recol = any_intr and any_ar
            if need_recol:
                inl = True
                ps = 1
                use_other_base = True
            else:
                break

    var col_sum = sum_base(cols)
    var row_sum = sum_base(rows)
    var w = _resolve_outer_axis(known_outer.width, col_sum, ins_s.width, min_size.width, max_size.width)
    var h = _resolve_outer_axis(known_outer.height, row_sum, ins_s.height, min_size.height, max_size.height)
    if is_compute:
        return LayoutOutput.from_outer_size(Sz(w, h))
    var container_size = Sz(w, h)
    var iw = max(w - ins_s.width, 0.0)
    var ih = max(h - ins_s.height, 0.0)
    align_tracks(cols, content_inset.left, iw, justify_content)
    align_tracks(rows, content_inset.top, ih, align_content)
    var any_baseline = False
    for k in range(len(items)):
        if items[k].align_self.keyword == AlignItemsKeyword.Baseline:
            any_baseline = True
    var baselines = List[Float32]()
    if any_baseline:
        for _ in range(row_count):
            baselines.append(-INF)
        for k in range(len(items)):
            if items[k].align_self.keyword != AlignItemsKeyword.Baseline:
                continue
            var area = _item_grid_area(cols, rows, items[k])
            var prep = _prepare_item_placement(items[k], area)
            var lo = compute_child_layout(store, items[k].slot, prep.input)
            var b = _grid_child_baseline(lo.first_baseline, lo.size.height, items[k].ov_y)
            items[k].baseline = Opt.of(b)
            var r = items[k].row_start
            if r < len(baselines):
                baselines[r] = max(baselines[r], b)

    # ---- FinalPlace
    var overflow_rect = Rc(0.0, 0.0, 0.0, 0.0)
    var first_baseline = Opt.none()
    var first_baseline_row = 65535
    var cands = List[OofCandidate]()
    for k in range(len(items)):
        ref it = items[k]
        var area = _item_grid_area(cols, rows, it)
        var prep = _prepare_item_placement(it, area)
        var lo = compute_child_layout(store, it.slot, prep.input)
        var aw_ = max(area.right - area.left, 0.0)
        var ah_ = max(area.bottom - area.top, 0.0)
        var ins = store.styles[it.slot.idx()].inset()
        var ih_l = _opt_fz(ins.left.resolve_to_option(Opt.of(aw_)))
        var ih_r = _opt_fz(ins.right.resolve_to_option(Opt.of(aw_)))
        var iv_t = _opt_fz(ins.top.resolve_to_option(Opt.of(ah_)))
        var iv_b = _opt_fz(ins.bottom.resolve_to_option(Opt.of(ah_)))
        var row_max_b = Opt.none()
        if any_baseline and it.row_start < len(baselines) and is_finite(baselines[it.row_start]):
            row_max_b = Opt.of(baselines[it.row_start])
        # finalize_item_layout
        var out_size = Sz(fz(lo.size.width), fz(lo.size.height))
        var size = _sz_clamp(_osz_unwrap_or(prep.known, out_size), prep.min_size, prep.max_size)
        var xp = _align_item_axis(
            prep.area.left, prep.area.right, prep.align_h, size.width, it.position, ih_l, ih_r, prep.margin.left, prep.margin.right, 0.0
        )
        var b_shift = Float32(0.0)
        if it.align_self.keyword == AlignItemsKeyword.Baseline and row_max_b.s and it.baseline.s:
            b_shift = max(fz(row_max_b.v - it.baseline.v), 0.0)
        var yp = _align_item_axis(
            prep.area.top, prep.area.bottom, prep.align_v, size.height, it.position, iv_t, iv_b, prep.margin.top, prep.margin.bottom, b_shift
        )
        set_box_layout(store, it.slot.idx(), xp.with_rel, yp.with_rel, size, prep.padding, prep.border)
        var contrib = compute_scrollable_overflow_contribution(
            Point[Float32](xp.with_rel - border.left, yp.with_rel - border.top),
            size,
            lo.scrollable_overflow_rect,
            it.ov_x,
            it.ov_y,
            it.contain,
            is_scroll,
        )
        var base = _grid_child_baseline(lo.first_baseline, size.height, it.ov_y)
        var nested = lo.oof_candidates.copy()
        for n in range(len(nested)):
            nested[n].translate(xp.with_rel, yp.with_rel)
            cands.append(nested[n])
        items[k].y_position = yp.no_rel
        overflow_rect = rc_union(overflow_rect, contrib)
        if it.row_start < first_baseline_row:
            first_baseline_row = it.row_start
            first_baseline = Opt.of(yp.no_rel + base)
    var ov_rect = overflow_rect
    var is_rtl = direction.is_rtl()
    if is_scroll:
        if is_rtl:
            ov_rect.right += content_inset.left - border.left - gutter_x
        else:
            ov_rect.right += content_inset.right - border.right - gutter_x
        ov_rect.bottom += content_inset.bottom - border.bottom - gutter_y
    var abs_inset = Rc(
        border.left + (gutter_x if is_rtl else Float32(0.0)),
        border.right + (Float32(0.0) if is_rtl else gutter_x),
        border.top,
        border.bottom + gutter_y,
    )
    var abs_area = Sz(
        container_size.width - (abs_inset.left + abs_inset.right),
        container_size.height - (abs_inset.top + abs_inset.bottom),
    )
    var abs_off_x = abs_inset.left
    var abs_off_y = abs_inset.top
    var c_start = Int(store.child_start[idx])
    var c_len = Int(store.child_len[idx])
    for order in range(c_len):
        var child = SlotId(store.curr_children[c_start + order])
        var cpos = store.styles[child.idx()].position()
        if store.styles[child.idx()].display() == Display.None_:
            clear_hidden_subtree(store, child)
            continue
        if cpos.is_out_of_flow():
            cands.append(
                OofCandidate(
                    child.id,
                    UInt32(order),
                    cpos,
                    AxisStaticPosition(
                        Line[Float32](abs_off_x, abs_off_x + abs_area.width),
                        AxisStaticAlign.from_keyword(AxisStaticEdge.Start),
                    ),
                    AxisStaticPosition(
                        Line[Float32](abs_off_y, abs_off_y + abs_area.height),
                        AxisStaticAlign.from_keyword(AxisStaticEdge.Start),
                    ),
                )
            )
    var out = LayoutOutput.from_sizes_and_baselines(container_size, ov_rect, first_baseline)
    out.oof_candidates = cands^
    out.has_pos_area = True
    out.pos_area_size = abs_area
    out.pos_area_x = abs_off_x
    out.pos_area_y = abs_off_y
    if store.retain_grid_info or len(out.oof_candidates) > 0:
        var dgi = DetailedGridInfo()
        _fill_detailed_grid_info(
            dgi, cols, rows, items, col_neg, col_explicit, placed.col_count, row_neg, row_explicit, row_count
        )
        store.grid_infos[UInt64(slot.id)] = dgi^
    elif len(store.grid_infos) > 0:
        var _ = store.grid_infos.pop(UInt64(slot.id), DetailedGridInfo())
    if len(out.oof_candidates) > 0:
        out.has_grid_info = True
        for c_ in range(placed.col_count):
            out.grid_col_pos.append(Line[Float32](cols[2 * c_ + 1].offset, cols[2 * c_ + 1].offset + cols[2 * c_ + 1].base_size))
        for r_ in range(row_count):
            out.grid_row_pos.append(Line[Float32](rows[2 * r_ + 1].offset, rows[2 * r_ + 1].offset + rows[2 * r_ + 1].base_size))
        out.grid_col_neg = col_neg
        out.grid_col_exp = col_explicit
        out.grid_row_neg = row_neg
        out.grid_row_exp = row_explicit
    return out^
