# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/layout_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout tests: block, flex and store lifecycle (values cross-checked against upstream via golden.mojo)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import ASz, AvailableSpace
from rune_layout.types import BoxLayout
from rune_layout.length import Len
from rune_layout.types import FlexDirection
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, px, add_node, add_leaf, kids as kid_list, layout_max
from rune_layout.length import GridTrack, GridPlacement
from rune_layout.geom import Line
from rune_layout.types import GridAutoFlow, AlignItems, AlignItemsKeyword, Overflow, DetailedGridInfo


def _near(a: Float32, b: Float32) -> Bool:
    return abs(a - b) < 1e-3


def _leaf(mut store: LayoutStore, key: UInt64, var st: LayoutStyle) -> SlotId:
    var m = store.begin_children()
    return store.sync_node(key, UInt32(key), st^, False, UInt64(0), False, m, False).slot


def _root(mut store: LayoutStore, kids: List[SlotId], var st: LayoutStyle) -> SlotId:
    var m = store.begin_children()
    for k in kids:
        store.push_child(k)
    return store.sync_node(UInt64(99), UInt32(99), st^, False, UInt64(0), False, m, False).slot


def _sized(w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_size(Len.length(w), Len.length(h))
    return s^


def _run(mut store: LayoutStore, root: SlotId, w: Float32, h: Float32):
    store.finish_flatten()
    compute_layout(store, root, ASz(AvailableSpace.definite(w), AvailableSpace.definite(h)))


def test_row_two_fixed_children() raises:
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(30, 20))
    var b = _leaf(store, 2, _sized(40, 10))
    var kids = List[SlotId]()
    kids.append(a)
    kids.append(b)
    var r = _root(store, kids, LayoutStyle.rune_base(FlexDirection.Row))
    _run(store, r, 200, 100)
    assert_true(_near(store.box_layout(a).x, 0))
    assert_true(_near(store.box_layout(b).x, 30))
    assert_true(_near(store.box_layout(b).w, 40))


def test_column_grow_splits_space() raises:
    var store = LayoutStore()
    store.begin_commit()
    var sa = LayoutStyle.rune_base(FlexDirection.Column)
    sa.set_grow(1)
    var sb = LayoutStyle.rune_base(FlexDirection.Column)
    sb.set_grow(3)
    var a = _leaf(store, 1, sa^)
    var b = _leaf(store, 2, sb^)
    var kids = List[SlotId]()
    kids.append(a)
    kids.append(b)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_size(Len.length(100), Len.length(200))
    var r = _root(store, kids, rs^)
    _run(store, r, 100, 200)
    assert_true(_near(store.box_layout(a).h, 50))
    assert_true(_near(store.box_layout(b).h, 150))
    assert_true(_near(store.box_layout(b).y, 50))


def test_padding_offsets_children() raises:
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(10, 10))
    var kids = List[SlotId]()
    kids.append(a)
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_padding_all(7)
    var r = _root(store, kids, rs^)
    _run(store, r, 100, 100)
    assert_true(_near(store.box_layout(a).x, 7))
    assert_true(_near(store.box_layout(a).y, 7))


def test_store_slot_reuse_and_live_count() raises:
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(10, 10))
    var kids = List[SlotId]()
    kids.append(a)
    var r = _root(store, kids, LayoutStyle.rune_base(FlexDirection.Row))
    _run(store, r, 100, 100)
    assert_equal(store.live_count(), 2)
    assert_true(Bool(store.slot_of_key(1)))


# ---- layout_tests.rs: css grid geometry (scratch-arena reuse assertions are implementation internals)
def _leaf_h(h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_height(Len.length(h))
    return s^


def _gl(n: Int32) -> Line[GridPlacement]:
    return Line[GridPlacement](GridPlacement.line(n), GridPlacement.auto())


def _check_rect(store: LayoutStore, id: SlotId, x: Float32, y: Float32, w: Float32, h: Float32) raises:
    var b = store.box_layout(id)
    approx(b.x, x)
    approx(b.y, y)
    approx(b.w, w)
    approx(b.h, h)


def test_css_grid_preserves_geometry() raises:
    var store = LayoutStore()
    var key = UInt64(1)
    store.begin_commit()
    var exp_kids = List[SlotId]()
    for _ in range(3):
        exp_kids.append(add_leaf(store, key, _leaf_h(30)))
        key += 1
    var gs_exp = LayoutStyle.rune_base(FlexDirection.Row)
    gs_exp.set_width(px(420))
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(100), Float32(0)))
    cols.append((Float32(0), Float32(1)))
    cols.append((Float32(0), Float32(2)))
    gs_exp.set_grid_columns(cols)
    gs_exp.set_gap(10, 0)
    var g_exp = add_node(store, key, gs_exp^, exp_kids)
    key += 1

    var fit_kid = add_leaf(store, key, _leaf_h(40))
    key += 1
    var gs_fit = LayoutStyle.rune_base(FlexDirection.Row)
    gs_fit.set_width(px(600))
    gs_fit.set_auto_fit_columns(200)
    var g_fit = add_node(store, key, gs_fit^, kid_list(fit_kid))
    key += 1

    var fw0_s = _leaf_h(20)
    fw0_s.set_grid_place(0, 1, 0, 1)
    var fit_w0 = add_leaf(store, key, fw0_s^)
    key += 1
    var fw1_s = _leaf_h(20)
    fw1_s.set_grid_place(64, 1, 0, 1)
    var fit_w1 = add_leaf(store, key, fw1_s^)
    key += 1
    var gs_fit_wide = LayoutStyle.rune_base(FlexDirection.Row)
    gs_fit_wide.set_width(px(660))
    gs_fit_wide.set_auto_fit_columns(10)
    var g_fit_wide = add_node(store, key, gs_fit_wide^, kid_list(fit_w0, fit_w1))
    key += 1

    var fill_kid = add_leaf(store, key, _leaf_h(40))
    key += 1
    var gs_fill = LayoutStyle.rune_base(FlexDirection.Row)
    gs_fill.set_width(px(600))
    gs_fill.set_auto_fill_columns(200)
    var g_fill = add_node(store, key, gs_fill^, kid_list(fill_kid))
    key += 1

    var im_auto = add_leaf(store, key, LayoutStyle.rune_base(FlexDirection.Row))
    key += 1
    var s_r1a = LayoutStyle.rune_base(FlexDirection.Row)
    s_r1a.set_grid_row(_gl(2))
    var im_r1a = add_leaf(store, key, s_r1a^)
    key += 1
    var s_r2 = LayoutStyle.rune_base(FlexDirection.Row)
    s_r2.set_grid_row(_gl(3))
    var im_r2 = add_leaf(store, key, s_r2^)
    key += 1
    var s_c1 = LayoutStyle.rune_base(FlexDirection.Row)
    s_c1.set_grid_column(_gl(2))
    var im_c1 = add_leaf(store, key, s_c1^)
    key += 1
    var s_c2 = LayoutStyle.rune_base(FlexDirection.Row)
    s_c2.set_grid_column(_gl(3))
    var im_c2 = add_leaf(store, key, s_c2^)
    key += 1
    var s_r1b = LayoutStyle.rune_base(FlexDirection.Row)
    s_r1b.set_grid_row(_gl(2))
    var im_r1b = add_leaf(store, key, s_r1b^)
    key += 1
    var s_both = LayoutStyle.rune_base(FlexDirection.Row)
    s_both.set_grid_place(1, 1, 2, 1)
    var im_both = add_leaf(store, key, s_both^)
    key += 1
    var gs_impl = LayoutStyle.rune_base(FlexDirection.Row)
    gs_impl.set_width(px(200))
    gs_impl.set_equal_columns(2)
    var rows1 = List[Tuple[Float32, Float32]]()
    rows1.append((Float32(40), Float32(0)))
    gs_impl.set_grid_rows(rows1)
    var auto_rows = List[GridTrack]()
    auto_rows.append(GridTrack.fixed(25))
    auto_rows.append(GridTrack.fixed(35))
    gs_impl.set_grid_auto_rows(auto_rows)
    var auto_cols = List[GridTrack]()
    auto_cols.append(GridTrack.fixed(80))
    gs_impl.set_grid_auto_columns(auto_cols)
    var g_impl = add_node(store, key, gs_impl^, kid_list(im_auto, im_r1a, im_r2, im_c1, im_c2, im_r1b, im_both))
    key += 1

    var s_cc1 = LayoutStyle.rune_base(FlexDirection.Row)
    s_cc1.set_grid_column(_gl(2))
    var co_c1 = add_leaf(store, key, s_cc1^)
    key += 1
    var s_cr1 = LayoutStyle.rune_base(FlexDirection.Row)
    s_cr1.set_grid_row(_gl(2))
    var co_r1 = add_leaf(store, key, s_cr1^)
    key += 1
    var co_auto = add_leaf(store, key, LayoutStyle.rune_base(FlexDirection.Row))
    key += 1
    var gs_col = LayoutStyle.rune_base(FlexDirection.Row)
    var rows2 = List[Tuple[Float32, Float32]]()
    rows2.append((Float32(50), Float32(0)))
    rows2.append((Float32(50), Float32(0)))
    gs_col.set_grid_rows(rows2)
    var auto_cols2 = List[GridTrack]()
    auto_cols2.append(GridTrack.fixed(80))
    auto_cols2.append(GridTrack.fixed(120))
    gs_col.set_grid_auto_columns(auto_cols2)
    gs_col.set_grid_auto_flow(GridAutoFlow.Column)
    var g_col = add_node(store, key, gs_col^, kid_list(co_c1, co_r1, co_auto))
    key += 1

    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var root = add_node(store, key, rs^, kid_list(g_exp, g_fit, g_fit_wide, g_fill, g_impl, g_col))
    layout_max(store, root)
    approx(store.box_layout(exp_kids[0]).w, 100)
    approx(store.box_layout(exp_kids[1]).x, 110)
    approx(store.box_layout(exp_kids[1]).w, 100)
    approx(store.box_layout(exp_kids[2]).x, 220)
    approx(store.box_layout(exp_kids[2]).w, 200)
    approx(store.box_layout(fit_kid).w, 600)
    approx(store.box_layout(fit_w0).x, 0)
    approx(store.box_layout(fit_w0).w, 330)
    approx(store.box_layout(fit_w1).x, 330)
    approx(store.box_layout(fit_w1).w, 330)
    approx(store.box_layout(fill_kid).w, 200)
    _check_rect(store, im_auto, 0, 0, 60, 40)
    _check_rect(store, im_r1a, 0, 40, 60, 25)
    _check_rect(store, im_r2, 0, 65, 60, 35)
    _check_rect(store, im_c1, 60, 0, 60, 40)
    _check_rect(store, im_c2, 120, 0, 80, 40)
    _check_rect(store, im_r1b, 60, 40, 60, 25)
    _check_rect(store, im_both, 60, 65, 60, 35)
    _check_rect(store, co_c1, 80, 0, 120, 50)
    _check_rect(store, co_r1, 0, 50, 80, 50)
    _check_rect(store, co_auto, 80, 50, 120, 50)
    # Re-solving is deterministic.
    var before = List[BoxLayout]()
    for k in exp_kids:
        before.append(store.box_layout(k))
    for _ in range(3):
        compute_layout(store, root, ASz(AvailableSpace.max_content(), AvailableSpace.max_content()))
        for i in range(len(exp_kids)):
            var b = store.box_layout(exp_kids[i])
            assert_true(b.x == before[i].x and b.y == before[i].y and b.w == before[i].w and b.h == before[i].h)


# ---- layout_tests.rs: flex/grid `order` stability
def _sample_orders(n: Int) -> List[Int32]:
    var pattern = List[Int32]()
    pattern.append(3)
    pattern.append(Int32.min)
    pattern.append(0)
    pattern.append(-5)
    pattern.append(0)
    pattern.append(Int32.max)
    pattern.append(-1)
    pattern.append(3)
    var out = List[Int32]()
    for i in range(n):
        out.append(pattern[(i * 3 + 1) % 8])
    return out^


def _stable_order(orders: List[Int32]) -> List[Int]:
    var idxs = List[Int]()
    for i in range(len(orders)):
        idxs.append(i)
    for i in range(1, len(idxs)):
        var j = i
        while j > 0 and orders[idxs[j - 1]] > orders[idxs[j]]:
            var t = idxs[j - 1]
            idxs[j - 1] = idxs[j]
            idxs[j] = t
            j -= 1
    return idxs^


def _run_flex_order(orders: List[Int32]) raises:
    var store = LayoutStore()
    store.begin_commit()
    var ks = List[SlotId]()
    for i in range(len(orders)):
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_size(Len.length(10), Len.length(20))
        s.set_order(orders[i])
        ks.append(add_leaf(store, UInt64(i + 2), s^))
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_size(Len.length(Float32(len(orders)) * 10), Len.length(20))
    var root = add_node(store, 1, rs^, ks)
    layout_max(store, root)
    var expected = _stable_order(orders)
    for pos in range(len(expected)):
        var b = store.box_layout(ks[expected[pos]])
        approx(b.x, Float32(pos) * 10)
        approx(b.y, 0)
        approx(b.w, 10)


def test_flex_order_stability() raises:
    _run_flex_order(_sample_orders(16))
    _run_flex_order(_sample_orders(32))
    _run_flex_order(_sample_orders(40))
    var sorted_orders = List[Int32]()
    for v in range(-20, 20):
        sorted_orders.append(Int32(v))
    _run_flex_order(sorted_orders)


def _run_grid_order(orders: List[Int32]) raises:
    var col_x = List[Float32]()
    col_x.append(0)
    col_x.append(10)
    col_x.append(30)
    col_x.append(60)
    var col_w = List[Float32]()
    col_w.append(10)
    col_w.append(20)
    col_w.append(30)
    col_w.append(40)
    var store = LayoutStore()
    store.begin_commit()
    var ks = List[SlotId]()
    for i in range(len(orders)):
        var s = LayoutStyle.rune_base(FlexDirection.Row)
        s.set_order(orders[i])
        ks.append(add_leaf(store, UInt64(i + 2), s^))
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_width(Len.length(100))
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(10), Float32(0)))
    cols.append((Float32(20), Float32(0)))
    cols.append((Float32(30), Float32(0)))
    cols.append((Float32(40), Float32(0)))
    gs.set_grid_columns(cols)
    var autos = List[GridTrack]()
    autos.append(GridTrack.fixed(15))
    gs.set_grid_auto_rows(autos)
    var root = add_node(store, 1, gs^, ks)
    layout_max(store, root)
    var expected = _stable_order(orders)
    for pos in range(len(expected)):
        var b = store.box_layout(ks[expected[pos]])
        approx(b.x, col_x[pos % 4])
        approx(b.y, Float32(pos // 4) * 15)
        approx(b.w, col_w[pos % 4])
        approx(b.h, 15)


def test_grid_order_stability() raises:
    _run_grid_order(_sample_orders(32))
    _run_grid_order(_sample_orders(40))


def test_cache_relayout_same_result_and_invalidation() raises:
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(30, 20))
    var b = _leaf(store, 2, _sized(40, 10))
    var kids = List[SlotId]()
    kids.append(a)
    kids.append(b)
    var r = _root(store, kids, LayoutStyle.rune_base(FlexDirection.Row))
    _run(store, r, 200, 100)
    var first = store.last_computed
    assert_true(first > 0)
    var bx = store.box_layout(b)
    var cs0 = store.content_size(r)
    assert_true(cs0.width > 0)
    compute_layout(store, r, ASz(AvailableSpace.definite(200), AvailableSpace.definite(100)))
    assert_equal(store.last_computed, 0)  # root final entry hit
    assert_true(_near(store.box_layout(b).x, bx.x))
    # content_size / first_baseline now come from the cache entry (upstream semantics)
    assert_true(_near(store.content_size(r).width, cs0.width))
    store.mark_dirty_and_ancestors(b)
    compute_layout(store, r, ASz(AvailableSpace.definite(200), AvailableSpace.definite(100)))
    assert_true(store.last_computed > 0)


def test_scroll_row_auto_width_clamps_to_available() raises:
    # upstream FlexFitMin phase: auto-width flex row clamps to max(available, min-content)
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(102, 52))
    var b = _leaf(store, 2, _sized(22, 17))
    var kids = List[SlotId]()
    kids.append(a)
    kids.append(b)
    var st = LayoutStyle.rune_base(FlexDirection.Row)
    st.set_overflow(Overflow.Scroll, Overflow.Visible)
    var r = _root(store, kids, st^)
    _run(store, r, 120, 250)
    assert_true(_near(store.box_layout(r).w, 120))
    assert_true(_near(store.content_size(r).width, 124))


def test_has_cached_layout_after_compute_and_mark_dirty() raises:
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(30, 20))
    var b = _leaf(store, 2, _sized(40, 10))
    var kids = List[SlotId]()
    kids.append(a)
    kids.append(b)
    var r = _root(store, kids, LayoutStyle.rune_base(FlexDirection.Row))
    assert_false(store.has_cached_layout(r))
    _run(store, r, 200, 100)
    assert_true(store.has_cached_layout(r))
    store.mark_dirty_and_ancestors(b)
    assert_false(store.has_cached_layout(r))


def _dgi_box(mut store: LayoutStore, key: UInt64, kids: List[SlotId], var st: LayoutStyle) -> SlotId:
    var m = store.begin_children()
    for k in kids:
        store.push_child(k)
    return store.sync_node(key, UInt32(key), st^, False, UInt64(0), False, m, False).slot


def _dgi_info(store: LayoutStore, id: SlotId) raises -> DetailedGridInfo:
    var o = store.detailed_grid_info(id)
    assert_true(Bool(o))
    return o.value().copy()


def _dgi_mark_all_dirty(mut store: LayoutStore):
    """Stands in for upstream `mark_all_dirty`: drops every cache entry and dirties every slot."""
    store.clear_all_caches()
    for i in range(len(store.dirty)):
        store.dirty[i] = True


def _assert_collapsed(got: List[Tuple[Int, Int]], first: Int, count: Int) raises:
    """Every collapsed range is one track: `(first + i, first + i + 1)`."""
    assert_equal(len(got), count)
    for i in range(count):
        assert_equal(got[i][0], first + i)
        assert_equal(got[i][1], first + i + 1)


def test_detailed_grid_info_reuses_allocations_and_clears_stale_fields() raises:
    """Port of `layout_tests.rs::detailed_grid_info_reuses_allocations_and_clears_stale_fields`, passes 1 to 3.

    Pass 4 (upgrading a `DetailedLayoutInfo::None` entry) is not ported: the port has no `None` arm.
    Pointer-identity checks (`as_ptr`) are dropped: they test Rust allocation reuse, not the values."""
    var store = LayoutStore()
    store.set_retain_grid_info(True)

    # Pass 1: negative + explicit (auto-fit with collapsed tracks) + positive implicit tracks.
    store.begin_commit()
    var s0 = LayoutStyle.rune_base(FlexDirection.Row)
    s0.set_grid_column(Line[GridPlacement](GridPlacement.span(1), GridPlacement.line(1)))
    s0.set_grid_row(Line[GridPlacement](GridPlacement.span(1), GridPlacement.line(1)))
    var c0 = _leaf(store, 10, s0^)

    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_grid_column(Line[GridPlacement](GridPlacement.line(1), GridPlacement.auto()))
    s1.set_grid_row(Line[GridPlacement](GridPlacement.line(1), GridPlacement.auto()))
    var c1 = _leaf(store, 11, s1^)

    var s2 = LayoutStyle.rune_base(FlexDirection.Row)
    s2.set_grid_column(Line[GridPlacement](GridPlacement.line(8), GridPlacement.auto()))
    s2.set_grid_row(Line[GridPlacement](GridPlacement.line(7), GridPlacement.auto()))
    var c2 = _leaf(store, 12, s2^)

    var s3 = LayoutStyle.rune_base(FlexDirection.Row)
    s3.set_grid_column(Line[GridPlacement](GridPlacement.line(2), GridPlacement.auto()))
    s3.set_grid_row(Line[GridPlacement](GridPlacement.line(2), GridPlacement.auto()))
    var c3 = _leaf(store, 13, s3^)

    var gs1 = LayoutStyle.rune_base(FlexDirection.Row)
    gs1.set_size(Len.length(600), Len.length(500))
    gs1.set_auto_fit_columns(100)
    gs1.set_auto_fit_rows(100)
    var auto_cols = List[GridTrack]()
    auto_cols.append(GridTrack.fixed(50))
    gs1.set_grid_auto_columns(auto_cols)
    var auto_rows = List[GridTrack]()
    auto_rows.append(GridTrack.fixed(25))
    gs1.set_grid_auto_rows(auto_rows)
    var kids1 = List[SlotId]()
    kids1.append(c0)
    kids1.append(c1)
    kids1.append(c2)
    kids1.append(c3)
    var root = _dgi_box(store, 1, kids1, gs1^)
    store.finish_flatten()
    compute_layout(store, root, ASz(AvailableSpace.max_content(), AvailableSpace.max_content()))

    var first = _dgi_info(store, root)
    assert_equal(Int(first.columns.negative_implicit_tracks), 1)
    assert_equal(Int(first.columns.explicit_tracks), 6)
    assert_equal(Int(first.columns.positive_implicit_tracks), 2)
    assert_equal(len(first.columns.positions), 9)
    _assert_collapsed(first.columns.collapsed_tracks, 3, 4)
    assert_equal(Int(first.rows.negative_implicit_tracks), 1)
    assert_equal(Int(first.rows.explicit_tracks), 5)
    assert_equal(Int(first.rows.positive_implicit_tracks), 2)
    assert_equal(len(first.rows.positions), 8)
    _assert_collapsed(first.rows.collapsed_tracks, 3, 3)
    assert_equal(len(first.items), 4)

    # Pass 2: dirty re-solve with identical shape gives identical values.
    _dgi_mark_all_dirty(store)
    compute_layout(store, root, ASz(AvailableSpace.max_content(), AvailableSpace.max_content()))
    var second = _dgi_info(store, root)
    assert_equal(Int(second.columns.explicit_tracks), Int(first.columns.explicit_tracks))
    assert_equal(len(second.columns.positions), len(first.columns.positions))
    for i in range(len(first.columns.positions)):
        approx(second.columns.positions[i].start, first.columns.positions[i].start)
        approx(second.columns.positions[i].end, first.columns.positions[i].end)
    assert_equal(len(second.rows.positions), len(first.rows.positions))
    assert_equal(len(second.items), len(first.items))

    # Pass 3: shrink the grid; stale negative, positive, collapsed and item fields must be cleared.
    store.begin_commit()
    var c_small = _leaf(store, 10, LayoutStyle.rune_base(FlexDirection.Row))
    var gs2 = LayoutStyle.rune_base(FlexDirection.Row)
    gs2.set_width(Len.length(100))
    var cols2 = List[Tuple[Float32, Float32]]()
    cols2.append((Float32(40), Float32(0)))
    cols2.append((Float32(60), Float32(0)))
    gs2.set_grid_columns(cols2)
    var rows2 = List[Tuple[Float32, Float32]]()
    rows2.append((Float32(30), Float32(0)))
    gs2.set_grid_rows(rows2)
    var kids2 = List[SlotId]()
    kids2.append(c_small)
    var root2 = _dgi_box(store, 1, kids2, gs2^)
    assert_equal(root2.id, root.id)
    store.finish_flatten()
    compute_layout(store, root, ASz(AvailableSpace.max_content(), AvailableSpace.max_content()))

    var shrunk = _dgi_info(store, root)
    assert_equal(Int(shrunk.columns.negative_implicit_tracks), 0)
    assert_equal(Int(shrunk.columns.explicit_tracks), 2)
    assert_equal(Int(shrunk.columns.positive_implicit_tracks), 0)
    assert_equal(len(shrunk.columns.positions), 2)
    approx(shrunk.columns.positions[0].start, 0)
    approx(shrunk.columns.positions[0].end, 40)
    approx(shrunk.columns.positions[1].start, 40)
    approx(shrunk.columns.positions[1].end, 100)
    assert_equal(len(shrunk.columns.collapsed_tracks), 0)
    assert_equal(Int(shrunk.rows.negative_implicit_tracks), 0)
    assert_equal(Int(shrunk.rows.explicit_tracks), 1)
    assert_equal(Int(shrunk.rows.positive_implicit_tracks), 0)
    assert_equal(len(shrunk.rows.positions), 1)
    approx(shrunk.rows.positions[0].start, 0)
    approx(shrunk.rows.positions[0].end, 30)
    assert_equal(len(shrunk.rows.collapsed_tracks), 0)
    assert_equal(len(shrunk.items), 1)
    assert_equal(Int(shrunk.items[0].row_start), 1)
    assert_equal(Int(shrunk.items[0].row_end), 2)
    assert_equal(Int(shrunk.items[0].column_start), 1)
    assert_equal(Int(shrunk.items[0].column_end), 2)


def test_restore_style_after_subtree_keeps_parent_cache_and_drops_grid_info() raises:
    # A restored child keeps its parent's cache, while `set_style_and_mark_ancestors` clears it.
    var store = LayoutStore()
    store.begin_commit()
    var a = _leaf(store, 1, _sized(30, 20))
    var kids = List[SlotId]()
    kids.append(a)
    var r = _root(store, kids, LayoutStyle.rune_base(FlexDirection.Row))
    _run(store, r, 200, 100)
    assert_true(store.has_cached_layout(r))
    store.restore_style_after_subtree(a, _sized(30, 20))
    assert_true(store.has_cached_layout(r))

    var store2 = LayoutStore()
    store2.begin_commit()
    var a2 = _leaf(store2, 1, _sized(30, 20))
    var kids2 = List[SlotId]()
    kids2.append(a2)
    var r2 = _root(store2, kids2, LayoutStyle.rune_base(FlexDirection.Row))
    _run(store2, r2, 200, 100)
    assert_true(store2.has_cached_layout(r2))
    store2.set_style_and_mark_ancestors(a2, _sized(31, 20))
    assert_false(store2.has_cached_layout(r2))

    # A grid slot restored to a flex style loses its detailed grid info.
    var store3 = LayoutStore()
    store3.set_retain_grid_info(True)
    store3.begin_commit()
    var gc = _leaf(store3, 2, _sized(10, 10))
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_size(Len.length(300), Len.length(100))
    var gcols = List[Tuple[Float32, Float32]]()
    gcols.append((Float32(100), Float32(0)))
    gcols.append((Float32(100), Float32(0)))
    gs.set_grid_columns(gcols)
    var gk = List[SlotId]()
    gk.append(gc)
    var g = _dgi_box(store3, 1, gk, gs^)
    _run(store3, g, 300, 100)
    assert_true(Bool(store3.detailed_grid_info(g)))
    store3.restore_style_after_subtree(g, LayoutStyle.rune_base(FlexDirection.Row))
    assert_false(Bool(store3.detailed_grid_info(g)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
