# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/solver_aspect_hardening.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aspect-ratio transfer for out-of-flow (absolutely positioned) children, with inset stretch.

Step 60.6 (upstream solver_aspect_hardening.rs, 6 tests). Ported: all 6 functions, with these parts left out:
`non_finite_constraints_...` skips the NaN first-baseline override (the leaf measure returns a size only), and
`box_layout_insets_saturate_...` ports the `BoxLayout::from_layout` inset rule as per-side `finite_inset_side`.
The direct `compute_leaf_layout` parts are ported as `compute_leaf(store, slot, LayoutInput)` on a store leaf.
The auto-width probe counter is a `LeafObserver` that counts calls of one context (upstream `AtomicUsize`); every leaf
measure is `Size::ZERO` (sizes come from the styles), as upstream, except the NaN measures of the non-finite test.
"""
from std.memory import ArcPointer
from std.math import inf, isfinite, nan
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.types import (
    BoxLayout, FlexDirection, BoxSizing, Display, Position, Overflow, TextAlign, Direction, CollapsibleMarginSet,
    LayoutInput, RunMode, SizingMode, RequestedAxis,
)
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafObserver, LeafMeasure, MeasureArgs
from rune_layout.solver import compute_layout, compute_leaf
from rune_layout.geom import Opt, Sz, asz_max_content, AvailableSpace, ASz, OSz, BSz, Line
from rune_layout.length import LenRect
from rune_layout.testkit import approx, px, auto_, add_node, add_leaf, kids, layout_max, layout_def
from rune_layout.store.slot import finite_inset_side


def _oof_root_style() -> LayoutStyle:
    var root_s = LayoutStyle.rune_base(FlexDirection.Row)
    root_s.set_display(Display.FlowRoot)
    root_s.set_position(Position.Relative)
    root_s.set_size(px(400), px(400))
    return root_s^


def test_oof_inset_stretched_aspect_ratio_transfers_post_clamp_and_respects_content_box() raises:
    var st = LayoutStore()
    st.begin_commit()

    # 1. Border-box: inset-stretched 360px clamped to max_width 200 before transfer -> 200x100.
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_absolute_inset(LenRect(px(20), px(20), px(10), auto_()))
    s1.set_max_width(px(200))
    s1.set_max_height(px(500))
    s1.set_aspect_ratio(Opt.of(2.0))
    var c1 = add_leaf(st, 2, s1^)

    # 2. Border-box: inset-stretched 20px floored by horizontal padding 80 before transfer -> 80x40.
    var s2 = LayoutStyle.rune_base(FlexDirection.Row)
    s2.set_absolute_inset(LenRect(px(190), px(190), px(10), auto_()))
    s2.set_pad_left(40)
    s2.set_pad_right(40)
    s2.set_pad_top(5)
    s2.set_pad_bottom(5)
    s2.set_aspect_ratio(Opt.of(2.0))
    var c2 = add_leaf(st, 3, s2^)

    # 3. Content-box: horizontal inset-stretch 360px, max_width 200 (outer 240), pb=(40, 14) -> 240x114.
    var s3 = LayoutStyle.rune_base(FlexDirection.Row)
    s3.set_box_sizing(BoxSizing.ContentBox)
    s3.set_absolute_inset(LenRect(px(20), px(20), px(15), auto_()))
    s3.set_pad_left(15)
    s3.set_pad_right(15)
    s3.set_pad_top(4)
    s3.set_pad_bottom(4)
    s3.set_border(3, 5, 3, 5)
    s3.set_max_width(px(200))
    s3.set_max_height(px(500))
    s3.set_aspect_ratio(Opt.of(2.0))
    var c3 = add_leaf(st, 4, s3^)

    # 4. Content-box: vertical inset-stretch 360px, max_height 100 (outer 140), pb=(20, 40) -> 220x140.
    var s4 = LayoutStyle.rune_base(FlexDirection.Row)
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

    var root = add_node(st, 1, _oof_root_style(), kids(c1, c2, c3, c4))
    layout_max(st, root)

    var b1 = st.box_layout(c1)
    approx(b1.w, 200)
    approx(b1.h, 100)
    approx(b1.x, 20)
    approx(b1.y, 10)

    var b2 = st.box_layout(c2)
    approx(b2.w, 80)
    approx(b2.h, 40)

    var b3 = st.box_layout(c3)
    approx(b3.w, 240)
    approx(b3.h, 114)

    var b4 = st.box_layout(c4)
    approx(b4.w, 220)
    approx(b4.h, 140)


def _apply_asymmetric_pb(mut s: LayoutStyle):
    """Upstream `apply_asymmetric_pb`: horizontal pb = 15 + 15 + 5 + 5 = 40; vertical pb = 4 + 4 + 3 + 3 = 14."""
    s.set_pad_left(15)
    s.set_pad_right(15)
    s.set_pad_top(4)
    s.set_pad_bottom(4)
    s.set_border(3, 5, 3, 5)


def test_stretched_block_and_grid_containers_transfer_aspect_ratio_in_border_and_content_box() raises:
    """Upstream `stretched_block_and_grid_containers_...`, store part only (the direct `compute_leaf_layout`
    part at the end is left out: the Mojo port has no public leaf entry point)."""
    var st = LayoutStore()
    st.begin_commit()

    var l1 = add_leaf(st, 10, LayoutStyle())
    var blk_bb_s = LayoutStyle()
    blk_bb_s.set_display(Display.Block)
    blk_bb_s.set_box_sizing(BoxSizing.BorderBox)
    blk_bb_s.set_aspect_ratio(Opt.of(2.0))
    _apply_asymmetric_pb(blk_bb_s)
    var blk_bb = add_node(st, 2, blk_bb_s^, kids(l1))

    var l2 = add_leaf(st, 11, LayoutStyle())
    var blk_cb_s = LayoutStyle()
    blk_cb_s.set_display(Display.Block)
    blk_cb_s.set_box_sizing(BoxSizing.ContentBox)
    blk_cb_s.set_aspect_ratio(Opt.of(2.0))
    _apply_asymmetric_pb(blk_cb_s)
    var blk_cb = add_node(st, 3, blk_cb_s^, kids(l2))

    var l3 = add_leaf(st, 12, LayoutStyle())
    var grid_bb_s = LayoutStyle()
    grid_bb_s.set_equal_columns(1)
    grid_bb_s.set_box_sizing(BoxSizing.BorderBox)
    grid_bb_s.set_aspect_ratio(Opt.of(2.0))
    _apply_asymmetric_pb(grid_bb_s)
    var grid_bb = add_node(st, 4, grid_bb_s^, kids(l3))

    var l4 = add_leaf(st, 13, LayoutStyle())
    var grid_cb_s = LayoutStyle()
    grid_cb_s.set_equal_columns(1)
    grid_cb_s.set_box_sizing(BoxSizing.ContentBox)
    grid_cb_s.set_aspect_ratio(Opt.of(2.0))
    _apply_asymmetric_pb(grid_cb_s)
    var grid_cb = add_node(st, 5, grid_cb_s^, kids(l4))

    var root_s = LayoutStyle()
    root_s.set_display(Display.FlowRoot)
    root_s.set_width(px(240))
    var root = add_node(st, 1, root_s^, kids(blk_bb, blk_cb, grid_bb, grid_cb))
    layout_max(st, root)

    # Border-box: 240 / 2 = 120.
    approx(st.box_layout(blk_bb).w, 240)
    approx(st.box_layout(blk_bb).h, 120)
    approx(st.box_layout(grid_bb).w, 240)
    approx(st.box_layout(grid_bb).h, 120)

    # Content-box: content width = 240 - 40 = 200 -> content height = 100 -> outer height = 114.
    approx(st.box_layout(blk_cb).w, 240)
    approx(st.box_layout(blk_cb).h, 114)
    approx(st.box_layout(grid_cb).w, 240)
    approx(st.box_layout(grid_cb).h, 114)

    # Direct leaf part: leaf under InherentSize transfers `known_dimensions` (not stale `style.width`) in
    # content-box space.
    var leaf_s = LayoutStyle()
    leaf_s.set_box_sizing(BoxSizing.ContentBox)
    leaf_s.set_width(px(80))
    leaf_s.set_aspect_ratio(Opt.of(2.0))
    _apply_asymmetric_pb(leaf_s)
    var leaf_st = LayoutStore()
    leaf_st.begin_commit()
    var leaf = add_leaf(leaf_st, 2, leaf_s.copy())
    var out = compute_leaf(
        leaf_st,
        leaf,
        LayoutInput(
            OSz(Opt.of(240.0), Opt.none()),
            BSz(True, False),
            OSz(Opt.of(240.0), Opt.none()),
            asz_max_content(),
            SizingMode.InherentSize,
            RequestedAxis.Both,
            RunMode.PerformLayout,
            Line[Bool](False, False),
        ),
    )
    approx(out.size.width, 240)
    approx(out.size.height, 114)

    # When known width is smaller than horizontal padding+border, content-box basis clamps to 0.
    var small = compute_leaf(
        leaf_st,
        leaf,
        LayoutInput(
            OSz(Opt.of(20.0), Opt.none()),
            BSz(True, False),
            OSz(Opt.of(20.0), Opt.none()),
            asz_max_content(),
            SizingMode.InherentSize,
            RequestedAxis.Both,
            RunMode.PerformLayout,
            Line[Bool](False, False),
        ),
    )
    approx(small.size.width, 40)
    approx(small.size.height, 14)


def test_oof_aspect_transfer_floors_min_max_by_padding_border_before_transfer() raises:
    var st = LayoutStore()
    st.begin_commit()

    # 1. Border-box: max-width (40) < horizontal padding (80) floors to 80 before transferring
    #    max-height through ratio 2 -> 80x40 (not 80x20).
    var s_w = LayoutStyle.rune_base(FlexDirection.Row)
    s_w.set_box_sizing(BoxSizing.BorderBox)
    s_w.set_absolute_inset(LenRect(px(20), px(20), px(10), auto_()))
    s_w.set_pad_left(40)
    s_w.set_pad_right(40)
    s_w.set_max_width(px(40))
    s_w.set_aspect_ratio(Opt.of(2.0))
    var c_w = add_leaf(st, 2, s_w^)

    # 2. Symmetric border-box height case: max-height (40) < vertical padding (80) floors to 80
    #    before transferring max-width through ratio 2 -> 160x80 (not 80x80).
    var s_h = LayoutStyle.rune_base(FlexDirection.Row)
    s_h.set_box_sizing(BoxSizing.BorderBox)
    s_h.set_absolute_inset(LenRect(px(10), auto_(), px(20), px(20)))
    s_h.set_pad_top(40)
    s_h.set_pad_bottom(40)
    s_h.set_max_height(px(40))
    s_h.set_aspect_ratio(Opt.of(2.0))
    var c_h = add_leaf(st, 3, s_h^)

    # 3. Border-box min/max both below combined padding + border (60 + 20 = 80) -> 80x40.
    var s_min = LayoutStyle.rune_base(FlexDirection.Row)
    s_min.set_box_sizing(BoxSizing.BorderBox)
    s_min.set_absolute_inset(LenRect(px(190), px(190), px(10), auto_()))
    s_min.set_pad_left(30)
    s_min.set_pad_right(30)
    s_min.set_border(0, 10, 0, 10)
    s_min.set_min_width(px(10))
    s_min.set_max_width(px(40))
    s_min.set_aspect_ratio(Opt.of(2.0))
    var c_min = add_leaf(st, 4, s_min^)

    # 4. Content-box: max-width (40) stays in content space (no border-box pb floor applied before
    #    transfer), giving content 40x20 + pb (80, 14) = 120x34.
    var s_cb = LayoutStyle.rune_base(FlexDirection.Row)
    s_cb.set_box_sizing(BoxSizing.ContentBox)
    s_cb.set_absolute_inset(LenRect(px(20), px(20), px(10), auto_()))
    s_cb.set_pad_left(40)
    s_cb.set_pad_right(40)
    s_cb.set_pad_top(7)
    s_cb.set_pad_bottom(7)
    s_cb.set_max_width(px(40))
    s_cb.set_aspect_ratio(Opt.of(2.0))
    var c_cb = add_leaf(st, 5, s_cb^)

    # 5. Content-box: negative max-width floors to 0 in content space -> pb (80, 14).
    var s_cb_neg = LayoutStyle.rune_base(FlexDirection.Row)
    s_cb_neg.set_box_sizing(BoxSizing.ContentBox)
    s_cb_neg.set_absolute_inset(LenRect(px(20), px(20), px(10), auto_()))
    s_cb_neg.set_pad_left(40)
    s_cb_neg.set_pad_right(40)
    s_cb_neg.set_pad_top(7)
    s_cb_neg.set_pad_bottom(7)
    s_cb_neg.set_max_width(px(-10))
    s_cb_neg.set_aspect_ratio(Opt.of(2.0))
    var c_cb_neg = add_leaf(st, 6, s_cb_neg^)

    var root = add_node(st, 1, _oof_root_style(), kids(c_w, c_h, c_min, c_cb, c_cb_neg))
    layout_max(st, root)

    var bw = st.box_layout(c_w)
    approx(bw.w, 80)
    approx(bw.h, 40)

    var bh = st.box_layout(c_h)
    approx(bh.w, 160)
    approx(bh.h, 80)

    var bmin = st.box_layout(c_min)
    approx(bmin.w, 80)
    approx(bmin.h, 40)

    var bcb = st.box_layout(c_cb)
    approx(bcb.w, 120)
    approx(bcb.h, 34)

    var bcb_neg = st.box_layout(c_cb_neg)
    approx(bcb_neg.w, 80)
    approx(bcb_neg.h, 14)


def _assert_box_finite(b: BoxLayout) raises:
    assert_true(
        isfinite(b.x) and isfinite(b.y) and isfinite(b.w) and isfinite(b.h)
        and isfinite(b.inset_l) and isfinite(b.inset_t) and isfinite(b.inset_r) and isfinite(b.inset_b),
        "expected finite BoxLayout",
    )


def _assert_inset(b: BoxLayout, l: Float32, t: Float32, r: Float32, bo: Float32) raises:
    assert_equal(b.inset_l, l)
    assert_equal(b.inset_t, t)
    assert_equal(b.inset_r, r)
    assert_equal(b.inset_b, bo)


def test_box_layout_insets_saturate_end_to_end_and_nan_root() raises:
    """Upstream `box_layout_insets_saturate_overflow_and_sanitize_non_finite_root_edges`.

    The `BoxLayout::from_layout` part maps to `finite_inset_side` per side (padding + border, sanitized, saturating).
    """
    var mx = Float32(3.4028234663852886e38)  # f32::MAX
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()

    # Two finite f32::MAX edges saturate to f32::MAX rather than overflowing to Inf.
    assert_equal(finite_inset_side(mx, mx), mx)

    # Non-finite and negative edges sanitize to 0.0 per side before summing.
    assert_equal(finite_inset_side(nan_v, 2.0), Float32(2.0))  # left: NaN padding, border 2
    assert_equal(finite_inset_side(-inf_v, inf_v), Float32(0.0))  # right: -Inf padding, Inf border
    assert_equal(finite_inset_side(inf_v, nan_v), Float32(0.0))  # top: Inf padding, NaN border
    assert_equal(finite_inset_side(-5.0, 3.0), Float32(3.0))  # bottom: negative padding, border 3

    # f32::MAX padding and border on root, block child and absolute child stay finite and saturate.
    var st_max = LayoutStore()
    st_max.begin_commit()
    var blk_s = LayoutStyle()
    blk_s.set_display(Display.Block)
    blk_s.set_padding_all(mx)
    blk_s.set_border(mx, mx, mx, mx)
    var blk = add_leaf(st_max, 2, blk_s^)

    var oof_s = LayoutStyle()
    oof_s.set_position_absolute()
    oof_s.set_padding_all(mx)
    oof_s.set_border(mx, mx, mx, mx)
    var oof = add_leaf(st_max, 3, oof_s^)

    var root_max_s = LayoutStyle()
    root_max_s.set_display(Display.FlowRoot)
    root_max_s.set_position(Position.Relative)
    root_max_s.set_padding_all(mx)
    root_max_s.set_border(mx, mx, mx, mx)
    var root_max = add_node(st_max, 1, root_max_s^, kids(blk, oof))
    layout_max(st_max, root_max)

    for slot in [root_max, blk, oof]:
        var b = st_max.box_layout(slot)
        _assert_box_finite(b)
        _assert_inset(b, mx, mx, mx, mx)

    # NaN padding and border on a root leaf give finite insets under definite and max-content sizes.
    for mode in range(2):
        var st_nan = LayoutStore()
        st_nan.begin_commit()
        var root_s = LayoutStyle()
        root_s.set_padding_all(nan_v)
        root_s.set_border(nan_v, inf_v, -inf_v, 2.0)
        var root = add_leaf(st_nan, 1, root_s^)
        if mode == 0:
            layout_def(st_nan, root, 200, 120)
        else:
            layout_max(st_nan, root)
        var rb = st_nan.box_layout(root)
        _assert_box_finite(rb)
        _assert_inset(rb, 2.0, 0.0, 0.0, 0.0)

        var st_all = LayoutStore()
        st_all.begin_commit()
        var root_all_s = LayoutStyle()
        root_all_s.set_padding_all(nan_v)
        root_all_s.set_border(nan_v, nan_v, nan_v, nan_v)
        var root_all = add_leaf(st_all, 1, root_all_s^)
        if mode == 0:
            layout_def(st_all, root_all, 200, 120)
        else:
            layout_max(st_all, root_all)
        var rb_all = st_all.box_layout(root_all)
        _assert_box_finite(rb_all)
        _assert_inset(rb_all, 0.0, 0.0, 0.0, 0.0)


def _zero_measure(a: MeasureArgs) -> Sz:
    """Upstream `|_, _| Size::ZERO` for every measured leaf (sizes come from the styles)."""
    return Sz(0.0, 0.0)


struct CallCount(Movable):
    """Counts the leaf closure calls of one context (upstream `probe_calls`)."""

    var n: Int

    def __init__(out self):
        self.n = 0


def _count_ctx_calls(mut st: LayoutStore, ctx: UInt64) -> ArcPointer[CallCount]:
    var p = ArcPointer(CallCount())

    def obs(c: LeafCall) {var p, var ctx} -> Bool:
        if c.has_ctx and c.ctx == ctx:
            p[].n += 1
        return True

    st.set_leaf_observer(LeafObserver(obs))
    return p^


def test_auto_width_block_centers_early_narrow_children_and_translates_nested_oof() raises:
    var st = LayoutStore()
    st.begin_commit()

    # Nested static-positioned OOF inside an early narrow static block, plus a probe leaf and wide overflow leaf.
    var oof_s = LayoutStyle()
    oof_s.set_position_absolute()
    oof_s.set_size(px(20), px(10))
    var nested_oof = add_leaf(st, 10, oof_s^)

    var probe_s = LayoutStyle()
    probe_s.set_size(px(40), px(10))
    var probe = add_leaf(st, 11, probe_s^, measure=11)

    var ov_s = LayoutStyle()
    ov_s.set_display(Display.Block)
    ov_s.set_size(px(250), px(10))
    var ov_leaf = add_leaf(st, 12, ov_s^)

    var narrow_s = LayoutStyle()
    narrow_s.set_display(Display.Block)
    narrow_s.set_size(px(80), px(30))
    narrow_s.set_margin(LenRect(auto_(), auto_(), px(0), px(0)))
    var narrow = add_node(st, 2, narrow_s^, kids(nested_oof, probe, ov_leaf))

    var right_s = LayoutStyle()
    right_s.set_display(Display.Block)
    right_s.set_size(px(60), px(20))
    right_s.set_margin(LenRect(auto_(), px(10), px(0), px(0)))
    var right_child = add_leaf(st, 3, right_s^)

    var wide_s = LayoutStyle()
    wide_s.set_display(Display.Block)
    wide_s.set_size(px(300), px(20))
    var wide = add_leaf(st, 4, wide_s^)

    var root_s = LayoutStyle()
    root_s.set_display(Display.FlowRoot)
    root_s.set_position(Position.Relative)
    root_s.set_padding_all(10)
    var root = add_node(st, 1, root_s^, kids(narrow, right_child, wide))
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(_zero_measure))
    var probe_calls = _count_ctx_calls(st, 11)
    compute_layout(st, root, asz_max_content())

    # Inner width resolves to 300 (outer 320 with 10px padding on each side).
    approx(st.box_layout(root).w, 320)
    approx(st.box_layout(narrow).x, 120)
    approx(st.box_layout(nested_oof).x, 120)
    approx(st.box_layout(nested_oof).y, 10)
    approx(st.box_layout(right_child).x, 240)
    approx(st.box_layout(wide).x, 10)
    # Shifted narrow child's 250px overflow reaches 120 + 250 = 370.
    approx(st.content_size(root).width, 370)
    assert_equal(probe_calls[].n, 1, msg="deferred alignment must not re-layout children")

    # Incremental widening triggers shift after an unchanged initial `set_box_layout`, marking box written.
    var st2 = LayoutStore()
    st2.begin_commit()
    var a_s = LayoutStyle()
    a_s.set_display(Display.Block)
    a_s.set_size(px(80), px(20))
    a_s.set_margin(LenRect(auto_(), auto_(), px(0), px(0)))
    var a = add_leaf(st2, 2, a_s^)

    var b_s = LayoutStyle()
    b_s.set_display(Display.Block)
    b_s.set_size(px(80), px(20))
    var b = add_leaf(st2, 3, b_s.copy())

    var r2_s = LayoutStyle()
    r2_s.set_display(Display.FlowRoot)
    var r2 = add_node(st2, 1, r2_s^, kids(a, b))
    st2.finish_flatten()
    st2.set_leaf_measure(LeafMeasure(_zero_measure))
    compute_layout(st2, r2, asz_max_content())
    approx(st2.box_layout(a).x, 0)
    st2.clear_box_written()
    assert_true(not st2.is_box_written(a))

    b_s.set_width(px(280))
    st2.set_style_and_mark_ancestors(b, b_s^, kids(r2))
    compute_layout(st2, r2, asz_max_content())
    approx(st2.box_layout(a).x, 100)
    assert_true(st2.is_box_written(a), "shifting a deferred child must mark its box written")

    # LegacyCenter/LegacyRight respect auto-width min_width, and `max_width` clamps trailing centered children back.
    var aligns = List[TextAlign]()
    aligns.append(TextAlign.LegacyCenter)
    aligns.append(TextAlign.LegacyRight)
    var expected_xs = List[Float32]()
    expected_xs.append(70)
    expected_xs.append(140)
    for i in range(2):
        var st3 = LayoutStore()
        st3.begin_commit()
        var k_s = LayoutStyle()
        k_s.set_display(Display.Block)
        k_s.set_size(px(60), px(20))
        var k = add_leaf(st3, 2, k_s^)

        var mr_s = LayoutStyle()
        mr_s.set_display(Display.Block)
        mr_s.set_size(px(60), px(20))
        mr_s.set_margin(LenRect(px(10), auto_(), px(0), px(0)))
        var mr = add_leaf(st3, 3, mr_s^)

        var r3_s = LayoutStyle()
        r3_s.set_display(Display.FlowRoot)
        r3_s.set_min_width(px(200))
        r3_s.set_text_align(aligns[i])
        var r3 = add_node(st3, 1, r3_s^, kids(k, mr))
        st3.finish_flatten()
        st3.set_leaf_measure(LeafMeasure(_zero_measure))
        compute_layout(st3, r3, asz_max_content())
        approx(st3.box_layout(k).x, expected_xs[i])
        approx(st3.box_layout(mr).x, 10)

    # `max_width` below the widest child shifts both early and late centered children to the clamped center.
    var st4 = LayoutStore()
    st4.begin_commit()
    var c_auto = LayoutStyle()
    c_auto.set_display(Display.Block)
    c_auto.set_size(px(80), px(20))
    c_auto.set_margin(LenRect(auto_(), auto_(), px(0), px(0)))
    var early = add_leaf(st4, 2, c_auto.copy())
    var w_s = LayoutStyle()
    w_s.set_display(Display.Block)
    w_s.set_size(px(300), px(20))
    var mid = add_leaf(st4, 3, w_s^)
    var late = add_leaf(st4, 4, c_auto^)
    var r4_s = LayoutStyle()
    r4_s.set_display(Display.FlowRoot)
    r4_s.set_max_width(px(200))
    var r4 = add_node(st4, 1, r4_s^, kids(early, mid, late))
    st4.finish_flatten()
    st4.set_leaf_measure(LeafMeasure(_zero_measure))
    compute_layout(st4, r4, asz_max_content())
    approx(st4.box_layout(early).x, 60)
    approx(st4.box_layout(late).x, 60)

    # RTL vertical scrollbar reserves `content_inset.left` in block layout.
    var st5 = LayoutStore()
    st5.begin_commit()
    var rtl_c_s = LayoutStyle()
    rtl_c_s.set_display(Display.Block)
    rtl_c_s.set_size(px(50), px(20))
    var rtl_c = add_leaf(st5, 2, rtl_c_s^)
    var r5_s = LayoutStyle()
    r5_s.set_display(Display.FlowRoot)
    r5_s.set_width(px(200))
    r5_s.set_overflow(Overflow.Visible, Overflow.Scroll)
    r5_s.set_scrollbar_width(12)
    r5_s.set_direction(Direction.Rtl)
    var r5 = add_node(st5, 1, r5_s^, kids(rtl_c))
    st5.finish_flatten()
    st5.set_leaf_measure(LeafMeasure(_zero_measure))
    compute_layout(st5, r5, asz_max_content())
    approx(st5.box_layout(rtl_c).x, 12)


def _nan_ctx_measure(a: MeasureArgs) -> Sz:
    """Upstream `|_, _| Size::new(NaN, INFINITY)` for the context-1 leaf (`bad_leaf`); other leaves `Size::ZERO`."""
    if a.ctx == 1:
        return Sz(nan[DType.float32](), inf[DType.float32]())
    return Sz(0.0, 0.0)


def _nan_neg_inf_measure(a: MeasureArgs) -> Sz:
    """Upstream direct `compute_leaf_layout` measure `|_, _| Size::new(NaN, NEG_INFINITY)`."""
    var neg_inf = -inf[DType.float32]()
    return Sz(nan[DType.float32](), neg_inf)


def _assert_margins_eq(a: CollapsibleMarginSet, b: CollapsibleMarginSet) raises:
    assert_equal(a.positive, b.positive)
    assert_equal(a.negative, b.negative)


def test_non_finite_constraints_margins_and_extreme_aspect_ratios_stay_finite() raises:
    """Upstream `non_finite_constraints_margins_and_extreme_aspect_ratios_stay_finite`.

    Not ported: the upstream leaf measure's `baselines` override (`first_baseline = NaN`); the leaf measure here
    returns only a size, so the NaN baseline is not injected. Every other assertion is ported.
    """
    var nan_v = nan[DType.float32]()
    var inf_v = inf[DType.float32]()
    var neg_inf_v = -inf_v

    _assert_margins_eq(CollapsibleMarginSet.from_margin(nan_v), CollapsibleMarginSet.zero())
    _assert_margins_eq(CollapsibleMarginSet.from_margin(inf_v), CollapsibleMarginSet.zero())
    _assert_margins_eq(CollapsibleMarginSet.from_margin(neg_inf_v), CollapsibleMarginSet.zero())
    var pos = CollapsibleMarginSet.from_margin(12.0)
    _assert_margins_eq(pos.collapse_with_margin(inf_v), pos)
    _assert_margins_eq(pos.collapse_with_margin(nan_v), pos)
    var neg = CollapsibleMarginSet.from_margin(-8.0)
    _assert_margins_eq(neg.collapse_with_margin(neg_inf_v), neg)

    var avails = List[AvailableSpace]()
    avails.append(AvailableSpace.definite(nan_v))
    avails.append(AvailableSpace.definite(inf_v))
    avails.append(AvailableSpace.definite(neg_inf_v))
    avails.append(AvailableSpace.max_content())
    for i in range(len(avails)):
        var st = LayoutStore()
        st.begin_commit()

        var blk_s = LayoutStyle()
        blk_s.set_display(Display.Block)
        blk_s.set_position(Position.Relative)
        blk_s.set_margin(LenRect(px(nan_v), px(inf_v), px(neg_inf_v), px(nan_v)))
        blk_s.set_inset(LenRect(px(nan_v), px(inf_v), px(neg_inf_v), auto_()))
        blk_s.set_min_width(px(inf_v))
        blk_s.set_max_width(px(nan_v))
        blk_s.set_width(px(1e25))
        blk_s.set_aspect_ratio(Opt.of(1e-20))
        blk_s.set_padding_all(nan_v)
        blk_s.set_border(inf_v, nan_v, neg_inf_v, 2.0)
        blk_s.set_scrollbar_width(nan_v)
        var blk = add_leaf(st, 2, blk_s^)

        var blk2_s = LayoutStyle()
        blk2_s.set_display(Display.Block)
        blk2_s.set_height(px(1e25))
        blk2_s.set_aspect_ratio(Opt.of(1e20))
        var blk2 = add_leaf(st, 3, blk2_s^)

        var oof_s = LayoutStyle()
        oof_s.set_absolute_inset(LenRect(px(nan_v), px(inf_v), px(neg_inf_v), px(nan_v)))
        oof_s.set_margin(LenRect(px(inf_v), auto_(), px(nan_v), px(neg_inf_v)))
        oof_s.set_padding_all(inf_v)
        oof_s.set_border(nan_v, 1.0, inf_v, neg_inf_v)
        oof_s.set_scrollbar_width(inf_v)
        oof_s.set_width(px(1e25))
        oof_s.set_aspect_ratio(Opt.of(1e-20))
        var oof = add_leaf(st, 4, oof_s^)

        var oof_stretch_s = LayoutStyle()
        oof_stretch_s.set_absolute_inset(LenRect(px(0.0), px(0.0), px(0.0), auto_()))
        oof_stretch_s.set_aspect_ratio(Opt.of(1.1754943508222875e-38))
        var oof_stretch = add_leaf(st, 5, oof_stretch_s^)

        # Upstream `sync_node(6, 5, .., Some(1), ..)`: node index 5 with measure context 1.
        var bm = st.begin_children()
        var bad_leaf = st.sync_node(6, UInt32(5), LayoutStyle(), True, 1, False, bm, False).slot

        var gc = add_leaf(st, 20, LayoutStyle())
        var grid_s = LayoutStyle()
        grid_s.set_equal_columns(1)
        grid_s.set_width(px(1e25))
        grid_s.set_aspect_ratio(Opt.of(1e-20))
        grid_s.set_min_width(px(inf_v))
        grid_s.set_max_width(px(nan_v))
        var grid = add_node(st, 7, grid_s^, kids(gc))

        var root_s = LayoutStyle()
        root_s.set_display(Display.FlowRoot)
        root_s.set_position(Position.Relative)
        root_s.set_padding_all(inf_v)
        root_s.set_border(nan_v, inf_v, 0.0, neg_inf_v)
        root_s.set_margin_x(nan_v)
        root_s.set_scrollbar_width(neg_inf_v)
        root_s.set_min_width(px(nan_v))
        root_s.set_max_width(px(inf_v))
        root_s.set_width(px(nan_v))
        root_s.set_height(px(inf_v))
        var root = add_node(st, 1, root_s^, kids(blk, blk2, oof, oof_stretch, bad_leaf, grid))
        st.finish_flatten()
        st.set_leaf_measure(LeafMeasure(_nan_ctx_measure))

        compute_layout(st, root, ASz(avails[i], AvailableSpace.definite(nan_v)))

        for slot in [root, blk, blk2, oof, oof_stretch, bad_leaf, grid, gc]:
            _assert_box_finite(st.box_layout(slot))

    # Flex child with extreme aspect ratio stays finite without overflowing either transfer axis.
    var st_f = LayoutStore()
    st_f.begin_commit()
    var f_w = LayoutStyle.rune_base(FlexDirection.Row)
    f_w.set_width(px(1e25))
    f_w.set_aspect_ratio(Opt.of(1e-20))
    var fw = add_leaf(st_f, 2, f_w^)
    var f_h = LayoutStyle.rune_base(FlexDirection.Row)
    f_h.set_height(px(1e25))
    f_h.set_aspect_ratio(Opt.of(1e20))
    var fh = add_leaf(st_f, 3, f_h^)
    var rf = add_node(st_f, 1, LayoutStyle.rune_base(FlexDirection.Row), kids(fw, fh))
    layout_max(st_f, rf)
    _assert_box_finite(st_f.box_layout(rf))
    _assert_box_finite(st_f.box_layout(fw))
    _assert_box_finite(st_f.box_layout(fh))

    # Direct `compute_leaf` guards both `InherentSize` and `ContentSize` extreme ratios and bad measure output.
    for mode in range(2):
        var sizing = SizingMode.InherentSize if mode == 0 else SizingMode.ContentSize
        var st_d = LayoutStore()
        st_d.begin_commit()
        var ls = LayoutStyle()
        ls.set_aspect_ratio(Opt.of(1e-20))
        ls.set_padding_all(nan_v)
        ls.set_border(inf_v, inf_v, inf_v, inf_v)
        ls.set_scrollbar_width(nan_v)
        var leaf = add_leaf(st_d, 2, ls^)
        st_d.set_leaf_measure(LeafMeasure(_nan_neg_inf_measure))
        var out = compute_leaf(
            st_d,
            leaf,
            LayoutInput(
                OSz(Opt.of(1e25), Opt.none()),
                BSz(True, False),
                OSz(Opt.of(inf_v), Opt.of(nan_v)),
                ASz(AvailableSpace.definite(nan_v), AvailableSpace.max_content()),
                sizing,
                RequestedAxis.Both,
                RunMode.PerformLayout,
                Line[Bool](True, True),
            ),
        )
        assert_true(isfinite(out.size.width) and isfinite(out.size.height), "expected finite leaf size")
        assert_true(
            isfinite(out.scrollable_overflow_rect.left)
            and isfinite(out.scrollable_overflow_rect.right)
            and isfinite(out.scrollable_overflow_rect.top)
            and isfinite(out.scrollable_overflow_rect.bottom),
            "expected finite scrollable overflow rect",
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
