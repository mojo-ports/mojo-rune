# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/block_oof.rs and solver_aspect_hardening.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Block layout, out-of-flow positioning and aspect-ratio transfer integration tests."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import Opt, Line
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    FlexDirection, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Display, BoxSizing,
    Position, Overflow, BoxLayout,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, auto_, px, pct, fixed_style, add_node, add_leaf, kids, layout_max, layout_def


def _blk() -> LayoutStyle:
    var s = LayoutStyle()
    s.set_display(Display.Block)
    return s^


def test_block_vertical_margin_collapsing_and_centering() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = _blk()
    a.set_size(px(100), px(20))
    a.set_margin_bottom(30)
    a.set_margin(LenRect(auto_(), auto_(), px(0), px(30)))
    var ca = add_leaf(st, 2, a^)
    var b = _blk()
    b.set_size(px(100), px(25))
    b.set_margin_top(20)
    var cb = add_leaf(st, 3, b^)
    var rs = LayoutStyle()
    rs.set_display(Display.FlowRoot)
    rs.set_width(px(300))
    var root = add_node(st, 1, rs^, kids(ca, cb))
    layout_max(st, root)
    approx(st.box_layout(ca).x, 100)
    approx(st.box_layout(cb).y, 50)
    approx(st.box_layout(root).h, 75)


def test_block_negative_margin_collapse_and_empty_through() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = _blk()
    a.set_size(px(50), px(20))
    a.set_margin_bottom(25)
    var ca = add_leaf(st, 2, a^)
    var empty = _blk()
    empty.set_margin_top(10)
    empty.set_margin_bottom(-5)
    var ce = add_leaf(st, 3, empty^)
    var b = _blk()
    b.set_size(px(50), px(20))
    b.set_margin_top(-10)
    var cb = add_leaf(st, 4, b^)
    var rs = LayoutStyle()
    rs.set_display(Display.FlowRoot)
    rs.set_width(px(100))
    var root = add_node(st, 1, rs^, kids(ca, ce, cb))
    layout_max(st, root)
    approx(st.box_layout(cb).y, 35)


def test_absolute_insets_stretch_auto_margin_and_static_position() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_absolute_inset(LenRect(px(10), px(20), px(5), px(15)))
    var c1 = add_leaf(st, 2, s1^)
    var s2 = LayoutStyle.rune_base(FlexDirection.Row)
    s2.set_size(px(60), px(40))
    s2.set_absolute_inset(LenRect(px(0), px(0), px(0), px(0)))
    s2.set_margin(LenRect(auto_(), auto_(), auto_(), auto_()))
    var c2 = add_leaf(st, 3, s2^)
    var s3 = LayoutStyle.rune_base(FlexDirection.Row)
    s3.set_size(px(40), px(20))
    s3.set_position_absolute()
    var c3 = add_leaf(st, 4, s3^)
    var s4 = LayoutStyle.rune_base(FlexDirection.Row)
    s4.set_size(px(50), px(30))
    s4.set_absolute_inset(LenRect(auto_(), pct(0.1), auto_(), px(10)))
    var c4 = add_leaf(st, 5, s4^)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_size(px(200), px(100))
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.Center))
    rs.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
    var root = add_node(st, 1, rs^, kids(c1, c2, c3, c4))
    layout_max(st, root)
    var b1 = st.box_layout(c1)
    approx(b1.x, 10)
    approx(b1.y, 5)
    approx(b1.w, 170)
    approx(b1.h, 80)
    var b2 = st.box_layout(c2)
    approx(b2.x, 70)
    approx(b2.y, 30)
    var b3 = st.box_layout(c3)
    approx(b3.x, 80)
    approx(b3.y, 40)
    var b4 = st.box_layout(c4)
    approx(b4.x, 130)
    approx(b4.y, 60)


def test_absolute_bubbles_past_static_parent_to_relative_ancestor() raises:
    var st = LayoutStore()
    st.begin_commit()
    var abs_s = LayoutStyle.rune_base(FlexDirection.Row)
    abs_s.set_size(px(20), px(20))
    abs_s.set_absolute_inset(LenRect(px(15), auto_(), px(25), auto_()))
    var c_abs = add_leaf(st, 3, abs_s^)
    var mid = LayoutStyle()
    mid.set_size(px(100), px(100))
    var c_mid = add_node(st, 2, mid^, kids(c_abs))
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_size(px(300), px(200))
    root_s.set_padding_all(50)
    var root = add_node(st, 1, root_s^, kids(c_mid))
    layout_max(st, root)
    approx(st.box_layout(c_abs).x, 15)
    approx(st.box_layout(c_abs).y, 25)


def _oof_auto_width_case(max_w: Float32, label_w: Float32) raises -> List[Float32]:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(10, label_w, 16)
    var ls = LayoutStyle.rune_base(FlexDirection.Row)
    ls.set_flex_shrink(1)
    ls.set_min_width(px(0))
    var label = add_leaf(st, 10, ls^, 10)
    var cs = LayoutStyle.rune_base(FlexDirection.Row)
    cs.set_flex_shrink(1)
    cs.set_min_width(px(0))
    var content = add_node(st, 9, cs^, kids(label))
    var ss = LayoutStyle.rune_base(FlexDirection.Row)
    ss.set_size(px(40), px(16))
    var shortcut = add_leaf(st, 8, ss^)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_height(px(28))
    var item_row = add_node(st, 7, rs^, kids(content, shortcut))
    var vs = LayoutStyle.rune_base(FlexDirection.Column)
    vs.set_width(pct(1))
    vs.set_flex_shrink(1)
    vs.set_min_height(px(0))
    vs.set_overflow(Overflow.Visible, Overflow.Scroll)
    var scroll_vp = add_node(st, 6, vs^, kids(item_row))
    var ws = LayoutStyle.rune_base(FlexDirection.Column)
    ws.set_width(pct(1))
    ws.set_flex_shrink(1)
    ws.set_min_height(px(0))
    var scroll_wrap = add_node(st, 5, ws^, kids(scroll_vp))
    var os = LayoutStyle.rune_base(FlexDirection.Column)
    os.set_position_absolute()
    os.set_inset(LenRect(px(16), auto_(), px(40), auto_()))
    os.set_min_width(px(160))
    if max_w > 0:
        os.set_max_width(px(max_w))
    os.set_padding_all(4)
    var overlay = add_node(st, 2, os^, kids(scroll_wrap))
    var root_s = LayoutStyle.rune_base(FlexDirection.Column)
    root_s.set_size(px(900), px(400))
    var root = add_node(st, 1, root_s^, kids(overlay))
    layout_def(st, root, 900, 400)
    var out = List[Float32]()
    out.append(st.box_layout(overlay).w)
    out.append(st.box_layout(scroll_wrap).w)
    out.append(st.box_layout(scroll_vp).w)
    out.append(st.box_layout(label).w)
    out.append(st.box_layout(shortcut).x)
    out.append(st.box_layout(shortcut).w)
    return out^


def test_oof_auto_width_clamps_before_final_layout_for_percent_descendants() raises:
    var r = _oof_auto_width_case(220, 500)
    approx(r[0], 220)
    approx(r[1], 212)
    approx(r[2], 212)
    approx(r[3], 172)
    approx(r[4], 172)
    approx(r[5], 40)
    var r2 = _oof_auto_width_case(0, 500)
    approx(r2[0], 548)
    approx(r2[1], 540)
    approx(r2[3], 500)
    var r3 = _oof_auto_width_case(220, 30)
    approx(r3[0], 160)
    approx(r3[1], 152)
    approx(r3[3], 30)


def test_oof_padding_floors_clamped_size_over_smaller_max_size() raises:
    var st = LayoutStore()
    st.begin_commit()
    var ls = LayoutStyle.rune_base(FlexDirection.Row)
    ls.set_size(px(5), px(5))
    var leaf = add_leaf(st, 3, ls^)
    var os = LayoutStyle.rune_base(FlexDirection.Column)
    os.set_position_absolute()
    os.set_inset(LenRect(px(0), auto_(), px(0), auto_()))
    os.set_padding_all(12)
    os.set_max_width(px(10))
    os.set_max_height(px(10))
    var overlay = add_node(st, 2, os^, kids(leaf))
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_size(px(300), px(200))
    var root = add_node(st, 1, rs^, kids(overlay))
    layout_def(st, root, 300, 200)
    approx(st.box_layout(overlay).w, 24)
    approx(st.box_layout(overlay).h, 24)


def _deferred_case(align_count: Int, oof_count: Int, definite: Float32) raises -> List[BoxLayout]:
    """Returns [root, aligned..., oof..., nested, end_nested]."""
    var st = LayoutStore()
    st.begin_commit()
    var next_id = UInt64(2)
    var children = List[SlotId]()
    var aligned = List[SlotId]()
    var direct = List[SlotId]()
    var split = oof_count // 2
    for j in range(split):
        var os = LayoutStyle()
        os.set_position_absolute()
        os.set_size(px(20), px(8))
        if j % 2 == 0:
            os.set_inset(LenRect(auto_(), px(5), auto_(), auto_()))
        var slot = add_leaf(st, next_id, os^)
        next_id += 1
        children.append(slot)
        direct.append(slot)
    var nested_oof = SlotId(0)
    var end_nested = SlotId(0)
    for i in range(align_count):
        var w = Float32(40) + Float32(i) * 10
        var cs = LayoutStyle()
        if i == align_count - 1:
            cs.set_display(Display.Flex)
            cs.set_flex_direction(FlexDirection.Row)
            cs.set_justify_content(AlignContent.new(AlignContentKeyword.FlexEnd))
        else:
            cs.set_display(Display.Block)
        cs.set_size(px(w), px(10))
        if i % 2 == 0:
            cs.set_margin(LenRect(auto_(), auto_(), px(0), px(0)))
        else:
            cs.set_margin(LenRect(auto_(), px(0), px(0), px(0)))
        var nested_kids = List[SlotId]()
        if i == 0 or i == align_count - 1:
            var ns = LayoutStyle()
            ns.set_position_absolute()
            ns.set_size(px(12), px(6))
            var nslot = add_leaf(st, next_id, ns^)
            next_id += 1
            if i == 0:
                nested_oof = nslot
            else:
                end_nested = nslot
            nested_kids.append(nslot)
        var slot = add_node(st, next_id, cs^, nested_kids)
        next_id += 1
        children.append(slot)
        aligned.append(slot)
    for j in range(split, oof_count):
        var os2 = LayoutStyle()
        os2.set_position_absolute()
        os2.set_size(px(20), px(8))
        if j % 2 == 0:
            os2.set_inset(LenRect(auto_(), px(5), auto_(), auto_()))
        var slot2 = add_leaf(st, next_id, os2^)
        next_id += 1
        children.append(slot2)
        direct.append(slot2)
    var ws = LayoutStyle()
    ws.set_display(Display.Block)
    ws.set_size(px(400), px(10))
    var wide = add_leaf(st, next_id, ws^)
    next_id += 1
    children.append(wide)
    var rs = LayoutStyle()
    rs.set_display(Display.FlowRoot)
    rs.set_position(Position.Relative)
    rs.set_padding_all(10)
    if definite > 0:
        rs.set_width(px(definite))
    var root = add_node(st, 1, rs^, children)
    layout_max(st, root)
    var out = List[BoxLayout]()
    out.append(st.box_layout(root))
    for a in aligned:
        out.append(st.box_layout(a))
    for d in direct:
        out.append(st.box_layout(d))
    out.append(st.box_layout(nested_oof))
    out.append(st.box_layout(end_nested))
    return out^


def test_block_auto_width_deferred_align_and_direct_oof_parity() raises:
    var counts = List[Tuple[Int, Int]]()
    counts.append((2, 4))
    counts.append((4, 8))
    counts.append((5, 9))
    counts.append((7, 11))
    for ci in range(len(counts)):
        var align_count = counts[ci][0]
        var oof_count = counts[ci][1]
        var auto_r = _deferred_case(align_count, oof_count, 0)
        var ref_r = _deferred_case(align_count, oof_count, 420)
        var expected_h = Float32(20) + Float32(align_count + 1) * 10
        approx(auto_r[0].w, 420)
        approx(auto_r[0].h, expected_h)
        approx(ref_r[0].w, 420)
        approx(ref_r[0].h, expected_h)
        for i in range(align_count):
            var w = Float32(40) + Float32(i) * 10
            var expected_x = Float32(10) + (Float32(400) - w) * 0.5 if i % 2 == 0 else Float32(10) + (Float32(400) - w)
            approx(auto_r[1 + i].x, expected_x)
            approx(auto_r[1 + i].y, Float32(10) + Float32(i) * 10)
            approx(auto_r[1 + i].x, ref_r[1 + i].x)
            approx(auto_r[1 + i].y, ref_r[1 + i].y)
        var nested = auto_r[1 + align_count + oof_count]
        approx(nested.x, 190)
        approx(nested.y, 10)
        approx(nested.x, ref_r[1 + align_count + oof_count].x)
        var last = align_count - 1
        var last_w = Float32(40) + Float32(last) * 10
        var last_x = Float32(10) + (Float32(400) - last_w) * 0.5 if last % 2 == 0 else Float32(10) + (Float32(400) - last_w)
        var end_nested = auto_r[2 + align_count + oof_count]
        approx(end_nested.x, last_x + last_w - 12)
        approx(end_nested.y, Float32(10) + Float32(last) * 10)
        approx(end_nested.x, ref_r[2 + align_count + oof_count].x)
        var split = oof_count // 2
        for j in range(oof_count):
            var ex = Float32(395) if j % 2 == 0 else Float32(10)
            var ey = Float32(10) if j < split else Float32(10) + Float32(align_count) * 10
            approx(auto_r[1 + align_count + j].x, ex)
            approx(auto_r[1 + align_count + j].y, ey)
            approx(auto_r[1 + align_count + j].x, ref_r[1 + align_count + j].x)
            approx(auto_r[1 + align_count + j].y, ref_r[1 + align_count + j].y)


def _asym_pb(mut s: LayoutStyle):
    s.set_pad_left(15)
    s.set_pad_right(15)
    s.set_pad_top(4)
    s.set_pad_bottom(4)
    s.set_border(3, 5, 3, 5)


def test_stretched_block_and_grid_containers_transfer_aspect_ratio() raises:
    var st = LayoutStore()
    st.begin_commit()
    var l1 = add_leaf(st, 10, LayoutStyle())
    var bb = _blk()
    bb.set_box_sizing(BoxSizing.BorderBox)
    bb.set_aspect_ratio(Opt.of(2.0))
    _asym_pb(bb)
    var blk_bb = add_node(st, 2, bb^, kids(l1))
    var l2 = add_leaf(st, 11, LayoutStyle())
    var cb = _blk()
    cb.set_box_sizing(BoxSizing.ContentBox)
    cb.set_aspect_ratio(Opt.of(2.0))
    _asym_pb(cb)
    var blk_cb = add_node(st, 3, cb^, kids(l2))
    var l3 = add_leaf(st, 12, LayoutStyle())
    var gb = LayoutStyle()
    gb.set_equal_columns(1)
    gb.set_box_sizing(BoxSizing.BorderBox)
    gb.set_aspect_ratio(Opt.of(2.0))
    _asym_pb(gb)
    var grid_bb = add_node(st, 4, gb^, kids(l3))
    var l4 = add_leaf(st, 13, LayoutStyle())
    var gc = LayoutStyle()
    gc.set_equal_columns(1)
    gc.set_box_sizing(BoxSizing.ContentBox)
    gc.set_aspect_ratio(Opt.of(2.0))
    _asym_pb(gc)
    var grid_cb = add_node(st, 5, gc^, kids(l4))
    var root_s = LayoutStyle()
    root_s.set_display(Display.FlowRoot)
    root_s.set_width(px(240))
    var root = add_node(st, 1, root_s^, kids(blk_bb, blk_cb, grid_bb, grid_cb))
    layout_max(st, root)
    approx(st.box_layout(blk_bb).w, 240)
    approx(st.box_layout(blk_bb).h, 120)
    approx(st.box_layout(grid_bb).w, 240)
    approx(st.box_layout(grid_bb).h, 120)
    approx(st.box_layout(blk_cb).w, 240)
    approx(st.box_layout(blk_cb).h, 114)
    approx(st.box_layout(grid_cb).w, 240)
    approx(st.box_layout(grid_cb).h, 114)


def test_oof_inset_stretched_aspect_ratio_transfers_post_clamp() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = LayoutStyle()
    s1.set_absolute_inset(LenRect(px(20), px(20), px(10), auto_()))
    s1.set_max_width(px(200))
    s1.set_max_height(px(500))
    s1.set_aspect_ratio(Opt.of(2.0))
    var c1 = add_leaf(st, 2, s1^)
    var s2 = LayoutStyle()
    s2.set_absolute_inset(LenRect(px(190), px(190), px(10), auto_()))
    s2.set_pad_left(40)
    s2.set_pad_right(40)
    s2.set_pad_top(5)
    s2.set_pad_bottom(5)
    s2.set_aspect_ratio(Opt.of(2.0))
    var c2 = add_leaf(st, 3, s2^)
    var s3 = LayoutStyle()
    s3.set_box_sizing(BoxSizing.ContentBox)
    s3.set_absolute_inset(LenRect(px(20), px(20), px(15), auto_()))
    _asym_pb(s3)
    s3.set_max_width(px(200))
    s3.set_max_height(px(500))
    s3.set_aspect_ratio(Opt.of(2.0))
    var c3 = add_leaf(st, 4, s3^)
    var s4 = LayoutStyle()
    s4.set_box_sizing(BoxSizing.ContentBox)
    s4.set_absolute_inset(LenRect(px(10), auto_(), px(20), px(20)))
    s4.set_pad_left(10)
    s4.set_pad_right(10)
    s4.set_pad_top(20)
    s4.set_pad_bottom(20)
    s4.set_max_width(px(500))
    s4.set_max_height(px(100))
    s4.set_aspect_ratio(Opt.of(2.0))
    var c4 = add_leaf(st, 5, s4^)
    var root_s = LayoutStyle()
    root_s.set_display(Display.FlowRoot)
    root_s.set_position(Position.Relative)
    root_s.set_size(px(400), px(400))
    var root = add_node(st, 1, root_s^, kids(c1, c2, c3, c4))
    layout_max(st, root)
    var b1 = st.box_layout(c1)
    approx(b1.w, 200)
    approx(b1.h, 100)
    approx(b1.x, 20)
    approx(b1.y, 10)
    approx(st.box_layout(c2).w, 80)
    approx(st.box_layout(c2).h, 40)
    approx(st.box_layout(c3).w, 240)
    approx(st.box_layout(c3).h, 114)
    approx(st.box_layout(c4).w, 220)
    approx(st.box_layout(c4).h, 140)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
