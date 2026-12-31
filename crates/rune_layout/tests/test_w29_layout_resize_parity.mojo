# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/w29_layout_resize_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""W29 resize fast-path parity: closed-form 2-child single-shrink `fast_row`, and guards.

Ported: fast_row_two_child_single_shrink_auto_and_fixed_cross_parity,
fast_row_single_shrink_guards_and_negative_free_space_parity, and the blockquote and explicit flex_basis
sections of blockquote_h_full_and_nested_list_perform_layout_parity (`test_blockquote_h_full_parity`,
`test_row_flex_basis_auto_width_parity`), without the ComputeSize call-count asserts of the blockquote section.
That is 2 of 3 upstream tests in full, and two of the three sections of the third.

Not ported: the nested-list section of blockquote_h_full_and_nested_list_perform_layout_parity. Reason: it counts
ComputeSize measure calls per context (a Rust closure side effect), and its indep=true cases use
compute_layout_with_parent_independent_measure, which this port does not expose. Its PushUncachedChild
debug asserts are covered by the golden harness.

Deviation: the Rust measure is width-dependent (wrap_measure); here each leaf context is a fixed
content size (set_measure_size), and the first-baseline hint is not set. Each case still compares
the fast path (default) against the generic flex path (order 1) bit-for-bit within this port."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.types import (
    FlexDirection, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Display, BoxSizing,
    Overflow, Direction,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.testkit import px, pct, add_node, kids, layout_max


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
    # Leaf context 1 is the only measured context used by these tests.
    st.set_measure_size(1, 224.0, 16.0)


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


# ---------------------------------------------------------------- test 1: two-child shrink

def _build_two_child(
    mut st: LayoutStore,
    slow: Bool,
    swap: Bool,
    has_fixed_h: Bool,
    fixed_h: Float32,
    row_w: Float32,
    pad_l: Float32,
    gap: Float32,
    min_w: Float32,
    max_w: Float32,
    pad_s: Float32,
    border_s: Float32,
    ml_s: Float32,
    mr_s: Float32,
    ml_o: Float32,
) raises -> List[SlotId]:
    # max_w < 0 means no max-width.
    var ms = LayoutStyle.rune_base(FlexDirection.Row)
    ms.set_width(px(32.0))
    ms.set_margin_left(ml_o)
    var marker = add_node(st, 2, _gen(ms^, slow), List[SlotId](), 1)

    var text = add_node(st, 4, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), 1)

    var bs = LayoutStyle.rune_base(FlexDirection.Column)
    bs.set_width(pct(1.0))
    bs.set_flex_shrink(1.0)
    bs.set_min_width(px(min_w))
    if max_w >= 0.0:
        bs.set_max_width(px(max_w))
    bs.set_padding_all(pad_s)
    bs.set_border(border_s, border_s, border_s, border_s)
    bs.set_margin_left(ml_s)
    bs.set_margin_right(mr_s)
    var body = add_node(st, 3, _gen(bs^, slow), kids(text))

    var hid_s = _fixed(FlexDirection.Row, 500.0, 500.0)
    hid_s.set_display(Display.None_)
    var hid = add_node(st, 5, hid_s^, List[SlotId]())

    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(row_w))
    if has_fixed_h:
        rs.set_height(px(fixed_h))
    rs.set_pad_left(pad_l)
    rs.set_gap(gap, 0.0)
    var root: SlotId
    if swap:
        root = add_node(st, 1, rs^, kids(body, hid, marker))
    else:
        root = add_node(st, 1, rs^, kids(marker, hid, body))
    return [root, marker, body, text, hid]


def _run_two_child(
    label: String,
    swap: Bool,
    has_fixed_h: Bool,
    fixed_h: Float32,
    row_w: Float32,
    pad_l: Float32,
    gap: Float32,
    min_w: Float32,
    max_w: Float32,
    pad_s: Float32,
    border_s: Float32,
    ml_s: Float32,
    mr_s: Float32,
    ml_o: Float32,
) raises:
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fs = _build_two_child(
        fast, False, swap, has_fixed_h, fixed_h, row_w, pad_l, gap, min_w, max_w, pad_s, border_s, ml_s, mr_s, ml_o
    )
    layout_max(fast, fs[0])

    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var ss = _build_two_child(
        slow, True, swap, has_fixed_h, fixed_h, row_w, pad_l, gap, min_w, max_w, pad_s, border_s, ml_s, mr_s, ml_o
    )
    layout_max(slow, ss[0])
    _assert_tree_parity(fast, slow, fs, ss, label)


def test_fast_row_two_child_single_shrink_auto_and_fixed_cross_parity() raises:
    for swap in [False, True]:
        for fixed_h_on in [False, True]:
            var fh = Float32(48.0)
            # Each row: row_w, pad_l, gap, min_w, max_w (-1 = none), pad_s, border_s, ml_s, mr_s, ml_o.
            _run_two_child("r0", swap, fixed_h_on, fh, 240.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r1", swap, fixed_h_on, fh, 100.1, 30.2, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r2", swap, fixed_h_on, fh, 220.0, 6.0, 8.0, 0.0, -1.0, 6.0, 2.0, 4.0, 3.0, 5.0)
            _run_two_child("r3", swap, fixed_h_on, fh, 200.0, 0.0, 4.0, 190.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r4", swap, fixed_h_on, fh, 400.0, 0.0, 0.0, 0.0, 380.0, 4.0, 1.0, 2.0, 2.0, 1.0)
            _run_two_child("r5", swap, fixed_h_on, fh, 40.0, 0.0, 0.0, 12.0, -1.0, 6.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r6", swap, fixed_h_on, fh, 40.0, 0.0, 0.0, 0.0, -1.0, 6.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r7", swap, fixed_h_on, fh, 20.0, 0.0, 8.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0)
            _run_two_child("r8", swap, fixed_h_on, fh, 200.0, 0.0, 0.0, 0.0, 4.0, 8.0, 2.0, 0.0, 0.0, 0.0)
            _run_two_child("r9", swap, fixed_h_on, fh, 200.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, -4.0, 0.0, 0.0)


# ---------------------------------------------------------------- test 2: shrink guards

def _check_flex_shrink_guard(fs: Float32) raises:
    # fs < 1.0 must fall back to generic flex and match bit-for-bit.
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fa = _build_shrink_guard(fast, False, fs)
    layout_max(fast, fa[0])
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var sa = _build_shrink_guard(slow, True, fs)
    layout_max(slow, sa[0])
    _assert_tree_parity(fast, slow, fa, sa, "fs=" + String(fs))


def _build_shrink_guard(mut st: LayoutStore, slow: Bool, fs: Float32) raises -> List[SlotId]:
    var a = _fixed(FlexDirection.Row, 40.0, 20.0)
    a.set_flex_shrink(0.0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(pct(1.0))
    b.set_flex_shrink(fs)
    b.set_min_width(px(0.0))
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var kb = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(160.0))
    var root = add_node(st, 1, rs^, kids(ka, kb))
    return [root, ka, kb]


def _build_negative_space(mut st: LayoutStore, slow: Bool, jc: AlignContent, row_w: Float32, min_w: Float32) raises -> List[SlotId]:
    var a = _fixed(FlexDirection.Row, 40.0, 18.0)
    var b = _fixed(FlexDirection.Row, 100.0, 18.0)
    b.set_flex_shrink(1.0)
    b.set_min_width(px(min_w))
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId]())
    var kb = add_node(st, 3, _gen(b^, slow), List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(row_w))
    rs.set_gap(6.0, 0.0)
    rs.set_justify_content(jc)
    var root = add_node(st, 1, rs^, kids(ka, kb))
    return [root, ka, kb]


def _check_negative_space(jc: AlignContent, row_w: Float32, min_w: Float32) raises:
    var fast = LayoutStore()
    fast.begin_commit()
    var fa = _build_negative_space(fast, False, jc, row_w, min_w)
    layout_max(fast, fa[0])
    var slow = LayoutStore()
    slow.begin_commit()
    var sa = _build_negative_space(slow, True, jc, row_w, min_w)
    layout_max(slow, sa[0])
    _assert_tree_parity(fast, slow, fa, sa, "neg_" + String(row_w) + "_" + String(min_w))


def _check_extra(label: String, rtl: Bool, baseline: Bool, scroll: Bool, min_gt_sz: Bool, extreme: Bool) raises:
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fa = _build_extra(fast, False, rtl, baseline, scroll, min_gt_sz, extreme)
    layout_max(fast, fa[0])
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var sa = _build_extra(slow, True, rtl, baseline, scroll, min_gt_sz, extreme)
    layout_max(slow, sa[0])
    _assert_tree_parity(fast, slow, fa, sa, label)


def _check_content_box() raises:
    var fast = LayoutStore()
    fast.begin_commit()
    _setup_ctx(fast)
    var fa = _build_content_box(fast, False)
    layout_max(fast, fa[0])
    var slow = LayoutStore()
    slow.begin_commit()
    _setup_ctx(slow)
    var sa = _build_content_box(slow, True)
    layout_max(slow, sa[0])
    _assert_tree_parity(fast, slow, fa, sa, "content_box")


def _build_content_box(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    var a = _fixed(FlexDirection.Row, 32.0, 20.0)
    a.set_box_sizing(BoxSizing.ContentBox)
    a.set_padding_all(4.0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_width(pct(1.0))
    b.set_flex_shrink(1.0)
    b.set_min_width(px(10.0))
    b.set_box_sizing(BoxSizing.ContentBox)
    b.set_padding_all(6.0)
    b.set_border(2.0, 2.0, 2.0, 2.0)
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var kb = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_width(px(160.0))
    var root = add_node(st, 1, rs^, kids(ka, kb))
    return [root, ka, kb]


def _build_extra(
    mut st: LayoutStore, slow: Bool, rtl: Bool, baseline: Bool, scroll: Bool, min_gt_sz: Bool, extreme: Bool
) raises -> List[SlotId]:
    var a_w: Float32 = 32.0
    if extreme:
        a_w = Float32.max * 0.25
    var a = _fixed(FlexDirection.Row, a_w, 20.0)
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    if min_gt_sz:
        b.set_width(px(20.0))
        b.set_min_width(px(120.0))
    else:
        b.set_width(pct(1.0))
        b.set_min_width(px(0.0))
    b.set_flex_shrink(1.0)
    if baseline:
        a.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
        b.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var ka = add_node(st, 2, _gen(a^, slow), List[SlotId](), 1)
    var kb = add_node(st, 3, _gen(b^, slow), List[SlotId](), 1)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    var root_w: Float32 = 120.0
    if extreme:
        root_w = Float32.max * 0.5
    rs.set_width(px(root_w))
    if rtl:
        rs.set_direction(Direction.Rtl)
    if scroll:
        rs.set_overflow(Overflow.Scroll, Overflow.Scroll)
        rs.set_scrollbar_width(10.0)
    var root = add_node(st, 1, rs^, kids(ka, kb))
    return [root, ka, kb]


def test_fast_row_single_shrink_guards_and_negative_free_space_parity() raises:
    for fs in [Float32(0.25), 0.5, 0.99, 1.0, 2.5]:
        _check_flex_shrink_guard(fs)

    # Negative free space across justify_content modes (clamped at min_w > 0 and at 0.0).
    for jc in [
        AlignContent.new(AlignContentKeyword.Start),
        AlignContent.new(AlignContentKeyword.Center),
        AlignContent.new(AlignContentKeyword.FlexEnd),
        AlignContent.new(AlignContentKeyword.SpaceBetween),
        AlignContent.new(AlignContentKeyword.SpaceAround),
        AlignContent.new(AlignContentKeyword.SpaceEvenly),
    ]:
        _check_negative_space(jc, 24.0, 0.0)
        _check_negative_space(jc, 80.0, 70.0)

    # ContentBox, min_w > size.width, RTL, Baseline, Scroll container, and extreme coords.
    _check_content_box()
    _check_extra("rtl", True, False, False, False, False)
    _check_extra("baseline", False, True, False, False, False)
    _check_extra("scroll", False, False, True, False, False)
    _check_extra("min_gt_sz", False, False, False, True, False)
    _check_extra("extreme", False, False, False, False, True)


# ---------------------------------------------------------------- test 3: blockquote rule (h_full)

def _build_blockquote(mut st: LayoutStore, slow: Bool, def_h: Float32, has_def: Bool) raises -> List[SlotId]:
    # Blockquote rule (`h_full()`) stays two-pass per child while the outer column and the sibling
    # paragraph stay on the fast path. Measure contexts: 1 paragraph, 6 quote text (set in the test).
    var para = add_node(st, 10, _gen(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var rule_s = LayoutStyle.rune_base(FlexDirection.Row)
    rule_s.set_width(px(3.0))
    rule_s.set_height(pct(1.0))
    var rule = add_node(st, 11, _gen(rule_s^, slow), List[SlotId]())
    var qtxt = add_node(st, 12, LayoutStyle.rune_base(FlexDirection.Row), List[SlotId](), 6)
    var drawn_s = LayoutStyle.rune_base(FlexDirection.Column)
    drawn_s.set_width(pct(1.0))
    drawn_s.set_flex_shrink(1.0)
    drawn_s.set_min_width(px(0.0))
    drawn_s.set_pad_left(12.0)
    var drawn = add_node(st, 13, _gen(drawn_s^, slow), kids(qtxt))
    var qrow_s = LayoutStyle.rune_base(FlexDirection.Row)
    qrow_s.set_width(pct(1.0))
    var qrow = add_node(st, 14, _gen(qrow_s^, slow), kids(rule, drawn))
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(240.0))
    if has_def:
        rs.set_height(px(def_h))
    var root = add_node(st, 1, rs^, kids(para, qrow))
    return [root, para, qrow, rule, drawn, qtxt]


def test_blockquote_h_full_parity() raises:
    for has_def in [False, True]:
        var def_h = Float32(300.0)
        var fast = LayoutStore()
        fast.begin_commit()
        _setup_ctx(fast)
        fast.set_measure_size(6, 96.0, 16.0)
        var fs = _build_blockquote(fast, False, def_h, has_def)
        layout_max(fast, fs[0])

        var slow = LayoutStore()
        slow.begin_commit()
        _setup_ctx(slow)
        slow.set_measure_size(6, 96.0, 16.0)
        var ss = _build_blockquote(slow, True, def_h, has_def)
        layout_max(slow, ss[0])

        var label = "blockquote def=" + String(has_def)
        _assert_tree_parity(fast, slow, fs, ss, label)
        assert_equal(fast.box_layout(fs[3]).h, fast.box_layout(fs[4]).h, msg=label + ": rule.h must match drawn.h")


# ---------------------------------------------------------------- test 4: explicit flex_basis, auto width

def _build_flex_basis(mut st: LayoutStore, slow: Bool, has_def: Bool, def_h: Float32) raises -> List[SlotId]:
    # Explicit flex_basis with auto width and auto min_width: generic flex probes MinContent width.
    var tall = add_node(st, 10, _gen(_fixed(FlexDirection.Row, 40.0, 60.0), slow), List[SlotId]())
    var fbs = LayoutStyle.rune_base(FlexDirection.Row)
    fbs.set_flex_basis(px(80.0))
    var fb = add_node(st, 11, _gen(fbs^, slow), List[SlotId](), 1)
    var r = LayoutStyle.rune_base(FlexDirection.Row)
    r.set_width(pct(1.0))
    var row = add_node(st, 12, _gen(r^, slow), kids(tall, fb))
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(160.0))
    if has_def:
        rs.set_height(px(def_h))
    var root = add_node(st, 1, rs^, kids(row))
    return [root, row, tall, fb]


def test_row_flex_basis_auto_width_parity() raises:
    for has_def in [False, True]:
        var def_h = Float32(200.0)
        var fast = LayoutStore()
        fast.begin_commit()
        _setup_ctx(fast)
        var fs = _build_flex_basis(fast, False, has_def, def_h)
        layout_max(fast, fs[0])

        var slow = LayoutStore()
        slow.begin_commit()
        _setup_ctx(slow)
        var ss = _build_flex_basis(slow, True, has_def, def_h)
        layout_max(slow, ss[0])

        _assert_tree_parity(fast, slow, fs, ss, "row_fb_auto_w def=" + String(has_def))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
