# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/w32_single_pass_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""W32 single-pass resize parity: fast_row alignments, fallbacks and edge cases.

Ported: fast_row_single_pass_alignments_fallbacks_and_edge_cases (1 of 4 upstream tests). Every case builds
the tree twice, once on the fast path (default) and once with `order: 1` (generic flex), and compares boxes,
content sizes and baselines bit-for-bit. The groups covered are: align variants (body taller and marker taller),
float cancellation on a vertical margin, absolutely positioned candidates, available-height variants,
a nested quote row, a hidden child, a three-child row, a single auto leaf, a custom measure that ignores
`known.width`, and h_full, auto vertical margin, min/max height and negative free space.

Deviation: each leaf context has a fixed content size (set_measure_size) instead of the Rust width-dependent
measure, and no first-baseline hints are set. Parity is still checked fast against generic within this port.

Not ported: deep_markdown_tree_single_pass_and_blockquote_parity. Reason: it counts ComputeSize and
PerformLayout measure calls per context (Rust closure side effects) and uses
compute_layout_with_parent_independent_measure, which this port does not expose.

Not ported: deep_column_nesting_with_blockquote_and_single_child_fallback. Reason: it asserts ComputeSize
call counts per measured context (single-pass versus 2-pass), which this port has no hook to record.

Not ported: fail_closed_containers_and_auto_height_memo_invalidation. Reason: it asserts ComputeSize call
counts for the fail-closed guards, and its memo step uses trim_in_place and storage_stats cold_aux_bytes,
which this port does not expose.
"""
from std.testing import assert_equal, TestSuite
from rune_layout.types import (
    FlexDirection, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Display, Position,
)
from rune_layout.geom import ASz, AvailableSpace, asz_max_content
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.testkit import px, pct, auto_, inset_rect, add_node, kids


def _fg(var s: LayoutStyle, slow: Bool) -> LayoutStyle:
    """Forces the generic flex path (`order != 0` disables the fast paths)."""
    if slow:
        s.set_order(1)
    return s^


def _fixed(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _shrink_col() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Column)
    s.set_width(pct(1.0))
    s.set_flex_shrink(1.0)
    s.set_min_width(px(0.0))
    return s^


def _row_full() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_width(pct(1.0))
    return s^


def _akw(i: Int) -> AlignItemsKeyword:
    if i == 0:
        return AlignItemsKeyword.Stretch
    elif i == 1:
        return AlignItemsKeyword.FlexStart
    elif i == 2:
        return AlignItemsKeyword.Center
    elif i == 3:
        return AlignItemsKeyword.End
    elif i == 4:
        return AlignItemsKeyword.FlexEnd
    return AlignItemsKeyword.Baseline


def _setup_ctx(mut st: LayoutStore):
    # Fixed content size per measured context (see the deviation note in the header).
    st.set_measure_size(1, 16.0, 16.0)
    st.set_measure_size(2, 16.0, 16.0)
    st.set_measure_size(77, 57.5, 16.0)
    st.set_measure_size(90, 16.0, 96.0)
    st.set_measure_size(91, 20.0, 1e-5)
    st.set_measure_size(92, 20.0, 12.0)
    st.set_measure_size(200, 120.0, 40.0)
    st.set_measure_size(201, 96.0, 16.0)
    st.set_measure_size(202, 96.0, 16.0)
    st.set_measure_size(203, 96.0, 16.0)
    st.set_measure_size(300, 96.0, 32.0)


def _quote_row(mut st: LayoutStore, base_key: UInt64, text_ctx: UInt64, slow: Bool) raises -> List[SlotId]:
    """Returns [quote_row, rule, drawn, quote_text]."""
    var rule_s = LayoutStyle.rune_base(FlexDirection.Row)
    rule_s.set_width(px(3.0))
    rule_s.set_height(pct(1.0))
    var rule = add_node(st, base_key + 1, _fg(rule_s^, slow), List[SlotId](), 0)
    var qtxt = add_node(
        st, base_key + 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), text_ctx
    )
    var drawn_s = _shrink_col()
    drawn_s.set_pad_left(12.0)
    var drawn = add_node(st, base_key + 3, _fg(drawn_s^, slow), kids(qtxt))
    var qrow = add_node(st, base_key, _fg(_row_full(), slow), kids(rule, drawn))
    return [qrow, rule, drawn, qtxt]


def _build(mut st: LayoutStore, slow: Bool, kind: Int, a: Int, b: Int) raises -> List[SlotId]:
    """Dispatches one upstream check. Returns the slot list with the root first."""
    if kind == 0:
        # Align variants: a = align index, b = 0 body taller, 1 marker taller.
        var ms = LayoutStyle.rune_base(FlexDirection.Row)
        ms.set_width(px(24.0))
        var marker_ctx: UInt64 = 1 if b == 0 else 90
        var body_ctx: UInt64 = 200 if b == 0 else 92
        var m = add_node(st, 2, _fg(ms^, slow), List[SlotId](), marker_ctx)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), body_ctx)
        var bs = _shrink_col()
        bs.set_align_self(AlignItems.new(_akw(a)))
        var body = add_node(st, 3, _fg(bs^, slow), kids(bt))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(220.0))
        rs.set_align_items(AlignItems.new(_akw(a)))
        var root = add_node(st, 1, rs^, kids(m, body))
        return [root, m, body, bt]

    if kind == 1:
        # Float cancellation on vertical margin: (1e-5 + 100.0) - 100.0 != 1e-5.
        var m = add_node(st, 2, _fg(_fixed(FlexDirection.Row, 20.0, 4.0), slow), List[SlotId](), 0)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 91)
        var bs = _shrink_col()
        bs.set_margin_top(100.0)
        var body = add_node(st, 3, _fg(bs^, slow), kids(bt))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(200.0))
        var root = add_node(st, 1, rs^, kids(m, body))
        return [root, m, body, bt]

    if kind == 2:
        # Absolute candidate beside a body; a = 1 relative containing block, 0 static; b = sibling height.
        var m = add_node(st, 2, _fg(_fixed(FlexDirection.Row, 20.0, Float32(b)), slow), List[SlotId](), 0)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
        var abs_s = _fixed(FlexDirection.Row, 12.0, 12.0)
        abs_s.set_position_absolute()
        abs_s.set_inset(inset_rect(px(4.0), auto_(), px(6.0), auto_()))
        var abs = add_node(st, 5, _fg(abs_s^, slow), List[SlotId]())
        var bs = _shrink_col()
        bs.set_position(Position.Relative if a == 1 else Position.Static)
        var body = add_node(st, 3, _fg(bs^, slow), kids(bt, abs))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(200.0))
        var root = add_node(st, 1, rs^, kids(m, body))
        return [root, m, body, bt, abs]

    if kind == 3:
        # Definite or min-content available height: a = align index (0 stretch, 1 flex start).
        var ms = LayoutStyle.rune_base(FlexDirection.Row)
        ms.set_width(px(24.0))
        var m = add_node(st, 2, _fg(ms^, slow), List[SlotId](), 1)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
        var bs = _shrink_col()
        bs.set_align_self(AlignItems.new(_akw(a)))
        var body = add_node(st, 3, _fg(bs^, slow), kids(bt))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(200.0))
        var root = add_node(st, 1, rs^, kids(m, body))
        return [root, m, body, bt]

    if kind == 4:
        # Body containing a nested quote row.
        var ms = LayoutStyle.rune_base(FlexDirection.Row)
        ms.set_width(px(24.0))
        var m = add_node(st, 2, _fg(ms^, slow), List[SlotId](), 1)
        var q = _quote_row(st, 10, 300, slow)
        var body = add_node(st, 3, _fg(_shrink_col(), slow), kids(q[0]))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(240.0))
        var root = add_node(st, 1, rs^, kids(m, body))
        return [root, m, body, q[0], q[1], q[2], q[3]]

    if kind == 5:
        # Container first, optional hidden child, marker second; a = 1 includes the hidden child.
        var bt = add_node(st, 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
        var body = add_node(st, 3, _fg(_shrink_col(), slow), kids(bt))
        var hs = _fixed(FlexDirection.Row, 50.0, 50.0)
        hs.set_display(Display.None_)
        var h = add_node(st, 4, hs^, List[SlotId]())
        var ms = LayoutStyle.rune_base(FlexDirection.Row)
        ms.set_width(px(24.0))
        var m = add_node(st, 5, _fg(ms^, slow), List[SlotId](), 1)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(220.0))
        var root: SlotId
        if a == 1:
            root = add_node(st, 1, rs^, kids(body, h, m))
        else:
            root = add_node(st, 1, rs^, kids(body, m))
        return [root, body, bt, h, m]

    if kind == 6:
        # Three-child row: two auto leaves and one container, gap 8.
        var l0s = LayoutStyle.rune_base(FlexDirection.Row)
        l0s.set_width(px(24.0))
        var l0 = add_node(st, 2, _fg(l0s^, slow), List[SlotId](), 1)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
        var bs = LayoutStyle.rune_base(FlexDirection.Column)
        bs.set_width(px(140.0))
        var body = add_node(st, 3, _fg(bs^, slow), kids(bt))
        var l1s = LayoutStyle.rune_base(FlexDirection.Row)
        l1s.set_width(px(24.0))
        var l1 = add_node(st, 5, _fg(l1s^, slow), List[SlotId](), 2)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(220.0))
        rs.set_gap(8.0, 0.0)
        var root = add_node(st, 1, rs^, kids(l0, body, l1))
        return [root, l0, body, bt, l1]

    if kind == 7:
        # Single auto leaf beside a fixed sibling.
        var icon = add_node(st, 2, _fg(_fixed(FlexDirection.Row, 20.0, 20.0), slow), List[SlotId]())
        var ts = LayoutStyle.rune_base(FlexDirection.Row)
        ts.set_width(px(160.0))
        var txt = add_node(st, 3, _fg(ts^, slow), List[SlotId](), 200)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(200.0))
        var root = add_node(st, 1, rs^, kids(icon, txt))
        return [root, icon, txt]

    if kind == 8:
        # Custom leaf size for context 77 (fixed 57.5 x 16 in this port) beside a body.
        var m0s = LayoutStyle.rune_base(FlexDirection.Row)
        m0s.set_width(px(32.0))
        var m0 = add_node(st, 2, _fg(m0s^, slow), List[SlotId](), 77)
        var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
        var body = add_node(st, 3, _fg(_shrink_col(), slow), kids(bt))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(200.0))
        var root = add_node(st, 1, rs^, kids(m0, body))
        return [root, m0, body, bt]

    # kind 9: h_full sibling, fixed height, auto vertical margin, min/max height, negative free space.
    # a: 0 hfull_auto, 1 hfull_fixed, 2 auto_vm, 3 min_max_h, 4 neg_free.
    var ms = LayoutStyle.rune_base(FlexDirection.Row)
    ms.set_width(px(40.0))
    if a == 0 or a == 1:
        ms.set_height(pct(1.0))
    var m = add_node(st, 2, _fg(ms^, slow), List[SlotId](), 1)
    var bt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 200)
    var bs = _shrink_col()
    if a == 4:
        bs.set_min_width(px(80.0))
    if a == 2:
        bs.set_margin(inset_rect(px(0.0), px(0.0), auto_(), auto_()))
    if a == 3:
        bs.set_min_height(px(20.0))
        bs.set_max_height(px(40.0))
    var body = add_node(st, 3, _fg(bs^, slow), kids(bt))
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(Float32(60.0) if a == 4 else Float32(200.0)))
    if a == 1:
        rs.set_height(px(80.0))
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.Center))
    var root = add_node(st, 1, rs^, kids(m, body))
    return [root, m, body, bt]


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


def _check(label: String, kind: Int, a: Int, b: Int, avail: ASz) raises:
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fs = _build(fast, False, kind, a, b)
    fast.finish_flatten()
    compute_layout(fast, fs[0], avail)

    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var ss = _build(slow, True, kind, a, b)
    slow.finish_flatten()
    compute_layout(slow, ss[0], avail)

    _assert_tree_parity(fast, slow, fs, ss, label)


def test_fast_row_single_pass_alignments_fallbacks_and_edge_cases() raises:
    # 1. Align variants with body taller (single-pass hit) and marker taller (fallback).
    for ai in range(6):
        for variant in range(2):
            _check("align_" + String(ai) + "_v" + String(variant), 0, ai, variant, asz_max_content())

    # 2. Float cancellation on vertical margin.
    _check("margin_float_cancel", 1, 0, 0, asz_max_content())

    # 3. Absolute candidate escaping a static block, and a relative containing block beside short or tall siblings.
    _check("oof_escape_static", 2, 0, 16, asz_max_content())
    _check("oof_contained_short_sib", 2, 1, 16, asz_max_content())
    _check("oof_contained_tall_sib", 2, 1, 140, asz_max_content())

    # 4. Available height Definite(50) and MinContent keep 2-pass and match parity.
    for kind in range(2):
        var avail_h = AvailableSpace.definite(50.0) if kind == 0 else AvailableSpace.min_content()
        for ai in range(2):
            var avail = ASz(AvailableSpace.definite(200.0), avail_h)
            _check("avail_" + String(kind) + "_align_" + String(ai), 3, ai, 0, avail)

    # 5. Body containing a nested quote row.
    _check("item_body_nested_quote", 4, 0, 0, asz_max_content())

    # 6. Container first, optional hidden child, marker second.
    for hid in range(2):
        _check("cand_first_hid_" + String(hid), 5, hid, 0, asz_max_content())

    # 6b. Three-child row and single auto leaf beside a fixed sibling.
    _check("three_child_row", 6, 0, 0, asz_max_content())
    _check("single_auto_leaf", 7, 0, 0, asz_max_content())

    # 7. Custom measure on child 0 that ignores known width.
    _check("ignore_known_width", 8, 0, 0, asz_max_content())

    # 8. h_full sibling, fixed height, auto vertical margin, min/max height, negative free space.
    for v in range(5):
        _check("hfull_variant_" + String(v), 9, v, 0, asz_max_content())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
