# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/w32_single_pass_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""W32 deep-tree single-pass parity: deep markdown tree, deep column nesting with a blockquote and a
single-child fallback, and fail-closed containers with auto-height memo invalidation.

Ported (3 of 4 upstream w32 tests missing from test_w32_single_pass_parity.mojo):
deep_markdown_tree_single_pass_and_blockquote_parity (indep=false case only; 3 widths),
deep_column_nesting_with_blockquote_and_single_child_fallback (4 configs),
fail_closed_containers_and_auto_height_memo_invalidation (parity parts of sections 1 to 3).

Each case builds the tree twice, once on the fast path (default) and once with `order: 1` (generic flex),
and compares boxes, content sizes and baselines bit-for-bit.

Deviation: every measured leaf in these three upstream tests uses measure context 1, which the upstream
closure maps to a fixed 16x16 box. Here context 1 is registered with set_measure_size(1, 16, 16). The
first-baseline hint (10 + ctx % 3) is not set.

Dropped from the upstream asserts: ComputeSize and PerformLayout call counts (Rust closure side effects),
the parent-independent measure variant (indep=true, compute_layout_with_parent_independent_measure is not
exposed), and the final trim_in_place / storage_stats cold_aux_bytes check (not exposed).
"""
from std.testing import assert_equal, TestSuite
from rune_layout.types import FlexDirection, AlignItems, AlignItemsKeyword, FlexWrap, Overflow
from rune_layout.geom import Opt, asz_max_content
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget
from rune_layout.solver import compute_layout
from rune_layout.testkit import px, pct, add_node, kids


def _fg(var s: LayoutStyle, slow: Bool) -> LayoutStyle:
    """Forces the generic flex path (`order != 0` disables the fast paths)."""
    if slow:
        s.set_order(1)
    return s^


def _fixed(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _col_full() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Column)
    s.set_width(pct(1.0))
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


def _setup_ctx(mut st: LayoutStore):
    # Measure context 1 is the only context used by these tests (upstream 16x16).
    st.set_measure_size(1, 16.0, 16.0)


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


def _quote_row(mut st: LayoutStore, base_key: UInt64, slow: Bool) raises -> List[SlotId]:
    """Returns [quote_row, rule, drawn, quote_text]."""
    var rule_s = LayoutStyle.rune_base(FlexDirection.Row)
    rule_s.set_width(px(3.0))
    rule_s.set_height(pct(1.0))
    var rule = add_node(st, base_key + 1, _fg(rule_s^, slow), List[SlotId](), 0)
    var qtxt = add_node(st, base_key + 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var drawn_s = _shrink_col()
    drawn_s.set_pad_left(12.0)
    var drawn = add_node(st, base_key + 3, _fg(drawn_s^, slow), kids(qtxt))
    var qrow = add_node(st, base_key, _fg(_row_full(), slow), kids(rule, drawn))
    return [qrow, rule, drawn, qtxt]


# ---------------------------------------------------------------- test 1: deep markdown tree

def _build_md(mut st: LayoutStore, slow: Bool, w: Float32) raises -> List[SlotId]:
    st.begin_commit()
    var para = add_node(st, 10, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)

    # Bullet item: auto-height text marker + shrinking body.
    var bm_s = LayoutStyle.rune_base(FlexDirection.Row)
    bm_s.set_width(px(24.0))
    var bm = add_node(st, 20, _fg(bm_s^, slow), List[SlotId](), 1)
    var bp = add_node(st, 21, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var bb = add_node(st, 22, _fg(_shrink_col(), slow), kids(bp))
    var br = add_node(st, 23, _fg(_row_full(), slow), kids(bm, bb))

    # Ordered item: auto-height padded text marker + shrinking body.
    var om_s = LayoutStyle.rune_base(FlexDirection.Row)
    om_s.set_width(px(24.0))
    om_s.set_pad_right(4.0)
    var om = add_node(st, 30, _fg(om_s^, slow), List[SlotId](), 1)
    var op = add_node(st, 31, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var ob = add_node(st, 32, _fg(_shrink_col(), slow), kids(op))
    var orow_s = _row_full()
    orow_s.set_margin_top(4.0)
    var orow = add_node(st, 33, _fg(orow_s^, slow), kids(om, ob))

    # Task item: fixed 14x14 control with margins + shrinking body holding nested list.
    var mark = add_node(st, 40, _fg(_fixed(FlexDirection.Row, 8.0, 8.0), slow), List[SlotId](), 0)
    var ctrl_s = _fixed(FlexDirection.Row, 14.0, 14.0)
    ctrl_s.set_margin_left(4.0)
    ctrl_s.set_margin_right(6.0)
    ctrl_s.set_margin_top(3.0)
    ctrl_s.set_border(1.0, 1.0, 1.0, 1.0)
    var ctrl = add_node(st, 41, _fg(ctrl_s^, slow), kids(mark))
    var nm = add_node(st, 42, _fg(_fixed(FlexDirection.Row, 18.0, 16.0), slow), List[SlotId](), 0)
    var np = add_node(st, 43, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var nb = add_node(st, 44, _fg(_shrink_col(), slow), kids(np))
    var nr = add_node(st, 45, _fg(_row_full(), slow), kids(nm, nb))
    var nl = add_node(st, 46, _fg(_col_full(), slow), kids(nr))
    var tp = add_node(st, 47, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var tb = add_node(st, 48, _fg(_shrink_col(), slow), kids(tp, nl))
    var tr_s = _row_full()
    tr_s.set_margin_top(4.0)
    var tr = add_node(st, 49, _fg(tr_s^, slow), kids(ctrl, tb))

    var list_col = add_node(st, 50, _fg(_col_full(), slow), kids(br, orow, tr))
    var chunk = add_node(st, 51, _fg(_col_full(), slow), kids(list_col))
    var quote = _quote_row(st, 60, slow)  # [qrow, rule, drawn, qtxt]

    var code_body = add_node(st, 70, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var cf_s = _col_full()
    cf_s.set_padding_all(12.0)
    var code_frame = add_node(st, 71, _fg(cf_s^, slow), kids(code_body))
    var code_group = add_node(st, 72, _fg(_col_full(), slow), kids(code_frame))

    var md_root = add_node(st, 80, _fg(_col_full(), slow), kids(para, chunk, quote[0], code_group))
    var pad_s = _col_full()
    pad_s.set_pad_left(32.0)
    pad_s.set_pad_right(32.0)
    pad_s.set_pad_top(24.0)
    pad_s.set_pad_bottom(24.0)
    var padded = add_node(st, 81, _fg(pad_s^, slow), kids(md_root))

    var vp_s = _col_full()
    vp_s.set_flex_grow(1.0)
    vp_s.set_flex_basis(px(0.0))
    vp_s.set_min_height(px(0.0))
    vp_s.set_overflow(Overflow.Visible, Overflow.Scroll)
    var viewport = add_node(st, 82, _fg(vp_s^, slow), kids(padded))

    var root = add_node(st, 1, _fixed(FlexDirection.Column, w, 900.0), kids(viewport))
    st.finish_flatten()
    return [
        root, viewport, padded, md_root, para, chunk, list_col, br, bm, bb, bp, orow, om,
        ob, op, tr, ctrl, mark, tb, tp, nl, nr, nm, nb, np, quote[0], quote[1], quote[2], quote[3],
        code_group, code_frame, code_body,
    ]


def test_deep_markdown_tree_single_pass_and_blockquote_parity() raises:
    var widths: List[Float32] = [320.0, 180.0, 260.0]
    var fast = LayoutStore()
    var slow = LayoutStore()
    _setup_ctx(fast)
    _setup_ctx(slow)
    for w in widths:
        var fs = _build_md(fast, False, w)
        var ss = _build_md(slow, True, w)
        compute_layout(fast, fs[0], asz_max_content())
        compute_layout(slow, ss[0], asz_max_content())
        var label = "deep_md w=" + String(w)
        _assert_tree_parity(fast, slow, fs, ss, label)
        # fs[26] is the blockquote rule, fs[27] the drawn column beside it.
        assert_equal(
            fast.box_layout(fs[26]).h, fast.box_layout(fs[27]).h, msg=label + ": rule.h must match drawn.h"
        )


# ---------------------------------------------------------------- test 2: deep column nesting

def _build_deep_col(
    mut st: LayoutStore, slow: Bool, depth: Int, with_sibling: Bool, has_root_h: Bool, root_h: Float32
) raises -> List[SlotId]:
    st.begin_commit()
    var quote = _quote_row(st, 1000, slow)  # [qrow, rule, drawn, qtxt]
    var slots = List[SlotId]()
    slots.append(quote[0])
    slots.append(quote[1])
    slots.append(quote[2])
    slots.append(quote[3])
    var cur = quote[0]
    if with_sibling:
        var p = add_node(st, 999, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
        slots.append(p)
        var wrap = add_node(st, 998, _fg(_col_full(), slow), kids(p, quote[0]))
        slots.append(wrap)
        cur = wrap
    for d in range(depth):
        cur = add_node(st, UInt64(2 + d), _fg(_col_full(), slow), kids(cur))
        slots.append(cur)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(280.0))
    if has_root_h:
        rs.set_height(px(root_h))
    var root = add_node(st, 1, rs^, kids(cur))
    slots.append(root)
    st.finish_flatten()
    return slots^


def test_deep_column_nesting_with_blockquote_and_single_child_fallback() raises:
    # (depth, with_sibling, has_root_h, root_h)
    var depths: List[Int] = [8, 8, 8, 128]
    var sibs: List[Bool] = [False, True, True, True]
    var has_h: List[Bool] = [True, True, False, True]
    for i in range(len(depths)):
        var fast = LayoutStore()
        var slow = LayoutStore()
        _setup_ctx(fast)
        _setup_ctx(slow)
        var fs = _build_deep_col(fast, False, depths[i], sibs[i], has_h[i], 600.0)
        var ss = _build_deep_col(slow, True, depths[i], sibs[i], has_h[i], 600.0)
        compute_layout(fast, fs[len(fs) - 1], asz_max_content())
        compute_layout(slow, ss[len(ss) - 1], asz_max_content())
        var label = "depth=" + String(depths[i]) + " sib=" + String(sibs[i]) + " rh=" + String(has_h[i])
        _assert_tree_parity(fast, slow, fs, ss, label)


# ---------------------------------------------------------------- test 3: fail-closed containers and memo

def _build_col_hfull(mut st: LayoutStore, slow: Bool) raises -> List[SlotId]:
    st.begin_commit()
    var p = add_node(st, 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var hf = LayoutStyle.rune_base(FlexDirection.Row)
    hf.set_height(pct(1.0))
    var bar = add_node(st, 3, _fg(hf^, slow), List[SlotId]())
    var inner = add_node(st, 4, _fg(_col_full(), slow), kids(bar))
    var root = add_node(st, 1, _fixed(FlexDirection.Column, 200.0, 200.0), kids(p, inner))
    st.finish_flatten()
    return [root, p, inner, bar]


def _build_fail_closed(mut st: LayoutStore, slow: Bool, kind: String) raises -> List[SlotId]:
    st.begin_commit()
    var p = add_node(st, 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var rule_s = LayoutStyle.rune_base(FlexDirection.Row)
    rule_s.set_width(px(3.0))
    rule_s.set_height(pct(1.0))
    var rule = add_node(st, 3, _fg(rule_s^, slow), List[SlotId]())
    var qt = add_node(st, 4, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var drawn = add_node(st, 5, _fg(_shrink_col(), slow), kids(qt))
    var qrs = _row_full()
    if kind == "aspect":
        qrs.set_aspect_ratio(Opt.of(2.0))
    elif kind == "baseline":
        qrs.set_align_items(AlignItems.new(AlignItemsKeyword.Baseline))
    elif kind == "wrap":
        qrs.set_flex_wrap(FlexWrap.Wrap)
    elif kind == "row_reverse":
        qrs.set_flex_direction(FlexDirection.RowReverse)
    var qr = add_node(st, 6, _fg(qrs^, slow), kids(rule, drawn))
    var root = add_node(st, 1, _fixed(FlexDirection.Column, 240.0, 300.0), kids(p, qr))
    st.finish_flatten()
    if kind == "cull_target":
        var targets = List[ScrollCullTarget]()
        targets.append(ScrollCullTarget(qr, qr, 0.0, 1.0, False, List[UInt32]()))
        st.set_scroll_cull_targets(targets^)
    return [root, p, qr, rule, drawn, qt]


def _build_memo(mut st: LayoutStore, slow: Bool, w: Float32, mode: Int) raises -> List[SlotId]:
    st.begin_commit()
    var p = add_node(st, 2, _fg(LayoutStyle.rune_base(FlexDirection.Row), slow), List[SlotId](), 1)
    var cs = LayoutStyle.rune_base(FlexDirection.Row)
    if mode == 0:
        cs.set_height(px(20.0))
    elif mode == 1:
        cs.set_height(pct(1.0))
    else:
        cs.set_flex_grow(1.0)
    var child = add_node(st, 3, _fg(cs^, slow), List[SlotId]())
    var inner = add_node(st, 4, _fg(_col_full(), slow), kids(child))
    var root = add_node(st, 1, _fixed(FlexDirection.Column, w, 200.0), kids(p, inner))
    st.finish_flatten()
    return [root, p, inner, child]


def test_fail_closed_containers_and_auto_height_memo_invalidation() raises:
    # 1. `Column` with direct `h_full()` child must fail closed (parity only).
    var fast = LayoutStore()
    var slow = LayoutStore()
    _setup_ctx(fast)
    _setup_ctx(slow)
    var fs = _build_col_hfull(fast, False)
    var ss = _build_col_hfull(slow, True)
    compute_layout(fast, fs[0], asz_max_content())
    compute_layout(slow, ss[0], asz_max_content())
    _assert_tree_parity(fast, slow, fs, ss, "col_hfull")

    # 2. Rows with aspect_ratio, Baseline, Wrap, RowReverse, or scroll_cull_targets fail closed.
    var kinds: List[String] = ["aspect", "baseline", "wrap", "row_reverse", "cull_target"]
    for kind in kinds:
        var f = LayoutStore()
        var s = LayoutStore()
        _setup_ctx(f)
        _setup_ctx(s)
        var fk = _build_fail_closed(f, False, kind)
        var sk = _build_fail_closed(s, True, kind)
        compute_layout(f, fk[0], asz_max_content())
        compute_layout(s, sk[0], asz_max_content())
        _assert_tree_parity(f, s, fk, sk, "fail_closed_" + kind)

    # 3. Per-solve memo invalidation across style mutations (parity only).
    var mfast = LayoutStore()
    var mslow = LayoutStore()
    _setup_ctx(mfast)
    _setup_ctx(mslow)
    var ws: List[Float32] = [220.0, 224.0, 228.0, 232.0]
    var modes: List[Int] = [0, 1, 2, 0]
    for step in range(len(ws)):
        var mf = _build_memo(mfast, False, ws[step], modes[step])
        var ms = _build_memo(mslow, True, ws[step], modes[step])
        compute_layout(mfast, mf[0], asz_max_content())
        compute_layout(mslow, ms[0], asz_max_content())
        _assert_tree_parity(mfast, mslow, mf, ms, "memo_step_" + String(step))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
