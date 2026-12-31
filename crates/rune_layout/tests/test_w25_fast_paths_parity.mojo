# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/w25_fast_paths_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""W25 fast-path parity: fast_col counts and nesting, definite-height fail-closed guards, fast_row auto-cross
and shrink, and fixed-cross shrink guards. Each case builds the tree twice, once on the fast path and once
with `order: 1` (generic flex), and compares boxes, content sizes and baselines bit-for-bit.

Ported: fast_col_counts_and_three_level_nested_scratch_reuse_parity,
fast_col_definite_parent_h_fail_closed_guards_and_single_pass (minus its ComputeSize call-count assert),
fast_row_auto_cross_and_shrink_parity, fast_row_fixed_cross_shrink_guards_parity, and
plain_leaf_fast_path_matches_inner_bit_for_bit (5 of 6 upstream tests).

plain_leaf runs solver.compute_leaf on one store leaf per variant (fast style and `order: 1` copy, one store each),
with a LeafMeasure closure that records (known, avail) and returns the case's raw size. The upstream
`compute_leaf_layout` entry point is the store-bound `compute_leaf`; its baseline is set on the output as upstream.
Its `last` baseline is not in this port and is not compared.
Not ported: fast_children_unwind_clears_scratch_and_recovers. Reason: it relies on catch_unwind after a
panic inside the measure callback; Mojo has no unwinding.

Deviation: the Rust measure callback is width-dependent (wrap_measure). Here each measured context is a
fixed content size (set_measure_size), and no first-baseline hint is set. Upstream's ComputeSize call
counting (a Rust closure side effect) is dropped from fast_col_definite_parent_h. The parity comparison
itself is unchanged."""
from std.memory import ArcPointer
from std.math import inf, nan
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.types import (
    FlexDirection, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Display, Overflow,
    LayoutInput, LayoutOutput, RunMode, SizingMode, RequestedAxis, BoxSizing,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafMeasure, MeasureArgs
from rune_layout.solver import compute_leaf, try_leaf_fast
from rune_layout.geom import Opt, Sz, OSz, ASz, BSz, AvailableSpace, Line, asz_max_content
from rune_layout.testkit import px, pct, add_node, add_leaf, layout_max, layout_def


def _gen(var s: LayoutStyle, slow: Bool) -> LayoutStyle:
    """Forces the generic flex path (`order != 0` disables the fast paths)."""
    if slow:
        s.set_order(1)
    return s^


def _fixed(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _setup_ctx(mut st: LayoutStore):
    # Measured contexts 1..9 each get a fixed content size (see deviation note above).
    for c in range(1, 10):
        st.set_measure_size(UInt64(c), Float32(40 + 10 * c), Float32(14 + c))


def _assert_tree_parity(
    fast: LayoutStore, slow: LayoutStore, fslots: List[SlotId], sslots: List[SlotId], label: String
) raises:
    assert_equal(len(fslots), len(sslots), msg=label + ": slot len")
    for i in range(len(fslots)):
        var fb = fast.box_layout(fslots[i])
        var sb = slow.box_layout(sslots[i])
        assert_equal(fb.x, sb.x, msg=label + " box.x")
        assert_equal(fb.y, sb.y, msg=label + " box.y")
        assert_equal(fb.w, sb.w, msg=label + " box.w")
        assert_equal(fb.h, sb.h, msg=label + " box.h")
        assert_equal(fb.inset_l, sb.inset_l, msg=label + " inset_l")
        assert_equal(fb.inset_t, sb.inset_t, msg=label + " inset_t")
        var fc = fast.content_size(fslots[i])
        var sc = slow.content_size(sslots[i])
        assert_equal(fc.width, sc.width, msg=label + " content.w")
        assert_equal(fc.height, sc.height, msg=label + " content.h")
        var fbl = fast.first_baseline(fslots[i])
        var sbl = slow.first_baseline(sslots[i])
        assert_equal(fbl.s, sbl.s, msg=label + " baseline.s")
        if fbl.s:
            assert_equal(fbl.v, sbl.v, msg=label + " baseline.v")


def _with_root_first(root: SlotId, rest: List[SlotId]) -> List[SlotId]:
    var out = List[SlotId]()
    out.append(root)
    for k in rest:
        out.append(k)
    return out^


# ---------------------------------------------------------------- test 1: fast_col counts and nesting

def _build_col_counts(mut st: LayoutStore, slow: Bool, count: Int, definite_h: Bool, fixed_kids: Bool) raises -> List[SlotId]:
    var children = List[SlotId]()
    for i in range(count):
        var ks: LayoutStyle
        if fixed_kids:
            ks = _fixed(FlexDirection.Row, 120.0, 14.0 + Float32(i) * 3.0)
        else:
            ks = LayoutStyle.rune_base(FlexDirection.Row)
        ks.set_margin_top(2.0)
        ks.set_margin_bottom(1.0)
        children.append(add_node(st, UInt64(100 + i), _gen(ks^, slow), List[SlotId](), 1))
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(200.0))
    if definite_h:
        rs.set_height(px(180.0))
    rs.set_padding_all(6.0)
    rs.set_gap(0.0, 4.0)
    var root = add_node(st, 1, rs^, children, 0)
    return _with_root_first(root, children)


def _build_col_nested(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var all = List[SlotId]()
    var next_key: UInt64 = 10
    var top_kids = List[SlotId]()
    for _g in range(3):
        var mid_kids = List[SlotId]()
        for m in range(3):
            var leaf_kids = List[SlotId]()
            var leaf_n = 1 if m == 0 else 3
            for _l in range(leaf_n):
                var ls = LayoutStyle.rune_base(FlexDirection.Row)
                ls.set_margin_bottom(2.0)
                var id = add_node(st, next_key, _gen(ls^, slow), List[SlotId](), 1)
                next_key += 1
                leaf_kids.append(id)
                all.append(id)
            var ms = LayoutStyle.rune_base(FlexDirection.Column)
            ms.set_padding_all(3.0)
            ms.set_gap(0.0, 2.0)
            var mid = add_node(st, next_key, _gen(ms^, slow), leaf_kids, 0)
            next_key += 1
            mid_kids.append(mid)
            all.append(mid)
        # A hidden sibling exercises active_cursor != dom_cursor indexing.
        var hs = _fixed(FlexDirection.Row, 50.0, 50.0)
        hs.set_display(Display.None_)
        var hid = add_node(st, next_key, hs^, List[SlotId](), 0)
        next_key += 1
        mid_kids.insert(1, hid)
        all.append(hid)
        var gs = LayoutStyle.rune_base(FlexDirection.Column)
        gs.set_gap(0.0, 5.0)
        var grp = add_node(st, next_key, _gen(gs^, slow), mid_kids, 0)
        next_key += 1
        top_kids.append(grp)
        all.append(grp)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(240.0))
    rs.set_padding_all(8.0)
    rs.set_gap(0.0, 6.0)
    var root = add_node(st, 1, rs^, top_kids, 0)
    return _with_root_first(root, all)


def _check_pair(label: String, mut fast: LayoutStore, mut slow: LayoutStore,
                fs: List[SlotId], ss: List[SlotId], fast_root: SlotId, slow_root: SlotId, defined: Bool, w: Float32, h: Float32) raises:
    if defined:
        layout_def(fast, fast_root, w, h)
        layout_def(slow, slow_root, w, h)
    else:
        layout_max(fast, fast_root)
        layout_max(slow, slow_root)
    _assert_tree_parity(fast, slow, fs, ss, label)


def test_fast_col_counts_and_three_level_nested_scratch_reuse_parity() raises:
    for count in [0, 1, 2, 10]:
        for definite_h in [False, True]:
            for fixed_kids in [False, True]:
                var label = String("col_n=", count, "_defh=", definite_h, "_fixed=", fixed_kids)
                var fast = LayoutStore()
                fast.begin_commit()
                _setup_ctx(fast)
                var fs = _build_col_counts(fast, False, count, definite_h, fixed_kids)
                var slow = LayoutStore()
                slow.begin_commit()
                _setup_ctx(slow)
                var ss = _build_col_counts(slow, True, count, definite_h, fixed_kids)
                _check_pair(label, fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    # 3-level nested auto-height and single-child columns sharing SolverScratch::fast_children.
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fs = _build_col_nested(fast, False)
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var ss = _build_col_nested(slow, True)
    _check_pair("col_nested_3_levels", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)


# ---------------------------------------------------------------- test 2: fast_col definite-height guards

def _build_overflow(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var kids = List[SlotId]()
    for i in range(4):
        var ls = _gen(LayoutStyle.rune_base(FlexDirection.Row), slow)
        kids.append(add_node(st, UInt64(10 + i), ls^, List[SlotId](), 1))
    var rs = _fixed(FlexDirection.Column, 100.0, 40.0)
    rs.set_gap(0.0, 4.0)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_shrink_fail_closed(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var c0 = LayoutStyle.rune_base(FlexDirection.Row)
    c0.set_flex_shrink(1.0)
    c0.set_min_height(px(0.0))
    var k0 = add_node(st, 2, _gen(c0^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(_fixed(FlexDirection.Row, 80.0, 60.0), slow), List[SlotId](), 1)
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, _fixed(FlexDirection.Column, 100.0, 50.0), kids, 0)
    return _with_root_first(root, kids)


def _build_percent_height(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var c0 = LayoutStyle.rune_base(FlexDirection.Row)
    c0.set_height(pct(0.4))
    var k0 = add_node(st, 2, _gen(c0^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, _fixed(FlexDirection.Column, 160.0, 200.0), kids, 0)
    return _with_root_first(root, kids)


def _build_justify(mut st: LayoutStore, slow: Bool, jc: AlignContentKeyword) raises -> List[SlotId]:
    var k0 = add_node(st, 2, _gen(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var rs = _fixed(FlexDirection.Column, 180.0, 260.0)
    rs.set_justify_content(AlignContent.new(jc))
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_align_content_center(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var k0 = add_node(st, 2, _gen(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var rs = _fixed(FlexDirection.Column, 180.0, 200.0)
    rs.set_align_content(AlignContent.new(AlignContentKeyword.Center))
    var kids = List[SlotId]()
    kids.append(k0)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _pair_max(label: String, which: Int, jc: AlignContentKeyword) raises:
    # which: 0 overflow, 1 shrink fail-closed, 2 percent height, 3 justify, 4 align-content center.
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var fs: List[SlotId]
    var ss: List[SlotId]
    if which == 0:
        fs = _build_overflow(fast, False)
        ss = _build_overflow(slow, True)
    elif which == 1:
        fs = _build_shrink_fail_closed(fast, False)
        ss = _build_shrink_fail_closed(slow, True)
    elif which == 2:
        fs = _build_percent_height(fast, False)
        ss = _build_percent_height(slow, True)
    elif which == 3:
        fs = _build_justify(fast, False, jc)
        ss = _build_justify(slow, True, jc)
    else:
        fs = _build_align_content_center(fast, False)
        ss = _build_align_content_center(slow, True)
    _check_pair(label, fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)


def test_fast_col_definite_parent_h_fail_closed_guards_and_single_pass() raises:
    # Non-shrinking overflow stays on single-pass fast_col and matches generic enter_flex.
    _pair_max("defh_non_shrink_overflow", 0, AlignContentKeyword.Normal)
    # Shrinking child, percent height, justify_content != Start, and align_content fail closed cleanly.
    _pair_max("defh_shrink_fail_closed", 1, AlignContentKeyword.Normal)
    _pair_max("defh_percent_height_fail_closed", 2, AlignContentKeyword.Normal)
    _pair_max("defh_jc_center", 3, AlignContentKeyword.Center)
    _pair_max("defh_jc_space_between", 3, AlignContentKeyword.SpaceBetween)
    _pair_max("defh_jc_end", 3, AlignContentKeyword.End)
    _pair_max("defh_align_content_center", 4, AlignContentKeyword.Normal)


# ---------------------------------------------------------------- test 3: fast_row auto-cross and shrink

def _align_kw(i: Int) -> AlignItemsKeyword:
    if i == 0:
        return AlignItemsKeyword.Stretch
    elif i == 1:
        return AlignItemsKeyword.Start
    elif i == 2:
        return AlignItemsKeyword.Center
    return AlignItemsKeyword.End


def _build_table_row(mut st: LayoutStore, slow: Bool, align_i: Int, gap: Float32) raises -> List[SlotId]:
    var all = List[SlotId]()
    var cells = List[SlotId]()
    var widths: List[Float32] = [100.0, 120.0, 80.0]
    var min_ws: List[Float32] = [40.0, 50.0, 30.0]
    var ctxs: List[UInt64] = [1, 6, 2]
    for j in range(3):
        var ts = LayoutStyle.rune_base(FlexDirection.Row)
        ts.set_width(pct(1.0))
        var text = add_node(st, UInt64(200 + j), ts^, List[SlotId](), ctxs[j])
        var cs = LayoutStyle.rune_base(FlexDirection.Column)
        cs.set_width(px(widths[j]))
        cs.set_min_width(px(min_ws[j]))
        cs.set_flex_shrink(1.0)
        cs.set_padding_all(4.0)
        cs.set_margin_x(2.0)
        cs.set_margin_top(1.0)
        cs.set_margin_bottom(3.0)
        cs.set_overflow(Overflow.Clip, Overflow.Clip)
        var kids_text = List[SlotId]()
        kids_text.append(text)
        var cell = add_node(st, UInt64(100 + j), _gen(cs^, slow), kids_text, 0)
        cells.append(cell)
        all.append(cell)
        all.append(text)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(380.0))
    rs.set_gap(gap, 0.0)
    rs.set_padding_all(5.0)
    rs.set_align_items(AlignItems.new(_align_kw(align_i)))
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceBetween))
    var root = add_node(st, 1, rs^, cells, 0)
    return _with_root_first(root, all)


def _build_list_item_overflow(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var marker_s = LayoutStyle.rune_base(FlexDirection.Row)
    marker_s.set_width(px(32.0))
    var marker = add_node(st, 2, _gen(marker_s^, slow), List[SlotId](), 1)
    var body_text = add_node(st, 4, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), 6)
    var body_s = LayoutStyle.rune_base(FlexDirection.Column)
    body_s.set_width(pct(1.0))
    body_s.set_flex_shrink(1.0)
    body_s.set_min_width(px(0.0))
    var bt_kids = List[SlotId]()
    bt_kids.append(body_text)
    var body = add_node(st, 3, _gen(body_s^, slow), bt_kids, 0)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(240.0))
    var kids = List[SlotId]()
    kids.append(marker)
    kids.append(body)
    var root = add_node(st, 1, rs^, kids, 0)
    var out = List[SlotId]()
    out.append(root)
    out.append(marker)
    out.append(body)
    out.append(body_text)
    return out^


def _build_grow_plus_shrink(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_grow(1.0)
    a.set_min_width(px(0.0))
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(px(80.0))
    b.set_flex_shrink(1.0)
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(260.0))
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_baseline_auto_cross(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_width(px(90.0))
    a.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(px(90.0))
    b.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(260.0))
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_percent_height_auto_cross(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_width(px(100.0))
    a.set_height(pct(0.5))
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(px(100.0))
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(260.0))
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_fixed_shrink(mut st: LayoutStore, slow: Bool, w0: Float32, w1: Float32, max0: Float32, pad0: Float32) raises -> List[SlotId]:
    # max0 < 0 means no max-width.
    var a = _fixed(FlexDirection.Row, w0, 24.0)
    a.set_flex_shrink(1.0)
    a.set_padding_all(pad0)
    if max0 >= 0.0:
        a.set_max_width(px(max0))
    var b = _fixed(FlexDirection.Row, w1, 24.0)
    b.set_flex_shrink(1.0)
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 0)
    var k1 = add_node(st, 3, _gen(b^, slow), List[SlotId](), 0)
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, _fixed(FlexDirection.Row, 220.0, 40.0), kids, 0)
    return _with_root_first(root, kids)


def _build_frac_hidden(mut st: LayoutStore, slow: Bool, p0: Float32, p1: Float32) raises -> List[SlotId]:
    var hs = _fixed(FlexDirection.Row, 500.0, 500.0)
    hs.set_display(Display.None_)
    var hid = add_node(st, 10, hs^, List[SlotId](), 0)
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_width(pct(p0))
    a.set_flex_shrink(1.0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(pct(p1))
    b.set_flex_shrink(1.0)
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 3)
    var k1 = add_node(st, 3, _gen(b^, slow), List[SlotId](), 6)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(100.1))
    rs.set_pad_left(30.2)
    var kids = List[SlotId]()
    kids.append(hid)
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def _build_two_child_hidden_shrink(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_width(px(32.0))
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(pct(1.0))
    b.set_flex_shrink(1.0)
    b.set_display(Display.None_)
    var k0 = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var k1 = add_node(st, 3, b^, List[SlotId](), 0)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(120.0))
    var kids = List[SlotId]()
    kids.append(k0)
    kids.append(k1)
    var root = add_node(st, 1, rs^, kids, 0)
    return _with_root_first(root, kids)


def test_fast_row_auto_cross_and_shrink_parity() raises:
    # Non-overflowing table_row: stretched column cells with shrink + min_w + padding + gap + margin.
    for align_i in range(4):
        for gap in [Float32(0.0), Float32(6.0)]:
            for definite in [False, True]:
                var label = String("table_row_", align_i, "_gap=", gap, "_def=", definite)
                var fast = LayoutStore()
                fast.begin_commit()
                _setup_ctx(fast)
                var fs = _build_table_row(fast, False, align_i, gap)
                var slow = LayoutStore()
                slow.begin_commit()
                _setup_ctx(slow)
                var ss = _build_table_row(slow, True, align_i, gap)
                _check_pair(label, fast, slow, fs, ss, fs[0], ss[0], definite, 400.0, 120.0)

    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fs = _build_list_item_overflow(fast, False)
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var ss = _build_list_item_overflow(slow, True)
    _check_pair("list_item_overflow_shrink", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_grow_plus_shrink(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_grow_plus_shrink(slow, True)
    _check_pair("row_grow_plus_shrink", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_baseline_auto_cross(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_baseline_auto_cross(slow, True)
    _check_pair("row_baseline_auto_cross", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_percent_height_auto_cross(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_percent_height_auto_cross(slow, True)
    _check_pair("row_percent_height_auto_cross", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    # Fixed-cross row with flex_shrink > 0 (fitting, overflowing, and max_width < padding guard).
    var fixed_w0: List[Float32] = [80.0, 160.0, 80.0]
    var fixed_w1: List[Float32] = [80.0, 160.0, 40.0]
    var fixed_max: List[Float32] = [-1.0, -1.0, 10.0]
    var fixed_pad: List[Float32] = [0.0, 0.0, 12.0]
    for c in range(3):
        fast = LayoutStore()
        fast.begin_commit()
        _setup_ctx(fast)
        fs = _build_fixed_shrink(fast, False, fixed_w0[c], fixed_w1[c], fixed_max[c], fixed_pad[c])
        slow = LayoutStore()
        slow.begin_commit()
        _setup_ctx(slow)
        ss = _build_fixed_shrink(slow, True, fixed_w0[c], fixed_w1[c], fixed_max[c], fixed_pad[c])
        _check_pair("row_fixed_shrink_" + String(c), fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    # Auto-cross row with hidden sibling, fractional width/padding, and percentage widths (fit + overflow).
    var frac: List[Float32] = [0.45, 0.6]
    for p in frac:
        fast = LayoutStore()
        fast.begin_commit()
        _setup_ctx(fast)
        fs = _build_frac_hidden(fast, False, p, p)
        slow = LayoutStore()
        slow.begin_commit()
        _setup_ctx(slow)
        ss = _build_frac_hidden(slow, True, p, p)
        _check_pair("row_frac_hidden_" + String(p), fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)

    # 2-child row whose second shrinking child is hidden must not mis-reject.
    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_two_child_hidden_shrink(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_two_child_hidden_shrink(slow, True)
    _check_pair("row_two_child_hidden_shrink", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)


# ---------------------------------------------------------------- test 4: fast_row fixed-cross guards

def _build_row_content_min_h(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_flex_grow(1.0)
    a.set_flex_basis(px(0.0))
    a.set_min_height(px(0.0))
    var ka = add_node(st, 2, a^, List[SlotId](), 0)
    var inner = _fixed(FlexDirection.Row, 50.0, 20.0)
    inner.set_flex_shrink(1.0)
    var ki = add_node(st, 4, _gen(inner^, slow), List[SlotId](), 0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(px(200.0))
    b.set_flex_grow(1.0)
    b.set_min_height(px(50.0))
    var bk = List[SlotId]()
    bk.append(ki)
    var kb = add_node(st, 3, b^, bk, 0)
    var kids = List[SlotId]()
    kids.append(ka)
    kids.append(kb)
    var root = add_node(st, 1, _fixed(FlexDirection.Column, 200.0, 100.0), kids, 0)
    var out = List[SlotId]()
    out.append(root)
    out.append(ka)
    out.append(kb)
    out.append(ki)
    return out^


def _build_row_ctxless_auto_cross(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = _fixed(FlexDirection.Row, 20.0, 10.0)
    a.set_flex_shrink(1.0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(px(20.0))
    # Upstream measures the contextless leaf with a 60x60 closure; here that is measured context 9.
    st.set_measure_size(9, 60.0, 60.0)
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId](), 0)
    var kb = add_node(st, 3, _gen(b^, slow), List[SlotId](), 9)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(100.0))
    var kids = List[SlotId]()
    kids.append(ka)
    kids.append(kb)
    var root = add_node(st, 1, rs^, kids, 0)
    var out = List[SlotId]()
    out.append(root)
    out.append(ka)
    out.append(kb)
    return out^


def _build_row_frac_outer_w(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = _fixed(FlexDirection.Row, 20.0, 20.0)
    a.set_flex_shrink(1.0)
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId](), 0)
    var rs = _fixed(FlexDirection.Row, 100.1, 40.0)
    rs.set_pad_left(30.2)
    var kids = List[SlotId]()
    kids.append(ka)
    var root = add_node(st, 1, rs^, kids, 0)
    var out = List[SlotId]()
    out.append(root)
    out.append(ka)
    return out^


def test_fast_row_fixed_cross_shrink_guards_parity() raises:
    # 1. ContentSize min_height on auto-height has_shrink row inside grow column (25 / 75).
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fs = _build_row_content_min_h(fast, False)
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var ss = _build_row_content_min_h(slow, True)
    _check_pair("row_shrink_content_min_h", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)
    assert_equal(fast.box_layout(fs[1]).h, 25.0)
    assert_equal(fast.box_layout(fs[2]).h, 75.0)

    # 2. Auto-height fitting has_shrink row + stretched auto-height contextless leaf (60.0).
    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_row_ctxless_auto_cross(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_row_ctxless_auto_cross(slow, True)
    _check_pair("row_shrink_ctxless_auto_cross", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)
    assert_equal(fast.box_layout(fs[0]).h, 60.0)

    # 3. Fixed-cross fitting has_shrink row matches `(w - inset) + inset` bit-for-bit.
    fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    fs = _build_row_frac_outer_w(fast, False)
    slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    ss = _build_row_frac_outer_w(slow, True)
    _check_pair("row_shrink_frac_outer_w", fast, slow, fs, ss, fs[0], ss[0], False, 0.0, 0.0)
    assert_equal(UInt32(fast.box_layout(fs[0]).w.to_bits()), UInt32(0x42C83332))


# ---------------------------------------------------------------- test 5: plain leaf fast path

struct PLeafCell(Movable):
    """Shared state of the plain-leaf measure closure: the raw size it returns and what it last saw."""

    var ret: Sz
    var seen: Bool
    var known: OSz
    var avail: ASz

    def __init__(out self):
        self.ret = Sz(0.0, 0.0)
        self.seen = False
        self.known = OSz(Opt.none(), Opt.none())
        self.avail = asz_max_content()


def _plain_variant(i: Int) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    if i == 1:
        s.set_pad_left(-0.0)
        s.set_pad_right(-0.0)
    elif i == 2:
        s.set_overflow(Overflow.Clip, Overflow.Visible)
    elif i == 3:
        s.set_overflow(Overflow.Visible, Overflow.Scroll)
    elif i == 4:
        s.set_overflow(Overflow.Hidden, Overflow.Hidden)
    elif i == 5:
        s.set_padding_all(6.0)
    elif i == 6:
        s.set_min_width(px(20.0))
        s.set_max_width(px(80.0))
        s.set_min_height(px(10.0))
        s.set_max_height(px(50.0))
    elif i == 7:
        s.set_aspect_ratio(Opt.of(2.0))
    elif i == 8:
        s.set_box_sizing(BoxSizing.ContentBox)
        s.set_padding_all(4.0)
        s.set_border(1.0, 2.0, 3.0, 4.0)
    return s^


def _opt_bits_eq(a: Opt, b: Opt, label: String) raises:
    assert_equal(a.s, b.s, msg=label)
    if a.s:
        assert_equal(a.v.to_bits(), b.v.to_bits(), msg=label)


def _avail_bits_eq(a: AvailableSpace, b: AvailableSpace, label: String) raises:
    assert_equal(a.kind, b.kind, msg=label)
    if a.kind == 0:
        assert_equal(a.v.to_bits(), b.v.to_bits(), msg=label)


def _leaf_out_bits_eq(a: LayoutOutput, b: LayoutOutput, label: String) raises:
    assert_equal(a.size.width.to_bits(), b.size.width.to_bits(), msg=label)
    assert_equal(a.size.height.to_bits(), b.size.height.to_bits(), msg=label)
    var ra = a.scrollable_overflow_rect
    var rb = b.scrollable_overflow_rect
    assert_equal(ra.left.to_bits(), rb.left.to_bits(), msg=label)
    assert_equal(ra.right.to_bits(), rb.right.to_bits(), msg=label)
    assert_equal(ra.top.to_bits(), rb.top.to_bits(), msg=label)
    assert_equal(ra.bottom.to_bits(), rb.bottom.to_bits(), msg=label)
    _opt_bits_eq(a.first_baseline, b.first_baseline, label)
    assert_equal(a.top_margin.positive.to_bits(), b.top_margin.positive.to_bits(), msg=label)
    assert_equal(a.top_margin.negative.to_bits(), b.top_margin.negative.to_bits(), msg=label)
    assert_equal(a.bottom_margin.positive.to_bits(), b.bottom_margin.positive.to_bits(), msg=label)
    assert_equal(a.bottom_margin.negative.to_bits(), b.bottom_margin.negative.to_bits(), msg=label)
    assert_equal(a.margins_can_collapse_through, b.margins_can_collapse_through, msg=label)


def test_plain_leaf_fast_path_matches_inner_bit_for_bit() raises:
    var cell = ArcPointer(PLeafCell())

    def meas(a: MeasureArgs) {var cell} -> Sz:
        cell[].seen = True
        cell[].known = a.known
        cell[].avail = a.avail
        return cell[].ret

    var widths = List[Opt]()
    widths.append(Opt.none())
    widths.append(Opt.of(-0.0))
    widths.append(Opt.of(-12.0))
    widths.append(Opt.of(120.5))
    widths.append(Opt.of(nan[DType.float32]()))
    widths.append(Opt.of(inf[DType.float32]()))
    var heights = List[Opt]()
    heights.append(Opt.none())
    heights.append(Opt.of(-0.0))
    heights.append(Opt.of(-4.0))
    heights.append(Opt.of(32.0))
    heights.append(Opt.of(nan[DType.float32]()))
    var avail_hs = List[AvailableSpace]()
    avail_hs.append(AvailableSpace.max_content())
    avail_hs.append(AvailableSpace.min_content())
    avail_hs.append(AvailableSpace.definite(-0.0))
    avail_hs.append(AvailableSpace.definite(-8.0))
    avail_hs.append(AvailableSpace.definite(64.0))
    avail_hs.append(AvailableSpace.definite(nan[DType.float32]()))
    var collapsibles = List[Line[Bool]]()
    collapsibles.append(Line[Bool](False, False))
    collapsibles.append(Line[Bool](True, False))
    collapsibles.append(Line[Bool](True, True))
    var rets = List[Sz]()
    rets.append(Sz(0.0, 0.0))
    rets.append(Sz(150.0, 44.0))
    rets.append(Sz(-3.0, inf[DType.float32]()))
    var runs = List[RunMode]()
    runs.append(RunMode.ComputeSize)
    runs.append(RunMode.PerformLayout)
    runs.append(RunMode.PerformHiddenLayout)
    var axes = List[RequestedAxis]()
    axes.append(RequestedAxis.Horizontal)
    axes.append(RequestedAxis.Vertical)
    axes.append(RequestedAxis.Both)

    var fast_taken = 0
    for vi in range(9):
        var name = String("variant_", vi)
        # The port has no cold tier (`is_inline_only` is always False). The fast path is `try_leaf_fast`, which
        # gates on the style fields itself; the reference is the full `compute_leaf` on the same style.
        var style = _plain_variant(vi)

        var fast_st = LayoutStore()
        fast_st.begin_commit()
        fast_st.set_leaf_measure(LeafMeasure(meas))
        var fslot = add_leaf(fast_st, 1, style.copy())
        var slow_st = LayoutStore()
        slow_st.begin_commit()
        slow_st.set_leaf_measure(LeafMeasure(meas))
        var sslot = add_leaf(slow_st, 1, style^)

        for si in range(2):
            var sizing = SizingMode.ContentSize if si == 0 else SizingMode.InherentSize
            for ri in range(len(runs)):
                var run = runs[ri]
                for ai in range(len(axes)):
                    var axis = axes[ai]
                    for wi in range(len(widths)):
                        for hi in range(len(heights)):
                            for ahi in range(len(avail_hs)):
                                for ci in range(len(collapsibles)):
                                    var inp = LayoutInput(
                                        OSz(widths[wi], heights[hi]),
                                        BSz(True, True),
                                        OSz(Opt.of(300.0), Opt.of(200.0)),
                                        ASz(AvailableSpace.definite(250.0), avail_hs[ahi]),
                                        sizing,
                                        axis,
                                        run,
                                        collapsibles[ci],
                                    )
                                    for rti in range(len(rets)):
                                        cell[].ret = rets[rti]
                                        cell[].seen = False
                                        var f_out = LayoutOutput.from_outer_size(Sz(0.0, 0.0))
                                        if try_leaf_fast(fast_st, fslot, inp, f_out):
                                            fast_taken += 1
                                        else:
                                            f_out = compute_leaf(fast_st, fslot, inp)
                                        var f_seen = cell[].seen
                                        var fk = cell[].known
                                        var fa = cell[].avail
                                        cell[].seen = False
                                        var s_out = compute_leaf(slow_st, sslot, inp)
                                        assert_equal(f_seen, cell[].seen, msg=name)
                                        if f_seen:
                                            _opt_bits_eq(fk.width, cell[].known.width, name)
                                            _opt_bits_eq(fk.height, cell[].known.height, name)
                                            _avail_bits_eq(fa.width, cell[].avail.width, name)
                                            _avail_bits_eq(fa.height, cell[].avail.height, name)
                                        _leaf_out_bits_eq(f_out, s_out, name)
                                        f_out.first_baseline = Opt.of(9.5)
                                        s_out.first_baseline = Opt.of(9.5)
                                        _leaf_out_bits_eq(f_out, s_out, name)
    assert_true(fast_taken > 0, msg="try_leaf_fast never taken")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
