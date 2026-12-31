# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/fast_cull_hardening.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast row/col sizing ignores min/max under content size and keeps inherent size.

Step 60.3 (upstream fast_cull_hardening.rs, 5 tests). Ported: 3 of 5 whole
(fast_row_and_fast_col_ignore_min_max_under_content_size_and_keep_inherent, for both row and column
directions; scroll_cull_matches_fast_col_sizing_and_overflow_contribution, all four parts (a) to (d);
non_finite_and_negative_insets_bail_out_of_cull_fast_row_and_fast_col, all parts).
The upstream closures (set_main, set_cross, set_min_main, set_max_main, main_len, build_scroll_list's
row_mut) become plain defs taking the direction flag or a prebuilt row style list. Each leaf and
container uses a fixed size, so the measure is unused (leaves are added with measure 0).
Not ported: culled_row_cache_clear_scopes_uniform_grid_overflow (needs the uniform-grid cache, step 60.11).
scroll_cull_sorts_and_deduplicates_pinned_children: ported in part (sort, dedup, culled_count, pinned rows laid
out, constructor edge cases). Open: its second stage, which sets pinned_children directly and expects
set_scroll_cull_targets to re-normalize them; the port's set_scroll_cull_targets (store/mod.mojo) only assigns.
Its measure-closure check of materialized rows is replaced by a box-height check on the pinned rows.
Ported later in step 60.3: non_finite_and_negative_insets_bail_out_of_cull_fast_row_and_fast_col. Its
fn-pointer case tables become integer case indices dispatched by `_apply_list_case`, `_apply_child_case`
and `_apply_fast_case`. Ported whole: 3 of 5; the sort test is ported in part (see above).
"""
from std.math import inf, isfinite, nan
from std.memory import bitcast
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import asz_max_content
from rune_layout.types import FlexDirection, AlignItems, AlignItemsKeyword, Overflow, BoxLayout
from rune_layout.length import Len
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, px, auto_, fixed_style, add_node, add_leaf, kids, layout_max


def _set_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_width(v)
    else:
        s.set_height(v)


def _set_cross(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_height(v)
    else:
        s.set_width(v)


def _set_min_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_min_width(v)
    else:
        s.set_min_height(v)


def _set_max_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_max_width(v)
    else:
        s.set_max_height(v)


def _leaf_style(is_row: Bool, main: Float32, cross: Float32) -> LayoutStyle:
    if is_row:
        return fixed_style(main, cross)
    return fixed_style(cross, main)


def _main_len(st: LayoutStore, id: SlotId, is_row: Bool) -> Float32:
    var b = st.box_layout(id)
    if is_row:
        return b.w
    return b.h


def _check_direction(is_row: Bool) raises:
    var dir = FlexDirection.Row if is_row else FlexDirection.Column

    # ContentSize ignores `min_*`: flex basis is 40 (not 200), so 360 free splits 180/180 -> 220/280.
    var st = LayoutStore()
    st.begin_commit()
    var leaf = add_leaf(st, 4, _leaf_style(is_row, 40.0, 20.0))
    var inner_s = LayoutStyle.rune_base(dir)
    _set_cross(inner_s, is_row, px(20))
    _set_min_main(inner_s, is_row, px(200))
    inner_s.set_flex_grow(1.0)
    var inner = add_node(st, 2, inner_s^, kids(leaf))
    var sib_s = LayoutStyle.rune_base(dir)
    _set_main(sib_s, is_row, px(100))
    _set_cross(sib_s, is_row, px(20))
    sib_s.set_flex_grow(1.0)
    var sib = add_node(st, 3, sib_s^, List[SlotId]())
    var root_s = LayoutStyle.rune_base(dir)
    _set_main(root_s, is_row, px(500))
    _set_cross(root_s, is_row, px(20))
    var root = add_node(st, 1, root_s^, kids(inner, sib))
    layout_max(st, root)
    approx(_main_len(st, inner, is_row), 220.0)
    approx(_main_len(st, sib, is_row), 280.0)

    # ContentSize ignores `max_*`: flex basis is 200 (not 80), so equal shrink in 100 yields 50/50.
    var st_sh = LayoutStore()
    st_sh.begin_commit()
    var leaf_sh = add_leaf(st_sh, 4, _leaf_style(is_row, 200.0, 20.0))
    var in_sh = LayoutStyle.rune_base(dir)
    _set_cross(in_sh, is_row, px(20))
    _set_min_main(in_sh, is_row, px(0))
    _set_max_main(in_sh, is_row, px(80))
    in_sh.set_flex_shrink(1.0)
    var inner_sh = add_node(st_sh, 2, in_sh^, kids(leaf_sh))
    var sib_sh = LayoutStyle.rune_base(dir)
    _set_main(sib_sh, is_row, px(200))
    _set_cross(sib_sh, is_row, px(20))
    _set_min_main(sib_sh, is_row, px(0))
    sib_sh.set_flex_shrink(1.0)
    var sibling_sh = add_node(st_sh, 3, sib_sh^, List[SlotId]())
    var root_sh = LayoutStyle.rune_base(dir)
    _set_main(root_sh, is_row, px(100))
    _set_cross(root_sh, is_row, px(20))
    var r_sh = add_node(st_sh, 1, root_sh^, kids(inner_sh, sibling_sh))
    layout_max(st_sh, r_sh)
    approx(_main_len(st_sh, inner_sh, is_row), 50.0)
    approx(_main_len(st_sh, sibling_sh, is_row), 50.0)

    # InherentSize still honors `min_*` (200) and `max_*` (25) on standalone auto-main containers.
    _check_inherent(is_row, True, 200.0, 200.0)
    _check_inherent(is_row, False, 25.0, 25.0)


def _check_inherent(is_row: Bool, use_min: Bool, v: Float32, expected: Float32) raises:
    var dir = FlexDirection.Row if is_row else FlexDirection.Column
    var ist = LayoutStore()
    ist.begin_commit()
    var c = add_leaf(ist, 2, _leaf_style(is_row, 40.0, 20.0))
    var rs = LayoutStyle.rune_base(dir)
    _set_cross(rs, is_row, px(20))
    if use_min:
        _set_min_main(rs, is_row, px(v))
    else:
        _set_max_main(rs, is_row, px(v))
    var r = add_node(ist, 1, rs^, kids(c))
    layout_max(ist, r)
    approx(_main_len(ist, r, is_row), expected)


def test_fast_row_and_fast_col_ignore_min_max_under_content_size_and_keep_inherent() raises:
    _check_direction(True)
    _check_direction(False)


def _scroll_rows(count: Int, row_w: Float32, row_h: Float32) -> List[LayoutStyle]:
    var rows = List[LayoutStyle]()
    for _ in range(count):
        rows.append(fixed_style(row_w, row_h))
    return rows^


def _scroll_list(mut st: LayoutStore, var row_styles: List[LayoutStyle], var list_style: LayoutStyle) -> SlotId:
    """Upstream build_scroll_list: begin_commit, leaves keyed 100+i, list keyed 1, finish_flatten."""
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(len(row_styles)):
        rows.append(add_leaf(st, UInt64(100 + i), row_styles[i].copy()))
    var list_id = add_node(st, 1, list_style^, rows)
    st.finish_flatten()
    return list_id


def _target(list_id: SlotId, vp_id: SlotId, scroll_y: Float32, overscan: Float32, pin_bottom: Bool) -> List[ScrollCullTarget]:
    var t = List[ScrollCullTarget]()
    t.append(ScrollCullTarget(list_id, vp_id, scroll_y, overscan, pin_bottom, List[UInt32]()))
    return t^


def _assert_bits_eq(a: Float32, b: Float32) raises:
    assert_equal(UInt32(a.to_bits()), UInt32(b.to_bits()))


def _ov_rows() -> List[LayoutStyle]:
    var rows = List[LayoutStyle]()
    for i in range(67):
        var rs = fixed_style(120.0, 20.0)
        if i == 64:
            rs.set_width(px(0.0))
            rs.set_margin_left(500.0)
        elif i == 65:
            rs.set_height(px(0.0))
            rs.set_margin_top(400.0)
        elif i == 66:
            rs.set_width(px(50.0))
            rs.set_margin_left(-200.0)
        rows.append(rs^)
    return rows^


def _ov_list_style() -> LayoutStyle:
    var ls = fixed_style(200.0, 100.0)
    ls.set_flex_direction(FlexDirection.Column)
    ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    ls.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    ls.set_padding_all(4.0)
    return ls^


def _cull_base_style() -> LayoutStyle:
    var ls = fixed_style(200.0, 100.0)
    ls.set_flex_direction(FlexDirection.Column)
    ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    return ls^


def _check_sanitized_cull(
    scroll_y: Float32,
    overscan: Float32,
    pin_bottom: Bool,
    exp_sy: Float32,
    exp_y0: Float32,
    exp_y1: Float32,
) raises:
    """Non-finite or overflowing scroll_y / overscan yield a finite ScrollCullResult with the sanitized values."""
    var st = LayoutStore()
    var list_id = _scroll_list(st, _scroll_rows(70, 200.0, 20.0), _cull_base_style())
    st.set_scroll_cull_targets(_target(list_id, list_id, scroll_y, overscan, pin_bottom))
    compute_layout(st, list_id, asz_max_content())
    assert_true(st.scroll_cull_targets[0].has_result, "sanitized cull target must run")
    var r = st.scroll_cull_targets[0].result
    assert_true(
        isfinite(r.viewport_h) and isfinite(r.list_top) and isfinite(r.content_h)
        and isfinite(r.scroll_y) and isfinite(r.mat_y0) and isfinite(r.mat_y1),
        "expected finite ScrollCullResult",
    )
    _assert_bits_eq(r.scroll_y, exp_sy)
    _assert_bits_eq(r.mat_y0, exp_y0)
    _assert_bits_eq(r.mat_y1, exp_y1)


def _check_known_dims_bailout(
    is_row: Bool, vp_w: Float32, vp_h: Float32, list_w: Len, list_h: Len, pad: Float32, expect_bail: Bool
) raises:
    """`known_dimensions` strictly smaller than `inset_sum` bails out of the cull on width and height."""
    var dir = FlexDirection.Row if is_row else FlexDirection.Column
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(70):
        rows.append(add_leaf(st, UInt64(100 + i), fixed_style(10.0, 20.0)))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(list_w)
    ls.set_height(list_h)
    ls.set_padding_all(pad)
    ls.set_order(1)
    var list_id = add_node(st, 2, ls^, rows)
    var vps = fixed_style(vp_w, vp_h)
    vps.set_flex_direction(dir)
    vps.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp = add_node(st, 1, vps^, kids(list_id))
    st.finish_flatten()
    st.set_scroll_cull_targets(_target(list_id, vp, 0.0, 0.0, False))
    compute_layout(st, vp, asz_max_content())
    assert_equal(not st.scroll_cull_targets[0].has_result, expect_bail)


def test_scroll_cull_matches_fast_col_sizing_and_overflow_contribution() raises:
    # (a) Zero-size and fully-negative-side culled rows match `compute_scrollable_overflow_contribution`.
    var culled = LayoutStore()
    var c_list = _scroll_list(culled, _ov_rows(), _ov_list_style())
    var plain = LayoutStore()
    var p_list = _scroll_list(plain, _ov_rows(), _ov_list_style())
    culled.set_scroll_cull_targets(_target(c_list, c_list, 0.0, 0.0, False))
    compute_layout(culled, c_list, asz_max_content())
    compute_layout(plain, p_list, asz_max_content())
    assert_true(culled.scroll_cull_targets[0].has_result, "overflow cull pass must run")
    var cres = culled.scroll_cull_targets[0].result
    assert_true(cres.culled_count >= 50)
    _assert_bits_eq(culled.content_size(c_list).width, plain.content_size(p_list).width)
    _assert_bits_eq(culled.content_size(c_list).height, plain.content_size(p_list).height)
    approx(culled.content_size(c_list).width, 128.0)
    approx(culled.content_size(c_list).height, 1288.0)

    # (b) Non-finite / overflowing `scroll_y` and `overscan_viewports` yield finite `ScrollCullResult`.
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()
    var max_v = bitcast[DType.float32](UInt32(0x7F7FFFFF))
    _check_sanitized_cull(nan_v, nan_v, False, 0.0, 0.0, 200.0)
    _check_sanitized_cull(inf_v, inf_v, False, 0.0, 0.0, 200.0)
    _check_sanitized_cull(-inf_v, -inf_v, False, 0.0, 0.0, 200.0)
    _check_sanitized_cull(1.0e38, 1.0e38, False, 1.0e38, 0.0, max_v)
    _check_sanitized_cull(max_v, 0.0, False, max_v, max_v, max_v)
    _check_sanitized_cull(nan_v, inf_v, True, 1300.0, 1200.0, 1500.0)

    # (c) `known_dimensions` strictly smaller than `inset_sum` bails out on width and height.
    #     `set_order(1)` keeps the parent on the general Flexbox solver so the list receives exactly 20.0.
    _check_known_dims_bailout(False, 20.0, 100.0, auto_(), auto_(), 5.0, False)
    _check_known_dims_bailout(False, 20.0, 100.0, auto_(), auto_(), 15.0, True)
    _check_known_dims_bailout(True, 200.0, 20.0, px(200.0), auto_(), 5.0, False)
    _check_known_dims_bailout(True, 200.0, 20.0, px(200.0), auto_(), 15.0, True)

    # (d) Auto-height culled list ignores `min_height` under `ContentSize` (basis = 1400, not 2000),
    #     while applying `min_height` under `InherentSize` when laid out as root.
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(70):
        rows.append(add_leaf(st, UInt64(100 + i), fixed_style(200.0, 20.0)))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(px(200.0))
    ls.set_min_height(px(2000.0))
    ls.set_flex_grow(1.0)
    var list_id = add_node(st, 2, ls^, rows)
    var sib_s = fixed_style(200.0, 1000.0)
    sib_s.set_flex_grow(1.0)
    var sib = add_node(st, 3, sib_s^, List[SlotId]())
    var vps = fixed_style(200.0, 5000.0)
    vps.set_flex_direction(FlexDirection.Column)
    vps.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp = add_node(st, 1, vps^, kids(list_id, sib))
    st.finish_flatten()
    st.set_scroll_cull_targets(_target(list_id, vp, 0.0, 0.0, False))
    compute_layout(st, vp, asz_max_content())
    assert_true(st.scroll_cull_targets[0].has_result)
    approx(st.box_layout(list_id).h, 2700.0)
    approx(st.box_layout(sib).h, 2300.0)

    var inh_ls = LayoutStyle.rune_base(FlexDirection.Column)
    inh_ls.set_width(px(200.0))
    inh_ls.set_min_height(px(2000.0))
    inh_ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    var inh_st = LayoutStore()
    var inh_list = _scroll_list(inh_st, _scroll_rows(70, 200.0, 20.0), inh_ls^)
    inh_st.set_scroll_cull_targets(_target(inh_list, inh_list, 0.0, 0.0, False))
    compute_layout(inh_st, inh_list, asz_max_content())
    assert_true(inh_st.scroll_cull_targets[0].has_result, "inherent auto-height cull must run")
    var ir = inh_st.scroll_cull_targets[0].result
    approx(inh_st.box_layout(inh_list).h, 2000.0)
    approx(ir.viewport_h, 2000.0)


def _apply_list_case(cid: Int, mut ls: LayoutStyle):
    """Cases 0 to 11 of the upstream cull_cases table (list-side mutations)."""
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()
    if cid == 0:
        ls.set_pad_left(-1.0)
    elif cid == 1:
        ls.set_pad_top(nan_v)
    elif cid == 2:
        ls.set_pad_right(inf_v)
    elif cid == 3:
        ls.set_border(0.0, 0.0, -2.0, 0.0)
    elif cid == 4:
        ls.set_border(nan_v, 0.0, 0.0, 0.0)
    elif cid == 5:
        ls.set_border(inf_v, 0.0, 0.0, 0.0)
    elif cid == 6:
        ls.set_margin_top(nan_v)
    elif cid == 7:
        ls.set_margin_top(inf_v)
    elif cid == 8:
        ls.set_min_width(px(nan_v))
    elif cid == 9:
        ls.set_max_width(px(inf_v))
    elif cid == 10:
        ls.set_min_height(px(-inf_v))
    elif cid == 11:
        ls.set_max_height(px(nan_v))


def _apply_child_case(cid: Int, mut c: LayoutStyle):
    """Cases 12 to 15 of the upstream cull_cases table (row 5 mutations)."""
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()
    if cid == 12:
        c.set_margin_left(nan_v)
    elif cid == 13:
        c.set_margin_top(inf_v)
    elif cid == 14:
        c.set_min_width(px(nan_v))
    elif cid == 15:
        c.set_max_width(px(inf_v))


def _apply_fast_case(cid: Int, mut r: LayoutStyle, mut c: LayoutStyle):
    """The 15 upstream fast_cases: container mutations 0 to 10, child mutations 11 to 14."""
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()
    if cid == 0:
        r.set_pad_left(-1.0)
    elif cid == 1:
        r.set_pad_top(nan_v)
    elif cid == 2:
        r.set_pad_right(inf_v)
    elif cid == 3:
        r.set_border(-1.0, 0.0, 0.0, 0.0)
    elif cid == 4:
        r.set_border(nan_v, 0.0, 0.0, 0.0)
    elif cid == 5:
        r.set_gap(nan_v, nan_v)
    elif cid == 6:
        r.set_gap(inf_v, inf_v)
    elif cid == 7:
        r.set_min_width(px(nan_v))
    elif cid == 8:
        r.set_min_height(px(inf_v))
    elif cid == 9:
        r.set_max_width(px(nan_v))
    elif cid == 10:
        r.set_max_height(px(-inf_v))
    elif cid == 11:
        c.set_min_width(px(nan_v))
    elif cid == 12:
        c.set_min_height(px(inf_v))
    elif cid == 13:
        c.set_max_width(px(nan_v))
    elif cid == 14:
        c.set_max_height(px(-inf_v))


def _box_bit_eq(a: BoxLayout, b: BoxLayout) -> Bool:
    """Bit-pattern equality of every BoxLayout field (upstream BoxLayout::bit_eq)."""
    return (
        bitcast[DType.uint32](a.x) == bitcast[DType.uint32](b.x)
        and bitcast[DType.uint32](a.y) == bitcast[DType.uint32](b.y)
        and bitcast[DType.uint32](a.w) == bitcast[DType.uint32](b.w)
        and bitcast[DType.uint32](a.h) == bitcast[DType.uint32](b.h)
        and bitcast[DType.uint32](a.inset_l) == bitcast[DType.uint32](b.inset_l)
        and bitcast[DType.uint32](a.inset_t) == bitcast[DType.uint32](b.inset_t)
        and bitcast[DType.uint32](a.inset_r) == bitcast[DType.uint32](b.inset_r)
        and bitcast[DType.uint32](a.inset_b) == bitcast[DType.uint32](b.inset_b)
    )


def _box_finite(b: BoxLayout) -> Bool:
    return isfinite(b.x) and isfinite(b.y) and isfinite(b.w) and isfinite(b.h)


def _fast_build(dir: FlexDirection, cid: Int, fallback: Bool) raises -> Tuple[BoxLayout, BoxLayout]:
    var s = LayoutStore()
    s.begin_commit()
    var rs = fixed_style(200.0, 100.0)
    rs.set_flex_direction(dir)
    var cs = fixed_style(40.0, 20.0)
    _apply_fast_case(cid, rs, cs)
    if fallback:
        cs.set_order(1)
    var child = add_leaf(s, 2, cs^)
    var root = add_node(s, 1, rs^, kids(child))
    s.finish_flatten()
    compute_layout(s, root, asz_max_content())
    return (s.box_layout(root), s.box_layout(child))


def _neg_margin_build(is_row: Bool, neg_m: Float32, fallback: Bool) raises -> Tuple[BoxLayout, BoxLayout, BoxLayout]:
    var s = LayoutStore()
    s.begin_commit()
    var c0s = LayoutStyle.rune_base(FlexDirection.Row)
    var c1s = fixed_style(40.0, 2.0e38) if is_row else fixed_style(2.0e38, 40.0)
    if is_row:
        c0s.set_width(px(40.0))
        c0s.set_margin_y(neg_m)
    else:
        c0s.set_height(px(40.0))
        c0s.set_margin_x(neg_m)
    if fallback:
        c0s.set_order(1)
        c1s.set_order(1)
    var c0 = add_leaf(s, 2, c0s^)
    var c1 = add_leaf(s, 3, c1s^)
    var dir = FlexDirection.Row if is_row else FlexDirection.Column
    var root = add_node(s, 1, LayoutStyle.rune_base(dir), kids(c0, c1))
    s.finish_flatten()
    compute_layout(s, root, asz_max_content())
    return (s.box_layout(root), s.box_layout(c0), s.box_layout(c1))


def _combined_build(
    dir: FlexDirection, cw: Float32, ch: Float32, ml: Float32, mt: Float32, start: Bool, fallback: Bool
) raises -> Tuple[BoxLayout, BoxLayout]:
    var s = LayoutStore()
    s.begin_commit()
    var cs = fixed_style(cw, ch)
    cs.set_margin_left(ml)
    cs.set_margin_top(mt)
    if fallback:
        cs.set_order(1)
    var child = add_leaf(s, 2, cs^)
    var rs = fixed_style(200.0, 100.0)
    rs.set_flex_direction(dir)
    var kw = AlignItemsKeyword.FlexStart if start else AlignItemsKeyword.FlexEnd
    rs.set_align_items(AlignItems.new(kw))
    var root = add_node(s, 1, rs^, kids(child))
    s.finish_flatten()
    compute_layout(s, root, asz_max_content())
    return (s.box_layout(root), s.box_layout(child))


def _overflow_build(
    align_start: Bool, list_w: Float32, pad_l: Float32, row_w: Float32, row_ml: Float32
) raises -> Bool:
    """Runs one culled list with a mutated row 5 and returns whether the cull bailed out (no result)."""
    var ls = _cull_base_style()
    ls.set_width(px(list_w))
    ls.set_pad_left(pad_l)
    var kw = AlignItemsKeyword.FlexStart if align_start else AlignItemsKeyword.FlexEnd
    ls.set_align_items(AlignItems.new(kw))
    var rows = _scroll_rows(70, 200.0, 20.0)
    var r5 = rows[5].copy()
    r5.set_width(px(row_w))
    r5.set_margin_left(row_ml)
    rows[5] = r5^
    var st = LayoutStore()
    var list_id = _scroll_list(st, rows^, ls^)
    st.set_scroll_cull_targets(_target(list_id, list_id, 0.0, 0.0, False))
    compute_layout(st, list_id, asz_max_content())
    if align_start and pad_l == 0.0:
        var row5 = st.children_of(list_id)[5]
        assert_true(_box_finite(st.box_layout(row5)), "expected finite culled-bailout row BoxLayout")
    return not st.scroll_cull_targets[0].has_result


def test_non_finite_and_negative_insets_bail_out_of_cull_fast_row_and_fast_col() raises:
    var nan_v = nan[DType.float32]()

    # (a) Cases 0 to 11 mutate the list; cases 12 to 15 mutate row 5. Each must bail out of the cull.
    for cid in range(16):
        var ls = _cull_base_style()
        _apply_list_case(cid, ls)
        var rows = _scroll_rows(70, 200.0, 20.0)
        if cid >= 12:
            var r5 = rows[5].copy()
            _apply_child_case(cid, r5)
            rows[5] = r5^
        var st = LayoutStore()
        var list_id = _scroll_list(st, rows^, ls^)
        st.set_scroll_cull_targets(_target(list_id, list_id, 0.0, 0.0, False))
        compute_layout(st, list_id, asz_max_content())
        assert_true(not st.scroll_cull_targets[0].has_result, "cull must bail out for cid " + String(cid))

    # Nested viewport with non-finite `pad_top` -> non-finite `list_top` bails out.
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(70):
        rows.append(add_leaf(st, UInt64(100 + i), fixed_style(100.0, 20.0)))
    var ls = LayoutStyle.rune_base(FlexDirection.Column)
    ls.set_width(px(100.0))
    var list_id = add_node(st, 2, ls^, rows)
    var vps = fixed_style(140.0, 100.0)
    vps.set_flex_direction(FlexDirection.Column)
    vps.set_pad_top(nan_v)
    vps.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp = add_node(st, 1, vps^, kids(list_id))
    st.finish_flatten()
    st.set_scroll_cull_targets(_target(list_id, vp, 0.0, 0.0, False))
    compute_layout(st, vp, asz_max_content())
    assert_true(not st.scroll_cull_targets[0].has_result, "non-finite list_top must bail out")

    # Non-finite `known_dimensions.width` from a stretched child with a huge negative horizontal margin.
    var st2 = LayoutStore()
    st2.begin_commit()
    var rows2 = List[SlotId]()
    for i in range(70):
        rows2.append(add_leaf(st2, UInt64(100 + i), fixed_style(20.0, 20.0)))
    var ls2 = LayoutStyle.rune_base(FlexDirection.Column)
    ls2.set_margin_x(-1.0e38)
    var list2 = add_node(st2, 2, ls2^, rows2)
    var vps2 = fixed_style(2.0e38, 100.0)
    vps2.set_flex_direction(FlexDirection.Column)
    vps2.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp2 = add_node(st2, 1, vps2^, kids(list2))
    st2.finish_flatten()
    st2.set_scroll_cull_targets(_target(list2, vp2, 0.0, 0.0, False))
    compute_layout(st2, vp2, asz_max_content())
    assert_true(not st2.scroll_cull_targets[0].has_result, "infinite known width must bail out")

    # (b) fast_row and fast_col bail out cleanly and match the forced-fallback flex bit for bit.
    for d in range(2):
        var dir = FlexDirection.Row if d == 0 else FlexDirection.Column
        for cid in range(15):
            var fast = _fast_build(dir, cid, False)
            var slow = _fast_build(dir, cid, True)
            assert_true(_box_bit_eq(fast[0], slow[0]), "root differs from fallback for cid " + String(cid))
            assert_true(_box_bit_eq(fast[1], slow[1]), "child differs from fallback for cid " + String(cid))
            assert_true(_box_finite(fast[0]), "non-finite root for cid " + String(cid))

        # Huge negative cross margins must bail out before step_fast_* rather than panic.
        for m in range(2):
            var neg_m = Float32(-1.0e38) if m == 0 else Float32(-2.0e38)
            var is_row = dir == FlexDirection.Row
            var fast3 = _neg_margin_build(is_row, neg_m, False)
            var slow3 = _neg_margin_build(is_row, neg_m, True)
            assert_true(_box_bit_eq(fast3[0], slow3[0]), "neg margin root differs")
            assert_true(_box_bit_eq(fast3[1], slow3[1]), "neg margin c0 differs")
            assert_true(_box_bit_eq(fast3[2], slow3[2]), "neg margin c1 differs")

        # Combined child size + margin past f32::MAX: finite under start alignment, fallback parity otherwise.
        for c in range(2):
            var cw = Float32(3.0e38) if c == 0 else Float32(20.0)
            var ch = Float32(20.0) if c == 0 else Float32(3.0e38)
            var ml = Float32(3.0e38) if c == 0 else Float32(0.0)
            var mt = Float32(0.0) if c == 0 else Float32(3.0e38)
            for a in range(2):
                var start = a == 0
                var fast4 = _combined_build(dir, cw, ch, ml, mt, start, False)
                var slow4 = _combined_build(dir, cw, ch, ml, mt, start, True)
                assert_true(_box_bit_eq(fast4[0], slow4[0]), "combined root differs")
                assert_true(_box_bit_eq(fast4[1], slow4[1]), "combined child differs")
                if start:
                    assert_true(_box_finite(fast4[1]), "expected finite child BoxLayout")

    # Same combined width + margin overflow bails out of the cull.
    assert_true(_overflow_build(True, 200.0, 0.0, 3.0e38, 3.0e38), "cull must bail out (start, 3e38)")
    assert_true(_overflow_build(False, 200.0, 0.0, 3.0e38, 3.0e38), "cull must bail out (end, 3e38)")
    assert_true(_overflow_build(True, 3.0e38, 2.0e38, 1.0e38, 2.0e38), "cull must bail out (padded)")


def _pins_eq(got: List[UInt32], want: List[UInt32]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def test_scroll_cull_sorts_and_deduplicates_pinned_children() raises:
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(100):
        var leaf = add_leaf(st, UInt64(1000 + i), fixed_style(80.0, 10.0))
        rows.append(add_node(st, UInt64(100 + i), fixed_style(200.0, 20.0), kids(leaf)))
    var list_id = add_node(st, 1, _cull_base_style(), rows)
    st.finish_flatten()

    # Unsorted with duplicates and length >= 15 to exercise multi-gap shell sort and dedup.
    var raw = List[UInt32]()
    for v in [95, 42, 88, 70, 42, 61, 95, 55, 79, 64, 51, 90, 73, 48, 83, 66, 58, 70]:
        raw.append(UInt32(v))
    var expected = List[UInt32]()
    for v in [42, 48, 51, 55, 58, 61, 64, 66, 70, 73, 79, 83, 88, 90, 95]:
        expected.append(UInt32(v))
    var target = ScrollCullTarget(list_id, list_id, 0.0, 0.0, False, raw^)
    _pins_eq(target.pinned_children, expected)

    var armed = List[ScrollCullTarget]()
    armed.append(target^)
    st.set_scroll_cull_targets(armed^)
    compute_layout(st, list_id, asz_max_content())
    assert_true(st.scroll_cull_targets[0].has_result, "pinned cull must run")
    var res = st.scroll_cull_targets[0].result
    assert_equal(res.culled_count, UInt32(100 - 11 - len(expected)))
    for i in range(len(expected)):
        var p = Int(expected[i])
        approx(st.box_layout(rows[p]).h, 20.0)

    # Edge cases of the constructor normalization: empty, single element, already-sorted with duplicates.
    _pins_eq(ScrollCullTarget(list_id, list_id, 0.0, 0.0, False, List[UInt32]()).pinned_children, List[UInt32]())
    var one = List[UInt32]()
    one.append(UInt32(7))
    _pins_eq(ScrollCullTarget(list_id, list_id, 0.0, 0.0, False, one^).pinned_children, [UInt32(7)])
    var dup = List[UInt32]()
    for v in [12, 12, 34, 34]:
        dup.append(UInt32(v))
    _pins_eq(ScrollCullTarget(list_id, list_id, 0.0, 0.0, False, dup^).pinned_children, [UInt32(12), UInt32(34)])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
