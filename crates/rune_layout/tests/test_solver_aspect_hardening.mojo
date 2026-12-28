# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/solver_aspect_hardening.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aspect-ratio transfer for out-of-flow (absolutely positioned) children, with inset stretch.

Step 60.6 (upstream solver_aspect_hardening.rs, 6 tests). Ported: 2 of 6 (`oof_inset_stretched_aspect_ratio_
transfers_post_clamp_and_respects_content_box`, `oof_aspect_transfer_floors_min_max_by_padding_border_before_transfer`).
Not ported (reason): `stretched_block_and_grid_containers_...` calls `compute_leaf_layout` directly with a
`LayoutInput` and a measure closure; `auto_width_block_centers_...` counts probe calls with an `AtomicUsize`
captured by a closure; `non_finite_constraints_...` uses a per-context closure that returns baselines (Mojo 1.3
has no closures); `box_layout_insets_saturate_...` builds `Layout` values and calls `BoxLayout::from_layout`
directly, which the Mojo port does not expose in this test form yet.
"""
from std.testing import TestSuite
from rune_layout.types import FlexDirection, BoxSizing, Display, Position
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.geom import Opt
from rune_layout.length import LenRect
from rune_layout.testkit import approx, px, auto_, add_node, add_leaf, kids, layout_max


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
