# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/solver/aspect.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Sizing 4 post-clamp `aspect_ratio` transfer helpers for containers, flex items and grid items."""
from std.math import floor
from rune_layout.geom import (
    Opt,
    apply_aspect_ratio,
    osz_add,
    osz_sub,
    osz_clamp,
    osz_max,
    Size,
    Rect,
    Sz,
    OSz,
    Rc,
    fopt,
    fnn,
    fz,
    is_finite,
    fclamp_o,
    osz_finite,
    rc_add,
    rc_sum_axes,
)
from rune_layout.length import Len, LenSize, resolve_rect_or_zero, resolve_size
from rune_layout.types import LayoutInput, Display, BoxSizing, Overflow, SizingMode, FlexDirection, Direction
from rune_layout.style import LayoutStyle


def valid_ratio(st: LayoutStyle) -> Opt:
    var r = st.aspect_ratio()
    if r.s and is_finite(r.v) and r.v > 0.0:
        return r
    return Opt.none()


@fieldwise_init
struct AspectOverride(Copyable, ImplicitlyCopyable):
    """`Option<AspectOverride>` (present when `has`): overridden `size` and `aspect_ratio`."""

    var has: Bool
    var size: LenSize
    var aspect_ratio: Opt


def _no_override() -> AspectOverride:
    return AspectOverride(False, LenSize(Len.auto(), Len.auto()), Opt.none())


def axis_len(s: LenSize, width: Bool) -> Len:
    return s.width if width else s.height


def set_axis_len(mut s: LenSize, width: Bool, v: Len):
    if width:
        s.width = v
    else:
        s.height = v


def axis_opt(s: OSz, width: Bool) -> Opt:
    return s.width if width else s.height


def _finite_rect_non_neg(r: Rc) -> Rc:
    return Rc(fnn(r.left), fnn(r.right), fnn(r.top), fnn(r.bottom))


def pb_axis(st: LayoutStyle, parent_width: Opt, is_width: Bool) -> Float32:
    var pw = fopt(parent_width)
    var padding = _finite_rect_non_neg(resolve_rect_or_zero(st.padding(), pw))
    var border = _finite_rect_non_neg(resolve_rect_or_zero(st.border(), pw))
    var s = rc_sum_axes(_finite_rect_non_neg(rc_add(padding, border)))
    var w = fnn(s.width)
    var h = fnn(s.height)
    return w if is_width else h


def border_box_floor(st: LayoutStyle, parent_width: Opt, is_width: Bool) -> Float32:
    if st.box_sizing() == BoxSizing.BorderBox:
        return pb_axis(st, parent_width, is_width)
    return 0.0


def round_len(d: Len) -> Len:
    """`round_dim` / `round_lpa`: round a `Length` to the nearest whole pixel (`floor(v + 0.5)`)."""
    if d.is_length():
        return Len.length(floor(d.value + 0.5))
    return d


def container_aspect_override(
    st: LayoutStyle, parent_size0: OSz, known_dimensions0: OSz, sizing_mode: SizingMode
) -> AspectOverride:
    if sizing_mode != SizingMode.InherentSize:
        return _no_override()
    var ratio_o = valid_ratio(st)
    if not ratio_o.s:
        return _no_override()
    var ratio = ratio_o.v
    var parent_size = osz_finite(parent_size0)
    var known_dimensions = osz_finite(known_dimensions0)
    var raw_size = st.size()
    var res_w = fopt(raw_size.width.resolve_to_option(parent_size.width))
    var res_h = fopt(raw_size.height.resolve_to_option(parent_size.height))
    var eff_w = known_dimensions.width.or_(res_w)
    var eff_h = known_dimensions.height.or_(res_h)
    var w_def: Bool
    if eff_w.s and eff_h.s:
        return AspectOverride(True, raw_size, Opt.none())
    elif (not eff_w.s) and (not eff_h.s):
        return _no_override()
    elif eff_w.s:
        w_def = True
    else:
        w_def = False
    var is_content_box = st.box_sizing() == BoxSizing.ContentBox
    var pb_def = pb_axis(st, parent_size.width, w_def)
    var val: Float32
    var kd = axis_opt(known_dimensions, w_def)
    if kd.s:
        val = max(kd.v - pb_def, 0.0) if is_content_box else kd.v
    elif w_def:
        if not res_w.s:
            return _no_override()
        val = res_w.v
    else:
        if not res_h.s:
            return _no_override()
        val = res_h.v
    var min_v = axis_len(st.min_size(), w_def)
    var max_v = axis_len(st.max_size(), w_def)
    var parent_axis = axis_opt(parent_size, w_def)
    var min_r = fopt(min_v.resolve_to_option(parent_axis))
    var max_r = fopt(max_v.resolve_to_option(parent_axis))
    if max_r.s:
        max_r = Opt.of(max(max_r.v, min_r.v) if min_r.s else max_r.v)
    var floor_v = Float32(0.0) if is_content_box else pb_def
    var clamped = max(fclamp_o(val, min_r, max_r), floor_v)
    var transferred = clamped / ratio if w_def else clamped * ratio
    if not is_finite(transferred):
        return AspectOverride(True, raw_size, Opt.none())
    var size = raw_size
    set_axis_len(size, not w_def, Len.length(transferred))
    return AspectOverride(True, size, Opt.none())


def resolve_container_size_and_ratio(
    st: LayoutStyle, parent_size: OSz, known_dimensions: OSz, sizing_mode: SizingMode
) -> Tuple[LenSize, Opt]:
    var ov = container_aspect_override(st, parent_size, known_dimensions, sizing_mode)
    if ov.has:
        return (ov.size, ov.aspect_ratio)
    return (st.size(), valid_ratio(st))


# ------------------------------------------------------------------------------ grid items
@fieldwise_init
struct GridChildSizing(Copyable, ImplicitlyCopyable):
    var size: LenSize
    var min_size: LenSize
    var max_size: LenSize
    var aspect_ratio: Opt


def _tighten_len(mut target: Len, transferred: Float32, is_max: Bool) -> Bool:
    if not is_finite(transferred):
        return False
    var replace = False
    if target.is_auto():
        replace = True
    elif target.is_length():
        replace = (not is_finite(target.value)) or (transferred < target.value if is_max else transferred > target.value)
    if replace:
        target = Len.length(transferred)
    return replace


def _dim_def_value(d: Len) -> Bool:
    return (d.is_length() or d.is_percent()) and is_finite(d.value)


def grid_child_aspect_override(st: LayoutStyle) -> Tuple[Bool, GridChildSizing]:
    var none = (False, GridChildSizing(st.size(), st.min_size(), st.max_size(), Opt.none()))
    var ratio_o = valid_ratio(st)
    if not ratio_o.s:
        return none
    if st.position().is_out_of_flow() or st.display() == Display.None_:
        return none
    var ratio = ratio_o.v
    var raw_size = st.size()
    var raw_min = st.min_size()
    var raw_max = st.max_size()
    var w_def = _dim_def_value(raw_size.width)
    var h_def = _dim_def_value(raw_size.height)
    var def_w: Bool
    if w_def and h_def:
        return (True, GridChildSizing(raw_size, raw_min, raw_max, Opt.none()))
    elif (not w_def) and (not h_def):
        return none
    elif w_def:
        def_w = True
    else:
        def_w = False
    var pb = border_box_floor(st, Opt.none(), def_w)
    var def_exp = axis_len(raw_size, def_w)
    var def_min = axis_len(raw_min, def_w)
    var def_max = axis_len(raw_max, def_w)
    var min_v = fopt(def_min.resolve_to_option(Opt.none()))
    var max_v = fopt(def_max.resolve_to_option(Opt.none()))
    if max_v.s:
        max_v = Opt.of(max(max_v.v, min_v.v) if min_v.s else max_v.v)
    if (
        def_exp.is_length()
        and is_finite(def_exp.value)
        and (def_min.is_auto() or min_v.s)
        and (def_max.is_auto() or max_v.s)
    ):
        var clamped = max(fclamp_o(def_exp.value, min_v, max_v), pb)
        var transferred = clamped / ratio if def_w else clamped * ratio
        var size = raw_size
        if is_finite(transferred):
            set_axis_len(size, not def_w, Len.length(transferred))
        return (True, GridChildSizing(size, raw_min, raw_max, Opt.none()))
    var min_size = raw_min
    var max_size = raw_max
    var changed = False
    if max_v.s:
        var base = max(max_v.v, min_v.v) if min_v.s else max_v.v
        var m = max(base, pb)
        var transferred = m / ratio if def_w else m * ratio
        if is_finite(transferred):
            var tgt = axis_len(max_size, not def_w)
            var ch = _tighten_len(tgt, transferred, True)
            set_axis_len(max_size, not def_w, tgt)
            changed = changed or ch
    if min_v.s:
        var m = max(min_v.v, pb)
        var transferred = m / ratio if def_w else m * ratio
        if is_finite(transferred):
            var tgt = axis_len(min_size, not def_w)
            var ch = _tighten_len(tgt, transferred, False)
            set_axis_len(min_size, not def_w, tgt)
            changed = changed or ch
    if changed:
        return (True, GridChildSizing(raw_size, min_size, max_size, Opt.of(ratio)))
    return none


def resolve_grid_child_sizing(st: LayoutStyle) -> GridChildSizing:
    var r = grid_child_aspect_override(st)
    if r[0]:
        return r[1]
    return GridChildSizing(st.size(), st.min_size(), st.max_size(), valid_ratio(st))


# ------------------------------------------------------------------------------ flex items
@fieldwise_init
struct FlexChildSizing(Copyable, ImplicitlyCopyable):
    var size: LenSize
    var min_size: LenSize
    var max_size: LenSize
    var flex_basis: Len
    var aspect_ratio: Opt


@fieldwise_init
struct FlexAspectOverride(Copyable, ImplicitlyCopyable):
    """`Option<FlexAspectOverride>` (present when `has`)."""

    var has: Bool
    var size: LenSize
    var min_size: LenSize
    var flex_basis: Len
    var aspect_ratio: Opt


def _round_if(v: Float32, rnd: Bool) -> Float32:
    return floor(v + 0.5) if rnd else v


def _raw_override(size: LenSize, min_size: LenSize, fb: Len) -> FlexAspectOverride:
    return FlexAspectOverride(True, size, min_size, fb, Opt.none())


def flex_child_aspect_override(
    row: Bool,
    node_inner_width: Opt,
    pct_res: OSz,
    child: LayoutStyle,
    round_height: Bool,
) -> FlexAspectOverride:
    var none = FlexAspectOverride(False, LenSize(Len.auto(), Len.auto()), LenSize(Len.auto(), Len.auto()), Len.auto(), Opt.none())
    var ratio_o = valid_ratio(child)
    if not ratio_o.s:
        return none
    var ratio = ratio_o.v
    if child.position().is_out_of_flow() or child.display() == Display.None_:
        return none
    var round_main = round_height and (not row)
    var main_basis = axis_opt(pct_res, row)
    var cross_basis = axis_opt(pct_res, not row)

    var raw_size = child.size()
    var raw_min = child.min_size()
    var raw_max = child.max_size()
    var raw_fb = child.flex_basis()
    if round_height:
        raw_size.height = round_len(raw_size.height)
        raw_min.height = round_len(raw_min.height)
        raw_max.height = round_len(raw_max.height)
        raw_fb = round_len(raw_fb)
    var res_main = fopt(axis_len(raw_size, row).resolve_to_option(main_basis))
    var res_cross = fopt(axis_len(raw_size, not row).resolve_to_option(cross_basis))
    if res_main.s and res_cross.s:
        return _raw_override(raw_size, raw_min, raw_fb)
    if (not res_main.s) and (not res_cross.s):
        return none
    if not res_main.s:
        var cross_val = res_cross.v
        var min_c = fopt(axis_len(raw_min, not row).resolve_to_option(cross_basis))
        var max_c = fopt(axis_len(raw_max, not row).resolve_to_option(cross_basis))
        if max_c.s:
            max_c = Opt.of(max(max_c.v, min_c.v) if min_c.s else max_c.v)
        var floor_c = border_box_floor(child, node_inner_width, not row)
        var clamped_c = max(fclamp_o(cross_val, min_c, max_c), floor_c)
        var transferred = clamped_c * ratio if row else clamped_c / ratio
        if not is_finite(transferred):
            return _raw_override(raw_size, raw_min, raw_fb)
        var fb_res = fopt(raw_fb.resolve_to_option(main_basis))
        var min_m = fopt(axis_len(raw_min, row).resolve_to_option(main_basis))
        var max_m = fopt(axis_len(raw_max, row).resolve_to_option(main_basis))
        if max_m.s:
            max_m = Opt.of(max(max_m.v, min_m.v) if min_m.s else max_m.v)
        if fb_res.s or raw_fb.is_stretch():
            var min_size = raw_min
            var ov_m = child.overflow_x if row else child.overflow_y
            if axis_len(raw_min, row).is_auto() and (ov_m == Overflow.Visible or ov_m == Overflow.Clip):
                var auto_min = min(transferred, max_m.v) if max_m.s else transferred
                set_axis_len(min_size, row, Len.length(_round_if(auto_min, round_main)))
            return _raw_override(raw_size, min_size, raw_fb)
        if child.flex_grow() == 0.0 and child.flex_shrink() == 0.0:
            transferred = fclamp_o(transferred, min_m, max_m)
        var size = raw_size
        set_axis_len(size, row, Len.length(_round_if(transferred, round_main)))
        var flex_basis = raw_fb
        if raw_fb.is_percent() or raw_fb.is_content():
            flex_basis = Len.auto()
        return _raw_override(size, raw_min, flex_basis)
    # (Some(main), None)
    if child.flex_grow() != 0.0 or child.flex_shrink() != 0.0:
        return none
    var main_val = res_main.v
    var min_m = fopt(axis_len(raw_min, row).resolve_to_option(main_basis))
    var max_m = fopt(axis_len(raw_max, row).resolve_to_option(main_basis))
    if max_m.s:
        max_m = Opt.of(max(max_m.v, min_m.v) if min_m.s else max_m.v)
    var floor_m = border_box_floor(child, node_inner_width, row)
    var clamped_m = max(fclamp_o(main_val, min_m, max_m), floor_m)
    var transferred = clamped_m / ratio if row else clamped_m * ratio
    if not is_finite(transferred):
        return _raw_override(raw_size, raw_min, raw_fb)
    if abs(clamped_m - main_val) == 0.0:
        return none
    var size = raw_size
    set_axis_len(size, row, Len.length(_round_if(clamped_m, round_main)))
    return FlexAspectOverride(True, size, raw_min, raw_fb, Opt.of(ratio))


def _finite_sum_axes(r: Rc) -> Sz:
    return Sz(fnn(r.left + r.right), fnn(r.top + r.bottom))


def _sanitize_axis(lo: Opt, hi: Opt) -> Opt:
    """sanitize_min_max, max side: hi.max(lo) when both present."""
    var h = fopt(hi)
    var l = fopt(lo)
    if l.s and h.s:
        return Opt.of(max(h.v, l.v))
    return h


def flex_parent_resolution(
    row: Bool, st: LayoutStyle, parent_size0: OSz, known0: OSz, kd_def_w: Bool, kd_def_h: Bool, sizing_mode: SizingMode
) -> Tuple[Opt, OSz]:
    """Port of `flex_parent_resolution`: re-derives the parent's inner size with every non-finite value sanitised.
    Returns (node_inner.width, pct_res)."""
    var parent_size = osz_finite(parent_size0)
    var known = osz_finite(known0)
    var padding = _finite_rect_non_neg(resolve_rect_or_zero(st.padding(), parent_size.width))
    var border = _finite_rect_non_neg(resolve_rect_or_zero(st.border(), parent_size.width))
    var pb_rect = _finite_rect_non_neg(rc_add(padding, border))
    var pb_sum = _finite_sum_axes(pb_rect)
    var adj = pb_sum if st.box_sizing() == BoxSizing.ContentBox else Sz(0.0, 0.0)
    var er = resolve_container_size_and_ratio(st, parent_size0, known0, sizing_mode)
    var eff_size = er[0]
    var eff_ratio = er[1]
    var mn = osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.min_size(), parent_size)), eff_ratio), adj)
    var mx = osz_add(apply_aspect_ratio(osz_finite(resolve_size(st.max_size(), parent_size)), eff_ratio), adj)
    var min_size = OSz(fopt(mn.width), fopt(mn.height))
    var max_size = OSz(_sanitize_axis(mn.width, mx.width), _sanitize_axis(mn.height, mx.height))
    var clamped_style = OSz(Opt.none(), Opt.none())
    if sizing_mode == SizingMode.InherentSize:
        var t = osz_add(apply_aspect_ratio(osz_finite(resolve_size(eff_size, parent_size)), eff_ratio), adj)
        clamped_style = osz_clamp(osz_finite(t), min_size, max_size)
    var mm_w = Opt.none()
    if min_size.width.s and max_size.width.s and max_size.width.v <= min_size.width.v:
        mm_w = min_size.width
    var mm_h = Opt.none()
    if min_size.height.s and max_size.height.s and max_size.height.v <= min_size.height.v:
        mm_h = min_size.height
    var dflt = osz_max(OSz(mm_w.or_(clamped_style.width), mm_h.or_(clamped_style.height)), pb_sum)
    var node_outer = OSz(known.width.or_(dflt.width), known.height.or_(dflt.height))
    var sw = fnn(st.scrollbar_width())
    var gutter_x = sw if st.overflow_y == Overflow.Scroll else Float32(0.0)
    var gutter_y = sw if st.overflow_x == Overflow.Scroll else Float32(0.0)
    var inset = pb_rect
    inset.bottom = fnn(inset.bottom + gutter_y)
    if st.direction() == Direction.Ltr:
        inset.right = fnn(inset.right + gutter_x)
    else:
        inset.left = fnn(inset.left + gutter_x)
    var node_inner = osz_finite(osz_sub(node_outer, _finite_sum_axes(inset)))
    var def_w = kd_def_w or (not known.width.s)
    var def_h = kd_def_h or (not known.height.s)
    var pct_res = node_inner
    if not (def_w if row else def_h):
        if row:
            pct_res.width = Opt.none()
        else:
            pct_res.height = Opt.none()
    return (node_inner.width, pct_res)


def resolve_flex_child_sizing(
    row: Bool, st: LayoutStyle, input: LayoutInput, child: LayoutStyle, round_height: Bool
) -> FlexChildSizing:
    var size = child.size()
    var min_size = child.min_size()
    var max_size = child.max_size()
    var flex_basis = child.flex_basis()
    var ratio = valid_ratio(child)
    if round_height:
        size.height = round_len(size.height)
        min_size.height = round_len(min_size.height)
        max_size.height = round_len(max_size.height)
        flex_basis = round_len(flex_basis)
    if ratio.s:
        var pr = flex_parent_resolution(
            row, st, input.parent_size, input.known_dimensions,
            input.known_dimensions_are_definite.width, input.known_dimensions_are_definite.height, input.sizing_mode,
        )
        var ov = flex_child_aspect_override(row, pr[0], pr[1], child, round_height)
        if ov.has:
            return FlexChildSizing(ov.size, ov.min_size, max_size, ov.flex_basis, ov.aspect_ratio)
    return FlexChildSizing(size, min_size, max_size, flex_basis, ratio)
