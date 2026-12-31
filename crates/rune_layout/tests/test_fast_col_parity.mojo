# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/fast_col_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast col/row parity: auto-height definite-width `fast_col`, definite-main `.grow` in `fast_col`/`fast_row`.

Step 60.3 (upstream fast_col_parity.rs, 13 tests). Ported here: 13 of 13.
Width-dependent measures are `LeafMeasure` closures (top-level functions keyed by the leaf's measure
value, which is the upstream `ctx` node index); the upstream `wrap_text_measure` counter is a
`LeafObserver` that counts leaf closure calls per node index; `ComputeSize` probes are counted the same way.
The upstream `maybe_fallback` (order(1) forces the generic path) becomes a `fallback` flag.
Deviations: upstream `wrap_text_measure` also returns a first baseline per leaf (wrapped and nested
tests); `LeafMeasure` returns only a size, so those two tests run without baselines and still check
parity of boxes, content size and call counts.
Contextless leaves (no measure context) are measured by the installed `LeafMeasure` with
`ctx == NO_CTX_MEASURE`, which stands for upstream's `ctx == None`.
"""
from std.memory import ArcPointer, bitcast
from std.math import ceil, floor
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import asz_max_content, ASz, AvailableSpace, Sz, Opt
from rune_layout.length import Len
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure, LeafCall, LeafObserver
from rune_layout.solver import compute_layout, NO_CTX_MEASURE
from rune_layout.testkit import px, pct, add_leaf, add_node, kids
from rune_layout.types import (
    FlexDirection,
    AlignItems,
    AlignItemsKeyword,
    AlignContent,
    AlignContentKeyword,
    Overflow,
    RunMode,
    BoxLayout,
)


def _maybe_fallback(var s: LayoutStyle, fallback: Bool) -> LayoutStyle:
    if fallback:
        s.set_order(Int32(1))
    return s^


def _n(
    mut st: LayoutStore,
    key: UInt64,
    idx: UInt32,
    var style: LayoutStyle,
    has_ctx: Bool,
    var child_ids: List[SlotId],
) -> SlotId:
    """Upstream `add_node`: `idx` is the node index (the leaf ctx), `has_ctx` is `meas.is_some()`."""
    var m = st.begin_children()
    for k in child_ids:
        st.push_child(k)
    return st.sync_node(key, idx, style^, has_ctx, UInt64(idx), False, m, False).slot


def _fixed(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def _set_main(mut s: LayoutStyle, is_row: Bool, d: Len):
    if is_row:
        s.set_width(d)
    else:
        s.set_height(d)


def _set_min_main(mut s: LayoutStyle, is_row: Bool, d: Len):
    if is_row:
        s.set_min_width(d)
    else:
        s.set_min_height(d)


def _set_max_main(mut s: LayoutStyle, is_row: Bool, d: Len):
    if is_row:
        s.set_max_width(d)
    else:
        s.set_max_height(d)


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
        var fc = fast.content_size(fslots[i])
        var sc = slow.content_size(sslots[i])
        assert_equal(fc.width, sc.width, msg=label + " content.w")
        assert_equal(fc.height, sc.height, msg=label + " content.h")
        var fbl = fast.first_baseline(fslots[i])
        var sbl = slow.first_baseline(sslots[i])
        assert_equal(fbl.s, sbl.s, msg=label + " baseline.s")
        if fbl.s:
            assert_equal(fbl.v, sbl.v, msg=label + " baseline.v")


def _assert_zero_box(b: BoxLayout, label: String) raises:
    assert_equal(b.x, 0.0, msg=label + " x")
    assert_equal(b.y, 0.0, msg=label + " y")
    assert_equal(b.w, 0.0, msg=label + " w")
    assert_equal(b.h, 0.0, msg=label + " h")


struct Probe(Movable):
    """Counts leaf closure calls per node index (for has_ctx leaves) and ComputeSize calls."""

    var by_idx: List[Int]
    var compute_size: Int

    def __init__(out self):
        self.by_idx = List[Int]()
        for _ in range(64):
            self.by_idx.append(0)
        self.compute_size = 0

    def reset(mut self):
        for i in range(64):
            self.by_idx[i] = 0
        self.compute_size = 0


def _probe(mut st: LayoutStore) -> ArcPointer[Probe]:
    var p = ArcPointer(Probe())

    def obs(c: LeafCall) {var p} -> Bool:
        if c.run_mode == RunMode.ComputeSize:
            p[].compute_size += 1
        if c.has_ctx and c.ctx < 64:
            p[].by_idx[Int(c.ctx)] += 1
        return True

    st.set_leaf_observer(LeafObserver(obs))
    return p^


def _wrap_size(chars: Float32, avail: ASz) -> Sz:
    """Deterministic wrapping-text measure (upstream `wrap_text_measure`): height depends on `avail.width`."""
    if chars == 0.0:
        return Sz(0.0, 0.0)
    var w: Float32
    if avail.width.is_min_content():
        w = 8.0
    elif avail.width.is_definite():
        w = max(avail.width.v, 8.0)
    else:
        w = chars * 8.0
    var cols = max(floor(w / 8.0), 1.0)
    var lines = ceil(chars / cols)
    return Sz(min(chars * 8.0, w), lines * 18.0)


def _m_wrapped(a: MeasureArgs) -> Sz:
    var c: Float32 = 0.0
    if a.ctx == 0:
        c = 45.0
    elif a.ctx == 1:
        c = 95.0
    elif a.ctx == 3:
        c = 15.0
    return _wrap_size(c, a.avail)


def _m_nested(a: MeasureArgs) -> Sz:
    var c: Float32 = 0.0
    if a.ctx == 0:
        c = 64.0
    elif a.ctx == 1:
        c = 110.0
    elif a.ctx == 2:
        c = 72.0
    elif a.ctx == 3:
        c = 40.0
    return _wrap_size(c, a.avail)


def _m_hidden(a: MeasureArgs) -> Sz:
    var c: Float32 = 0.0
    if a.ctx == 0:
        c = 50.0
    elif a.ctx == 1:
        c = 75.0
    return _wrap_size(c, a.avail)


def _m_padding(a: MeasureArgs) -> Sz:
    var c: Float32 = 0.0
    if a.ctx == 0:
        c = 80.0
    elif a.ctx == 1:
        c = 55.0
    return _wrap_size(c, a.avail)


def _m_align(a: MeasureArgs) -> Sz:
    var c: Float32 = 28.0
    if a.ctx == 0:
        c = 42.0
    return _wrap_size(c, a.avail) if a.ctx <= 1 else Sz(0.0, 0.0)


def _m_fail(a: MeasureArgs) -> Sz:
    var c: Float32 = 0.0
    if a.ctx == 0:
        c = 48.0
    elif a.ctx == 1:
        c = 32.0
    return _wrap_size(c, a.avail)


def _m_probe(a: MeasureArgs) -> Sz:
    if a.ctx == 0:
        return Sz(100.0, 15.6)
    return Sz(0.0, 0.0)


def _m_grow(a: MeasureArgs) -> Sz:
    if a.ctx == 50:
        return Sz(50.0, 50.0)
    return Sz(0.0, 0.0)


def _m_picture(a: MeasureArgs) -> Sz:
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    var w: Float32 = 0.0
    if a.known.width.s:
        w = a.known.width.v
    elif a.avail.width.is_definite():
        w = max(a.avail.width.v, 0.0)
    var h = a.known.height.v if a.known.height.s else w / 2.0
    return Sz(w, h)


def _m_sens(a: MeasureArgs) -> Sz:
    if a.ctx != 3:
        return Sz(0.0, 0.0)
    var h: Float32 = 20.0
    if a.avail.height.is_definite():
        h = a.avail.height.v
    return Sz(40.0, h)


# ---------------------------------------------------------------- grow_stretched (step 60.3, first port)


def _grow_stretched_build(
    mut st: LayoutStore, dir_row: Bool, with_min_zero: Bool, fallback: Bool
) -> List[SlotId]:
    st.begin_commit()
    var cs = LayoutStyle.rune_base(FlexDirection.Row)
    cs.set_grow(1.0)
    cs.set_padding_all(5.0)
    if with_min_zero:
        if dir_row:
            cs.set_min_width(px(0.0))
        else:
            cs.set_min_height(px(0.0))
    var child = add_leaf(st, 2, _maybe_fallback(cs^, fallback))
    var rs: LayoutStyle
    if dir_row:
        rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(100.0))
        rs.set_max_height(px(5.0))
    else:
        rs = LayoutStyle.rune_base(FlexDirection.Column)
        rs.set_height(px(100.0))
        rs.set_max_width(px(5.0))
    var root = add_node(st, 1, rs^, kids(child))
    return [root, child]


def test_grow_stretched_auto_cross_max_clamp_does_not_panic() raises:
    for dir_row in [True, False]:
        for with_min_zero in [False, True]:
            var fast = LayoutStore()
            var fs = _grow_stretched_build(fast, dir_row, with_min_zero, False)
            fast.finish_flatten()
            compute_layout(fast, fs[0], asz_max_content())

            var slow = LayoutStore()
            var ss = _grow_stretched_build(slow, dir_row, with_min_zero, True)
            slow.finish_flatten()
            compute_layout(slow, ss[0], asz_max_content())

            _assert_tree_parity(fast, slow, fs, ss, String("max_clamp row=", dir_row, " min0=", with_min_zero))


# ---------------------------------------------------------------- auto-height wrapped leaves


def _wrapped_build(mut st: LayoutStore, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var l0 = _n(st, 2, 0, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var l1 = _n(st, 3, 1, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var fx = LayoutStyle.rune_base(FlexDirection.Row)
    fx.set_height(px(24.0))
    var sep = _n(st, 4, 2, _maybe_fallback(fx^, fallback), False, List[SlotId]())
    var l2 = _n(st, 5, 3, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(240.0))
    rs.set_gap(0.0, 8.0)
    var root = _n(st, 1, 9, rs^, False, kids(l0, l1, sep, l2))
    st.finish_flatten()
    return [root, l0, l1, sep, l2]


def test_auto_height_wrapped_leaves_single_measure_and_parity() raises:
    var avails = [asz_max_content(), ASz(AvailableSpace.definite(400.0), AvailableSpace.definite(600.0))]
    for ai in range(len(avails)):
        var avail = avails[ai]
        var fast = LayoutStore()
        var fs = _wrapped_build(fast, False)
        fast.set_leaf_measure(LeafMeasure(_m_wrapped))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _wrapped_build(slow, True)
        slow.set_leaf_measure(LeafMeasure(_m_wrapped))
        var sp = _probe(slow)
        compute_layout(fast, fs[0], avail)
        compute_layout(slow, ss[0], avail)
        _assert_tree_parity(fast, slow, fs, ss, String("wrapped avail#", ai))
        assert_equal(fp[].by_idx[0], 1, msg="wrapped leaf 0 measured once")
        assert_equal(fp[].by_idx[1], 1, msg="wrapped leaf 1 measured once")
        assert_equal(fp[].by_idx[3], 1, msg="wrapped leaf 3 measured once")
        assert_true(sp[].by_idx[0] >= 2 and sp[].by_idx[1] >= 2 and sp[].by_idx[3] >= 2, "fallback multi-pass")

        # Warm cache after clearing only root must avoid re-measuring wrapped leaves.
        fp[].reset()
        fast.clear_slot_cache(fs[0])
        compute_layout(fast, fs[0], avail)
        assert_equal(fp[].by_idx[0] + fp[].by_idx[1] + fp[].by_idx[3], 0, msg="warm leaves must hit cache")


# ---------------------------------------------------------------- nested columns, rows and percent grandchild


def _nested_build(mut st: LayoutStore, row_pct: Bool, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var n0 = _n(st, 10, 0, LayoutStyle.rune_base(FlexDirection.Row), True, List[SlotId]())
    var n1 = _n(st, 11, 1, LayoutStyle.rune_base(FlexDirection.Row), True, List[SlotId]())
    var inner_col_s = LayoutStyle.rune_base(FlexDirection.Column)
    inner_col_s.set_padding_all(6.0)
    inner_col_s.set_gap(0.0, 4.0)
    var inner_col = _n(st, 2, 10, _maybe_fallback(inner_col_s^, fallback), False, kids(n0, n1))
    var icon = _n(st, 12, 12, _fixed(FlexDirection.Row, 20.0, 20.0), False, List[SlotId]())
    var rtxt_s = LayoutStyle.rune_base(FlexDirection.Row)
    rtxt_s.set_size(px(180.0), px(24.0))
    var rtxt = _n(st, 13, 2, rtxt_s^, True, List[SlotId]())
    var row_kids = List[SlotId]()
    row_kids.append(icon)
    row_kids.append(rtxt)
    var slots = List[SlotId]()
    slots.append(inner_col)
    slots.append(n0)
    slots.append(n1)
    slots.append(icon)
    slots.append(rtxt)
    if row_pct:
        var div_s = LayoutStyle.rune_base(FlexDirection.Row)
        div_s.set_width(px(2.0))
        div_s.set_height(pct(0.5))
        var div = _n(st, 14, 14, div_s^, False, List[SlotId]())
        row_kids.append(div)
        slots.append(div)
    var inner_row_s = LayoutStyle.rune_base(FlexDirection.Row)
    inner_row_s.set_gap(8.0, 0.0)
    inner_row_s.set_align_items(AlignItems.new(AlignItemsKeyword.Center))
    var inner_row = _n(st, 3, 11, _maybe_fallback(inner_row_s^, fallback), False, row_kids^)
    slots.append(inner_row)
    var top_leaf = _n(st, 4, 3, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    slots.append(top_leaf)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(300.0))
    rs.set_gap(0.0, 10.0)
    var root = _n(st, 1, 20, rs^, False, kids(inner_col, inner_row, top_leaf))
    slots.append(root)
    st.finish_flatten()
    return slots^


def test_auto_height_nested_columns_rows_and_percent_grandchild_parity() raises:
    for row_pct in [False, True]:
        var fast = LayoutStore()
        var fs = _nested_build(fast, row_pct, False)
        fast.set_leaf_measure(LeafMeasure(_m_nested))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _nested_build(slow, row_pct, True)
        slow.set_leaf_measure(LeafMeasure(_m_nested))
        compute_layout(fast, fs[len(fs) - 1], asz_max_content())
        compute_layout(slow, ss[len(ss) - 1], asz_max_content())
        _assert_tree_parity(fast, slow, fs, ss, String("nested row_pct=", row_pct))
        # Outer column sibling leaves must measure once.
        assert_equal(fp[].by_idx[0], 1, msg="nested leaf 0")
        assert_equal(fp[].by_idx[1], 1, msg="nested leaf 1")
        assert_equal(fp[].by_idx[3], 1, msg="nested leaf 3")


# ---------------------------------------------------------------- hidden siblings


def _hidden_build(mut st: LayoutStore, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var hgc = _n(st, 21, 21, _fixed(FlexDirection.Row, 30.0, 30.0), False, List[SlotId]())
    var hbranch_s = LayoutStyle.rune_base(FlexDirection.Column)
    hbranch_s.set_hidden(True)
    var hbranch = _n(st, 2, 2, hbranch_s^, False, kids(hgc))
    var a = _n(st, 3, 0, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var hmid_s = LayoutStyle.rune_base(FlexDirection.Row)
    hmid_s.set_hidden(True)
    var hmid = _n(st, 4, 4, hmid_s^, False, List[SlotId]())
    var b = _n(st, 5, 1, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var htail_s = LayoutStyle.rune_base(FlexDirection.Row)
    htail_s.set_hidden(True)
    var htail = _n(st, 6, 6, htail_s^, False, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(200.0))
    rs.set_gap(0.0, 12.0)
    var root = _n(st, 1, 10, rs^, False, kids(hbranch, a, hmid, b, htail))
    st.finish_flatten()
    return [root, hbranch, hgc, a, hmid, b, htail]


def test_auto_height_hidden_siblings_gap_and_box_written() raises:
    var fast = LayoutStore()
    var fs = _hidden_build(fast, False)
    fast.set_leaf_measure(LeafMeasure(_m_hidden))
    var fp = _probe(fast)
    var slow = LayoutStore()
    var ss = _hidden_build(slow, True)
    slow.set_leaf_measure(LeafMeasure(_m_hidden))
    var sp = _probe(slow)
    compute_layout(fast, fs[0], asz_max_content())
    compute_layout(slow, ss[0], asz_max_content())
    assert_equal(fp[].by_idx[0], 1, msg="hidden leaf a measured once")
    assert_equal(fp[].by_idx[1], 1, msg="hidden leaf b measured once")
    _assert_tree_parity(fast, slow, fs, ss, "hidden")
    _assert_zero_box(fast.box_layout(fs[1]), "hidden branch")
    _assert_zero_box(fast.box_layout(fs[2]), "hidden branch child")
    assert_true(not fast.has_cached_layout(fs[2]), "hidden child has no cached layout")

    # Updating a visible sibling leaves already-cleared hidden subtrees box-clean.
    fast.clear_box_written()
    var b2 = LayoutStyle.rune_base(FlexDirection.Row)
    b2.set_padding_all(4.0)
    var anc = List[SlotId]()
    anc.append(fs[0])
    fast.set_style_and_mark_ancestors(fs[5], b2^, anc)
    compute_layout(fast, fs[0], asz_max_content())
    assert_true(not fast.is_box_written(fs[1]), "hidden branch not written")
    assert_true(not fast.is_box_written(fs[2]), "hidden child not written")
    assert_true(not fast.is_box_written(fs[4]), "hidden mid not written")
    assert_true(not fast.is_box_written(fs[6]), "hidden tail not written")
    assert_true(fast.is_box_written(fs[5]), "updated sibling written")
    _ = sp


# ---------------------------------------------------------------- padding, border, margin, clamp and scroll


def _pad_build(mut st: LayoutStore, mn: Float32, mx: Float32, scroll: Bool, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var s0 = LayoutStyle.rune_base(FlexDirection.Row)
    s0.set_margin_left(5.0)
    s0.set_margin_right(7.0)
    s0.set_margin_top(3.0)
    s0.set_margin_bottom(9.0)
    s0.set_pad_top(4.0)
    s0.set_pad_bottom(4.0)
    var c0 = _n(st, 2, 0, _maybe_fallback(s0^, fallback), True, List[SlotId]())
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_margin_top(2.0)
    s1.set_margin_bottom(6.0)
    var c1 = _n(st, 3, 1, _maybe_fallback(s1^, fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(260.0))
    rs.set_pad_left(8.0)
    rs.set_pad_right(14.0)
    rs.set_pad_top(10.0)
    rs.set_pad_bottom(12.0)
    rs.set_border(2.0, 3.0, 4.0, 1.0)
    rs.set_gap(0.0, 6.0)
    if mn >= 0.0:
        rs.set_min_height(px(mn))
    if mx >= 0.0:
        rs.set_max_height(px(mx))
    if scroll:
        rs.set_overflow(Overflow.Visible, Overflow.Scroll)
        rs.set_scrollbar_width(12.0)
    var root = _n(st, 1, 10, rs^, False, kids(c0, c1))
    st.finish_flatten()
    return [root, c0, c1]


def test_auto_height_padding_border_margin_clamp_and_scroll_parity() raises:
    var mins: List[Float32] = [-1.0, 300.0, -1.0, -1.0, 80.0]
    var maxs: List[Float32] = [-1.0, -1.0, 60.0, 10.0, 140.0]
    for ci in range(len(mins)):
        for scroll in [False, True]:
            for ai in range(2):
                var fast = LayoutStore()
                var fs = _pad_build(fast, mins[ci], maxs[ci], scroll, False)
                fast.set_leaf_measure(LeafMeasure(_m_padding))
                var fp = _probe(fast)
                var slow = LayoutStore()
                var ss = _pad_build(slow, mins[ci], maxs[ci], scroll, True)
                slow.set_leaf_measure(LeafMeasure(_m_padding))
                var avail = asz_max_content()
                if ai == 1:
                    avail = ASz(AvailableSpace.definite(400.0), AvailableSpace.definite(500.0))
                compute_layout(fast, fs[0], avail)
                compute_layout(slow, ss[0], avail)
                var label = String("box min#", ci, " scroll=", scroll, " avail#", ai)
                assert_equal(fp[].by_idx[0], 1, msg=label)
                assert_equal(fp[].by_idx[1], 1, msg=label)
                _assert_tree_parity(fast, slow, fs, ss, label)


# ---------------------------------------------------------------- align items, justify and probe


def _align_build(mut st: LayoutStore, align: AlignItemsKeyword, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var s0 = LayoutStyle.rune_base(FlexDirection.Row)
    s0.set_width(px(120.0))
    var c0 = _n(st, 2, 0, _maybe_fallback(s0^, fallback), True, List[SlotId]())
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    if align == AlignItemsKeyword.Stretch:
        s1.set_min_width(px(80.0))
        s1.set_max_width(px(160.0))
    else:
        s1.set_width(pct(0.5))
    var c1 = _n(st, 3, 1, _maybe_fallback(s1^, fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(280.0))
    rs.set_align_items(AlignItems.new(align))
    rs.set_gap(0.0, 5.0)
    var root = _n(st, 1, 10, rs^, False, kids(c0, c1))
    st.finish_flatten()
    return [root, c0, c1]


def _justify_build(mut st: LayoutStore, justify: AlignContentKeyword, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var c0 = _n(st, 2, 0, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var c1 = _n(st, 3, 1, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(200.0))
    rs.set_min_height(px(300.0))
    rs.set_justify_content(AlignContent.new(justify))
    rs.set_gap(0.0, 6.0)
    var root = _n(st, 1, 10, rs^, False, kids(c0, c1))
    st.finish_flatten()
    return [root, c0, c1]


def _probe_build(mut st: LayoutStore, whole_rows: Bool, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var c0 = _n(st, 3, 0, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var inner_s = LayoutStyle.rune_base(FlexDirection.Column)
    inner_s.set_width(px(200.0))
    inner_s.set_justify_content(AlignContent.new(AlignContentKeyword.Center))
    if whole_rows:
        inner_s.set_whole_rows()
    inner_s.set_order(Int32(1))
    var inner = _n(st, 2, 1, inner_s^, False, kids(c0))
    var outer_s = LayoutStyle.rune_base(FlexDirection.Column)
    outer_s.set_width(px(200.0))
    var outer = _n(st, 1, 2, outer_s^, False, kids(inner))
    st.finish_flatten()
    return [outer, inner, c0]


def test_auto_height_align_items_justify_and_compute_size_parity() raises:
    var aligns: List[AlignItemsKeyword] = [
        AlignItemsKeyword.Stretch,
        AlignItemsKeyword.Start,
        AlignItemsKeyword.FlexStart,
        AlignItemsKeyword.Center,
        AlignItemsKeyword.End,
        AlignItemsKeyword.FlexEnd,
    ]
    for align in aligns:
        var fast = LayoutStore()
        var fs = _align_build(fast, align, False)
        fast.set_leaf_measure(LeafMeasure(_m_align))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _align_build(slow, align, True)
        slow.set_leaf_measure(LeafMeasure(_m_align))
        compute_layout(fast, fs[0], asz_max_content())
        compute_layout(slow, ss[0], asz_max_content())
        assert_equal(fp[].by_idx[0], 1, msg="align leaf 0 measured once")
        assert_equal(fp[].by_idx[1], 1, msg="align leaf 1 measured once")
        _assert_tree_parity(fast, slow, fs, ss, "align")

    var justs: List[AlignContentKeyword] = [
        AlignContentKeyword.Normal,
        AlignContentKeyword.FlexStart,
        AlignContentKeyword.Start,
        AlignContentKeyword.Center,
        AlignContentKeyword.End,
        AlignContentKeyword.FlexEnd,
        AlignContentKeyword.SpaceBetween,
        AlignContentKeyword.SpaceAround,
        AlignContentKeyword.SpaceEvenly,
    ]
    for ji in range(len(justs)):
        var eligible = ji < 3
        var fast = LayoutStore()
        var fs = _justify_build(fast, justs[ji], False)
        fast.set_leaf_measure(LeafMeasure(_m_align))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _justify_build(slow, justs[ji], True)
        slow.set_leaf_measure(LeafMeasure(_m_align))
        compute_layout(fast, fs[0], asz_max_content())
        compute_layout(slow, ss[0], asz_max_content())
        if eligible:
            assert_equal(fp[].by_idx[0], 1, msg="justify must use single-pass")
            assert_equal(fp[].by_idx[1], 1, msg="justify must use single-pass")
        else:
            assert_true(fp[].by_idx[0] >= 2, "justify must fail closed")
        _assert_tree_parity(fast, slow, fs, ss, String("justify#", ji))

    # ComputeSize(Vertical) probe through a forced-fallback parent, with MinContent and whole_rows.
    for pi in range(3):
        var whole_rows = pi == 2
        var avail = asz_max_content()
        if pi == 1:
            avail = ASz(AvailableSpace.definite(200.0), AvailableSpace.min_content())
        var fast = LayoutStore()
        var fs = _probe_build(fast, whole_rows, False)
        fast.set_leaf_measure(LeafMeasure(_m_probe))
        var slow = LayoutStore()
        var ss = _probe_build(slow, whole_rows, True)
        slow.set_leaf_measure(LeafMeasure(_m_probe))
        compute_layout(fast, fs[0], avail)
        compute_layout(slow, ss[0], avail)
        _assert_tree_parity(fast, slow, fs, ss, String("probe#", pi))


# ---------------------------------------------------------------- fail closed


def _mutate(mut s: LayoutStyle, fcase: Int):
    if fcase == 0:
        s.set_position_absolute()
    elif fcase == 1:
        s.set_flex_grow(1.0)
    elif fcase == 2:
        s.set_min_height(px(10.0))
    elif fcase == 3:
        s.set_max_height(px(50.0))
    elif fcase == 4:
        s.set_margin_top(-4.0)
    elif fcase == 5:
        s.set_aspect_ratio(Opt.of(2.0))
    elif fcase == 6:
        s.set_order(Int32(1))
    else:
        s.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))


def _fail_build(mut st: LayoutStore, fcase: Int, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var c0 = _n(st, 2, 0, _maybe_fallback(LayoutStyle.rune_base(FlexDirection.Row), fallback), True, List[SlotId]())
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    _mutate(s1, fcase)
    var c1 = _n(st, 3, 1, _maybe_fallback(s1^, fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(200.0))
    var root = _n(st, 1, 10, rs^, False, kids(c0, c1))
    st.finish_flatten()
    return [root, c0, c1]


def test_auto_height_fail_closed_leaves_state_clean() raises:
    for fcase in range(8):
        var fast = LayoutStore()
        var fs = _fail_build(fast, fcase, False)
        fast.set_leaf_measure(LeafMeasure(_m_fail))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _fail_build(slow, fcase, True)
        slow.set_leaf_measure(LeafMeasure(_m_fail))
        compute_layout(fast, fs[0], asz_max_content())
        compute_layout(slow, ss[0], asz_max_content())
        var label = String("fail_closed#", fcase)
        assert_true(fp[].by_idx[0] >= 2, label + ": must fail closed before single-pass")
        _assert_tree_parity(fast, slow, fs, ss, label)


# ---------------------------------------------------------------- definite-main grow


def _grow_kids(mut st: LayoutStore, is_row: Bool, variant: Int, fb: Bool) -> List[SlotId]:
    var out = List[SlotId]()
    if variant == 0:
        # Single grow(1.0) with min_main(0.0) alongside a fixed sibling and measured leaf.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(60.0))
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(1.0)
        _set_min_main(b, is_row, px(0.0))
        b.set_padding_all(5.0)
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 50, _maybe_fallback(b^, fb), True, List[SlotId]()))
    elif variant == 1:
        # Non-leaf container with grow(1.0) + min_main(0.0).
        var inner = _n(st, 10, 10, _fixed(FlexDirection.Row, 20.0, 20.0), False, List[SlotId]())
        var b = LayoutStyle.rune_base(FlexDirection.Column)
        b.set_grow(1.0)
        _set_min_main(b, is_row, px(0.0))
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(50.0))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, kids(inner)))
    elif variant == 2:
        # grow(1.0) + grow(2.0) + margins.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_grow(1.0)
        _set_min_main(a, is_row, px(0.0))
        a.set_margin_x(3.0)
        a.set_margin_y(5.0)
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(2.0)
        _set_min_main(b, is_row, px(0.0))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif variant == 3:
        # 3 equal grow(1.0) items (f32 rounding remainder in free_main).
        for i in range(3):
            var s = LayoutStyle.rune_base(FlexDirection.Row)
            s.set_grow(1.0)
            _set_min_main(s, is_row, px(0.0))
            out.append(_n(st, UInt64(2 + i), UInt32(1 + i), _maybe_fallback(s^, fb), False, List[SlotId]()))
    elif variant == 4:
        # total_grow < 1.0.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(40.0))
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(0.5)
        _set_min_main(b, is_row, px(0.0))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif variant == 5:
        # grow(1.0) without min_main(0.0) fails closed so enter_flex probes min-content.
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_grow(1.0)
        out.append(_n(st, 2, 1, _maybe_fallback(s^, fb), False, List[SlotId]()))
    elif variant == 6:
        # Explicit flex_basis 0% + min_main(0.0): zero ComputeSize probes.
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_flex_grow(1.0)
        s.set_flex_basis(pct(0.0))
        _set_min_main(s, is_row, px(0.0))
        out.append(_n(st, 2, 1, _maybe_fallback(s^, fb), False, List[SlotId]()))
    elif variant == 7:
        # Scroll container grow(1.0) (auto min = 0) and empty flex_grow(1.0) (auto basis).
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_grow(1.0)
        a.set_overflow(Overflow.Scroll, Overflow.Scroll)
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_flex_grow(1.0)
        out.append(_n(st, 2, 50, _maybe_fallback(a^, fb), True, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif variant == 8:
        # Measured flex_grow(1.0) (auto basis).
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_flex_grow(1.0)
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_flex_grow(1.0)
        out.append(_n(st, 2, 50, _maybe_fallback(a^, fb), True, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif variant == 9:
        # Negative free space.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(200.0))
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(1.0)
        _set_min_main(b, is_row, px(0.0))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif variant == 10:
        # Exact fit: 100 - 16 (pad+border) - 4 (gap) = 80.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(80.0))
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(1.0)
        _set_min_main(b, is_row, px(0.0))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        out.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    else:
        # Single flex child with clamps or non-finite / negative grow.
        var g: Float32 = 1.0
        var mn: Float32 = -1.0
        var mx: Float32 = -1.0
        if variant == 11:
            mx = 40.0
        elif variant == 12:
            mn = 80.0
        elif variant == 13:
            g = bitcast[DType.float32](UInt32(0x7FC0_0000))
            mn = 0.0
        elif variant == 14:
            g = bitcast[DType.float32](UInt32(0x7F80_0000))
            mn = 0.0
        else:
            g = -1.0
            mn = 0.0
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_flex_grow(g)
        if mn >= 0.0:
            _set_min_main(a, is_row, px(mn))
        if mx >= 0.0:
            _set_max_main(a, is_row, px(mx))
        out.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
    return out^


def _grow_build(
    mut st: LayoutStore, dir_row: Bool, main_len: Float32, justify: AlignContentKeyword, variant: Int, fb: Bool
) -> List[SlotId]:
    st.begin_commit()
    var kidlist = _grow_kids(st, dir_row, variant, fb)
    var hid = LayoutStyle.rune_base(FlexDirection.Row)
    hid.set_grow(9.0)
    hid.set_hidden(True)
    kidlist.append(_n(st, 99, 99, hid^, False, List[SlotId]()))
    var rs: LayoutStyle
    if dir_row:
        rs = _fixed(FlexDirection.Row, main_len, 120.0)
    else:
        rs = _fixed(FlexDirection.Column, 120.0, main_len)
    rs.set_padding_all(6.0)
    rs.set_border(2.0, 2.0, 2.0, 2.0)
    rs.set_gap(4.0, 4.0)
    rs.set_justify_content(AlignContent.new(justify))
    var root = _n(st, 1, 0, rs^, False, kidlist.copy())
    st.finish_flatten()
    var all = List[SlotId]()
    all.append(root)
    for k in kidlist:
        all.append(k)
    return all^


def _check_grow(
    dir_row: Bool, main_len: Float32, justify: AlignContentKeyword, variant: Int
) raises -> Tuple[Int, Int]:
    var fast = LayoutStore()
    var fs = _grow_build(fast, dir_row, main_len, justify, variant, False)
    fast.set_leaf_measure(LeafMeasure(_m_grow))
    var fp = _probe(fast)
    var slow = LayoutStore()
    var ss = _grow_build(slow, dir_row, main_len, justify, variant, True)
    slow.set_leaf_measure(LeafMeasure(_m_grow))
    var sp = _probe(slow)
    compute_layout(fast, fs[0], asz_max_content())
    compute_layout(slow, ss[0], asz_max_content())
    _assert_tree_parity(fast, slow, fs, ss, String("grow dir_row=", dir_row, " variant#", variant))
    return (fp[].compute_size, sp[].compute_size)


def test_definite_main_grow_col_and_row_parity() raises:
    var flex_start = AlignContentKeyword.FlexStart
    for dir_row in [False, True]:
        _ = _check_grow(dir_row, 300.0, flex_start, 0)
        _ = _check_grow(dir_row, 300.0, flex_start, 1)
        _ = _check_grow(dir_row, 300.0, flex_start, 2)
        _ = _check_grow(dir_row, 100.0, AlignContentKeyword.Center, 3)
        var js: List[AlignContentKeyword] = [
            AlignContentKeyword.FlexStart,
            AlignContentKeyword.Center,
            AlignContentKeyword.SpaceBetween,
        ]
        for j in js:
            _ = _check_grow(dir_row, 300.0, j, 4)
        var auto_min = _check_grow(dir_row, 300.0, flex_start, 5)
        assert_true(auto_min[0] >= 1 and auto_min[1] >= 1, "auto-min grow must fail closed")
        var pct_zero = _check_grow(dir_row, 300.0, flex_start, 6)
        assert_equal(pct_zero[0], 0, msg="explicit 0% basis grow should not issue ComputeSize probes")
        _ = _check_grow(dir_row, 300.0, flex_start, 7)
        _ = _check_grow(dir_row, 300.0, flex_start, 8)
        _ = _check_grow(dir_row, 100.0, flex_start, 9)
        _ = _check_grow(dir_row, 100.0, flex_start, 10)
        for v in range(11, 16):
            _ = _check_grow(dir_row, 300.0, flex_start, v)


# ---------------------------------------------------------------- measured picture with horizontal padding


def _pic_build(mut st: LayoutStore, pad_x: Float32, scroll_y: Bool, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var ps = LayoutStyle.rune_base(FlexDirection.Row)
    ps.set_width(pct(1.0))
    ps.set_max_width(px(200.0))
    ps.set_pad_left(pad_x)
    ps.set_pad_right(pad_x)
    if scroll_y:
        ps.set_overflow(Overflow.Visible, Overflow.Scroll)
        ps.set_scrollbar_width(10.0)
    var pic = _n(st, 2, 1, _maybe_fallback(ps^, fallback), True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_width(px(300.0))
    var root = _n(st, 1, 0, rs^, False, kids(pic))
    st.finish_flatten()
    return [root, pic]


def test_auto_height_measured_picture_with_horizontal_padding_parity() raises:
    var pads: List[Float32] = [10.0, 0.0, 0.0]
    var scrolls: List[Bool] = [False, False, True]
    var singles: List[Bool] = [False, True, False]
    for ci in range(3):
        var fast = LayoutStore()
        var fs = _pic_build(fast, pads[ci], scrolls[ci], False)
        fast.set_leaf_measure(LeafMeasure(_m_picture))
        var fp = _probe(fast)
        var slow = LayoutStore()
        var ss = _pic_build(slow, pads[ci], scrolls[ci], True)
        slow.set_leaf_measure(LeafMeasure(_m_picture))
        compute_layout(fast, fs[0], asz_max_content())
        compute_layout(slow, ss[0], asz_max_content())
        var label = String("pic#", ci)
        assert_equal(fast.box_layout(fs[1]).h, 100.0, msg=label + " height")
        _assert_tree_parity(fast, slow, fs, ss, label)
        if singles[ci]:
            assert_equal(fp[].by_idx[1], 1, msg=label + ": zero-horizontal-inset picture may use single pass")
        else:
            assert_true(fp[].by_idx[1] >= 2, label + ": padded/guttered picture must fail closed")


# ---------------------------------------------------------------- nested row start, column grow child


def _row_start_build(mut st: LayoutStore, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var item_s = LayoutStyle.rune_base(FlexDirection.Row)
    item_s.set_height(px(80.0))
    item_s.set_grow(1.0)
    item_s.set_min_height(px(0.0))
    var item = _n(st, 4, 3, item_s^, False, List[SlotId]())
    var col_s = LayoutStyle.rune_base(FlexDirection.Column)
    col_s.set_width(px(50.0))
    var col = _n(st, 3, 2, col_s^, False, kids(item))
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_align_items(AlignItems.new(AlignItemsKeyword.Start))
    var row = _n(st, 2, 1, _maybe_fallback(row_s^, fallback), False, kids(col))
    var outer_s = LayoutStyle.rune_base(FlexDirection.Column)
    outer_s.set_width(px(300.0))
    var outer = _n(st, 1, 0, outer_s^, False, kids(row))
    st.finish_flatten()
    return [outer, row, col, item]


def test_auto_height_nested_row_start_column_grow_child_parity() raises:
    var fast = LayoutStore()
    var fs = _row_start_build(fast, False)
    var slow = LayoutStore()
    var ss = _row_start_build(slow, True)
    compute_layout(fast, fs[0], asz_max_content())
    compute_layout(slow, ss[0], asz_max_content())
    assert_equal(fast.box_layout(fs[2]).h, 0.0, msg="row_start_col_grow: column height")
    _assert_tree_parity(fast, slow, fs, ss, "row_start_col_grow")


# ---------------------------------------------------------------- row height-sensitive leaf


def _sens_build(mut st: LayoutStore, fallback: Bool) -> List[SlotId]:
    st.begin_commit()
    var tall = _n(st, 3, 2, _fixed(FlexDirection.Row, 20.0, 80.0), False, List[SlotId]())
    var sens_s = LayoutStyle.rune_base(FlexDirection.Row)
    sens_s.set_width(px(40.0))
    var sens = _n(st, 4, 3, sens_s^, True, List[SlotId]())
    var row_s = LayoutStyle.rune_base(FlexDirection.Row)
    row_s.set_align_items(AlignItems.new(AlignItemsKeyword.Start))
    var row = _n(st, 2, 1, _maybe_fallback(row_s^, fallback), False, kids(tall, sens))
    var outer_s = LayoutStyle.rune_base(FlexDirection.Column)
    outer_s.set_width(px(200.0))
    var outer = _n(st, 1, 0, outer_s^, False, kids(row))
    st.finish_flatten()
    return [outer, row, tall, sens]


def test_auto_height_row_height_sensitive_leaf_parity() raises:
    var fast = LayoutStore()
    var fs = _sens_build(fast, False)
    fast.set_leaf_measure(LeafMeasure(_m_sens))
    var slow = LayoutStore()
    var ss = _sens_build(slow, True)
    slow.set_leaf_measure(LeafMeasure(_m_sens))
    compute_layout(fast, fs[0], asz_max_content())
    compute_layout(slow, ss[0], asz_max_content())
    assert_equal(fast.box_layout(fs[3]).h, 80.0, msg="row_height_sens_leaf height")
    _assert_tree_parity(fast, slow, fs, ss, "row_height_sens_leaf")


# ---------------------------------------------------------------- contextless leaves (grow / cross)


def _m_contextless_60(a: MeasureArgs) -> Sz:
    """Non-zero measure for leaves without a measure context (upstream `Size::new(60, 60)` closure)."""
    if a.ctx == NO_CTX_MEASURE:
        return Sz(60.0, 60.0)
    return Sz(0.0, 0.0)


def _ctxless_grow_build(
    mut st: LayoutStore, is_row: Bool, dir: FlexDirection, kind: Int, fb: Bool
) -> List[SlotId]:
    st.begin_commit()
    var rs: LayoutStyle
    var kidlist = List[SlotId]()
    if kind == 0:
        # auto_basis: flex_grow(1) with auto basis next to grow(1) with min_main(0).
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_flex_grow(1.0)
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(1.0)
        _set_min_main(b, is_row, px(0.0))
        rs = _fixed(dir, 300.0, 120.0) if is_row else _fixed(dir, 120.0, 300.0)
        kidlist.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        kidlist.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    elif kind == 1:
        # auto_min_overflow: fixed main 260 overflowing next to grow(1).
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(a, is_row, px(260.0))
        var b = LayoutStyle.rune_base(FlexDirection.Row)
        b.set_grow(1.0)
        rs = _fixed(dir, 300.0, 120.0) if is_row else _fixed(dir, 120.0, 300.0)
        kidlist.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
        kidlist.append(_n(st, 3, 2, _maybe_fallback(b^, fb), False, List[SlotId]()))
    else:
        # auto_cross: single grow(1) child with min_main(0) in a 100px definite-main container.
        var a = LayoutStyle.rune_base(FlexDirection.Row)
        a.set_grow(1.0)
        _set_min_main(a, is_row, px(0.0))
        rs = LayoutStyle.rune_base(dir)
        _set_main(rs, is_row, px(100.0))
        kidlist.append(_n(st, 2, 1, _maybe_fallback(a^, fb), False, List[SlotId]()))
    var root = _n(st, 1, 0, rs^, False, kidlist.copy())
    st.finish_flatten()
    var all = List[SlotId]()
    all.append(root)
    for k in kidlist:
        all.append(k)
    return all^


def test_grow_contextless_leaf_with_nonzero_measure_parity() raises:
    for dir in [FlexDirection.Row, FlexDirection.Column]:
        var is_row = dir == FlexDirection.Row
        for kind in range(3):
            var fast = LayoutStore()
            var fs = _ctxless_grow_build(fast, is_row, dir, kind, False)
            fast.set_leaf_measure(LeafMeasure(_m_contextless_60))
            var slow = LayoutStore()
            var ss = _ctxless_grow_build(slow, is_row, dir, kind, True)
            slow.set_leaf_measure(LeafMeasure(_m_contextless_60))
            compute_layout(fast, fs[0], asz_max_content())
            compute_layout(slow, ss[0], asz_max_content())
            _assert_tree_parity(fast, slow, fs, ss, String("ctxless dir_row=", is_row, " kind#", kind))


def test_grow_auto_cross_contextless_sibling_and_fractional_rounding_parity() raises:
    for dir in [FlexDirection.Row, FlexDirection.Column]:
        var is_row = dir == FlexDirection.Row
        # 100px auto-cross container with a 10px-cross grow child and a fixed-main contextless sibling (60px).
        var fast = LayoutStore()
        fast.begin_commit()
        var g = LayoutStyle.rune_base(FlexDirection.Row)
        g.set_grow(1.0)
        _set_min_main(g, is_row, px(0.0))
        if is_row:
            g.set_height(px(10.0))
        else:
            g.set_width(px(10.0))
        var sib = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(sib, is_row, px(20.0))
        var cg = _n(fast, 2, 1, _maybe_fallback(g^, False), False, List[SlotId]())
        var cs = _n(fast, 3, 2, _maybe_fallback(sib^, False), False, List[SlotId]())
        var rs = LayoutStyle.rune_base(dir)
        _set_main(rs, is_row, px(100.0))
        var fr = _n(fast, 1, 0, rs^, False, kids(cg, cs))
        fast.finish_flatten()
        fast.set_leaf_measure(LeafMeasure(_m_contextless_60))
        var slow = LayoutStore()
        slow.begin_commit()
        var g2 = LayoutStyle.rune_base(FlexDirection.Row)
        g2.set_grow(1.0)
        _set_min_main(g2, is_row, px(0.0))
        if is_row:
            g2.set_height(px(10.0))
        else:
            g2.set_width(px(10.0))
        var sib2 = LayoutStyle.rune_base(FlexDirection.Row)
        _set_main(sib2, is_row, px(20.0))
        var cg2 = _n(slow, 2, 1, _maybe_fallback(g2^, True), False, List[SlotId]())
        var cs2 = _n(slow, 3, 2, _maybe_fallback(sib2^, True), False, List[SlotId]())
        var rs2 = LayoutStyle.rune_base(dir)
        _set_main(rs2, is_row, px(100.0))
        var sr = _n(slow, 1, 0, rs2^, False, kids(cg2, cs2))
        slow.finish_flatten()
        slow.set_leaf_measure(LeafMeasure(_m_contextless_60))
        var fs: List[SlotId] = [fr, cg, cs]
        var ss: List[SlotId] = [sr, cg2, cs2]
        compute_layout(fast, fr, asz_max_content())
        compute_layout(slow, sr, asz_max_content())
        var rc = fast.box_layout(fr).h if is_row else fast.box_layout(fr).w
        assert_equal(rc, Float32(60.0), msg=String("contextless sibling cross size dir_row=", is_row))
        _assert_tree_parity(fast, slow, fs, ss, String("ctxless_sib dir_row=", is_row))

        # Fractional main size (100.1) + start padding (30.2) matches `(w - inset) + inset` bit-for-bit.
        var ff = LayoutStore()
        ff.begin_commit()
        var fg = LayoutStyle.rune_base(FlexDirection.Row)
        fg.set_grow(1.0)
        _set_min_main(fg, is_row, px(0.0))
        var fcg = _n(ff, 2, 1, _maybe_fallback(fg^, False), False, List[SlotId]())
        var frs = _fixed(dir, 100.1, 40.0) if is_row else _fixed(dir, 40.0, 100.1)
        if is_row:
            frs.set_pad_left(30.2)
        else:
            frs.set_pad_top(30.2)
        var ffr = _n(ff, 1, 0, frs^, False, kids(fcg))
        ff.finish_flatten()
        var fl = LayoutStore()
        fl.begin_commit()
        var lg = LayoutStyle.rune_base(FlexDirection.Row)
        lg.set_grow(1.0)
        _set_min_main(lg, is_row, px(0.0))
        var lcg = _n(fl, 2, 1, _maybe_fallback(lg^, True), False, List[SlotId]())
        var lrs = _fixed(dir, 100.1, 40.0) if is_row else _fixed(dir, 40.0, 100.1)
        if is_row:
            lrs.set_pad_left(30.2)
        else:
            lrs.set_pad_top(30.2)
        var lfr = _n(fl, 1, 0, lrs^, False, kids(lcg))
        fl.finish_flatten()
        compute_layout(ff, ffr, asz_max_content())
        compute_layout(fl, lfr, asz_max_content())
        var rm = ff.box_layout(ffr).w if is_row else ff.box_layout(ffr).h
        assert_equal(rm, bitcast[DType.float32](UInt32(0x42C8_3332)), msg=String("fractional main dir_row=", is_row))
        _assert_tree_parity(ff, fl, [ffr, fcg], [lfr, lcg], String("frac_main dir_row=", is_row))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
