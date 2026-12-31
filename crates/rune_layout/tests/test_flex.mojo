# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/flex.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Flexbox solver integration tests (fixed-size measures; see golden harness for the rest).

Step 60.4 (upstream flex.rs, 17 tests): all 17 ported here. Per-ctx baselines go through `LeafLayout` (plain defs that
return the whole output; the leaf sees `ctx` = node index). Probe and call counts are kept by closures that capture an
unsafe pointer cell (`new_counter`), which Mojo 1.3 lets a `LeafMeasure` / `LeafObserver` write through.
Ported in step 60.4: fast_col_auto_width_ignores_percent, fast_path_auto_main_conflicting_min_max, safety_modified_stretch_matches,
scroll_cull_defers_offscreen_rows (culled_count, row offset and the `measured < 20` count), fit_content_row_clamps_shrinkable_child_to_available_width
(measure closure passed down as `LeafMeasure`), indefinite_cross_and_intrinsic_keywords_do_not_prefill_stretch (both loops,
with the `saw_indef` and `probes` counts), flex_baseline_alignment_and_contain_suppression, fast_row_and_col_handle_stretched_bordered_hidden_scrollbar_and_non_leaf_children
(with the `fast_inner` counts) and safe_baseline_overflow_clamps_to_start_edge.
"""
from std.memory.alloc import unsafe_alloc
from std.os import abort
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, ASz, AvailableSpace, Sz, Rc, asz_max_content
from rune_layout.length import Len, LenRect
from rune_layout.types import (
    FlexDirection, FlexWrap, AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Direction,
    BoxSizing, Overflow, Contain, AlignmentSafety, BoxLayout, LayoutOutput, Position, RunMode, RequestedAxis,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget, MeasureArgs, LeafMeasure, LeafCall, LeafLayout, LeafObserver
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, auto_, px, pct, fixed_style, add_node, add_leaf, kids, layout_max, layout_def


def new_counter() -> Pointer[Int, MutUntrackedOrigin]:
    """A zeroed counter cell shared by a test and the closures it installs; free with `unsafe_free()`."""
    var p = unsafe_alloc[Int](1)
    p[] = 0
    return p


def count_observer(cnt: Pointer[Int, MutUntrackedOrigin], want_ctx: UInt64, any_ctx: Bool) -> LeafObserver:
    """Counts leaf closure calls (cache misses) with a context equal to `want_ctx`, or any context when `any_ctx`."""

    def obs(c: LeafCall) {var cnt, var want_ctx, var any_ctx} -> Bool:
        if c.has_ctx and (any_ctx or c.ctx == want_ctx):
            cnt[] = cnt[] + 1
        return True

    return LeafObserver(obs)


def indef_measure(cnt: Pointer[Int, MutUntrackedOrigin]) -> LeafMeasure:
    """Leaf (ctx 2) of indefinite_cross_and_intrinsic_keywords, loop 1: a Horizontal probe must not prefill
    `known.height` (abort otherwise); counts probes whose `avail.height` is definite. Width 60 min-content, else 120."""

    def m(a: MeasureArgs) {var cnt} -> Sz:
        if a.ctx == 2 and a.run_mode == RunMode.ComputeSize and a.axis == RequestedAxis.Horizontal:
            if a.known.height.s:
                abort("indefinite cross_parent: known_dimensions.height prefilled")
            if a.avail.height.is_definite():
                cnt[] = cnt[] + 1
        var w: Float32 = 120.0
        if a.avail.width.is_min_content():
            w = 60.0
        return Sz(w, 20.0)

    return LeafMeasure(m)


def probe_shape_measure(cnt: Pointer[Int, MutUntrackedOrigin], want_known: Bool) -> LeafMeasure:
    """Leaf (ctx 1) of indefinite_cross_and_intrinsic_keywords, loop 2: every Horizontal ComputeSize probe carries
    `known.height == 200` when `want_known` (auto child height) and no `known.height` otherwise. Counts the probes."""

    def m(a: MeasureArgs) {var cnt, var want_known} -> Sz:
        if a.ctx == 1 and a.run_mode == RunMode.ComputeSize and a.axis == RequestedAxis.Horizontal:
            if want_known:
                if not a.known.height.s or a.known.height.v != 200.0:
                    abort("expected known_dimensions.height == 200 on a Horizontal probe")
            elif a.known.height.s:
                abort("known_dimensions.height prefilled on a Horizontal probe")
            cnt[] = cnt[] + 1
        return measure_fixed_height(a)

    return LeafMeasure(m)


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


def measure_by_avail_width(a: MeasureArgs) -> Sz:
    """Leaf ctx 1: width follows the available width (min-content 30, definite clamped to 300, max-content 300)."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    var w: Float32 = 300.0
    if a.avail.width.is_min_content():
        w = 30.0
    elif a.avail.width.is_definite():
        w = min(a.avail.width.v, 300.0)
    return Sz(w, 20.0)


def measure_fixed_height(a: MeasureArgs) -> Sz:
    """Leaf ctx 1: height 20, width 60 under min-content width probes and 120 otherwise."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    var w: Float32 = 120.0
    if a.avail.width.is_min_content():
        w = 60.0
    return Sz(w, 20.0)


def test_fit_content_row_clamps_shrinkable_child_to_available_width() raises:
    var st = LayoutStore()
    st.begin_commit()
    var cs = LayoutStyle.rune_base(FlexDirection.Row)
    cs.set_flex_shrink(1)
    cs.set_min_width(px(0))
    var leaf = add_leaf(st, 3, cs^, measure=1)
    var row = add_node(st, 2, LayoutStyle.rune_base(FlexDirection.Row), kids(leaf))
    var col_s = fixed_style(120, 100)
    col_s.set_flex_direction(FlexDirection.Column)
    col_s.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var root = add_node(st, 1, col_s^, kids(row))
    st.set_leaf_measure(LeafMeasure(measure_by_avail_width))
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(row).w, 120)
    approx(st.box_layout(leaf).w, 120)


def test_intrinsic_cross_keywords_do_not_prefill_stretch_heights() raises:
    """Final-height part of upstream indefinite_cross_and_intrinsic_keywords_do_not_prefill_stretch (the probe-shape
    asserts are in test_intrinsic_cross_keywords_probe_shape)."""
    var child_hs = List[Len]()
    child_hs.append(Len.min_content())
    child_hs.append(Len.max_content())
    child_hs.append(Len.fit_content_px(80.0))
    child_hs.append(auto_())
    var exp_hs = List[Float32]()
    exp_hs.append(20.0)
    exp_hs.append(20.0)
    exp_hs.append(20.0)
    exp_hs.append(200.0)
    st_leaf_measure_check(child_hs, exp_hs)


def st_leaf_measure_check(child_hs: List[Len], exp_hs: List[Float32]) raises:
    for i in range(len(child_hs)):
        var st = LayoutStore()
        st.begin_commit()
        var ls = LayoutStyle.rune_base(FlexDirection.Row)
        ls.set_height(child_hs[i])
        ls.set_flex_grow(1)
        ls.set_flex_shrink(1)
        var leaf = add_leaf(st, 2, ls^, measure=1)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_height(px(200))
        var root = add_node(st, 1, rs^, kids(leaf))
        st.set_leaf_measure(LeafMeasure(measure_fixed_height))
        compute_layout(st, root, asz_max_content())
        approx(st.box_layout(leaf).h, exp_hs[i])


def test_indefinite_cross_keywords_probe_shape_and_counts() raises:
    """First loop of upstream indefinite_cross_and_intrinsic_keywords_do_not_prefill_stretch: an auto, min-content or
    max-content `Row` inside an auto-height `Column` gets an indefinite cross_parent; no Horizontal probe may prefill
    `known.height`, and at least one probe sees a definite `avail.height` (the `saw_indef` count)."""
    var mids = List[Len]()
    mids.append(auto_())
    mids.append(Len.min_content())
    mids.append(Len.max_content())
    for mid_h in mids:
        var st = LayoutStore()
        st.begin_commit()
        var ls = LayoutStyle.rune_base(FlexDirection.Row)
        ls.set_flex_grow(1)
        ls.set_flex_shrink(1)
        var leaf = add_leaf(st, 3, ls^, measure=2)
        var ms = LayoutStyle.rune_base(FlexDirection.Row)
        ms.set_height(mid_h)
        var mid = add_node(st, 2, ms^, kids(leaf))
        var outer = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Column), kids(mid))
        st.finish_flatten()
        var saw = new_counter()
        st.set_leaf_measure(indef_measure(saw))
        compute_layout(st, outer, asz_max_content())
        assert_true(saw[] >= 1, "expected a probe with indefinite cross_parent")
        saw.unsafe_free()


def test_intrinsic_cross_keywords_probe_shape() raises:
    """Probe-shape half of upstream indefinite_cross_and_intrinsic_keywords_do_not_prefill_stretch (second loop)."""
    var child_hs = List[Len]()
    child_hs.append(Len.min_content())
    child_hs.append(Len.max_content())
    child_hs.append(Len.fit_content_px(80.0))
    child_hs.append(auto_())
    for i in range(len(child_hs)):
        var st = LayoutStore()
        st.begin_commit()
        var ls = LayoutStyle.rune_base(FlexDirection.Row)
        ls.set_height(child_hs[i])
        ls.set_flex_grow(1)
        ls.set_flex_shrink(1)
        var leaf = add_leaf(st, 2, ls^, measure=1)
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_height(px(200))
        var root = add_node(st, 1, rs^, kids(leaf))
        var probes = new_counter()
        st.set_leaf_measure(probe_shape_measure(probes, i == 3))
        compute_layout(st, root, asz_max_content())
        assert_true(probes[] >= 1, "expected at least one Horizontal probe")
        probes.unsafe_free()


def fb_style(var s: LayoutStyle, fallback: Bool) -> LayoutStyle:
    """`mk` in upstream: `order = 1` forces the full solver instead of the fast path."""
    if fallback:
        s.set_order(1)
    return s^


def assert_same_box(a: BoxLayout, b: BoxLayout) raises:
    """Upstream `bit_eq` on the four box fields (values are compared exactly, not within a tolerance)."""
    assert_equal(a.x, b.x)
    assert_equal(a.y, b.y)
    assert_equal(a.w, b.w)
    assert_equal(a.h, b.h)


def build_fast_col(mut st: LayoutStore, fallback: Bool) raises -> List[SlotId]:
    st.begin_commit()
    var a = add_leaf(st, 2, fb_style(fixed_style(200, 20), fallback))
    var bs = fixed_style(50, 20)
    bs.set_min_width(pct(1.5))
    var b = add_leaf(st, 3, fb_style(bs^, fallback))
    var cs = fixed_style(80, 20)
    cs.set_max_width(pct(0.1))
    var c = add_leaf(st, 4, fb_style(cs^, fallback))
    var ds = LayoutStyle.rune_base(FlexDirection.Row)
    ds.set_height(px(2.0))
    ds.set_min_width(pct(2.0))
    var d = add_leaf(st, 5, fb_style(ds^, fallback))
    var col = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Column), kids(a, b, c, d))
    st.finish_flatten()
    var out = List[SlotId]()
    out.append(col)
    out.append(a)
    out.append(b)
    out.append(c)
    out.append(d)
    return out^


def test_fast_col_auto_width_ignores_percent_min_max_and_matches_compute_size() raises:
    var fast = LayoutStore()
    var f = build_fast_col(fast, False)
    var slow = LayoutStore()
    var s = build_fast_col(slow, True)
    compute_layout(fast, f[0], asz_max_content())
    compute_layout(slow, s[0], asz_max_content())
    assert_equal(fast.box_layout(f[1]).w, 200.0)
    assert_equal(fast.box_layout(f[2]).w, 50.0)
    assert_equal(fast.box_layout(f[3]).w, 80.0)
    assert_equal(fast.box_layout(f[4]).w, 200.0)
    assert_equal(fast.box_layout(f[0]).w, 200.0)
    assert_same_box(fast.box_layout(f[0]), slow.box_layout(s[0]))
    for i in range(1, 5):
        assert_same_box(fast.box_layout(f[i]), slow.box_layout(s[i]))
    assert_equal(fast.content_size(f[0]).width, slow.content_size(s[0]).width)
    assert_equal(fast.content_size(f[0]).height, slow.content_size(s[0]).height)
    assert_equal(fast.first_baseline(f[0]).s, slow.first_baseline(s[0]).s)

    # A shrink-wrapping parent probes `ComputeSize` and must see the same 200.0.
    var wrap = LayoutStore()
    wrap.begin_commit()
    var wa = add_leaf(wrap, 3, fixed_style(200, 20))
    var wbs = fixed_style(50, 20)
    wbs.set_min_width(pct(1.5))
    var wb = add_leaf(wrap, 4, wbs^)
    var wcol = add_node(wrap, 2, LayoutStyle.rune_base(FlexDirection.Column), kids(wa, wb))
    var wrs = LayoutStyle.rune_base(FlexDirection.Row)
    wrs.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var wroot = add_node(wrap, 1, wrs^, kids(wcol))
    layout_max(wrap, wroot)
    assert_equal(wrap.box_layout(wcol).w, 200.0)
    assert_equal(wrap.box_layout(wroot).w, 200.0)


def build_auto_main(
    mut st: LayoutStore, is_row: Bool, min_px: Float32, max_px: Float32, fallback: Bool
) raises -> List[SlotId]:
    """Negative `min_px` or `max_px` means unset."""
    st.begin_commit()
    var cs = fixed_style(100, 20)
    if not is_row:
        cs = fixed_style(20, 100)
    if min_px >= 0.0:
        if is_row:
            cs.set_min_width(px(min_px))
        else:
            cs.set_min_height(px(min_px))
    if max_px >= 0.0:
        if is_row:
            cs.set_max_width(px(max_px))
        else:
            cs.set_max_height(px(max_px))
    var child = add_leaf(st, 2, fb_style(cs^, fallback))
    var dir = FlexDirection.Row
    if not is_row:
        dir = FlexDirection.Column
    var rs = LayoutStyle.rune_base(dir)
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.Center))
    var root = add_node(st, 1, rs^, kids(child))
    st.finish_flatten()
    var out = List[SlotId]()
    out.append(root)
    out.append(child)
    return out^


def test_fast_path_auto_main_conflicting_min_max_matches_full_solver() raises:
    for ri in range(2):
        var is_row = ri == 0
        for ci in range(2):
            var min_px: Float32 = -1.0
            var max_px: Float32 = 50.0
            var exp_r: Float32 = 100.0
            var exp_c: Float32 = 50.0
            if ci == 1:
                min_px = 120.0
                max_px = -1.0
                exp_r = 120.0
                exp_c = 120.0
            for ai in range(2):
                var avail: ASz
                if ai == 0:
                    avail = ASz(AvailableSpace.definite(400.0), AvailableSpace.definite(400.0))
                else:
                    avail = asz_max_content()
                var fast = LayoutStore()
                var fi = build_auto_main(fast, is_row, min_px, max_px, False)
                var slow = LayoutStore()
                var si = build_auto_main(slow, is_row, min_px, max_px, True)
                compute_layout(fast, fi[0], avail)
                compute_layout(slow, si[0], avail)
                assert_same_box(fast.box_layout(fi[0]), slow.box_layout(si[0]))
                assert_same_box(fast.box_layout(fi[1]), slow.box_layout(si[1]))
                var rm = fast.box_layout(fi[0]).h
                var cm = fast.box_layout(fi[1]).h
                if is_row:
                    rm = fast.box_layout(fi[0]).w
                    cm = fast.box_layout(fi[1]).w
                assert_equal(rm, exp_r)
                assert_equal(cm, exp_c)


def build_safety(
    mut st: LayoutStore, is_row: Bool, safety: AlignmentSafety, auto_cross: Bool, fallback: Bool
) raises -> List[SlotId]:
    st.begin_commit()
    var sa = LayoutStyle.rune_base(FlexDirection.Row)
    if is_row:
        sa.set_width(px(40.0))
    else:
        sa.set_height(px(40.0))
    sa.set_align_self(AlignItems(AlignItemsKeyword.Stretch, safety))
    var a = add_leaf(st, 2, fb_style(sa^, fallback))
    var sb = fixed_style(40, 80)
    if not is_row:
        sb = fixed_style(80, 40)
    var b = add_leaf(st, 3, fb_style(sb^, fallback))
    var dir = FlexDirection.Row
    if not is_row:
        dir = FlexDirection.Column
    var rs = LayoutStyle.rune_base(dir)
    var cross: Len = px(80.0)
    if auto_cross:
        cross = auto_()
    if is_row:
        rs.set_size(px(200.0), cross)
    else:
        rs.set_size(cross, px(200.0))
    var root = add_node(st, 1, rs^, kids(a, b))
    st.finish_flatten()
    var out = List[SlotId]()
    out.append(root)
    out.append(a)
    out.append(b)
    return out^


def test_safety_modified_stretch_matches_between_fast_and_full_solver() raises:
    for ri in range(2):
        var is_row = ri == 0
        for si in range(2):
            var safety = AlignmentSafety.Safe
            if si == 1:
                safety = AlignmentSafety.Unsafe
            for ai in range(2):
                var fast = LayoutStore()
                var f = build_safety(fast, is_row, safety, ai == 1, False)
                var slow = LayoutStore()
                var s = build_safety(slow, is_row, safety, ai == 1, True)
                compute_layout(fast, f[0], asz_max_content())
                compute_layout(slow, s[0], asz_max_content())
                assert_same_box(fast.box_layout(f[0]), slow.box_layout(s[0]))
                assert_same_box(fast.box_layout(f[1]), slow.box_layout(s[1]))
                assert_same_box(fast.box_layout(f[2]), slow.box_layout(s[2]))
                var ac = fast.box_layout(f[1]).w
                if is_row:
                    ac = fast.box_layout(f[1]).h
                assert_equal(ac, 80.0)


def test_scroll_cull_defers_offscreen_rows_culled_count() raises:
    """Upstream scroll_cull_defers_offscreen_rows: culled count, row offset, and fewer than 20 measured leaves."""
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(100):
        var inner = add_leaf(st, UInt64(1000 + i), fixed_style(80, 10), UInt64(i + 1))
        st.set_measure_size(UInt64(i + 1), 80.0, 10.0)
        var row = add_node(st, UInt64(100 + i), fixed_style(200, 20), kids(inner))
        rows.append(row)
    var ls = fixed_style(200, 100)
    ls.set_flex_direction(FlexDirection.Column)
    ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    var list = add_node(st, 1, ls^, rows.copy())
    st.finish_flatten()
    var pinned = List[UInt32]()
    pinned.append(UInt32(99))
    var targets = List[ScrollCullTarget]()
    targets.append(ScrollCullTarget(list, list, 0.0, 0.5, False, pinned^))
    st.set_scroll_cull_targets(targets^)
    var measured = new_counter()
    st.set_leaf_observer(count_observer(measured, 0, True))
    compute_layout(st, list, asz_max_content())
    assert_true(st.scroll_cull_targets[0].has_result)
    var culled = st.scroll_cull_targets[0].result.culled_count
    assert_true(culled >= 80, String("expected >=80 culled, got ", culled))
    assert_true(measured[] < 20, String("expected <20 measured, got ", measured[]))
    measured.unsafe_free()
    approx(st.box_layout(rows[50]).y, 1000.0)


def baseline_leaf(c: LeafCall) -> Optional[LayoutOutput]:
    """Upstream outer closure: ctx 1 is 40x30 with first baseline 24, ctx 2 is 40x20 with baseline 10."""
    if c.has_ctx and c.ctx == 1:
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 30.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(24.0))
    if c.has_ctx and c.ctx == 2:
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 20.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(10.0))
    return None


def test_flex_baseline_alignment_and_contain_suppression() raises:
    var st = LayoutStore()
    st.begin_commit()
    # Upstream `sync_node(key, idx, style, Some(ctx))`: the leaf closure sees `ctx` = idx, so idx is set to 1 and 2.
    var ma = st.begin_children()
    var a = st.sync_node(UInt64(2), UInt32(1), fixed_style(40, 30), True, UInt64(1), False, ma, False).slot
    var mb = st.begin_children()
    var b = st.sync_node(UInt64(3), UInt32(2), fixed_style(40, 20), True, UInt64(2), False, mb, False).slot
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_align_items(AlignItems.new(AlignItemsKeyword.Baseline))
    var root = add_node(st, 1, rs^, kids(a, b))
    st.finish_flatten()
    st.set_leaf_layout(LeafLayout(baseline_leaf))
    compute_layout(st, root, asz_max_content())
    # `b` shifts down by 24 - 10 = 14 so both baselines sit at y = 24.
    approx(st.box_layout(a).y, 0.0)
    approx(st.box_layout(b).y, 14.0)
    approx(st.box_layout(root).h, 34.0)
    approx(st.first_baseline(root).v, 24.0)

    # Contain::LAYOUT suppresses the reported baseline.
    var rs2 = st.style(root)
    rs2.set_contain(Contain.LAYOUT)
    st.set_style_and_mark_ancestors(root, rs2^)
    compute_layout(st, root, asz_max_content())
    assert_false(st.first_baseline(root).s)
    st.clear_leaf_layout()


def add_ctx_node(
    mut st: LayoutStore, key: UInt64, idx: UInt32, var style: LayoutStyle, has_ctx: Bool, kids: List[SlotId]
) -> SlotId:
    """Upstream `sync_node(key, idx, style, Some(idx) or None, ..)`: the leaf closure sees `ctx` = `idx`."""
    var m = st.begin_children()
    for k in kids:
        st.push_child(k)
    return st.sync_node(key, idx, style^, has_ctx, UInt64(idx), False, m, False).slot


def assert_zero_box(b: BoxLayout) raises:
    assert_equal(b.x, 0.0)
    assert_equal(b.y, 0.0)
    assert_equal(b.w, 0.0)
    assert_equal(b.h, 0.0)


def fast_row_leaf(c: LeafCall) -> Optional[LayoutOutput]:
    """Upstream outer closure of fast_row_and_col (the baseline-leaf part of that test): ctx 5 is 60x30 with baseline 17."""
    if c.has_ctx and c.ctx == 5:
        return LayoutOutput.from_sizes_and_baselines(Sz(60.0, 30.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(17.0))
    return None


def safe_baseline_leaf(c: LeafCall) -> Optional[LayoutOutput]:
    """Upstream outer closure, first part: ctx 1 is 40x30 (baseline 24), ctx 2 and 3 are 40x20 (baseline 10)."""
    if c.has_ctx and c.ctx == 1:
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 30.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(24.0))
    if c.has_ctx and (c.ctx == 2 or c.ctx == 3):
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 20.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(10.0))
    return None


def safe_baseline_wrap_leaf(c: LeafCall) -> Optional[LayoutOutput]:
    """Upstream outer closure, WrapReverse part: ctx 1 and 3 are 40x10 (baseline 30), ctx 2 is 40x20 (baseline 25)."""
    if c.has_ctx and (c.ctx == 1 or c.ctx == 3):
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 10.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(30.0))
    if c.has_ctx and c.ctx == 2:
        return LayoutOutput.from_sizes_and_baselines(Sz(40.0, 20.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(25.0))
    return None


def build_fast_row(mut st: LayoutStore, is_row: Bool, auto_cross: Bool, fallback: Bool) raises -> List[SlotId]:
    """Returns [root, hidden, hidden_gc, divider, box_child, inner_leaf, abs_static, abs_anch, base_leaf]."""
    st.begin_commit()
    # dom_k = 0: leading Display::None container with a nested grandchild.
    var hgm = st.begin_children()
    var hidden_gc = st.sync_node(21, 21, fixed_style(50, 50), False, UInt64(0), False, hgm, False).slot
    var hm = st.begin_children()
    st.push_child(hidden_gc)
    var hs = fixed_style(999, 999)
    hs.set_margin_x(99)
    hs.set_hidden(True)
    var hidden = st.sync_node(2, 2, hs^, False, UInt64(0), False, hm, False).slot

    # dom_k = 1: unmeasured empty stretched divider.
    var dm = st.begin_children()
    var ds = LayoutStyle.rune_base(FlexDirection.Row)
    ds.set_padding_all(1)
    if is_row:
        ds.set_width(px(2))
        ds.set_margin_y(4)
    else:
        ds.set_height(px(2))
        ds.set_margin_x(4)
    var divider = st.sync_node(3, 3, fb_style(ds^, fallback), False, UInt64(0), False, dm, False).slot

    # dom_k = 2: 1px-bordered, margined, fixed-size static container with a measured leaf and two absolute children.
    var inner_leaf = add_ctx_node(st, 10, 10, fixed_style(20, 10), True, List[SlotId]())
    var abs_static_s = fixed_style(12, 8)
    abs_static_s.set_position_absolute()
    var abs_static = add_ctx_node(st, 11, 11, abs_static_s^, False, List[SlotId]())
    var abs_anch_s = fixed_style(10, 10)
    abs_anch_s.set_absolute_inset(LenRect(auto_(), px(5), auto_(), px(7)))
    var abs_anch = add_ctx_node(st, 12, 12, abs_anch_s^, False, List[SlotId]())
    var bs = fixed_style(80, 40)
    bs.set_position(Position.Static)
    bs.set_border(1, 1, 1, 1)
    bs.set_padding_all(4)
    bs.set_margin(LenRect(px(3), px(5), px(2), px(6)))
    if is_row:
        bs.set_flex_basis(px(80))
    else:
        bs.set_flex_basis(px(40))
    var bm = st.begin_children()
    st.push_child(inner_leaf)
    st.push_child(abs_static)
    st.push_child(abs_anch)
    var box_child = st.sync_node(4, 4, fb_style(bs^, fallback), False, UInt64(0), False, bm, False).slot

    # dom_k = 3: scrollable leaf with `safe baseline` alignment.
    var bls = fixed_style(60, 30)
    bls.set_align_self(AlignItems.safe(AlignItemsKeyword.Baseline))
    bls.set_overflow(Overflow.Visible, Overflow.Scroll)
    bls.set_scrollbar_width(12)
    var blm = st.begin_children()
    var base_leaf = st.sync_node(5, 5, fb_style(bls^, fallback), True, UInt64(5), False, blm, False).slot

    var rm = st.begin_children()
    st.push_child(hidden)
    st.push_child(divider)
    st.push_child(box_child)
    st.push_child(base_leaf)
    var dir = FlexDirection.Row
    if not is_row:
        dir = FlexDirection.Column
    var rs = LayoutStyle.rune_base(dir)
    rs.set_padding_all(6)
    rs.set_border(2, 2, 2, 2)
    rs.set_gap(8, 10)
    rs.set_overflow(Overflow.Scroll, Overflow.Scroll)
    rs.set_scrollbar_width(12)
    rs.set_justify_content(AlignContent.new(AlignContentKeyword.SpaceBetween))
    if is_row and not auto_cross:
        rs.set_size(px(320), px(120))
    elif is_row:
        rs.set_width(px(320))
    elif not auto_cross:
        rs.set_size(px(200), px(240))
    else:
        rs.set_height(px(240))
    var root = st.sync_node(1, 0, rs^, False, UInt64(0), False, rm, False).slot
    st.finish_flatten()
    var out = List[SlotId]()
    out.append(root)
    out.append(hidden)
    out.append(hidden_gc)
    out.append(divider)
    out.append(box_child)
    out.append(inner_leaf)
    out.append(abs_static)
    out.append(abs_anch)
    out.append(base_leaf)
    return out^


def test_fast_row_and_col_handle_stretched_bordered_hidden_scrollbar_and_non_leaf_children() raises:
    for di in range(2):
        var is_row = di == 0
        for ai in range(2):
            var auto_cross = ai == 1
            var fast = LayoutStore()
            var f = build_fast_row(fast, is_row, auto_cross, False)
            var slow = LayoutStore()
            var s = build_fast_row(slow, is_row, auto_cross, True)
            fast.set_leaf_layout(LeafLayout(fast_row_leaf))
            slow.set_leaf_layout(LeafLayout(fast_row_leaf))
            var fast_inner = new_counter()
            fast.set_leaf_observer(count_observer(fast_inner, 10, False))
            compute_layout(fast, f[0], asz_max_content())
            compute_layout(slow, s[0], asz_max_content())
            assert_true(fast_inner[] >= 1)
            assert_zero_box(fast.box_layout(f[1]))
            assert_zero_box(fast.box_layout(f[2]))
            assert_false(fast.has_cached_layout(f[2]))
            for i in range(9):
                assert_same_box(fast.box_layout(f[i]), slow.box_layout(s[i]))
            assert_equal(fast.content_size(f[0]).width, slow.content_size(s[0]).width)
            assert_equal(fast.content_size(f[0]).height, slow.content_size(s[0]).height)
            assert_equal(fast.first_baseline(f[0]).s, slow.first_baseline(s[0]).s)
            var want: Float32 = 10.0
            if is_row:
                want = 25.0
            assert_equal(fast.first_baseline(f[0]).v, want)

            # Warm-cache re-layout after clearing only `root`: the child container hits the cache, so no ctx-10 call.
            fast_inner[] = 0
            fast.clear_slot_cache(f[0])
            compute_layout(fast, f[0], asz_max_content())
            assert_equal(fast_inner[], 0)
            fast_inner.unsafe_free()
            assert_equal(fast.last_computed_nodes(), 1)
            for i in range(9):
                assert_same_box(fast.box_layout(f[i]), slow.box_layout(s[i]))

    # Two `safe baseline` siblings must bail out of `fast_row` and align baselines identically.
    var st = LayoutStore()
    st.begin_commit()
    var s0 = fixed_style(40, 30)
    s0.set_align_self(AlignItems.safe(AlignItemsKeyword.Baseline))
    var a = add_ctx_node(st, 2, 1, s0^, True, List[SlotId]())
    var s1 = fixed_style(40, 20)
    s1.set_align_self(AlignItems.safe(AlignItemsKeyword.Baseline))
    var b = add_ctx_node(st, 3, 2, s1^, True, List[SlotId]())
    var root = add_ctx_node(st, 1, 0, LayoutStyle.rune_base(FlexDirection.Row), False, kids(a, b))
    st.finish_flatten()
    st.set_leaf_layout(LeafLayout(safe_baseline_leaf))
    compute_layout(st, root, asz_max_content())
    assert_equal(st.box_layout(a).y, 0.0)
    assert_equal(st.box_layout(b).y, 14.0)
    assert_equal(st.first_baseline(root).v, 24.0)


def test_safe_baseline_overflow_clamps_to_start_edge() raises:
    var safe_b = AlignItems.safe(AlignItemsKeyword.Baseline)
    var unsafe_b = AlignItems(AlignItemsKeyword.Baseline, AlignmentSafety.Unsafe)
    var plain_b = AlignItems.new(AlignItemsKeyword.Baseline)
    # Constrained 30px line: 20px child shifted down 14px would reach 34px -> safe falls back to 0.
    for ri in range(2):
        var dir = FlexDirection.Row
        if ri == 1:
            dir = FlexDirection.RowReverse
        var st = LayoutStore()
        st.begin_commit()
        var sa = fixed_style(40, 30)
        sa.set_align_self(safe_b)
        var a = add_ctx_node(st, 2, 1, sa^, True, List[SlotId]())
        var sb = fixed_style(40, 20)
        sb.set_align_self(safe_b)
        var b = add_ctx_node(st, 3, 2, sb^, True, List[SlotId]())
        var sc = fixed_style(40, 20)
        sc.set_align_self(unsafe_b)
        var c = add_ctx_node(st, 4, 3, sc^, True, List[SlotId]())
        var rs = LayoutStyle.rune_base(dir)
        rs.set_height(px(30))
        var root = add_ctx_node(st, 1, 0, rs^, False, kids(a, b, c))
        st.finish_flatten()
        st.set_leaf_layout(LeafLayout(safe_baseline_leaf))
        compute_layout(st, root, asz_max_content())
        assert_equal(st.box_layout(a).y, 0.0)
        assert_equal(st.box_layout(b).y, 0.0)
        assert_equal(st.box_layout(c).y, 14.0)

    # WrapReverse negative baseline shift overflows start edge -> safe falls back to 0.
    var st = LayoutStore()
    st.begin_commit()
    var sa = fixed_style(40, 10)
    sa.set_align_self(safe_b)
    var a = add_ctx_node(st, 2, 1, sa^, True, List[SlotId]())
    var sb = fixed_style(40, 20)
    sb.set_align_self(safe_b)
    var b = add_ctx_node(st, 3, 2, sb^, True, List[SlotId]())
    var sc = fixed_style(40, 10)
    sc.set_align_self(plain_b)
    var c = add_ctx_node(st, 4, 3, sc^, True, List[SlotId]())
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_flex_wrap(FlexWrap.WrapReverse)
    var root = add_ctx_node(st, 1, 0, rs^, False, kids(a, b, c))
    st.finish_flatten()
    st.set_leaf_layout(LeafLayout(safe_baseline_wrap_leaf))
    compute_layout(st, root, asz_max_content())
    assert_equal(st.box_layout(a).y, 0.0)
    assert_equal(st.box_layout(b).y, 0.0)
    assert_equal(st.box_layout(c).y, -5.0)

    # Column LTR and RTL (reversed cross start) with overflowing and fitting `safe baseline` items.
    for ti in range(2):
        var rtl = ti == 1
        var exp_wide_x: Float32 = 0.0
        var exp_narrow_x: Float32 = 0.0
        if rtl:
            exp_wide_x = -10.0
            exp_narrow_x = 10.0
        var st2 = LayoutStore()
        st2.begin_commit()
        var ws = fixed_style(40, 20)
        ws.set_align_self(safe_b)
        var wide = add_ctx_node(st2, 2, 1, ws^, False, List[SlotId]())
        var ns = fixed_style(20, 20)
        ns.set_align_self(safe_b)
        var narrow = add_ctx_node(st2, 3, 2, ns^, False, List[SlotId]())
        var cs = LayoutStyle.rune_base(FlexDirection.Column)
        cs.set_width(px(30))
        if rtl:
            cs.set_direction(Direction.Rtl)
        var croot = add_ctx_node(st2, 1, 0, cs^, False, kids(wide, narrow))
        st2.finish_flatten()
        compute_layout(st2, croot, asz_max_content())
        assert_equal(st2.box_layout(wide).x, exp_wide_x)
        assert_equal(st2.box_layout(narrow).x, exp_narrow_x)


def a_style_no_shrink(mut st: LayoutStore, id: SlotId):
    var s = st.style(id).copy()
    s.set_flex_shrink(0)
    st.set_style_and_mark_ancestors(id, s^)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
