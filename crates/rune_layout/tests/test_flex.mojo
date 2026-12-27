# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/flex.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Flexbox solver integration tests (fixed-size measures; see golden harness for the rest)."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import Opt, ASz, AvailableSpace
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    FlexDirection, FlexWrap, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Direction,
    BoxSizing, Overflow, Contain,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, auto_, px, pct, fixed_style, add_node, add_leaf, kids, layout_max, layout_def


def test_row_and_col_fast_paths_with_gap_and_padding() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = add_leaf(st, 2, fixed_style(50, 20))
    var b = add_leaf(st, 3, fixed_style(70, 30))
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_padding_all(10)
    rs.set_gap(8, 4)
    rs.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
    var root = add_node(st, 1, rs^, kids(a, b))
    layout_max(st, root)
    var rl = st.box_layout(root)
    approx(rl.w, 10 + 50 + 8 + 70 + 10)
    approx(rl.h, 10 + 30 + 10)
    approx(st.box_layout(a).x, 10)
    approx(st.box_layout(a).y, 15)
    approx(st.box_layout(b).x, 68)
    approx(st.box_layout(b).y, 10)
    approx(rl.inset_l, 10)
    approx(rl.inset_t, 10)
    approx(rl.inset_r, 10)
    approx(rl.inset_b, 10)


def test_grow_shrink_and_freeze_loop_clamp() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_grow(1)
    s1.set_max_width(px(80))
    s1.set_height(px(20))
    var c1 = add_leaf(st, 2, s1^)
    var s2 = LayoutStyle.rune_base(FlexDirection.Row)
    s2.set_grow(1)
    s2.set_height(px(20))
    var c2 = add_leaf(st, 3, s2^)
    var root = add_node(st, 1, fixed_style(300, 40), kids(c1, c2))
    layout_def(st, root, 300, 40)
    approx(st.box_layout(c1).w, 80)
    approx(st.box_layout(c2).w, 220)
    approx(st.box_layout(c2).x, 80)

    var st2 = LayoutStore()
    st2.begin_commit()
    var ks = List[SlotId]()
    for k in range(2):
        var s = fixed_style(200, 20)
        s.set_flex_shrink(1)
        s.set_min_width(px(0))
        ks.append(add_leaf(st2, UInt64(k + 2), s^))
    var r = add_node(st2, 1, fixed_style(300, 20), ks)
    layout_max(st2, r)
    approx(st2.box_layout(ks[0]).w, 150)
    approx(st2.box_layout(ks[1]).w, 150)


def test_flex_wrap_and_align_content_and_order() raises:
    var st = LayoutStore()
    st.begin_commit()
    var ks = List[SlotId]()
    var orders = List[Int32]()
    orders.append(2)
    orders.append(0)
    orders.append(1)
    for i in range(3):
        var s = fixed_style(60, 20)
        s.set_order(orders[i])
        ks.append(add_leaf(st, UInt64(i + 2), s^))
    var rs = fixed_style(130, 100)
    rs.set_flex_wrap(FlexWrap.Wrap)
    rs.set_gap(10, 5)
    rs.set_align_content(AlignContent.new(AlignContentKeyword.SpaceBetween))
    var root = add_node(st, 1, rs^, ks)
    layout_max(st, root)
    approx(st.box_layout(ks[1]).x, 0)
    approx(st.box_layout(ks[1]).y, 0)
    approx(st.box_layout(ks[2]).x, 70)
    approx(st.box_layout(ks[2]).y, 0)
    approx(st.box_layout(ks[0]).x, 0)
    approx(st.box_layout(ks[0]).y, 80)


def test_flex_reverse_and_justify_content() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = add_leaf(st, 2, fixed_style(40, 10))
    var b = add_leaf(st, 3, fixed_style(60, 10))
    var rs = fixed_style(200, 20)
    rs.set_flex_direction(FlexDirection.RowReverse)
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceBetween))
    var root = add_node(st, 1, rs^, kids(a, b))
    layout_max(st, root)
    approx(st.box_layout(b).x, 0)
    approx(st.box_layout(a).x, 160)


def test_aspect_ratio_post_clamp_and_whole_rows() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_width(px(400))
    s.set_max_width(px(100))
    s.set_aspect_ratio(Opt.of(2.0))
    var leaf = add_leaf(st, 2, s^)
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var root = add_node(st, 1, root_s^, kids(leaf))
    layout_max(st, root)
    approx(st.box_layout(leaf).w, 100)
    approx(st.box_layout(leaf).h, 50)

    var st2 = LayoutStore()
    st2.begin_commit()
    var c = add_leaf(st2, 2, fixed_style(50, 10.6))
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_whole_rows()
    var r = add_node(st2, 1, rs^, kids(c))
    layout_max(st2, r)
    approx(st2.box_layout(c).h, 11)
    approx(st2.box_layout(r).h, 11)


def test_content_box_and_hidden_child() raises:
    var st = LayoutStore()
    st.begin_commit()
    var cb = fixed_style(100, 40)
    cb.set_box_sizing(BoxSizing.ContentBox)
    cb.set_padding_all(10)
    var c1 = add_leaf(st, 2, cb^)
    var hid = fixed_style(500, 500)
    hid.set_hidden(True)
    var c2 = add_leaf(st, 3, hid^)
    var root = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Row), kids(c1, c2))
    layout_max(st, root)
    approx(st.box_layout(c1).w, 120)
    approx(st.box_layout(c1).h, 60)
    approx(st.box_layout(c2).w, 0)
    approx(st.box_layout(root).w, 120)


def test_flex_auto_margins_wrap_reverse_column_reverse_and_rtl() raises:
    var st = LayoutStore()
    st.begin_commit()
    var c1s = fixed_style(40, 20)
    c1s.set_margin(LenRect(auto_(), auto_(), auto_(), auto_()))
    var c1 = add_leaf(st, 2, c1s^)
    var root = add_node(st, 1, fixed_style(200, 100), kids(c1))
    layout_max(st, root)
    approx(st.box_layout(c1).x, 80)
    approx(st.box_layout(c1).y, 40)

    var st2 = LayoutStore()
    st2.begin_commit()
    var a = add_leaf(st2, 2, fixed_style(20, 30))
    var b = add_leaf(st2, 3, fixed_style(20, 40))
    var rs = fixed_style(50, 100)
    rs.set_flex_direction(FlexDirection.ColumnReverse)
    var r = add_node(st2, 1, rs^, kids(a, b))
    layout_max(st2, r)
    approx(st2.box_layout(a).y, 70)
    approx(st2.box_layout(b).y, 30)

    var st3 = LayoutStore()
    st3.begin_commit()
    var a3 = add_leaf(st3, 2, fixed_style(60, 20))
    var b3 = add_leaf(st3, 3, fixed_style(60, 20))
    var rs3 = fixed_style(100, 100)
    rs3.set_flex_wrap(FlexWrap.WrapReverse)
    rs3.set_align_content(AlignContent.new(AlignContentKeyword.FlexStart))
    var r3 = add_node(st3, 1, rs3^, kids(a3, b3))
    layout_max(st3, r3)
    approx(st3.box_layout(a3).y, 80)
    approx(st3.box_layout(b3).y, 60)

    var st4 = LayoutStore()
    st4.begin_commit()
    var s = fixed_style(50, 20)
    s.set_inset(LenRect(auto_(), px(5), px(3), auto_()))
    var a4 = add_leaf(st4, 2, s^)
    var rs4 = fixed_style(200, 40)
    rs4.set_direction(Direction.Rtl)
    var r4 = add_node(st4, 1, rs4^, kids(a4))
    layout_max(st4, r4)
    approx(st4.box_layout(a4).x, 145)
    approx(st4.box_layout(a4).y, 3)


def test_auto_cross_nowrap_and_wrap_do_not_stretch_child_to_ancestor_available_space() raises:
    for wi in range(2):
        var st = LayoutStore()
        st.begin_commit()
        st.set_measure_size(1, 120, 20)
        var child = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row), 1)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(800))
        rs.set_flex_wrap(FlexWrap.NoWrap if wi == 0 else FlexWrap.Wrap)
        var root = add_node(st, 1, rs^, kids(child))
        layout_def(st, root, 800, 600)
        approx(st.box_layout(child).w, 120)
        approx(st.box_layout(child).h, 20)
        approx(st.box_layout(root).h, 20)


def test_column_percent_height_and_nested_row() raises:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(1, 120, 20)
    var leaf = add_leaf(st, 3, LayoutStyle.rune_base(FlexDirection.Row), 1)
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_width(px(800))
    var row = add_node(st, 2, row_s^, kids(leaf))
    var col_s = LayoutStyle.rune_base(FlexDirection.Column)
    col_s.set_width(px(800))
    col_s.set_height(pct(1))
    var root = add_node(st, 1, col_s^, kids(row))
    layout_def(st, root, 800, 600)
    approx(st.box_layout(row).h, 20)
    approx(st.box_layout(leaf).h, 20)
    approx(st.box_layout(root).h, 600)
    layout_def(st, root, 800, 620)
    approx(st.box_layout(root).h, 620)
    approx(st.box_layout(row).h, 20)


def test_flex_scrollable_overflow_content_size() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = add_leaf(st, 2, fixed_style(150, 40))
    var b = add_leaf(st, 3, fixed_style(150, 140))
    a_style_no_shrink(st, a)
    var rs = fixed_style(200, 100)
    rs.set_overflow(Overflow.Hidden, Overflow.Hidden)
    var root = add_node(st, 1, rs^, kids(a, b))
    layout_max(st, root)
    var cs = st.content_size(root)
    approx(cs.width, 300)
    approx(cs.height, 140)


def a_style_no_shrink(mut st: LayoutStore, id: SlotId):
    var s = st.style(id).copy()
    s.set_flex_shrink(0)
    st.set_style_and_mark_ancestors(id, s^)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
