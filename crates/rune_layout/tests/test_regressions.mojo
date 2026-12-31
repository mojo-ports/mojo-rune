# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/regressions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Regression tests for the P1 and P2 fixes (upstream regressions.rs, 16 tests; step 60.6).

Ported: 15 of 16: p2_01 (fast row and col SelfEnd and baseline participant, per-context baseline leaf), p2_04 (detailed grid info item lines are one-based), p1_01 (hide and unhide clears descendant caches and restores grandchildren), p2_03 (uniform-grid shrink recomputes overflow bounds, two builds on one store), p1_02 (flex OOF collection, order and 2000 children), p1_03 (minmax(0, 1fr) grid under max-content,
fixed leaf size), p1_04 (uniform grid bails out on non-uniform explicit tracks), p1_05 (uniform grid propagates
nested OOF candidates), p1_06 (fixed inside absolute reaches the root containing block), p1_07 (OOF grid-area span),
p1_08 (scroll cull bails out on conflicting flex-basis and relative inset; nested list_top), p1_09 (block content-box
child with padding and border), p2_02 (fractional flex-grow with gap), p2_05 (auto-fit
with empty implicit tracks), p2_06 (empty flow-root leaf does not collapse through).

Deviation: p1_08 leaves use the testkit `add_node` convention (sync index = key).

Not ported (reason):
  - p2_07_caught_measure_panic_recovers_cleanly: uses catch_unwind and a panicking measure closure; Mojo 1.3 has
    no unwinding.
"""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_layout.geom import Line, Opt, Rc, Sz, asz_max_content
from rune_layout.length import GridTrack, GridPlacement
from rune_layout.types import FlexDirection, Display, BoxSizing, Position, Overflow, AlignItems, AlignItemsKeyword, LayoutOutput
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, ScrollCullTarget, LeafCall, LeafLayout
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, px, auto_, inset_rect, fixed_style, add_node, add_leaf, kids, layout_max


def test_p1_01_hide_show_clears_descendant_caches_and_restores_grandchildren() raises:
    var st = LayoutStore()
    st.begin_commit()
    var gc = add_leaf(st, 4, fixed_style(40, 20))
    var mid = add_node(st, 3, LayoutStyle.rune_base(FlexDirection.Row), kids(gc))
    var panel_s = LayoutStyle.rune_base(FlexDirection.Row)
    panel_s.set_padding_all(5.0)
    var panel = add_node(st, 2, panel_s.copy(), kids(mid))
    var root = add_node(st, 1, fixed_style(200, 200), kids(panel))
    st.finish_flatten()
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(gc).w, 40)
    assert_true(st.has_cached_layout(mid))

    # Hide panel: clears boxes and caches of mid and gc.
    var hidden = panel_s.copy()
    hidden.set_hidden(True)
    st.set_style_and_mark_ancestors(panel, hidden^)
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(gc).w, 0)
    assert_false(st.has_cached_layout(mid))
    assert_false(st.has_cached_layout(gc))

    # Unhide panel: grandchild must restore to 40x20, not stay 0x0 from a stale cache.
    st.set_style_and_mark_ancestors(panel, panel_s^)
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(gc).w, 40)
    approx(st.box_layout(gc).h, 20)
    approx(st.box_layout(panel).w, 50)


def test_p1_02_flex_linear_oof_collection_preserves_order_and_scales() raises:
    var st = LayoutStore()
    st.begin_commit()
    var n = 2000
    var items = List[SlotId]()
    for i in range(n):
        var s = fixed_style(10, 10)
        if i == n - 1:
            s.set_position(Position.Static)
            s.set_order(-1)
            var abs_s = fixed_style(7, 9)
            abs_s.set_absolute_inset(inset_rect(px(3), auto_(), px(4), auto_()))
            var a = add_leaf(st, 99999, abs_s^)
            items.append(add_node(st, UInt64(i + 2), s^, kids(a)))
        else:
            items.append(add_leaf(st, UInt64(i + 2), s^))
    var root = add_node(st, 1, fixed_style(500, 100), items.copy())
    layout_max(st, root)
    approx(st.box_layout(items[n - 1]).x, 0)
    var gc = st.children_of(items[n - 1])[0]
    var gc_box = st.box_layout(gc)
    approx(gc_box.x, 3)
    approx(gc_box.y, 4)
    approx(gc_box.w, 7)


def test_p1_06_fixed_inside_absolute_reaches_root_containing_block() raises:
    var st = LayoutStore()
    st.begin_commit()
    var fix = fixed_style(20, 10)
    fix.set_position(Position.Fixed)
    fix.set_inset(inset_rect(auto_(), px(10), auto_(), px(15)))
    var fix_s = add_leaf(st, 4, fix^)
    var abs_s = fixed_style(80, 60)
    abs_s.set_absolute_inset(inset_rect(px(20), auto_(), px(20), auto_()))
    var abs_id = add_node(st, 3, abs_s^, kids(fix_s))
    var mid = fixed_style(150, 120)
    mid.set_position(Position.Relative)
    var mid_id = add_node(st, 2, mid^, kids(abs_id))
    var root = add_node(st, 1, fixed_style(400, 300), kids(mid_id))
    layout_max(st, root)
    var fb = st.box_layout(fix_s)
    # Relative to root (400x300), not abs (80x60) or mid (150x120).
    approx(fb.x, 370)
    approx(fb.y, 275)

    var st2 = LayoutStore()
    st2.begin_commit()
    var f2 = fixed_style(10, 10)
    f2.set_position(Position.Fixed)
    f2.set_inset(inset_rect(auto_(), px(5), auto_(), px(5)))
    var fs2 = add_leaf(st2, 3, f2^)
    var a2 = fixed_style(40, 40)
    a2.set_absolute_inset(inset_rect(px(10), auto_(), px(10), auto_()))
    var as2 = add_node(st2, 2, a2^, kids(fs2))
    var r2 = add_node(st2, 1, fixed_style(200, 100), kids(as2))
    layout_max(st2, r2)
    approx(st2.box_layout(fs2).x, 185)
    approx(st2.box_layout(fs2).y, 85)


def test_p1_07_oof_grid_area_resolves_span() raises:
    var st = LayoutStore()
    st.begin_commit()
    var oof = LayoutStyle.rune_base(FlexDirection.Row)
    oof.set_absolute_inset(inset_rect(px(0), px(0), px(0), px(0)))
    oof.set_grid_place(1, 1, 0, 1)
    var abs_c = add_leaf(st, 2, oof^)
    var gs = fixed_style(300, 100)
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100), Float32(0)))
    cols.append((Float32(100), Float32(0)))
    cols.append((Float32(100), Float32(0)))
    gs.set_grid_columns(cols)
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(40), Float32(0)))
    rows.append((Float32(60), Float32(0)))
    gs.set_grid_rows(rows)
    var root = add_node(st, 1, gs^, kids(abs_c))
    layout_max(st, root)
    var b = st.box_layout(abs_c)
    approx(b.x, 100)
    approx(b.w, 100)
    approx(b.y, 0)
    approx(b.h, 40)


def test_p1_09_block_content_box_child_adds_padding_and_border() raises:
    var st = LayoutStore()
    st.begin_commit()
    var c = fixed_style(100, 40)
    c.set_display(Display.Block)
    c.set_box_sizing(BoxSizing.ContentBox)
    c.set_padding_all(10)
    c.set_border(2, 3, 4, 5)
    var child = add_leaf(st, 2, c^)
    var rs = LayoutStyle()
    rs.set_display(Display.FlowRoot)
    rs.set_width(px(300))
    var root = add_node(st, 1, rs^, kids(child))
    layout_max(st, root)
    approx(st.box_layout(child).w, 128)
    approx(st.box_layout(child).h, 66)


def test_p2_02_fractional_flex_grow_no_double_gap_subtraction() raises:
    var st = LayoutStore()
    st.begin_commit()
    var a = LayoutStyle.rune_base(FlexDirection.Row)
    a.set_grow(0.25)
    a.set_height(px(10))
    var b = LayoutStyle.rune_base(FlexDirection.Row)
    b.set_grow(0.25)
    b.set_height(px(10))
    var c0 = add_leaf(st, 2, a^)
    var c1 = add_leaf(st, 3, b^)
    var rs = fixed_style(100, 20)
    rs.set_gap(10, 0)
    var root = add_node(st, 1, rs^, kids(c0, c1))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 22.5)
    approx(st.box_layout(c1).w, 22.5)


def test_p2_06_empty_flow_root_leaf_does_not_collapse_through() raises:
    var st = LayoutStore()
    st.begin_commit()
    var fr_leaf = LayoutStyle()
    fr_leaf.set_display(Display.FlowRoot)
    fr_leaf.set_margin_top(20)
    fr_leaf.set_margin_bottom(30)
    var c_fr = add_leaf(st, 2, fr_leaf^)
    var b = fixed_style(50, 10)
    b.set_display(Display.Block)
    b.set_margin_top(10)
    var cb = add_leaf(st, 3, b^)
    var rs = LayoutStyle()
    rs.set_display(Display.FlowRoot)
    rs.set_width(px(100))
    var root = add_node(st, 1, rs^, kids(c_fr, cb))
    layout_max(st, root)
    # Without collapse-through: c_fr sits at y=20 (h=0), max(30, 10)=30, so cb sits at y=50 (not 30).
    approx(st.box_layout(c_fr).y, 20)
    approx(st.box_layout(cb).y, 50)


def test_p1_03_grid_minmax_zero_fr_measures_intrinsic_child_and_maximizes() raises:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(1, 200, 20)
    var c = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row), 1)
    var c2 = add_leaf(st, 3, fixed_style(10, 10))
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    # minmax(0, 1fr) + minmax(50, 150) under MaxContent -> 200px + 150px = 350px.
    var tracks = List[GridTrack]()
    tracks.append(GridTrack.from_min_share(0, 1))
    tracks.append(GridTrack.minmax(GridTrack.fixed(50), GridTrack.fixed(150)))
    gs.set_grid_column_tracks(tracks)
    var root = add_node(st, 1, gs^, kids(c, c2))
    layout_max(st, root)
    approx(st.box_layout(c).w, 200)
    approx(st.box_layout(root).w, 350)


def test_p2_05_auto_fit_preserves_empty_implicit_tracks() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s0 = LayoutStyle.rune_base(FlexDirection.Row)
    s0.set_height(px(20))
    s0.set_grid_column(Line[GridPlacement](GridPlacement.line(1), GridPlacement.line(2)))
    var c0 = add_leaf(st, 2, s0^)
    # Placing c1 at line 5 creates implicit tracks 2, 3 (empty) and 4 (occupied).
    var s1 = fixed_style(10, 20)
    s1.set_grid_column(Line[GridPlacement](GridPlacement.line(5), GridPlacement.line(6)))
    var c1 = add_leaf(st, 3, s1^)
    var gs = fixed_style(400, 50)
    gs.set_auto_fit_columns(200)
    var auto_cols = List[GridTrack]()
    auto_cols.append(GridTrack.fixed(50))
    gs.set_grid_auto_columns(auto_cols)
    var root = add_node(st, 1, gs^, kids(c0, c1))
    layout_max(st, root)
    # Explicit col 1 collapsed, implicit cols 2 and 3 (50px each) stay: c0 is 250px, so c1 starts at 350.
    approx(st.box_layout(c0).w, 250)
    approx(st.box_layout(c1).x, 350)


def test_p1_04_uniform_grid_bails_out_on_nonuniform_explicit_tracks() raises:
    var st = LayoutStore()
    st.begin_commit()
    var c0 = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row))
    var c1 = add_leaf(st, 3, LayoutStyle.rune_base(FlexDirection.Row))
    var c2 = add_leaf(st, 4, LayoutStyle.rune_base(FlexDirection.Row))
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100.0), Float32(0.0)))
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(20.0), Float32(0.0)))
    rows.append((Float32(40.0), Float32(0.0)))
    gs.set_grid_columns(cols)
    gs.set_grid_rows(rows)
    var auto_rows = List[GridTrack]()
    auto_rows.append(GridTrack.fixed(30))
    gs.set_grid_auto_rows(auto_rows)
    var root = add_node(st, 1, gs^, kids(c0, c1, c2))
    layout_max(st, root)
    approx(st.box_layout(c0).h, 20)
    approx(st.box_layout(c1).y, 20)
    approx(st.box_layout(c1).h, 40)
    approx(st.box_layout(c2).y, 60)
    approx(st.box_layout(c2).h, 30)


def test_p1_05_uniform_grid_propagates_nested_oof_candidates() raises:
    var st = LayoutStore()
    st.begin_commit()
    var abs_s = fixed_style(12, 14)
    abs_s.set_absolute_inset(inset_rect(px(5), auto_(), px(6), auto_()))
    var abs_slot = add_leaf(st, 10, abs_s^)
    # Position::Static cell, so the absolute child bubbles up to the uniform grid.
    var cell = add_node(st, 2, LayoutStyle(), kids(abs_slot))
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100.0), Float32(0.0)))
    cols.append((Float32(100.0), Float32(0.0)))
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(50.0), Float32(0.0)))
    gs.set_grid_columns(cols)
    gs.set_grid_rows(rows)
    var root = add_node(st, 1, gs^, kids(cell))
    layout_max(st, root)
    var ab = st.box_layout(abs_slot)
    approx(ab.x, 5)
    approx(ab.y, 6)
    approx(ab.w, 12)
    approx(ab.h, 14)


def test_p1_08_scroll_cull_rejects_unsupported_and_computes_list_top() raises:
    # (a) Conflicting flex-basis must bail out of culling.
    var st = LayoutStore()
    st.begin_commit()
    var rows = List[SlotId]()
    for i in range(70):
        var s = fixed_style(100, 20)
        if i == 10:
            s.set_flex_basis(px(40))
        rows.append(add_leaf(st, UInt64(i + 10), s^))
    var ls = fixed_style(100, 80)
    ls.set_flex_direction(FlexDirection.Column)
    ls.set_overflow(Overflow.Visible, Overflow.Scroll)
    var list_a = add_node(st, 1, ls^, rows.copy())
    st.finish_flatten()
    var targets_a = List[ScrollCullTarget]()
    targets_a.append(ScrollCullTarget(list_a, list_a, 0.0, 0.0, False, List[UInt32]()))
    st.set_scroll_cull_targets(targets_a^)
    compute_layout(st, list_a, asz_max_content())
    assert_false(st.scroll_cull_targets[0].has_result)
    approx(st.box_layout(rows[10]).h, 40)

    # (b) Relative inset must bail out.
    var st2 = LayoutStore()
    st2.begin_commit()
    var rows2 = List[SlotId]()
    for i in range(70):
        var s2 = fixed_style(100, 20)
        if i == 5:
            s2.set_inset(inset_rect(px(7), auto_(), auto_(), auto_()))
        rows2.append(add_leaf(st2, UInt64(i + 10), s2^))
    var ls2 = fixed_style(100, 80)
    ls2.set_flex_direction(FlexDirection.Column)
    ls2.set_overflow(Overflow.Visible, Overflow.Scroll)
    var list_b = add_node(st2, 1, ls2^, rows2.copy())
    st2.finish_flatten()
    var targets_b = List[ScrollCullTarget]()
    targets_b.append(ScrollCullTarget(list_b, list_b, 0.0, 0.0, False, List[UInt32]()))
    st2.set_scroll_cull_targets(targets_b^)
    compute_layout(st2, list_b, asz_max_content())
    assert_false(st2.scroll_cull_targets[0].has_result)

    # (c) Nested list inside padded viewport records list_top = vp_top_inset + list_margin_top.
    var st3 = LayoutStore()
    st3.begin_commit()
    var rows3 = List[SlotId]()
    for i in range(70):
        rows3.append(add_leaf(st3, UInt64(i + 10), fixed_style(100, 20)))
    var lm_s = LayoutStyle.rune_base(FlexDirection.Column)
    lm_s.set_width(px(100))
    lm_s.set_margin_top(12)
    var list_c = add_node(st3, 2, lm_s^, rows3.copy())
    var vp_s = fixed_style(140, 100)
    vp_s.set_flex_direction(FlexDirection.Column)
    vp_s.set_pad_top(18)
    vp_s.set_overflow(Overflow.Visible, Overflow.Scroll)
    var vp = add_node(st3, 1, vp_s^, kids(list_c))
    st3.finish_flatten()
    var targets_c = List[ScrollCullTarget]()
    targets_c.append(ScrollCullTarget(list_c, vp, 0.0, 1.0, False, List[UInt32]()))
    st3.set_scroll_cull_targets(targets_c^)
    compute_layout(st3, vp, asz_max_content())
    assert_true(st3.scroll_cull_targets[0].has_result)
    approx(st3.scroll_cull_targets[0].result.list_top, 30)


def _build_shrink_scene(mut st: LayoutStore, big: Bool) raises -> SlotId:
    """Rebuilds the p2_03 scene on the same store: a 2x1 scroll grid whose first cell is big or small."""
    st.begin_commit()
    var m = st.begin_children()
    var w0 = Float32(250.0) if big else Float32(40.0)
    var h0 = Float32(180.0) if big else Float32(20.0)
    var s0 = fixed_style(w0, h0)
    s0.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s0.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    var r0 = st.sync_node(2, 1, s0^, False, 0, False, m, False)
    var m2 = st.begin_children()
    var s1 = fixed_style(30, 15)
    s1.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s1.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    var r1 = st.sync_node(3, 2, s1^, False, 0, False, m2, False)
    var rm = st.begin_children()
    st.push_child(r0.slot)
    st.push_child(r1.slot)
    var gs = fixed_style(200, 100)
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100.0), Float32(0.0)))
    cols.append((Float32(100.0), Float32(0.0)))
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(50.0), Float32(0.0)))
    gs.set_grid_columns(cols)
    gs.set_grid_rows(rows)
    gs.set_overflow(Overflow.Scroll, Overflow.Scroll)
    var root = st.sync_node(1, 0, gs^, False, 0, False, rm, r0.changed or r1.changed).slot
    st.finish_flatten()
    return root


def test_p2_03_uniform_grid_shrink_recomputes_overflow_bounds() raises:
    var st = LayoutStore()
    var root = _build_shrink_scene(st, True)
    compute_layout(st, root, asz_max_content())
    approx(st.content_size(root).width, 250)
    approx(st.content_size(root).height, 180)

    var root2 = _build_shrink_scene(st, False)
    compute_layout(st, root2, asz_max_content())
    # Cell 1 is at x=100..130, y=0..15; cell 0 is at x=0..40, y=0..20.
    approx(st.content_size(root2).width, 130)
    approx(st.content_size(root2).height, 20)


def test_p2_04_detailed_grid_info_item_lines_are_one_based() raises:
    var st = LayoutStore()
    st.set_retain_grid_info(True)
    st.begin_commit()
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_grid_place(0, 1, 0, 2)
    var c = add_leaf(st, 2, s^)
    var gs = fixed_style(200, 100)
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100), Float32(0)))
    cols.append((Float32(100), Float32(0)))
    gs.set_grid_columns(cols)
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(40), Float32(0)))
    rows.append((Float32(60), Float32(0)))
    gs.set_grid_rows(rows)
    var root = add_node(st, 1, gs^, kids(c))
    st.finish_flatten()
    compute_layout(st, root, asz_max_content())
    var info = st.detailed_grid_info(root)
    assert_true(Bool(info))
    var item = info.value().items[0]
    assert_equal(Int(item.row_start), 1)
    assert_equal(Int(item.row_end), 3)
    assert_equal(Int(item.column_start), 1)
    assert_equal(Int(item.column_end), 2)


def p2_01_leaf(c: LeafCall) -> Optional[LayoutOutput]:
    """Upstream outer closure: ctx 1 is 30x20 with first baseline 18, ctx 2 is 30x20 with baseline 11."""
    if c.has_ctx and c.ctx == 1:
        return LayoutOutput.from_sizes_and_baselines(Sz(30.0, 20.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(18.0))
    if c.has_ctx and c.ctx == 2:
        return LayoutOutput.from_sizes_and_baselines(Sz(30.0, 20.0), Rc(0.0, 0.0, 0.0, 0.0), Opt.of(11.0))
    return None


def test_p2_01_fast_row_col_self_end_and_baseline_participant() raises:
    var st = LayoutStore()
    st.begin_commit()
    var m = st.begin_children()
    var s0 = fixed_style(30, 20)
    s0.set_align_self(AlignItems.new(AlignItemsKeyword.SelfEnd))
    var r0 = st.sync_node(2, 1, s0^, True, 1, False, m, False)
    var m2 = st.begin_children()
    var s1 = fixed_style(30, 20)
    s1.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    var r1 = st.sync_node(3, 2, s1^, True, 2, False, m2, False)
    var rm = st.begin_children()
    st.push_child(r0.slot)
    st.push_child(r1.slot)
    var root = st.sync_node(1, 0, fixed_style(100, 60), False, 0, False, rm, False).slot
    st.finish_flatten()
    st.set_leaf_layout(LeafLayout(p2_01_leaf))
    compute_layout(st, root, asz_max_content())
    approx(st.box_layout(r0.slot).y, 40)  # SelfEnd in 60px -> 40
    approx(st.box_layout(r1.slot).y, 0)
    # Single baseline participant r1 (baseline 11) must be exported instead of r0 (40 + 18 = 58).
    assert_true(st.first_baseline(root).s)
    approx(st.first_baseline(root).v, 11)
    st.clear_leaf_layout()

    # fast_col with SelfEnd aligns the child to the right edge.
    var st2 = LayoutStore()
    st2.begin_commit()
    var m3 = st2.begin_children()
    var sc = fixed_style(25, 15)
    sc.set_align_self(AlignItems.new(AlignItemsKeyword.SelfEnd))
    var rc = st2.sync_node(2, 1, sc^, False, 0, False, m3, False).slot
    var rm2 = st2.begin_children()
    st2.push_child(rc)
    var cs = fixed_style(100, 50)
    cs.set_flex_direction(FlexDirection.Column)
    var col = st2.sync_node(1, 0, cs^, False, 0, False, rm2, False).slot
    st2.finish_flatten()
    compute_layout(st2, col, asz_max_content())
    approx(st2.box_layout(rc).x, 75)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
