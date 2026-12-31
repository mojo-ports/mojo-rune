# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/flex/{setup,fast_row,auto_height}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validated child / container records and eligibility helpers shared by the `fast_col` and `fast_row` paths.

The stepping loops (which need the recursive child evaluator) live in solver.mojo; this module only holds the
pure parts: `FastChild`, `FastBox`, `resolve_fast_child`, `resolve_fast_box`, the auto-height safety walk and the
extreme-coordinate guards. Upstream's packed `SlotMeta` style flags are recomputed from the plain `LayoutStyle`
(`is_simple_box` is only an accelerator there: a simple box resolves to the same `FastChild` through the general path).
"""
from std.collections import Optional
from rune_layout.geom import (
    Opt,
    Opt2,
    Size,
    Rect,
    Sz,
    OSz,
    Rc,
    fmax_o,
    fclamp_o,
    is_finite,
    rc_add,
    rc_sum_axes,
    rc_union,
    Point,
)
from rune_layout.length import Len
from rune_layout.types import (
    Display,
    Position,
    Overflow,
    BoxSizing,
    Direction,
    Contain,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
    FlexDirection,
    FlexWrap,
    RunMode,
    SizingMode,
    RequestedAxis,
    LayoutInput,
    LayoutOutput,
    OofCandidate,
    BoxLayout,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.aspect import round_len
from rune_layout.helpers import resolve_self_alignment_safety, compute_scrollable_overflow_contribution

comptime EXTREME_LAYOUT_COORD: Float32 = Float32.max_finite * 0.125
comptime MIN_POSITIVE_NORMAL: Float32 = 1.17549435e-38


def resolve_normal_alignment_fp(a: AlignItems) -> AlignItems:
    if a.keyword == AlignItemsKeyword.Normal:
        return AlignItems.new(AlignItemsKeyword.Stretch)
    return a


def is_normal(v: Float32) -> Bool:
    return is_finite(v) and abs(v) >= MIN_POSITIVE_NORMAL


def opt_is_finite(v: Opt) -> Bool:
    return (not v.s) or is_finite(v.v)


def size_opt_is_finite(s: OSz) -> Bool:
    return opt_is_finite(s.width) and opt_is_finite(s.height)


def is_finite_rect(r: Rc) -> Bool:
    return is_finite(r.left) and is_finite(r.right) and is_finite(r.top) and is_finite(r.bottom)


def is_finite_non_neg_rect(r: Rc) -> Bool:
    return is_finite_rect(r) and r.left >= 0.0 and r.right >= 0.0 and r.top >= 0.0 and r.bottom >= 0.0


def finite_inset_side(padding: Float32, border: Float32) -> Float32:
    var p = max(padding, 0.0) if is_finite(padding) else Float32(0.0)
    var b = max(border, 0.0) if is_finite(border) else Float32(0.0)
    var s = p + b
    return s if is_finite(s) else Float32.max_finite


@fieldwise_init
struct FastChild(Copyable, ImplicitlyCopyable):
    """Validated child record (`FastChild` upstream; flag bits are plain `Bool`s here)."""

    var main: Float32
    var flex_grow: Float32
    var cpb_main: Float32
    var cpb_cross: Float32
    var cross: Float32
    var cross_avail: Float32
    var margin: Rc
    var inset_l: Float32
    var inset_t: Float32
    var inset_r: Float32
    var inset_b: Float32
    var scrollbar_width: Float32
    var main_clamped: Bool
    var is_auto_main: Bool
    var flex_shrink_pos: Bool
    var needs_two_pass: Bool
    var cross_clamped_to_pb: Bool
    var unmeasured_auto_cross: Bool
    var is_auto_cross: Bool
    var non_neg_pb: Bool
    var aself: AlignItems
    var ov_x: Overflow
    var ov_y: Overflow
    var contain: Contain


@fieldwise_init
struct FastBox(Copyable, ImplicitlyCopyable):
    """Validated container geometry shared by `try_enter_fast_col` / `try_enter_fast_row`."""

    var border: Rc
    var pb_sum: Sz
    var inset: Rc
    var inset_sum: Sz
    var gutter_x: Float32
    var gutter_y: Float32
    var sw: Float32
    var is_scroll: Bool
    var c_start: Int
    var count: Int
    var inner_w: Opt
    var inner_h: Opt
    var main_pct: Opt
    var gap: Float32
    var align_items: AlignItems
    var justify: AlignContent
    var raw_min: OSz
    var raw_max: OSz
    var min_sz: OSz
    var max_sz: OSz


# ---------------------------------------------------------------- child resolution
def _resolve_lp(l: Len, basis: Opt) -> Opt:
    var v = l.resolve_to_option(basis)
    if v.s and is_finite(v.v):
        return v
    return Opt.none()


def _resolve_lp_rect(r: Rect[Len], basis: Opt) -> Optional[Rc]:
    var l = _resolve_lp(r.left, basis)
    var rr = _resolve_lp(r.right, basis)
    var t = _resolve_lp(r.top, basis)
    var b = _resolve_lp(r.bottom, basis)
    if not (l.s and rr.s and t.s and b.s):
        return None
    return Rc(l.v, rr.v, t.v, b.v)


def _resolve_lpa_no_auto(l: Len, basis: Opt) -> Opt:
    if l.is_auto():
        return Opt.none()
    return _resolve_lp(l, basis)


def _resolve_lpa_rect_no_auto(r: Rect[Len], basis: Opt) -> Optional[Rc]:
    var l = _resolve_lpa_no_auto(r.left, basis)
    var rr = _resolve_lpa_no_auto(r.right, basis)
    var t = _resolve_lpa_no_auto(r.top, basis)
    var b = _resolve_lpa_no_auto(r.bottom, basis)
    if not (l.s and rr.s and t.s and b.s):
        return None
    return Rc(l.v, rr.v, t.v, b.v)


def _classify_flex(fg: Float32, fs: Float32, allow_grow: Bool, allow_shrink: Bool) -> Int:
    """-1 = reject, 0 = fixed, 1 = flex_shrink_pos, 2 = grow."""
    if fg == 0.0 and fs == 0.0:
        return 0
    if fg == 0.0 and fs != 0.0 and allow_shrink and fs > 0.0:
        return 1
    if fg != 0.0 and allow_grow and fg > 0.0 and fs >= 0.0:
        return 2
    return -1


def resolve_fast_child(
    cs: LayoutStyle,
    child_len: Int,
    has_ctx: Bool,
    inner_w: Opt,
    main_pct: Opt,
    inner_cross: Opt,
    stretch_target: Opt,
    align_items: AlignItems,
    is_col: Bool,
    whole_rows: Bool,
    allow_auto_main: Bool,
    allow_grow: Bool,
    allow_shrink: Bool,
    allow_auto_cross: Bool,
) -> Optional[FastChild]:
    var pos = cs.position()
    var fg = cs.flex_grow()
    var fs = cs.flex_shrink()
    if pos.is_out_of_flow() or not is_finite(fg) or not is_finite(fs):
        return None
    var cls = _classify_flex(fg, fs, allow_grow, allow_shrink)
    if cls < 0:
        return None
    var is_grow = cls == 2
    var flex_shrink_pos = cls == 1
    if cs.box_sizing() != BoxSizing.BorderBox or cs.aspect_ratio().s or cs.order() != 0:
        return None
    if pos == Position.Relative:
        var ins = cs.inset()
        if not (ins.left.is_auto() and ins.right.is_auto() and ins.top.is_auto() and ins.bottom.is_auto()):
            return None
    var scrollbar_width = cs.scrollbar_width()
    if not is_finite(scrollbar_width):
        return None
    var margin_o = _resolve_lpa_rect_no_auto(cs.margin(), inner_w)
    if not margin_o:
        return None
    var margin = margin_o.value()
    var border_o = _resolve_lp_rect(cs.border(), inner_w)
    if not border_o:
        return None
    var border = border_o.value()
    var contain = cs.contain()
    var cs_dir = cs.direction()
    var padding_o = _resolve_lp_rect(cs.padding(), inner_w)
    if not padding_o:
        return None
    var padding = padding_o.value()
    var cpb = rc_sum_axes(rc_add(padding, border))
    var margin_h = margin.left + margin.right
    var margin_v = margin.top + margin.bottom
    if not is_finite(cpb.width) or not is_finite(cpb.height) or not is_finite(margin_h) or not is_finite(margin_v):
        return None
    var non_neg_pb = is_finite_non_neg_rect(padding) and is_finite_non_neg_rect(border)
    var inset_l = finite_inset_side(padding.left, border.left)
    var inset_t = finite_inset_side(padding.top, border.top)
    var inset_r = finite_inset_side(padding.right, border.right)
    var inset_b = finite_inset_side(padding.bottom, border.bottom)
    var sz = cs.size()
    var min_s = cs.min_size()
    var max_s = cs.max_size()
    var raw_fb = cs.flex_basis()
    var overflow_x = cs.overflow_x
    var overflow_y = cs.overflow_y

    var sz_main: Len
    var sz_cross: Len
    var fb: Len
    var min_main_s: Len
    var max_main_s: Len
    var min_cross_s: Len
    var max_cross_s: Len
    var cpb_main: Float32
    var cpb_cross: Float32
    var margin_cross: Float32
    if is_col:
        sz_main = round_len(sz.height) if whole_rows else sz.height
        fb = round_len(raw_fb) if whole_rows else raw_fb
        min_main_s = round_len(min_s.height) if whole_rows else min_s.height
        max_main_s = round_len(max_s.height) if whole_rows else max_s.height
        sz_cross = sz.width
        min_cross_s = min_s.width
        max_cross_s = max_s.width
        cpb_main = cpb.height
        cpb_cross = cpb.width
        margin_cross = margin_h
    else:
        sz_main = sz.width
        sz_cross = sz.height
        fb = raw_fb
        min_main_s = min_s.width
        max_main_s = max_s.width
        min_cross_s = min_s.height
        max_cross_s = max_s.height
        cpb_main = cpb.width
        cpb_cross = cpb.height
        margin_cross = margin_v

    var main: Float32
    var main_clamped = False
    var is_auto_main = False
    if is_grow:
        var ov_main = overflow_y if is_col else overflow_x
        var fb_zero = (fb.is_length() or fb.is_percent()) and fb.value == 0.0
        var mm_r = min_main_s.resolve_to_option(main_pct)
        var min_ok = (min_main_s.is_auto() and ov_main.is_scroll_container()) or (mm_r.s and mm_r.v == 0.0)
        if (
            (not sz_main.is_auto())
            or (not fb_zero)
            or (not min_ok)
            or (not max_main_s.is_auto())
            or scrollbar_width < 0.0
            or (not non_neg_pb)
            or cpb_main < 0.0
        ):
            return None
        main = cpb_main
    else:
        var mv_o = sz_main.resolve_to_option(main_pct)
        if mv_o.s:
            var main_val = mv_o.v
            if not is_finite(main_val):
                return None
            if not fb.is_auto():
                var fb_o = fb.resolve_to_option(main_pct)
                if not fb_o.s:
                    return None
                if not is_finite(fb_o.v) or fb_o.v != main_val:
                    return None
            var cmin_main = min_main_s.resolve_to_option(main_pct)
            var cmax_main = max_main_s.resolve_to_option(main_pct)
            if not opt_is_finite(cmin_main) or not opt_is_finite(cmax_main):
                return None
            if flex_shrink_pos and (
                scrollbar_width < 0.0
                or (not non_neg_pb)
                or cpb_main < 0.0
                or (cmax_main.s and cmax_main.v < cpb_main)
            ):
                return None
            main_clamped = (cmin_main.s and cmin_main.v > main_val) or (cmax_main.s and cmax_main.v < main_val)
            main = max(fclamp_o(main_val, cmin_main, cmax_main), cpb_main)
        elif (
            (not flex_shrink_pos)
            and allow_auto_main
            and sz_main.is_auto()
            and fb.is_auto()
            and (min_main_s.is_auto() and max_main_s.is_auto())
        ):
            main = 0.0
            is_auto_main = True
        else:
            return None

    var aself_in = align_items
    var asf = cs.align_self()
    if asf.s:
        aself_in = asf.v
    var aself = resolve_normal_alignment_fp(aself_in).resolve_self_relative(cs_dir, Direction.Ltr, is_col)
    var cmin_cross = min_cross_s.resolve_to_option(inner_cross)
    var cmax_cross = max_cross_s.resolve_to_option(inner_cross)
    if not opt_is_finite(cmin_cross) or not opt_is_finite(cmax_cross):
        return None
    var cross_avail = Float32(0.0)
    if inner_cross.s:
        cross_avail = fclamp_o(max(inner_cross.v - margin_cross, 0.0), cmin_cross, cmax_cross)
    var cross: Float32
    var cross_clamped_to_pb = False
    var unmeasured_auto_cross = False
    var is_auto_cross = False
    var cv_o = sz_cross.resolve_to_option(inner_cross)
    if cv_o.s:
        if not is_finite(cv_o.v):
            return None
        var clamped = fclamp_o(cv_o.v, cmin_cross, cmax_cross)
        cross = max(clamped, cpb_cross)
        cross_clamped_to_pb = clamped < cpb_cross
    elif sz_cross.is_auto():
        if stretch_target.s and aself.keyword == AlignItemsKeyword.Stretch:
            var clamped = fclamp_o(max(stretch_target.v - margin_cross, 0.0), cmin_cross, cmax_cross)
            cross = max(clamped, cpb_cross)
            cross_clamped_to_pb = clamped < cpb_cross
        elif (not stretch_target.s) and (not is_grow):
            var cross_gutter_ov = overflow_y if is_col else overflow_x
            if (
                aself.keyword == AlignItemsKeyword.Stretch
                and (not has_ctx)
                and child_len == 0
                and not (cross_gutter_ov == Overflow.Scroll and scrollbar_width != 0.0)
            ):
                cross = max(fclamp_o(cpb_cross, cmin_cross, cmax_cross), cpb_cross)
                unmeasured_auto_cross = True
            elif (
                allow_auto_cross
                and aself.keyword != AlignItemsKeyword.Baseline
                and (min_cross_s.is_auto() and max_cross_s.is_auto())
                and non_neg_pb
                and scrollbar_width >= 0.0
            ):
                cross = cpb_cross
                is_auto_cross = True
            else:
                return None
        else:
            return None
    else:
        return None
    var margin_main = margin_v if is_col else margin_h
    if (
        (is_grow and cross_clamped_to_pb)
        or not is_finite(main)
        or not is_finite(cross)
        or not is_finite(main + margin_main)
        or not is_finite(cross + margin_cross)
    ):
        return None
    return FastChild(
        main,
        fg if is_grow else Float32(0.0),
        cpb_main,
        cpb_cross,
        cross,
        cross_avail,
        margin,
        inset_l,
        inset_t,
        inset_r,
        inset_b,
        scrollbar_width,
        main_clamped,
        is_auto_main,
        flex_shrink_pos,
        False,
        cross_clamped_to_pb,
        unmeasured_auto_cross,
        is_auto_cross,
        non_neg_pb,
        aself,
        overflow_x,
        overflow_y,
        contain,
    )


# ---------------------------------------------------------------- container resolution
def resolve_fast_box(
    st: LayoutStyle,
    padding: Rc,
    border: Rc,
    raw_min: OSz,
    raw_max: OSz,
    ov_x: Overflow,
    ov_y: Overflow,
    sw: Float32,
    direction: Direction,
    has_aspect_ratio: Bool,
    c_start: Int,
    count: Int,
    inputs: LayoutInput,
    is_col: Bool,
) -> Optional[FastBox]:
    if st.flex_wrap() != FlexWrap.NoWrap or direction != Direction.Ltr or st.box_sizing() != BoxSizing.BorderBox or has_aspect_ratio:
        return None
    if not is_finite(sw) or count == 0 or not is_finite_non_neg_rect(padding) or not is_finite_non_neg_rect(border):
        return None
    var pb_sum = rc_sum_axes(rc_add(padding, border))
    var gutter_x = sw if ov_y == Overflow.Scroll else Float32(0.0)
    var gutter_y = sw if ov_x == Overflow.Scroll else Float32(0.0)
    var is_scroll = ov_x.is_scroll_container() or ov_y.is_scroll_container()
    var inset = Rc(
        padding.left + border.left,
        padding.right + border.right + gutter_x,
        padding.top + border.top,
        padding.bottom + border.bottom + gutter_y,
    )
    var inset_sum = rc_sum_axes(inset)
    var known = inputs.known_dimensions
    if (
        not is_finite(pb_sum.width)
        or not is_finite(pb_sum.height)
        or not is_finite(inset_sum.width)
        or not is_finite(inset_sum.height)
        or not size_opt_is_finite(known)
        or (known.width.s and known.width.v < inset_sum.width)
        or (known.height.s and known.height.v < inset_sum.height)
    ):
        return None
    var inner_w = Opt.none()
    if known.width.s:
        inner_w = Opt.of(max(known.width.v - inset_sum.width, 0.0))
    var inner_h = Opt.none()
    if known.height.s:
        inner_h = Opt.of(max(known.height.v - inset_sum.height, 0.0))
    var inner_main: Opt
    var main_def: Bool
    var gap_lp: Len
    if is_col:
        inner_main = inner_h
        main_def = inputs.known_dimensions_are_definite.height
        gap_lp = st.gap().height
    else:
        inner_main = inner_w
        main_def = inputs.known_dimensions_are_definite.width
        gap_lp = st.gap().width
    if not opt_is_finite(inner_w) or not opt_is_finite(inner_h) or (gap_lp.is_percent() and not inner_main.s):
        return None
    var gap = gap_lp.resolve_or_zero(inner_main)
    if not is_finite(gap) or not size_opt_is_finite(raw_min) or not size_opt_is_finite(raw_max):
        return None
    var justify = st.justify_content()
    if justify.keyword == AlignContentKeyword.Normal:
        justify = AlignContent.new(AlignContentKeyword.FlexStart)
    var min_sz = OSz(Opt.none(), Opt.none())
    var max_sz = OSz(Opt.none(), Opt.none())
    var inherent = False
    match inputs.sizing_mode:
        case SizingMode.InherentSize:
            inherent = True
        case _:
            pass
    if inherent:
        min_sz = raw_min
        max_sz = raw_max
    var main_pct = Opt.none()
    if main_def:
        main_pct = inner_main
    return FastBox(
        border,
        pb_sum,
        inset,
        inset_sum,
        gutter_x,
        gutter_y,
        sw,
        is_scroll,
        c_start,
        count,
        inner_w,
        inner_h,
        main_pct,
        gap,
        resolve_normal_alignment_fp(st.align_items()),
        justify,
        raw_min,
        raw_max,
        min_sz,
        max_sz,
    )


# ---------------------------------------------------------------- shared guards / geometry
def resolved_fast_main(main: Float32, flex_grow: Float32, grow_free: Float32, total_grow: Float32) -> Float32:
    if flex_grow > 0.0 and is_normal(grow_free):
        return main + grow_free * (flex_grow / total_grow)
    return main


def fast_child_margins_safe(fc: FastChild, mh: Float32, mv: Float32) -> Bool:
    return (
        abs(fc.margin.left) <= EXTREME_LAYOUT_COORD
        and abs(fc.margin.right) <= EXTREME_LAYOUT_COORD
        and abs(fc.margin.top) <= EXTREME_LAYOUT_COORD
        and abs(fc.margin.bottom) <= EXTREME_LAYOUT_COORD
        and abs(mh) <= EXTREME_LAYOUT_COORD
        and abs(mv) <= EXTREME_LAYOUT_COORD
    )


def fast_child_is_extreme(fc: FastChild, margins_safe: Bool, total: Float32) -> Bool:
    return (
        (not margins_safe)
        or abs(fc.main) > EXTREME_LAYOUT_COORD
        or abs(fc.cross) > EXTREME_LAYOUT_COORD
        or abs(total) > EXTREME_LAYOUT_COORD
    )


def fast_cross_offset(eff_inner: Float32, outer_cross: Float32, aself: AlignItems) -> Float32:
    var free_c = eff_inner - outer_cross
    var kw = resolve_self_alignment_safety(aself, free_c < 0.0)
    if kw == AlignItemsKeyword.End or kw == AlignItemsKeyword.FlexEnd:
        return free_c
    if kw == AlignItemsKeyword.Center:
        return free_c * 0.5
    return 0.0


def cross_pos_is_finite(
    inset_start: Float32,
    eff_inner: Float32,
    cross: Float32,
    margin_start: Float32,
    margin_end: Float32,
    aself: AlignItems,
) -> Bool:
    var outer = cross + (margin_start + margin_end)
    var free_c = eff_inner - outer
    if not is_finite(outer) or not is_finite(free_c):
        return False
    var off_c = Float32(0.0)
    var kw = resolve_self_alignment_safety(aself, free_c < 0.0)
    if kw == AlignItemsKeyword.End or kw == AlignItemsKeyword.FlexEnd:
        off_c = free_c
    elif kw == AlignItemsKeyword.Center:
        off_c = free_c * 0.5
    return is_finite(inset_start + off_c + margin_start)


@fieldwise_init
struct GrowResult(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var grow_free: Float32
    var free_main: Float32
    var extreme: Bool


def finalize_fast_grow(
    fcs: List[FastChild],
    active_count: Int,
    eff_inner_main: Float32,
    total_gap: Float32,
    total_main: Float32,
    total_grow: Float32,
    is_col: Bool,
    extreme0: Bool,
) -> GrowResult:
    var extreme = extreme0
    var bad = GrowResult(False, 0.0, 0.0, False)
    if not is_finite(total_grow) or not is_finite(total_main) or total_main > eff_inner_main:
        return bad
    var raw_free = eff_inner_main - total_main
    var grow_free = Float32(0.0)
    if total_main < eff_inner_main:
        if total_grow < 1.0:
            grow_free = min(raw_free * total_grow, raw_free)
        else:
            grow_free = raw_free
    if not is_finite(raw_free) or not is_finite(grow_free):
        return bad
    var used_items = Float32(0.0)
    for k in range(active_count):
        var fc = fcs[k]
        var main = resolved_fast_main(fc.main, fc.flex_grow, grow_free, total_grow)
        var mm = (fc.margin.top + fc.margin.bottom) if is_col else (fc.margin.left + fc.margin.right)
        var outer_m = main + mm
        if not is_finite(main) or not is_finite(outer_m) or (fc.flex_grow > 0.0 and main < fc.cpb_main):
            return bad
        used_items += outer_m
        if abs(main) > EXTREME_LAYOUT_COORD or abs(outer_m) > EXTREME_LAYOUT_COORD or abs(used_items) > EXTREME_LAYOUT_COORD:
            extreme = True
    var free_main = eff_inner_main - (total_gap + used_items)
    if is_finite(used_items) and is_finite(free_main):
        return GrowResult(True, grow_free, free_main, extreme)
    return bad


def record_fast_child(
    mut store: LayoutStore,
    cs_idx: Int,
    cx: Float32,
    cy: Float32,
    fc: FastChild,
    lo: LayoutOutput,
    border: Rc,
    is_scroll: Bool,
    mut oof: List[OofCandidate],
    mut overflow_rect: Rc,
) -> Sz:
    var size = lo.size
    store.write_box(cs_idx, BoxLayout(cx, cy, size.width, size.height, fc.inset_l, fc.inset_t, fc.inset_r, fc.inset_b))
    for n in range(len(lo.oof_candidates)):
        var c = lo.oof_candidates[n]
        c.translate(cx, cy)
        oof.append(c)
    overflow_rect = rc_union(
        overflow_rect,
        compute_scrollable_overflow_contribution(
            Point[Float32](cx - border.left, cy - border.top),
            size,
            lo.scrollable_overflow_rect,
            fc.ov_x,
            fc.ov_y,
            fc.contain,
            is_scroll,
        ),
    )
    return size


# ---------------------------------------------------------------- auto-height safety walk
comptime AH_UNKNOWN: UInt8 = 0
comptime AH_OK: UInt8 = 1
comptime AH_NO: UInt8 = 2
comptime AH_MASK: UInt8 = 3
comptime SHIFT_FALSE: UInt8 = 0
comptime SHIFT_TRUE: UInt8 = 2
comptime SHIFT_TWO_PASS_ROW: UInt8 = 4
comptime SHIFT_MONO: UInt8 = 6


def _memo_get(b: UInt8, shift: UInt8) -> UInt8:
    return (b >> shift) & AH_MASK


def _memo_set(mut store: LayoutStore, idx: Int, shift: UInt8, val: UInt8):
    store.height_mono[idx] = (store.height_mono[idx] & ~(AH_MASK << shift)) | ((val & AH_MASK) << shift)


def _memo_lookup_safe(b: UInt8, node_def: Bool) -> UInt8:
    var direct = _memo_get(b, SHIFT_TRUE if node_def else SHIFT_FALSE)
    if direct != AH_UNKNOWN:
        return direct
    if (not node_def) and _memo_get(b, SHIFT_TRUE) == AH_OK:
        return AH_OK
    if node_def and _memo_get(b, SHIFT_FALSE) == AH_NO:
        return AH_NO
    return AH_UNKNOWN


def ensure_height_memo(mut store: LayoutStore):
    var n = len(store.styles)
    while len(store.height_mono) < n:
        store.height_mono.append(0)


def style_ignores_parent_height(st: LayoutStyle) -> Bool:
    return (
        (not st.aspect_ratio().s)
        and (not st.size().height.uses_percentage())
        and (not st.min_size().height.uses_percentage())
        and (not st.max_size().height.uses_percentage())
    )


def _def_finite_lp(r: Len) -> Bool:
    return (r.is_length() or r.is_percent()) and is_finite(r.value)


def _is_zero_lp(r: Len) -> Bool:
    return (r.is_length() or r.is_percent()) and r.value == 0.0


def _has_zero_vert_pb(st: LayoutStyle) -> Bool:
    var p = st.padding()
    var b = st.border()
    return _is_zero_lp(p.top) and _is_zero_lp(p.bottom) and _is_zero_lp(b.top) and _is_zero_lp(b.bottom)


def _row_child_main_definite(gc: LayoutStyle) -> Bool:
    var fb = gc.flex_basis()
    var main_def = _def_finite_lp(fb) or (fb.is_auto() and _def_finite_lp(gc.size().width))
    return main_def and (
        (gc.flex_grow() == 0.0 and gc.flex_shrink() == 0.0 and fb.is_auto())
        or _def_finite_lp(gc.min_size().width)
        or gc.overflow_x.is_scroll_container()
    )


def _is_ac_start_like(k: AlignContentKeyword) -> Bool:
    return (
        k == AlignContentKeyword.Normal
        or k == AlignContentKeyword.Stretch
        or k == AlignContentKeyword.Start
        or k == AlignContentKeyword.FlexStart
    )


def _row_relax_allowed(cs: LayoutStyle, align_items: AlignItems) -> Bool:
    return (
        cs.flex_direction() == FlexDirection.Row
        and cs.direction() == Direction.Ltr
        and align_items.keyword != AlignItemsKeyword.Baseline
        and _has_zero_vert_pb(cs)
        and cs.box_sizing() == BoxSizing.BorderBox
        and _is_ac_start_like(cs.align_content().keyword)
    )


@fieldwise_init
struct _AhHeader(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var is_row: Bool
    var row_relax_ok: Bool
    var align_items: AlignItems


def _auto_height_header(cs: LayoutStyle, node_def: Bool) -> _AhHeader:
    var none = _AhHeader(False, False, False, AlignItems.new(AlignItemsKeyword.Stretch))
    if (
        cs.display() != Display.Flex
        or cs.flex_wrap() != FlexWrap.NoWrap
        or cs.gap().height.is_percent()
        or (cs.overflow_x == Overflow.Scroll and cs.scrollbar_width() != 0.0)
    ):
        return none
    var dir = cs.flex_direction()
    var is_row = dir.is_row()
    var align_items = resolve_normal_alignment_fp(cs.align_items())
    var row_relax_ok = is_row and _row_relax_allowed(cs, align_items)
    if node_def:
        if is_row:
            if not row_relax_ok:
                return none
        else:
            var jk = cs.justify_content().keyword
            if dir != FlexDirection.Column or not (
                jk == AlignContentKeyword.Normal
                or jk == AlignContentKeyword.FlexStart
                or jk == AlignContentKeyword.Start
            ):
                return none
    return _AhHeader(True, is_row, row_relax_ok, align_items)


def _raw_is_neg_or_non_finite(r: Len) -> Bool:
    if r.is_auto():
        return False
    return (not is_finite(r.value)) or r.value < 0.0


def node_height_monotonic(st: LayoutStyle, has_children: Bool) -> Bool:
    var fg = st.flex_grow()
    var fs = st.flex_shrink()
    var asf = st.align_self()
    if (
        st.aspect_ratio().s
        or not is_finite(fg)
        or fg < 0.0
        or not is_finite(fs)
        or fs < 0.0
        or (asf.s and asf.v.keyword == AlignItemsKeyword.Baseline)
    ):
        return False
    if has_children and (
        st.display() != Display.Flex
        or st.flex_wrap() != FlexWrap.NoWrap
        or st.whole_rows_column()
        or st.align_items().keyword == AlignItemsKeyword.Baseline
        or _raw_is_neg_or_non_finite(st.gap().height)
    ):
        return False
    var pad = st.padding()
    if _raw_is_neg_or_non_finite(pad.top) or _raw_is_neg_or_non_finite(pad.bottom):
        return False
    var m = st.margin()
    var b = st.border()
    var sw = st.scrollbar_width()
    var mt = m.top
    var mb = m.bottom
    var zero_or_auto_t = mt.is_auto() or _is_zero_lp(mt)
    var zero_or_auto_b = mb.is_auto() or _is_zero_lp(mb)
    if (
        _raw_is_neg_or_non_finite(mt)
        or _raw_is_neg_or_non_finite(mb)
        or ((not (zero_or_auto_t and zero_or_auto_b)) and not st.max_size().height.is_auto())
        or _raw_is_neg_or_non_finite(b.top)
        or _raw_is_neg_or_non_finite(b.bottom)
        or not is_finite(sw)
        or sw < 0.0
    ):
        return False
    return True


def subtree_height_monotonic(mut store: LayoutStore, root: Int) -> Bool:
    ensure_height_memo(store)
    var v = _memo_get(store.height_mono[root], SHIFT_MONO)
    if v != AH_UNKNOWN:
        return v == AH_OK
    if store.styles[root].display() == Display.None_:
        _memo_set(store, root, SHIFT_MONO, AH_OK)
        return True
    var c_len = Int(store.child_len[root])
    if not node_height_monotonic(store.styles[root], c_len > 0):
        _memo_set(store, root, SHIFT_MONO, AH_NO)
        return False
    var c_start = Int(store.child_start[root])
    for j in range(c_len):
        var ci = Int(store.curr_children[c_start + j])
        if store.styles[ci].position().is_out_of_flow() or store.styles[ci].display() == Display.None_:
            continue
        if not subtree_height_monotonic(store, ci):
            _memo_set(store, root, SHIFT_MONO, AH_NO)
            return False
    _memo_set(store, root, SHIFT_MONO, AH_OK)
    return True


def two_pass_kdef_invariant_row(mut store: LayoutStore, node: Int) -> Bool:
    ensure_height_memo(store)
    var v = _memo_get(store.height_mono[node], SHIFT_TWO_PASS_ROW)
    if v != AH_UNKNOWN:
        return v == AH_OK
    var ok = False
    var c_len = Int(store.child_len[node])
    var align_items = resolve_normal_alignment_fp(store.styles[node].align_items())
    var header_ok = (
        c_len > 0
        and not (len(store.scroll_cull_targets) > 0 and store.is_scroll_cull_node(node))
        and store.styles[node].display() == Display.Flex
        and store.styles[node].flex_wrap() == FlexWrap.NoWrap
        and store.styles[node].flex_direction() == FlexDirection.Row
        and store.styles[node].direction() == Direction.Ltr
        and store.styles[node].box_sizing() == BoxSizing.BorderBox
        and (not store.styles[node].aspect_ratio().s)
        and style_ignores_parent_height(store.styles[node])
        and (not store.styles[node].gap().height.is_percent())
        and (not (store.styles[node].overflow_x == Overflow.Scroll and store.styles[node].scrollbar_width() != 0.0))
        and align_items.keyword != AlignItemsKeyword.Baseline
    )
    if header_ok:
        var c_start = Int(store.child_start[node])
        var children_ok = True
        for j in range(c_len):
            var gi = Int(store.curr_children[c_start + j])
            if store.styles[gi].display() == Display.None_ or store.styles[gi].position().is_out_of_flow():
                continue
            var asf = store.styles[gi].align_self()
            var a = align_items
            if asf.s:
                a = asf.v
            if (
                store.styles[gi].aspect_ratio().s
                or not _row_child_main_definite(store.styles[gi])
                or resolve_normal_alignment_fp(a).keyword == AlignItemsKeyword.Baseline
            ):
                children_ok = False
                break
        ok = children_ok and subtree_height_monotonic(store, node)
    _memo_set(store, node, SHIFT_TWO_PASS_ROW, AH_OK if ok else AH_NO)
    return ok


comptime CC_ACCEPT: Int = 0
comptime CC_REJECT: Int = 1
comptime CC_RECURSE: Int = 2
comptime CC_RECURSE_TWO_PASS: Int = 3


def _classify_auto_height_child(
    cs_whole_rows: Bool,
    is_row: Bool,
    row_relax_ok: Bool,
    align_items: AlignItems,
    node_def: Bool,
    gc: LayoutStyle,
    gc_len: Int,
) -> Int:
    if gc.display() == Display.None_ or gc.position().is_out_of_flow():
        return CC_ACCEPT
    var auto_vm: Bool
    var auto_hm: Bool
    if gc.position() == Position.Relative:
        var ins = gc.inset()
        if ins.top.uses_percentage() or ins.bottom.uses_percentage():
            return CC_REJECT
    var m = gc.margin()
    auto_vm = m.top.is_auto() or m.bottom.is_auto()
    auto_hm = m.left.is_auto() or m.right.is_auto()
    if node_def and (not is_row) and auto_vm:
        return CC_REJECT
    var h_raw = gc.size().height
    var asf = gc.align_self()
    var a = align_items
    if asf.s:
        a = asf.v
    var aself = resolve_normal_alignment_fp(a).keyword
    if is_row:
        if not style_ignores_parent_height(gc):
            return CC_REJECT
        if (not node_def) and gc_len == 0 and h_raw.is_length() and is_finite(h_raw.value):
            return CC_ACCEPT
        if (
            (not row_relax_ok)
            or aself == AlignItemsKeyword.Baseline
            or not _row_child_main_definite(gc)
            or (gc_len > 0 and gc.display() != Display.Flex)
        ):
            return CC_REJECT
        if h_raw.is_length() and is_finite(h_raw.value) and h_raw.value >= 0.0:
            return CC_ACCEPT
        if h_raw.is_auto() and node_height_monotonic(gc, gc_len > 0):
            if aself == AlignItemsKeyword.Stretch and not auto_vm:
                return CC_ACCEPT
            if (
                gc_len > 0
                and gc.flex_direction() == FlexDirection.Column
                and gc.min_size().height.is_auto()
                and gc.max_size().height.is_auto()
            ):
                return CC_RECURSE
        return CC_REJECT
    elif node_def:
        var fb_raw = gc.flex_basis()
        if (
            (not style_ignores_parent_height(gc))
            or gc.flex_grow() != 0.0
            or gc.flex_shrink() != 0.0
            or not (h_raw.is_auto() or (h_raw.is_length() and is_finite(h_raw.value)))
            or not (fb_raw.is_auto() or (fb_raw.is_length() and is_finite(fb_raw.value)))
        ):
            return CC_REJECT
        if gc_len == 0:
            return CC_ACCEPT
        if (
            cs_whole_rows
            or gc.display() != Display.Flex
            or not node_height_monotonic(gc, True)
            or not gc.min_size().height.is_auto()
            or not gc.max_size().height.is_auto()
        ):
            return CC_REJECT
        if h_raw.is_length() and h_raw.value >= 0.0 and (fb_raw.is_auto() or fb_raw.value == h_raw.value):
            return CC_ACCEPT
        var def_w = _def_finite_lp(gc.size().width) or (
            gc.size().width.is_auto() and (not auto_hm) and aself == AlignItemsKeyword.Stretch
        )
        if h_raw.is_auto() and fb_raw.is_auto() and def_w:
            return CC_RECURSE_TWO_PASS
        return CC_REJECT
    elif gc.flex_grow() != 0.0:
        return CC_REJECT
    else:
        return CC_ACCEPT


def _auto_height_container_safe(mut store: LayoutStore, node: Int, node_def: Bool) -> Bool:
    ensure_height_memo(store)
    var shift = SHIFT_TRUE if node_def else SHIFT_FALSE
    var m = _memo_lookup_safe(store.height_mono[node], node_def)
    if m == AH_OK:
        return True
    if m == AH_NO:
        return False
    var hdr = _auto_height_header(store.styles[node], node_def)
    if (not hdr.ok) or (len(store.scroll_cull_targets) > 0 and store.is_scroll_cull_node(node)):
        _memo_set(store, node, shift, AH_NO)
        return False
    var cs_whole_rows = store.styles[node].whole_rows_column()
    var c_start = Int(store.child_start[node])
    var c_len = Int(store.child_len[node])
    for j in range(c_len):
        var gc = Int(store.curr_children[c_start + j])
        var gc_len = Int(store.child_len[gc])
        var check = _classify_auto_height_child(
            cs_whole_rows, hdr.is_row, hdr.row_relax_ok, hdr.align_items, node_def, store.styles[gc], gc_len
        )
        if check == CC_ACCEPT:
            continue
        if check == CC_REJECT:
            _memo_set(store, node, shift, AH_NO)
            return False
        var mm = _memo_lookup_safe(store.height_mono[gc], True)
        if mm == AH_OK:
            continue
        if mm == AH_NO:
            if check == CC_RECURSE_TWO_PASS and two_pass_kdef_invariant_row(store, gc):
                continue
            _memo_set(store, node, shift, AH_NO)
            return False
        if _auto_height_container_safe(store, gc, True):
            continue
        if (not hdr.is_row) and node_def and two_pass_kdef_invariant_row(store, gc):
            continue
        _memo_set(store, node, shift, AH_NO)
        return False
    _memo_set(store, node, shift, AH_OK)
    return True


def auto_height_child_safe(mut store: LayoutStore, child: Int, fc: FastChild, definite_parent_h: Bool) -> Bool:
    if Int(store.child_len[child]) == 0:
        return (
            fc.non_neg_pb
            and fc.inset_l == 0.0
            and fc.inset_r == 0.0
            and (fc.ov_y != Overflow.Scroll or fc.scrollbar_width == 0.0)
        )
    ensure_height_memo(store)
    var v = _memo_lookup_safe(store.height_mono[child], definite_parent_h)
    if v != AH_UNKNOWN:
        return v == AH_OK
    return _auto_height_container_safe(store, child, definite_parent_h)
