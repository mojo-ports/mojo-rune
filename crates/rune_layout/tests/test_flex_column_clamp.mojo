# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/flex_column_clamp.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Column flex clamp regressions: scroll-container min-content sizing, max-height clamps, nested scroll min-heights.

Step 60.4 (upstream flex_column_clamp.rs, 13 tests): all 13 ported here. The measured-bubble tests use the
store's erased `LeafMeasure` (ctx = PARA_IDX), set once per store; `measure_bubble(false)` and `(true)` are the
`measure_bubble_full` and `measure_bubble_short` defs. remeasured_shrinkable_child_keeps_new_content_minimum_height
is ported with two fixed leaf measures (`min_h` 80 and 30 as separate fns). no_extra_remeasure_probe_when_cross_width_matches_or_fits_max_width
counts its ComputeSize probes with a measure closure that captures an unsafe pointer cell.
"""
from std.memory.alloc import unsafe_alloc
from std.testing import assert_equal, assert_true, TestSuite
from std.math import ceil
from rune_layout.geom import ASz, AvailableSpace, Opt, Sz, asz_max_content, asz_min_content
from rune_layout.length import Len
from rune_layout.types import FlexDirection, AlignItems, AlignItemsKeyword, Overflow, BoxSizing, BoxLayout, RunMode
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, px, pct, auto_, fixed_style, add_node, add_leaf, kids


def avail_of(which: Int, w: Float32, h: Float32) -> ASz:
    """`which == 0`: MaxContent on both axes; otherwise definite (w, h)."""
    if which == 0:
        return asz_max_content()
    return ASz(AvailableSpace.definite(w), AvailableSpace.definite(h))


def scroll_probe(ov_x: Overflow, ov_y: Overflow, avail: ASz) raises -> Tuple[Float32, Float32]:
    """Column scroll container (padding 4, border 1, scrollbar 12) around a 600x40 leaf; returns its (w, h)."""
    var s = LayoutStore()
    s.begin_commit()
    var inner = add_leaf(s, 3, fixed_style(600.0, 40.0))
    var sc_s = LayoutStyle.rune_base(FlexDirection.Column)
    sc_s.set_padding_all(4.0)
    sc_s.set_border(1.0, 1.0, 1.0, 1.0)
    sc_s.set_overflow(ov_x, ov_y)
    sc_s.set_scrollbar_width(12.0)
    var sc = add_node(s, 2, sc_s^, kids(inner))
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var root = add_node(s, 1, root_s^, kids(sc))
    s.finish_flatten()
    compute_layout(s, root, avail)
    var b = s.box_layout(sc)
    return (b.w, b.h)


def test_scroll_min_content_respects_insets() raises:
    """Scroll-only part of upstream short_bubble_shrink_wraps_and_scroll_min_content_respects_insets."""
    var min_x = scroll_probe(Overflow.Scroll, Overflow.Scroll, ASz(asz_min_content().width, asz_max_content().height))
    approx(min_x[0], 22.0)
    approx(min_x[1], 62.0)

    var min_x_no_vgutter = scroll_probe(Overflow.Scroll, Overflow.Hidden, ASz(asz_min_content().width, asz_max_content().height))
    approx(min_x_no_vgutter[0], 10.0)

    var max_both = scroll_probe(Overflow.Scroll, Overflow.Scroll, asz_max_content())
    approx(max_both[0], 622.0)

    var min_y = scroll_probe(Overflow.Scroll, Overflow.Scroll, ASz(asz_max_content().width, asz_min_content().height))
    approx(min_y[0], 622.0)
    approx(min_y[1], 22.0)


def test_overflow_hidden_preserves_min_content_size() raises:
    var hidden_x = scroll_probe(Overflow.Hidden, Overflow.Hidden, ASz(asz_min_content().width, asz_max_content().height))
    approx(hidden_x[0], 610.0)
    approx(hidden_x[1], 50.0)

    var hidden_y = scroll_probe(Overflow.Hidden, Overflow.Hidden, ASz(asz_max_content().width, asz_min_content().height))
    approx(hidden_y[0], 610.0)
    approx(hidden_y[1], 50.0)

    var scroll_y_min_x = scroll_probe(Overflow.Hidden, Overflow.Scroll, ASz(asz_min_content().width, asz_max_content().height))
    approx(scroll_y_min_x[0], 622.0)
    approx(scroll_y_min_x[1], 50.0)

    var scroll_y_min_y = scroll_probe(Overflow.Hidden, Overflow.Scroll, ASz(asz_max_content().width, asz_min_content().height))
    approx(scroll_y_min_y[0], 622.0)
    approx(scroll_y_min_y[1], 10.0)


def test_auto_height_column_clamps_non_shrinking_column_reverse_child_max_height() raises:
    for which in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var content = add_leaf(st, 3, fixed_style(100.0, 600.0))
        var child_s = LayoutStyle.rune_base(FlexDirection.ColumnReverse)
        child_s.set_flex_shrink(0.0)
        child_s.set_max_height(px(100.0))
        var child = add_node(st, 2, child_s^, kids(content))
        var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
        parent_s.set_width(px(300.0))
        var parent = add_node(st, 1, parent_s^, kids(child))
        st.finish_flatten()
        compute_layout(st, parent, avail_of(which, 300.0, 400.0))
        approx(st.box_layout(child).h, 100.0)
        approx(st.box_layout(parent).h, 100.0)


def test_auto_main_flex_clamps_non_shrinking_fast_path_child_max_main() raises:
    for which in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var content = add_leaf(st, 3, fixed_style(100.0, 600.0))
        var child_s = LayoutStyle.rune_base(FlexDirection.Column)
        child_s.set_flex_shrink(0.0)
        child_s.set_max_height(px(100.0))
        var child = add_node(st, 2, child_s^, kids(content))
        var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
        parent_s.set_width(px(300.0))
        var parent = add_node(st, 1, parent_s^, kids(child))
        st.finish_flatten()
        compute_layout(st, parent, avail_of(which, 300.0, 400.0))
        approx(st.box_layout(child).h, 100.0)
        approx(st.box_layout(parent).h, 100.0)

    var dirs = List[FlexDirection]()
    dirs.append(FlexDirection.Row)
    dirs.append(FlexDirection.ColumnReverse)
    for d in dirs:
        for which in range(2):
            var st = LayoutStore()
            st.begin_commit()
            var content = add_leaf(st, 3, fixed_style(600.0, 100.0))
            var child_s = LayoutStyle.rune_base(d)
            child_s.set_flex_shrink(0.0)
            child_s.set_max_width(px(100.0))
            var child = add_node(st, 2, child_s^, kids(content))
            var parent_s = LayoutStyle.rune_base(FlexDirection.Row)
            parent_s.set_height(px(300.0))
            var parent = add_node(st, 1, parent_s^, kids(child))
            st.finish_flatten()
            compute_layout(st, parent, avail_of(which, 400.0, 300.0))
            approx(st.box_layout(child).w, 100.0)
            approx(st.box_layout(parent).w, 100.0)


def nested_scroll_run(basis: Float32, min_h: Len) raises -> Tuple[Float32, Float32, Float32]:
    """Returns (panel h, pane h, list h)."""
    var st = LayoutStore()
    st.begin_commit()
    var content = add_leaf(st, 5, fixed_style(270.0, 1440.0))
    var list_s = LayoutStyle.rune_base(FlexDirection.Column)
    list_s.set_flex_grow(1.0)
    list_s.set_flex_shrink(1.0)
    list_s.set_flex_basis(px(basis))
    list_s.set_min_height(min_h)
    list_s.set_overflow(Overflow.Hidden, Overflow.Scroll)
    var list = add_node(st, 4, list_s^, kids(content))
    var header = add_leaf(st, 3, fixed_style(270.0, 42.0))
    var pane_s = LayoutStyle.rune_base(FlexDirection.Column)
    pane_s.set_flex_grow(1.0)
    pane_s.set_flex_shrink(1.0)
    pane_s.set_flex_basis(px(0.0))
    var pane = add_node(st, 2, pane_s^, kids(header, list))
    var toolbar = add_leaf(st, 6, fixed_style(270.0, 130.0))
    var panel_s = LayoutStyle.rune_base(FlexDirection.Column)
    panel_s.set_size(px(270.0), px(177.0))
    panel_s.set_overflow(Overflow.Hidden, Overflow.Scroll)
    var panel = add_node(st, 1, panel_s^, kids(toolbar, pane))
    st.finish_flatten()
    compute_layout(st, panel, ASz(AvailableSpace.definite(270.0), AvailableSpace.definite(177.0)))
    return (st.box_layout(panel).h, st.box_layout(pane).h, st.box_layout(list).h)


def test_nested_scroll_viewport_preserves_explicit_min_height_in_parent_column() raises:
    var bases = List[Float32]()
    bases.append(0.0)
    bases.append(36.0)
    bases.append(72.0)
    bases.append(90.0)
    var exp_pane = List[Float32]()
    exp_pane.append(114.0)
    exp_pane.append(114.0)
    exp_pane.append(114.0)
    exp_pane.append(132.0)
    var exp_list = List[Float32]()
    exp_list.append(72.0)
    exp_list.append(72.0)
    exp_list.append(72.0)
    exp_list.append(90.0)
    for i in range(len(bases)):
        var r = nested_scroll_run(bases[i], px(72.0))
        approx(r[0], 177.0)
        approx(r[1], exp_pane[i])
        approx(r[2], exp_list[i])
    # Automatic (`auto`) and explicit zero minimums keep scrollable content excluded.
    var r_auto = nested_scroll_run(0.0, auto_())
    approx(r_auto[0], 177.0)
    approx(r_auto[1], 47.0)
    approx(r_auto[2], 5.0)
    var r_zero = nested_scroll_run(0.0, px(0.0))
    approx(r_zero[0], 177.0)
    approx(r_zero[1], 47.0)
    approx(r_zero[2], 5.0)


def col_run(use_content_box: Bool, pad_top: Float32, pad_bottom: Float32, min_h: Float32, max_h: Float32) raises -> Tuple[Float32, Float32]:
    """Column container (width 200) around a scroll column of basis 0 over a 200x1440 leaf; returns (col h, sc h).
    A negative `min_h` or `max_h` leaves that bound unset."""
    var st = LayoutStore()
    st.begin_commit()
    var tall = add_leaf(st, 3, fixed_style(200.0, 1440.0))
    var sc_s = LayoutStyle.rune_base(FlexDirection.Column)
    sc_s.set_flex_grow(1.0)
    sc_s.set_flex_shrink(1.0)
    sc_s.set_flex_basis(px(0.0))
    sc_s.set_overflow(Overflow.Hidden, Overflow.Scroll)
    if use_content_box:
        sc_s.set_box_sizing(BoxSizing.ContentBox)
    sc_s.set_pad_top(pad_top)
    sc_s.set_pad_bottom(pad_bottom)
    if min_h >= 0.0:
        sc_s.set_min_height(px(min_h))
    if max_h >= 0.0:
        sc_s.set_max_height(px(max_h))
    var sc = add_node(st, 2, sc_s^, kids(tall))
    var col_s = LayoutStyle.rune_base(FlexDirection.Column)
    col_s.set_width(px(200.0))
    var col = add_node(st, 1, col_s^, kids(sc))
    st.finish_flatten()
    compute_layout(st, col, asz_max_content())
    return (st.box_layout(col).h, st.box_layout(sc).h)


def test_scroll_container_explicit_min_row_max_content_content_box_and_min_over_max() raises:
    var ovs = List[Overflow]()
    ovs.append(Overflow.Scroll)
    ovs.append(Overflow.Hidden)
    for ov in ovs:
        var avails = List[ASz]()
        avails.append(asz_min_content())
        avails.append(asz_max_content())
        for avail in avails:
            var st = LayoutStore()
            st.begin_commit()
            var wide = add_leaf(st, 3, fixed_style(1440.0, 40.0))
            var sc_s = LayoutStyle.rune_base(FlexDirection.Row)
            sc_s.set_flex_grow(1.0)
            sc_s.set_flex_shrink(1.0)
            sc_s.set_flex_basis(px(0.0))
            sc_s.set_min_width(px(72.0))
            sc_s.set_overflow(ov, Overflow.Visible)
            var sc = add_node(st, 2, sc_s^, kids(wide))
            var lead = add_leaf(st, 4, fixed_style(42.0, 40.0))
            var row = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Row), kids(lead, sc))
            st.finish_flatten()
            compute_layout(st, row, avail)
            approx(st.box_layout(row).w, 114.0)
            approx(st.box_layout(sc).w, 72.0)

    # `Size::MAX_CONTENT` spot-checks: `ContentBox` includes padding; `min_height > max_height` wins.
    var cb = col_run(True, 10.0, 6.0, 72.0, -1.0)
    approx(cb[0], 88.0)
    approx(cb[1], 88.0)

    var cl = col_run(False, 0.0, 0.0, 100.0, 40.0)
    approx(cl[0], 100.0)
    approx(cl[1], 100.0)


comptime PARA_IDX: UInt64 = 10


def measure_bubble_full(a: MeasureArgs) -> Sz:
    """Paragraph leaf (ctx PARA_IDX) for measure_bubble(false): width follows known/avail, height 10000 / width."""
    if a.ctx != PARA_IDX:
        return Sz(0.0, 0.0)
    var w: Float32 = 500.0
    if a.known.width.is_some():
        w = a.known.width.v
    elif a.avail.width.is_min_content():
        w = 40.0
    elif a.avail.width.is_definite():
        w = min(max(a.avail.width.v, 40.0), 500.0)
    var h: Float32 = ceil(10000.0 / max(w, 40.0))
    if a.known.height.is_some():
        h = a.known.height.v
    return Sz(w, h)


def measure_bubble_short(a: MeasureArgs) -> Sz:
    """Paragraph leaf (ctx PARA_IDX) for measure_bubble(true): a fixed 60 x 20 line."""
    if a.ctx != PARA_IDX:
        return Sz(0.0, 0.0)
    return Sz(60.0, 20.0)


def build_bubble(
    mut st: LayoutStore, kind: Int, with_max_w: Bool, wrap_in_outer: Bool
) -> Tuple[SlotId, SlotId, SlotId, SlotId, SlotId, SlotId, SlotId]:
    """Upstream build_bubble. `kind`: 0 = scroll-x wide child, 1 = unbreakable wide child, 2 = short only.
    Returns (root, lane, face, md, para, scroll_x, wide_inner); scroll_x and wide_inner are only meaningful
    for kinds 0 and 1 (for kind 1 scroll_x is the wide leaf itself)."""
    var para = add_node(st, 10, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), PARA_IDX)
    var sx = SlotId(id=0)
    var wide = SlotId(id=0)
    var body_kids = List[SlotId]()
    body_kids.append(para)
    if kind == 0:
        var inner = add_node(st, 12, fixed_style(600.0, 40.0), List[SlotId]())
        var sx_s = LayoutStyle.rune_base(FlexDirection.Column)
        sx_s.set_width(pct(1.0))
        sx_s.set_overflow(Overflow.Scroll, Overflow.Hidden)
        sx = add_node(st, 11, sx_s^, kids(inner))
        body_kids.append(sx)
        wide = inner
    elif kind == 1:
        wide = add_node(st, 12, fixed_style(600.0, 40.0), List[SlotId]())
        sx = wide
        body_kids.append(wide)
    var body_s = LayoutStyle.rune_base(FlexDirection.Column)
    body_s.set_width(pct(1.0))
    body_s.set_flex_shrink(1.0)
    body_s.set_min_width(px(0.0))
    var item_body = add_node(st, 9, body_s^, body_kids)
    var marker = add_leaf(st, 8, fixed_style(20.0, 16.0))
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_width(pct(1.0))
    var row = add_node(st, 7, row_s^, kids(marker, item_body))
    var md_s = LayoutStyle.rune_base(FlexDirection.Column)
    md_s.set_width(pct(1.0))
    var md = add_node(st, 6, md_s^, kids(row))
    var face_s = LayoutStyle.rune_base(FlexDirection.Column)
    if with_max_w:
        face_s.set_max_width(pct(1.0))
    face_s.set_pad_left(12.0)
    face_s.set_pad_right(12.0)
    face_s.set_pad_top(8.0)
    face_s.set_pad_bottom(8.0)
    var face = add_node(st, 5, face_s^, kids(md))
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_width(px(295.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 4, lane_s^, kids(face))
    var root = lane
    if wrap_in_outer:
        var root_s = LayoutStyle.rune_base(FlexDirection.Column)
        root_s.set_size(px(295.0), px(600.0))
        root = add_node(st, 1, root_s^, kids(lane))
    return (root, lane, face, md, para, sx, wide)


def test_scroll_x_in_clamped_column_bubble_keeps_wrapped_height() raises:
    var cases = List[Tuple[Bool, Bool]]()
    cases.append((True, False))
    cases.append((True, True))
    cases.append((False, False))
    for c in cases:
        var st = LayoutStore()
        st.begin_commit()
        var n = build_bubble(st, 0, c[0], c[1])
        st.finish_flatten()
        st.set_leaf_measure(LeafMeasure(measure_bubble_full))
        compute_layout(st, n[0], asz_max_content())
        var lane = st.box_layout(n[1])
        var face = st.box_layout(n[2])
        var md = st.box_layout(n[3])
        var para = st.box_layout(n[4])
        var sx = st.box_layout(n[5])
        var inner = st.box_layout(n[6])
        assert_true(face.w <= 295.0)
        approx(face.w, 295.0)
        approx(para.w, 251.0)
        approx(para.h, 40.0)
        assert_true(face.h >= md.h + 16.0)
        approx(face.h, 96.0)
        approx(lane.h, 96.0)
        approx(sx.w, 251.0)
        approx(inner.w, 600.0)


def test_unbreakable_wide_child_in_clamped_column_bubble_remeasures_height() raises:
    var wraps = List[Bool]()
    wraps.append(False)
    wraps.append(True)
    for wrap_in_outer in wraps:
        var st = LayoutStore()
        st.begin_commit()
        var n = build_bubble(st, 1, True, wrap_in_outer)
        st.finish_flatten()
        st.set_leaf_measure(LeafMeasure(measure_bubble_full))
        compute_layout(st, n[0], asz_max_content())
        var lane = st.box_layout(n[1])
        var face = st.box_layout(n[2])
        var md = st.box_layout(n[3])
        var para = st.box_layout(n[4])
        assert_true(face.w <= 295.0)
        approx(face.w, 295.0)
        approx(para.w, 251.0)
        approx(para.h, 40.0)
        assert_true(face.h >= md.h + 16.0)
        approx(face.h, 96.0)
        approx(lane.h, 96.0)


def test_short_bubble_shrink_wraps_in_clamped_column() raises:
    var st = LayoutStore()
    st.begin_commit()
    var n = build_bubble(st, 2, True, False)
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_bubble_short))
    compute_layout(st, n[0], asz_max_content())
    var face = st.box_layout(n[2])
    approx(face.w, 104.0)
    approx(face.h, 36.0)
    approx(face.x, 191.0)


def test_remeasured_column_preserves_zero_basis_sibling_content_height() raises:
    var st = LayoutStore()
    st.begin_commit()
    var para = add_node(st, 10, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), PARA_IDX)
    var wide = add_node(st, 12, fixed_style(600.0, 40.0), List[SlotId]())
    var body_s = LayoutStyle.rune_base(FlexDirection.Column)
    body_s.set_width(pct(1.0))
    body_s.set_flex_shrink(1.0)
    body_s.set_min_width(px(0.0))
    var body = add_node(st, 9, body_s^, kids(para, wide))
    var marker = add_leaf(st, 8, fixed_style(20.0, 16.0))
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_width(pct(1.0))
    var row = add_node(st, 7, row_s^, kids(marker, body))
    var md_s = LayoutStyle.rune_base(FlexDirection.Column)
    md_s.set_width(pct(1.0))
    var md = add_node(st, 6, md_s^, kids(row))
    var face_s = LayoutStyle.rune_base(FlexDirection.Column)
    face_s.set_max_width(pct(1.0))
    face_s.set_pad_left(12.0)
    face_s.set_pad_right(12.0)
    face_s.set_pad_top(8.0)
    face_s.set_pad_bottom(8.0)
    var face = add_node(st, 5, face_s^, kids(md))
    var sib_leaf = add_leaf(st, 21, fixed_style(50.0, 20.0))
    var sib_s = LayoutStyle.rune_base(FlexDirection.Column)
    sib_s.set_flex_basis(px(0.0))
    sib_s.set_flex_grow(1.0)
    sib_s.set_flex_shrink(1.0)
    sib_s.set_min_height(px(0.0))
    var sib = add_node(st, 20, sib_s^, kids(sib_leaf))
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_width(px(295.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 4, lane_s^, kids(face, sib))
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_bubble_full))
    compute_layout(st, lane, asz_max_content())
    approx(st.box_layout(face).h, 96.0)
    approx(st.box_layout(sib).h, 20.0)
    approx(st.box_layout(lane).h, 116.0)


def measure_tall(a: MeasureArgs) -> Sz:
    """Leaf (ctx 1) for the content-basis test: width `known.width` or 100, height `known.height` or 600."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    var w: Float32 = 100.0
    if a.known.width.is_some():
        w = a.known.width.v
    var h: Float32 = 600.0
    if a.known.height.is_some():
        h = a.known.height.v
    return Sz(w, h)


def test_auto_height_column_clamps_content_basis_preferred_height_and_margin_floor() raises:
    """Upstream auto_height_column_clamps_content_basis_preferred_height_and_margin_floor."""
    var pref_hs = List[Float32]()
    pref_hs.append(50.0)
    pref_hs.append(200.0)
    pref_hs.append(600.0)
    for pref_h in pref_hs:
        for which in range(2):
            var st = LayoutStore()
            st.begin_commit()
            var child_s = LayoutStyle.rune_base(FlexDirection.Row)
            child_s.set_flex_basis(Len.content())
            child_s.set_flex_shrink(0.0)
            child_s.set_height(px(pref_h))
            child_s.set_max_height(px(100.0))
            var child = add_node(st, 2, child_s^, kids(), 1)
            var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
            parent_s.set_width(px(300.0))
            var parent = add_node(st, 1, parent_s^, kids(child))
            st.finish_flatten()
            st.set_leaf_measure(LeafMeasure(measure_tall))
            compute_layout(st, parent, avail_of(which, 300.0, 400.0))
            approx(st.box_layout(child).h, 100.0)
            approx(st.box_layout(parent).h, 100.0)

    # Indefinite-basis padding+border floor applies before margins (pb=24 > max=10, margin=16 -> 40).
    for which in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var child_s = LayoutStyle.rune_base(FlexDirection.Row)
        child_s.set_flex_basis(Len.content())
        child_s.set_flex_shrink(0.0)
        child_s.set_height(px(200.0))
        child_s.set_max_height(px(10.0))
        child_s.set_pad_top(12.0)
        child_s.set_pad_bottom(12.0)
        child_s.set_margin_top(8.0)
        child_s.set_margin_bottom(8.0)
        var child = add_node(st, 2, child_s^, kids(), 1)
        var parent_s = LayoutStyle.rune_base(FlexDirection.Column)
        parent_s.set_width(px(300.0))
        var parent = add_node(st, 1, parent_s^, kids(child))
        st.finish_flatten()
        st.set_leaf_measure(LeafMeasure(measure_tall))
        compute_layout(st, parent, avail_of(which, 300.0, 400.0))
        approx(st.box_layout(child).h, 24.0)
        approx(st.box_layout(parent).h, 40.0)


def measure_face_sibling(a: MeasureArgs) -> Sz:
    """Leaf (ctx 1) for the aspect-ratio test: width `known.width` or 400, height 80 when width is known else 20."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    if a.known.width.is_some():
        return Sz(a.known.width.v, 80.0)
    return Sz(400.0, 20.0)


def test_remeasured_column_updates_unstretched_aspect_ratio_sibling_width() raises:
    """Upstream remeasured_column_updates_unstretched_aspect_ratio_sibling_width."""
    var st = LayoutStore()
    st.begin_commit()
    var face_s = LayoutStyle.rune_base(FlexDirection.Row)
    face_s.set_max_width(px(200.0))
    var face = add_node(st, 2, face_s^, kids(), 1)
    var sib_s = LayoutStyle.rune_base(FlexDirection.Row)
    sib_s.set_flex_basis(px(0.0))
    sib_s.set_flex_grow(1.0)
    sib_s.set_flex_shrink(1.0)
    sib_s.set_min_height(px(0.0))
    sib_s.set_aspect_ratio(Opt.of(0.5))
    var sib = add_node(st, 3, sib_s^, kids(), 1)
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_size(px(295.0), px(200.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 1, lane_s^, kids(face, sib))
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_face_sibling))
    compute_layout(st, lane, asz_max_content())
    var fl = st.box_layout(face)
    var sl = st.box_layout(sib)
    approx(fl.w, 200.0)
    approx(fl.h, 80.0)
    approx(sl.h, 120.0)
    approx(sl.w, 60.0)
    approx(sl.x, 235.0)


def build_unbreakable_face(mut st: LayoutStore, flex_shrink: Float32, min_height: Opt) raises -> SlotId:
    """Upstream build_unbreakable_face: a paragraph and a 600 px wide leaf in a shrinkable body, inside a max-width face."""
    var para = add_node(st, 10, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), PARA_IDX)
    var wide = add_node(st, 12, fixed_style(600.0, 40.0), List[SlotId]())
    var body_s = LayoutStyle.rune_base(FlexDirection.Column)
    body_s.set_width(pct(1.0))
    body_s.set_flex_shrink(1.0)
    body_s.set_min_width(px(0.0))
    var body = add_node(st, 9, body_s^, kids(para, wide))
    var marker = add_leaf(st, 8, fixed_style(20.0, 16.0))
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_width(pct(1.0))
    var row = add_node(st, 7, row_s^, kids(marker, body))
    var md_s = LayoutStyle.rune_base(FlexDirection.Column)
    md_s.set_width(pct(1.0))
    var md = add_node(st, 6, md_s^, kids(row))
    var face_s = LayoutStyle.rune_base(FlexDirection.Column)
    face_s.set_max_width(pct(1.0))
    face_s.set_flex_shrink(flex_shrink)
    if min_height.is_some():
        face_s.set_min_height(px(min_height.v))
    # `min_height` is `Opt.none()` for `min-height: auto`, so the face keeps its content minimum.
    face_s.set_pad_left(12.0)
    face_s.set_pad_right(12.0)
    face_s.set_pad_top(8.0)
    face_s.set_pad_bottom(8.0)
    return add_node(st, 5, face_s^, kids(md))


def measure_keep_min_80(a: MeasureArgs) -> Sz:
    """Leaf (ctx 1) for remeasured_shrinkable, `min_h` = 80: width `known.width` or 400; height 80 when width is known
    (min-content height probes return `min_h`), else 20."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    if a.known.width.is_some():
        return Sz(a.known.width.v, 80.0)
    return Sz(400.0, 20.0)


def measure_keep_min_30(a: MeasureArgs) -> Sz:
    """Leaf (ctx 1) for remeasured_shrinkable, `min_h` = 30: as `measure_keep_min_80` with min-content height 30."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    if a.known.width.is_some():
        var h: Float32 = 80.0
        if a.avail.height.is_min_content():
            h = 30.0
        return Sz(a.known.width.v, h)
    return Sz(400.0, 20.0)


def test_remeasured_shrinkable_child_keeps_new_content_minimum_height() raises:
    """Upstream remeasured_shrinkable_child_keeps_new_content_minimum_height."""
    # `min-height: auto` keeps the wrapped 96 px minimum.
    var st = LayoutStore()
    st.begin_commit()
    var face = build_unbreakable_face(st, 1.0, Opt.none())
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_size(px(295.0), px(60.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 4, lane_s^, kids(face))
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_bubble_full))
    compute_layout(st, lane, asz_max_content())
    approx(st.box_layout(face).h, 96.0)

    # Explicit `min-height: 0` still permits shrinking.
    var st_zero = LayoutStore()
    st_zero.begin_commit()
    var face_zero = build_unbreakable_face(st_zero, 1.0, Opt.of(0.0))
    var lane_zero_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_zero_s.set_size(px(295.0), px(60.0))
    lane_zero_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane_zero = add_node(st_zero, 4, lane_zero_s^, kids(face_zero))
    st_zero.finish_flatten()
    st_zero.set_leaf_measure(LeafMeasure(measure_bubble_full))
    compute_layout(st_zero, lane_zero, asz_max_content())
    approx(st_zero.box_layout(face_zero).h, 60.0)

    # A leaf whose minimum main size was deferred takes its clamped min-content height (80 or 30).
    for ci in range(2):
        var lst = LayoutStore()
        lst.begin_commit()
        var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
        leaf_s.set_max_width(px(200.0))
        leaf_s.set_flex_shrink(1.0)
        var leaf = add_node(lst, 2, leaf_s^, List[SlotId](), 1)
        var sib = add_node(lst, 3, fixed_style(50.0, 50.0), List[SlotId]())
        var ls = LayoutStyle.rune_base(FlexDirection.Column)
        var lane_h: Float32 = 100.0
        var expected_h: Float32 = 80.0
        if ci == 1:
            lane_h = 70.0
            expected_h = 30.0
        ls.set_size(px(300.0), px(lane_h))
        ls.set_align_items(AlignItems.new(AlignItemsKeyword.End))
        var root = add_node(lst, 1, ls^, kids(leaf, sib))
        lst.finish_flatten()
        if ci == 0:
            lst.set_leaf_measure(LeafMeasure(measure_keep_min_80))
        else:
            lst.set_leaf_measure(LeafMeasure(measure_keep_min_30))
        compute_layout(lst, root, asz_max_content())
        approx(lst.box_layout(leaf).h, expected_h)


def probe_leaf_measure(
    cnt: Pointer[Int, MutUntrackedOrigin], clamped: Pointer[Int, MutUntrackedOrigin], raw_w: Float32
) -> LeafMeasure:
    """Leaf (ctx 1) of no_extra_remeasure: a ComputeSize probe counts into `cnt`, and one with a known width into
    `clamped`. Width `known.width` or `raw_w`; height 80 when the width is known, else 20."""

    def m(a: MeasureArgs) {var cnt, var clamped, var raw_w} -> Sz:
        if a.ctx != 1:
            return Sz(0.0, 0.0)
        if a.run_mode == RunMode.ComputeSize:
            cnt[] = cnt[] + 1
            if a.known.width.s:
                clamped[] = clamped[] + 1
        if a.known.width.is_some():
            return Sz(a.known.width.v, 80.0)
        return Sz(raw_w, 20.0)

    return LeafMeasure(m)


def no_extra_leaf_run(raw_w: Float32) raises -> Tuple[Int, Int, BoxLayout]:
    """Returns (ComputeSize probes, probes with a known width, leaf box) for a 200-max-width leaf in a 300x200 lane."""
    var st = LayoutStore()
    st.begin_commit()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_max_width(px(200.0))
    var leaf = add_node(st, 2, leaf_s^, List[SlotId](), 1)
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_size(px(300.0), px(200.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 1, lane_s^, kids(leaf))
    st.finish_flatten()
    var cnt = unsafe_alloc[Int](1)
    cnt[] = 0
    var clamped = unsafe_alloc[Int](1)
    clamped[] = 0
    st.set_leaf_measure(probe_leaf_measure(cnt, clamped, raw_w))
    compute_layout(st, lane, asz_max_content())
    var out = (cnt[], clamped[], st.box_layout(leaf))
    cnt.unsafe_free()
    clamped.unsafe_free()
    return out^


def para_probe_measure(cnt: Pointer[Int, MutUntrackedOrigin]) -> LeafMeasure:
    """Paragraph leaf (ctx PARA_IDX) of no_extra_remeasure: a fixed 40 x 20 line; counts its ComputeSize probes."""

    def m(a: MeasureArgs) {var cnt} -> Sz:
        if a.ctx != PARA_IDX:
            return Sz(0.0, 0.0)
        if a.run_mode == RunMode.ComputeSize:
            cnt[] = cnt[] + 1
        return Sz(40.0, 20.0)

    return LeafMeasure(m)


def container_probe_run(wide_w: Float32) raises -> Tuple[Int, BoxLayout]:
    """Returns (paragraph ComputeSize probes, face box) for a paragraph beside a `wide_w` leaf in a 295 px lane."""
    var st = LayoutStore()
    st.begin_commit()
    var para = add_node(st, 10, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), PARA_IDX)
    var wide = add_node(st, 12, fixed_style(wide_w, 40.0), List[SlotId]())
    var body_s = LayoutStyle.rune_base(FlexDirection.Column)
    body_s.set_width(pct(1.0))
    body_s.set_flex_shrink(1.0)
    body_s.set_min_width(px(0.0))
    var body = add_node(st, 9, body_s^, kids(para, wide))
    var marker = add_leaf(st, 8, fixed_style(20.0, 16.0))
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_width(pct(1.0))
    var row = add_node(st, 7, row_s^, kids(marker, body))
    var face_s = LayoutStyle.rune_base(FlexDirection.Column)
    face_s.set_max_width(pct(1.0))
    face_s.set_pad_left(12.0)
    face_s.set_pad_right(12.0)
    face_s.set_pad_top(8.0)
    face_s.set_pad_bottom(8.0)
    var face = add_node(st, 5, face_s^, kids(row))
    var lane_s = LayoutStyle.rune_base(FlexDirection.Column)
    lane_s.set_width(px(295.0))
    lane_s.set_align_items(AlignItems.new(AlignItemsKeyword.End))
    var lane = add_node(st, 4, lane_s^, kids(face))
    st.finish_flatten()
    var cnt = unsafe_alloc[Int](1)
    cnt[] = 0
    st.set_leaf_measure(para_probe_measure(cnt))
    compute_layout(st, lane, asz_max_content())
    var out = (cnt[], st.box_layout(face))
    cnt.unsafe_free()
    return out^


def test_no_extra_remeasure_probe_when_cross_width_matches_or_fits_max_width() raises:
    """Upstream no_extra_remeasure_probe_when_cross_width_matches_or_fits_max_width."""
    var raws = List[Float32]()
    raws.append(150.0)
    raws.append(200.0)
    for raw_w in raws:
        var r = no_extra_leaf_run(raw_w)
        assert_true(r[0] <= 2, String("raw_w=", raw_w, ": expected <= 2 probes, got ", r[0]))
        assert_equal(r[1], 0)
        approx(r[2].w, raw_w)
        approx(r[2].h, 20.0)

    var over = no_extra_leaf_run(250.0)
    assert_true(over[1] > 0)
    approx(over[2].w, 200.0)
    approx(over[2].h, 80.0)

    var under = container_probe_run(200.0)
    var exact = container_probe_run(251.0)
    approx(exact[1].w, 295.0)
    assert_equal(exact[0], under[0])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
