# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/grid.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS Grid solver integration tests (explicit, fr, minmax, auto-fit/fill, spans, dense, OOF).

Tests whose upstream versions need available-space dependent measure closures or retained grid info
use fixed measure sizes instead; the full behaviour is covered by the golden harness."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.geom import ASz, AvailableSpace, Line, Opt, Sz, asz_min_content
from rune_layout.length import Len, LenRect, GridTrack, GridPlacement
from rune_layout.types import FlexDirection, GridAutoFlow, AlignItems, AlignItemsKeyword, Overflow, BoxSizing, Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure
from rune_layout.solver import compute_layout
from rune_layout.grid import Occupancy
from rune_layout.testkit import (
    approx, auto_, px, pct, fixed_style, add_node, add_leaf, kids, layout_max, layout_def,
)


def _grid() -> LayoutStyle:
    return LayoutStyle.rune_base(FlexDirection.Row)


def test_grid_fixed_and_fr_and_gap() raises:
    var st = LayoutStore()
    st.begin_commit()
    var ks = List[SlotId]()
    for i in range(3):
        var s = _grid()
        s.set_height(px(30))
        ks.append(add_leaf(st, UInt64(i + 2), s^))
    var gs = _grid()
    gs.set_width(px(420))
    var tr = List[Tuple[Float32, Float32]]()
    tr.append((Float32(100), Float32(0)))
    tr.append((Float32(0), Float32(1)))
    tr.append((Float32(0), Float32(2)))
    gs.set_grid_columns(tr)
    gs.set_gap(10, 0)
    var root = add_node(st, 1, gs^, ks)
    layout_max(st, root)
    approx(st.box_layout(ks[0]).w, 100)
    approx(st.box_layout(ks[1]).w, 100)
    approx(st.box_layout(ks[2]).w, 200)
    approx(st.box_layout(ks[1]).x, 110)
    approx(st.box_layout(ks[2]).x, 220)


def test_grid_auto_fit_vs_auto_fill() raises:
    for fi in range(2):
        var fit = fi == 0
        var expected_w = Float32(600) if fit else Float32(200)
        var st = LayoutStore()
        st.begin_commit()
        var cs = _grid()
        cs.set_height(px(40))
        var child = add_leaf(st, 2, cs^)
        var gs = _grid()
        gs.set_width(px(600))
        if fit:
            gs.set_auto_fit_columns(200)
        else:
            gs.set_auto_fill_columns(200)
        var root = add_node(st, 1, gs^, kids(child))
        layout_max(st, root)
        approx(st.box_layout(child).w, expected_w)


def test_grid_full_column_span_and_dense_auto_placement() raises:
    var st = LayoutStore()
    st.begin_commit()
    var hs = _grid()
    hs.set_grid_column_full()
    hs.set_height(px(25))
    var hdr = add_leaf(st, 2, hs^)
    var a = _grid()
    a.set_grid_column(Line[GridPlacement](GridPlacement.line(2), GridPlacement.span(2)))
    a.set_height(px(20))
    var ca = add_leaf(st, 3, a^)
    var b = _grid()
    b.set_height(px(20))
    var cb = add_leaf(st, 4, b^)
    var gs = _grid()
    gs.set_width(px(300))
    gs.set_equal_columns(3)
    gs.set_grid_auto_flow(GridAutoFlow.RowDense)
    var root = add_node(st, 1, gs^, kids(hdr, ca, cb))
    layout_max(st, root)
    approx(st.box_layout(hdr).w, 300)
    approx(st.box_layout(hdr).y, 0)
    approx(st.box_layout(ca).x, 100)
    approx(st.box_layout(ca).w, 200)
    approx(st.box_layout(ca).y, 25)
    approx(st.box_layout(cb).x, 0)
    approx(st.box_layout(cb).y, 25)


def test_grid_intrinsic_auto_min_max_fit_content_and_multi_span() raises:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(1, 60, 20)
    var c1 = add_leaf(st, 2, _grid(), 1)
    var s2 = _grid()
    s2.set_grid_place(0, 2, 1, 1)
    s2.set_width(px(200))
    s2.set_height(px(10))
    var c2 = add_leaf(st, 3, s2^)
    var gs = _grid()
    var tr = List[GridTrack]()
    tr.append(GridTrack.auto())
    tr.append(GridTrack.auto())
    gs.set_grid_column_tracks(tr)
    var root = add_node(st, 1, gs^, kids(c1, c2))
    layout_max(st, root)
    approx(st.box_layout(root).w, 200)
    approx(st.box_layout(c1).w, 130)
    approx(st.box_layout(c2).w, 200)
    approx(st.box_layout(root).h, 30)


def test_grid_oof_child_and_detailed_grid_info() raises:
    var st = LayoutStore()
    st.set_retain_grid_info(True)
    st.begin_commit()
    var oof = _grid()
    oof.set_absolute_inset(LenRect(px(0), px(0), px(0), px(0)))
    oof.set_grid_column(Line[GridPlacement](GridPlacement.line(2), GridPlacement.line(4)))
    oof.set_grid_row(Line[GridPlacement](GridPlacement.line(1), GridPlacement.line(2)))
    var abs_c = add_leaf(st, 2, oof^)
    var gs = _grid()
    gs.set_size(px(300), px(100))
    var cols = List[Tuple[Float32, Float32]]()
    for _ in range(3):
        cols.append((Float32(100), Float32(0)))
    gs.set_grid_columns(cols)
    var rows = List[Tuple[Float32, Float32]]()
    for _ in range(2):
        rows.append((Float32(50), Float32(0)))
    gs.set_grid_rows(rows)
    var root = add_node(st, 1, gs^, kids(abs_c))
    layout_max(st, root)
    var al = st.box_layout(abs_c)
    approx(al.x, 100)
    approx(al.w, 200)
    approx(al.y, 0)
    approx(al.h, 50)
    # `U/tests/grid.rs`: the retained grid info records the explicit track counts.
    var info = st.detailed_grid_info(root)
    assert_true(Bool(info))
    assert_equal(Int(info.value().columns.explicit_tracks), 3)
    assert_equal(Int(info.value().rows.explicit_tracks), 2)


def test_grid_column_flow_auto_rows_negative_lines() raises:
    var st = LayoutStore()
    st.begin_commit()
    var s1 = _grid()
    s1.set_height(px(30))
    var a = add_leaf(st, 2, s1^)
    var s2 = _grid()
    s2.set_height(px(16))
    var b = add_leaf(st, 3, s2^)
    var s3 = _grid()
    s3.set_grid_column(Line[GridPlacement](GridPlacement.line(-2), GridPlacement.line(-1)))
    s3.set_align_self(AlignItems.new(AlignItemsKeyword.Stretch))
    var c = add_leaf(st, 4, s3^)
    var gs = _grid()
    gs.set_width(px(200))
    gs.set_equal_columns(2)
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(40), Float32(0)))
    gs.set_grid_rows(rows)
    var autos = List[GridTrack]()
    autos.append(GridTrack.fixed(25))
    autos.append(GridTrack.fixed(35))
    gs.set_grid_auto_rows(autos)
    var root = add_node(st, 1, gs^, kids(a, b, c))
    layout_max(st, root)
    approx(st.box_layout(c).x, 100)
    approx(st.box_layout(c).y, 40)
    approx(st.box_layout(c).h, 25)
    approx(st.box_layout(root).h, 65)

    # Column flow + dense
    var st2 = LayoutStore()
    st2.begin_commit()
    var k1 = _grid()
    k1.set_grid_row(Line[GridPlacement](GridPlacement.line(2), GridPlacement.line(3)))
    var c1 = add_leaf(st2, 2, k1^)
    var c2 = add_leaf(st2, 3, _grid())
    var gs2 = _grid()
    var rows2 = List[Tuple[Float32, Float32]]()
    rows2.append((Float32(50), Float32(0)))
    rows2.append((Float32(50), Float32(0)))
    gs2.set_grid_rows(rows2)
    var ac = List[GridTrack]()
    ac.append(GridTrack.fixed(80))
    gs2.set_grid_auto_columns(ac)
    gs2.set_grid_auto_flow(GridAutoFlow.ColumnDense)
    var r2 = add_node(st2, 1, gs2^, kids(c1, c2))
    layout_max(st2, r2)
    approx(st2.box_layout(c1).x, 0)
    approx(st2.box_layout(c1).y, 50)
    approx(st2.box_layout(c2).x, 0)
    approx(st2.box_layout(c2).y, 0)


def test_grid_auto_tracks_stretch_to_min_size() raises:
    var st = LayoutStore()
    st.begin_commit()
    var ks = List[SlotId]()
    for i in range(2):
        var s = _grid()
        s.set_min_width(px(40))
        s.set_height(px(20))
        ks.append(add_leaf(st, UInt64(10 + i), s^))
    var gs = _grid()
    var tr = List[GridTrack]()
    tr.append(GridTrack.auto())
    tr.append(GridTrack.auto())
    gs.set_grid_column_tracks(tr)
    gs.set_min_width(px(200))
    var grid = add_node(st, 2, gs^, ks)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_size(px(640), px(200))
    rs.set_align_items(AlignItems.new(AlignItemsKeyword.FlexStart))
    var root = add_node(st, 1, rs^, kids(grid))
    layout_def(st, root, 640, 200)
    approx(st.box_layout(grid).w, 200)
    approx(st.box_layout(ks[0]).w, 100)
    approx(st.box_layout(ks[1]).w, 100)


def _min_width_zero_case(fr_min_zero: Bool, set_min_zero: Bool) raises -> List[Float32]:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(1, 150, 20)
    st.set_measure_size(2, 158.34, 20)
    st.set_measure_size(3, 427.98, 20)
    var ks = List[SlotId]()
    for i in range(3):
        var s = LayoutStyle.rune_base(FlexDirection.Column)
        if set_min_zero:
            s.set_min_width(px(0))
        ks.append(add_leaf(st, UInt64(2 + i), s^, UInt64(1 + i)))
    var gs = _grid()
    gs.set_width(px(470))
    var tr = List[GridTrack]()
    if fr_min_zero:
        tr.append(GridTrack.minmax(GridTrack.fixed(0), GridTrack.fr(1)))
        tr.append(GridTrack.minmax(GridTrack.fixed(0), GridTrack.fr(1)))
    else:
        tr.append(GridTrack.fr(1))
        tr.append(GridTrack.fr(1))
    gs.set_grid_column_tracks(tr)
    gs.set_gap(8, 12)
    var root = add_node(st, 1, gs^, ks)
    layout_max(st, root)
    var out = List[Float32]()
    out.append(st.box_layout(ks[0]).w)
    out.append(st.box_layout(ks[1]).w)
    out.append(st.box_layout(ks[2]).w)
    out.append(st.box_layout(ks[1]).x)
    out.append(st.box_layout(ks[2]).y)
    return out^


def test_grid_auto_min_definite_width_honors_min_width_zero() raises:
    var r = _min_width_zero_case(False, True)
    approx(r[0], 231)
    approx(r[1], 231)
    approx(r[3], 239)
    approx(r[2], 231)
    approx(r[4], 32)
    var r2 = _min_width_zero_case(False, False)
    approx(r2[0], 427.98)
    approx(r2[1], 158.34)
    approx(r2[2], 427.98)
    var r3 = _min_width_zero_case(True, False)
    approx(r3[0], 231)
    approx(r3[1], 231)
    approx(r3[2], 231)


def test_grid_auto_min_preferred_width_scroll_container() raises:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(2, 300, 20)
    var s0 = LayoutStyle.rune_base(FlexDirection.Column)
    s0.set_width(px(120))
    s0.set_min_width(px(0))
    s0.set_height(px(20))
    var c0 = add_leaf(st, 2, s0^)
    var s1 = LayoutStyle.rune_base(FlexDirection.Column)
    s1.set_min_width(px(0))
    s1.set_height(px(20))
    var c1 = add_leaf(st, 3, s1^, 2)
    var gs = _grid()
    gs.set_width(px(200))
    gs.set_equal_columns(2)
    var root = add_node(st, 1, gs^, kids(c0, c1))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 120)
    approx(st.box_layout(c1).w, 80)
    approx(st.box_layout(c1).x, 120)

    # Scroll container has a 0 automatic minimum under MinContent.
    var st2 = LayoutStore()
    st2.begin_commit()
    st2.set_measure_size(1, 180, 40)
    st2.set_measure_size(2, 220, 40)
    var sa = LayoutStyle.rune_base(FlexDirection.Column)
    sa.set_overflow(Overflow.Hidden, Overflow.Hidden)
    var ca = add_leaf(st2, 2, sa^, 1)
    var sf = LayoutStyle.rune_base(FlexDirection.Column)
    sf.set_overflow(Overflow.Hidden, Overflow.Hidden)
    var cf = add_leaf(st2, 3, sf^, 2)
    var g = _grid()
    var tr = List[GridTrack]()
    tr.append(GridTrack.auto())
    tr.append(GridTrack.fr(1))
    g.set_grid_column_tracks(tr)
    var r2 = add_node(st2, 1, g^, kids(ca, cf))
    st2.finish_flatten()
    compute_layout(st2, r2, ASz(AvailableSpace.min_content(), AvailableSpace.min_content()))
    approx(st2.box_layout(r2).w, 0)
    approx(st2.box_layout(ca).w, 0)
    approx(st2.box_layout(cf).w, 0)

    # 0fr row collapses to 0 with scroll container and min-height 0.
    var st3 = LayoutStore()
    st3.begin_commit()
    st3.set_measure_size(1, 50, 90)
    st3.set_measure_size(2, 50, 120)
    var ssc = LayoutStyle.rune_base(FlexDirection.Column)
    ssc.set_overflow(Overflow.Hidden, Overflow.Hidden)
    var c_sc = add_leaf(st3, 2, ssc^, 1)
    var ssib = LayoutStyle.rune_base(FlexDirection.Column)
    ssib.set_min_height(px(0))
    var c_sib = add_leaf(st3, 3, ssib^, 2)
    var grow = _grid()
    grow.set_width(px(200))
    grow.set_equal_columns(2)
    var rt = List[GridTrack]()
    rt.append(GridTrack.fr(0))
    grow.set_grid_row_tracks(rt)
    var r3 = add_node(st3, 1, grow^, kids(c_sc, c_sib))
    layout_max(st3, r3)
    approx(st3.box_layout(r3).h, 0)
    approx(st3.box_layout(c_sc).h, 0)
    approx(st3.box_layout(c_sib).h, 0)


def test_grid_percent_child_with_min_width_zero_does_not_claim_full_width() raises:
    var st = LayoutStore()
    st.begin_commit()
    st.set_measure_size(1, 427.98, 20)
    st.set_measure_size(2, 158.34, 20)
    st.set_measure_size(3, 120, 20)
    var s0 = LayoutStyle.rune_base(FlexDirection.Column)
    s0.set_width(pct(1))
    s0.set_min_width(px(0))
    var c0 = add_leaf(st, 2, s0^, 1)
    var s1 = LayoutStyle.rune_base(FlexDirection.Column)
    s1.set_min_width(px(0))
    var c1 = add_leaf(st, 3, s1^, 2)
    var s2 = LayoutStyle.rune_base(FlexDirection.Column)
    s2.set_width(pct(1))
    var c2 = add_leaf(st, 4, s2^, 3)
    var gs = _grid()
    gs.set_width(px(470))
    gs.set_equal_columns(2)
    gs.set_gap(8, 12)
    var root = add_node(st, 1, gs^, kids(c0, c1, c2))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 231)
    approx(st.box_layout(c1).w, 231)
    approx(st.box_layout(c1).x, 239)
    approx(st.box_layout(c2).w, 231)
    approx(st.box_layout(c2).y, 32)


def test_grid_mixed_span_commits_non_flex_before_flex_tracks() raises:
    for rev in range(2):
        var st = LayoutStore()
        st.begin_commit()
        var sa = _grid()
        sa.set_grid_place(0, 2, 0, 1)
        sa.set_size(px(100), px(20))
        var a = add_leaf(st, 2, sa^)
        var sb = _grid()
        sb.set_grid_place(1, 2, 1, 1)
        sb.set_size(px(100), px(20))
        var b = add_leaf(st, 3, sb^)
        var gs = _grid()
        gs.set_width(px(160))
        var tr = List[GridTrack]()
        tr.append(GridTrack.auto())
        tr.append(GridTrack.auto())
        tr.append(GridTrack.fr(1))
        gs.set_grid_column_tracks(tr)
        var ordered = kids(b, a) if rev == 1 else kids(a, b)
        var root = add_node(st, 1, gs^, ordered)
        layout_max(st, root)
        approx(st.box_layout(a).x, 0)
        approx(st.box_layout(b).x, 50)
        approx(st.box_layout(root).w, 160)


def _fit_measure(a: MeasureArgs) -> Sz:
    """Leaf (ctx 1) for grid_fit_content_track: min-content 80, otherwise 300 wide."""
    if a.ctx != 1:
        return Sz(0.0, 0.0)
    if a.avail.width.is_min_content():
        return Sz(80.0, 20.0)
    return Sz(300.0, 20.0)


def test_grid_fit_content_track() raises:
    var st = LayoutStore()
    st.set_leaf_measure(LeafMeasure(_fit_measure))
    st.begin_commit()
    var c = add_leaf(st, 2, _grid(), 1)
    var gs = _grid()
    gs.set_width(px(500))
    var tr = List[GridTrack]()
    tr.append(GridTrack.fit_content_px(150))
    tr.append(GridTrack.fr(1))
    gs.set_grid_column_tracks(tr)
    var root = add_node(st, 1, gs^, kids(c))
    layout_max(st, root)
    approx(st.box_layout(c).w, 150)


def _auto_leaf(case_i: Int, idx: Int) -> Tuple[Float32, Float32]:
    """Upstream `leaves` table of grid_auto_width_fr_hugs_content: (min-content, max-content) width per leaf."""
    if case_i == 1:
        if idx == 0:
            return (Float32(10.0), Float32(20.0))
        return (Float32(15.0), Float32(80.0))
    if case_i == 2:
        return (Float32(10.0), Float32(50.0))
    return (Float32(28.0), Float32(14.0))


def _auto_grid_measure(a: MeasureArgs) -> Sz:
    """Erased leaf measure; ctx = 100 * case + 10 + leaf index, so the case table is reachable without closures."""
    if a.ctx == 0:
        return Sz(0.0, 0.0)
    var case_i = Int(a.ctx) // 100
    var idx = Int(a.ctx) % 100 - 10
    var mm = _auto_leaf(case_i, idx)
    var w = mm[0] if a.avail.width.is_min_content() else mm[1]
    return Sz(w, 14.0)


def _auto_width_case(
    case_i: Int, parent_w: Float32, align: AlignItems, max_w: Float32
) raises -> Tuple[Float32, Float32, Float32, Float32]:
    """Returns (grid.w, grid.h, item0.w, item1.w) for one equal_columns(2) grid case."""
    var st = LayoutStore()
    st.set_leaf_measure(LeafMeasure(_auto_grid_measure))
    st.begin_commit()
    var items = List[SlotId]()
    for i in range(2):
        var leaf = add_leaf(st, UInt64(10 + i), _grid(), UInt64(100 * case_i + 10 + i))
        var is_ = _grid()
        is_.set_min_width(px(_auto_leaf(case_i, i)[0]))
        is_.set_height(px(28))
        is_.set_flex_grow(1.0)
        items.append(add_node(st, UInt64(4 + i), is_^, kids(leaf)))
    var gs = _grid()
    gs.set_height(px(28))
    gs.set_equal_columns(2)
    if max_w > 0.0:
        gs.set_max_width(px(max_w))
    var grid = add_node(st, 2, gs^, items)
    var rs = LayoutStyle.rune_base(FlexDirection.Column)
    rs.set_size(px(parent_w), px(320))
    rs.set_align_items(align)
    var root = add_node(st, 1, rs^, kids(grid))
    layout_def(st, root, parent_w, 320)
    var g = st.box_layout(grid)
    return (g.w, g.h, st.box_layout(items[0]).w, st.box_layout(items[1]).w)


def test_grid_auto_width_fr_hugs_content_and_respects_expansion_space() raises:
    var fs = AlignItems.new(AlignItemsKeyword.FlexStart)
    var r0 = _auto_width_case(0, 640.0, fs, 0.0)
    approx(r0[0], 56)
    approx(r0[1], 28)
    approx(r0[2], 28)
    approx(r0[3], 28)

    var r1 = _auto_width_case(1, 640.0, fs, 0.0)
    approx(r1[0], 160)
    approx(r1[2], 80)
    approx(r1[3], 80)

    var r2 = _auto_width_case(2, 640.0, fs, 40.0)
    approx(r2[0], 40)
    approx(r2[2], 20)
    approx(r2[3], 20)

    var r3 = _auto_width_case(0, 640.0, AlignItems.new(AlignItemsKeyword.Stretch), 0.0)
    approx(r3[0], 640)
    approx(r3[2], 320)
    approx(r3[3], 320)


def _verify_occ(occ: Occupancy, marked: List[Tuple[Int, Int]], stride: Int, rows: Int) raises:
    assert_equal(occ.stride, stride)
    assert_equal(occ.rows, rows)
    for r in range(rows):
        for c in range(stride):
            var want = False
            for k in range(len(marked)):
                if marked[k][0] == r and marked[k][1] == c:
                    want = True
            assert_equal(not occ.is_free(c, c + 1, r, r + 1), want)


def test_occupancy_ensure_widens_in_place_across_word_boundaries() raises:
    var occ = Occupancy(8, 20)
    var marked = List[Tuple[Int, Int]]()
    for r in range(20):
        for c in range(8):
            if (r * 7 + c * 3) % 5 == 0 or (r == 0 and c == 7) or (c == 0 and r % 2 == 1):
                occ.mark(c, c + 1, r, r + 1)
                marked.append((r, c))
    _verify_occ(occ, marked, 8, 20)
    var steps = List[Tuple[Int, Int]]()
    steps.append((8, 16))
    steps.append((16, 64))
    steps.append((64, 128))
    for si in range(len(steps)):
        var prev = steps[si][0]
        var nxt = steps[si][1]
        occ.ensure(nxt, 20)
        _verify_occ(occ, marked, nxt, 20)
        var rs = List[Int]()
        rs.append(0)
        rs.append(1)
        rs.append(7)
        rs.append(13)
        rs.append(19)
        for ri in range(len(rs)):
            var cs = List[Int]()
            cs.append(prev)
            cs.append((prev + nxt) // 2)
            cs.append(nxt - 1)
            cs.append(63)
            cs.append(64)
            for ci in range(len(cs)):
                if cs[ci] < nxt and (rs[ri] + cs[ci]) % 2 == 0:
                    occ.mark(cs[ci], cs[ci] + 1, rs[ri], rs[ri] + 1)
                    marked.append((rs[ri], cs[ci]))
        _verify_occ(occ, marked, nxt, 20)
    occ.ensure(64, 10)
    occ.ensure(128, 20)
    _verify_occ(occ, marked, 128, 20)

    var grown = Occupancy(3, 20)
    var m2 = List[Tuple[Int, Int]]()
    for r in range(20):
        for c in range(3):
            if (r + c * 2) % 3 != 1:
                grown.mark(c, c + 1, r, r + 1)
                m2.append((r, c))
    var cases = List[Tuple[Int, Int, Int, Int]]()
    cases.append((4, 20, 6, 20))
    cases.append((13, 20, 13, 20))
    cases.append((65, 20, 65, 20))
    cases.append((130, 25, 130, 25))
    for k in range(len(cases)):
        grown.ensure(cases[k][0], cases[k][1])
        _verify_occ(grown, m2, cases[k][2], cases[k][3])
        grown.mark(cases[k][2] - 1, cases[k][2], cases[k][3] - 1, cases[k][3])
        m2.append((cases[k][3] - 1, cases[k][2] - 1))
    _verify_occ(grown, m2, 130, 25)

    var empty = Occupancy(2, 0)
    empty.ensure(8, 3)
    _verify_occ(empty, List[Tuple[Int, Int]](), 8, 3)


def _finite_box(st: LayoutStore, id: SlotId) raises:
    var b = st.box_layout(id)
    assert_true(abs(b.x) < 1e30 and abs(b.y) < 1e30 and abs(b.w) < 1e30 and abs(b.h) < 1e30)


def _lg(a: GridPlacement, b: GridPlacement) -> Line[GridPlacement]:
    return Line[GridPlacement](a, b)


def test_extreme_grid_lines_and_u16_max_spans_terminate() raises:
    var st = LayoutStore()
    st.begin_commit()
    var maxv = Int32(32767)
    var minv = Int32(-32768)
    var big = Int32(65535)
    var cols = List[Line[GridPlacement]]()
    var rows = List[Line[GridPlacement]]()
    cols.append(_lg(GridPlacement.line(maxv), GridPlacement.line(maxv)))
    rows.append(_lg(GridPlacement.line(maxv), GridPlacement.span(big)))
    cols.append(_lg(GridPlacement.line(minv), GridPlacement.line(minv)))
    rows.append(_lg(GridPlacement.line(minv), GridPlacement.line(minv)))
    cols.append(_lg(GridPlacement.line(1), GridPlacement.span(big)))
    rows.append(_lg(GridPlacement.line(2), GridPlacement.line(3)))
    cols.append(_lg(GridPlacement.line(2), GridPlacement.line(3)))
    rows.append(_lg(GridPlacement.span(big), GridPlacement.line(1)))
    cols.append(_lg(GridPlacement.line(maxv), GridPlacement.auto()))
    rows.append(_lg(GridPlacement.auto(), GridPlacement.line(minv)))
    cols.append(_lg(GridPlacement.auto(), GridPlacement.span(big)))
    rows.append(_lg(GridPlacement.auto(), GridPlacement.auto()))
    var ks = List[SlotId]()
    for i in range(len(cols)):
        var s = _grid()
        s.set_grid_column(cols[i])
        s.set_grid_row(rows[i])
        ks.append(add_leaf(st, UInt64(i + 2), s^))
    var gs = _grid()
    var gc = List[Tuple[Float32, Float32]]()
    gc.append((Float32(10), Float32(0)))
    gc.append((Float32(0), Float32(1)))
    gs.set_grid_columns(gc)
    var ac = List[GridTrack]()
    ac.append(GridTrack.fixed(10))
    gs.set_grid_auto_columns(ac)
    var ar = List[GridTrack]()
    ar.append(GridTrack.fixed(10))
    ar.append(GridTrack.fixed(12))
    gs.set_grid_auto_rows(ar)
    var root = add_node(st, 1, gs^, ks)
    layout_max(st, root)
    for k in ks:
        _finite_box(st, k)

    # 4,200-item grids in row and column flow terminate at the 4,096-track boundary.
    for flow_i in range(2):
        var is_row = flow_i == 0
        var st2 = LayoutStore()
        st2.begin_commit()
        var many = List[SlotId]()
        for i in range(4200):
            many.append(add_leaf(st2, UInt64(i + 2), _grid()))
        var g = _grid()
        if is_row:
            g.set_grid_auto_flow(GridAutoFlow.Row)
            g.set_width(px(100))
            var c1 = List[Tuple[Float32, Float32]]()
            c1.append((Float32(0), Float32(1)))
            g.set_grid_columns(c1)
            var a1 = List[GridTrack]()
            a1.append(GridTrack.fixed(10))
            a1.append(GridTrack.fixed(12))
            g.set_grid_auto_rows(a1)
        else:
            g.set_grid_auto_flow(GridAutoFlow.Column)
            g.set_height(px(100))
            var r1 = List[Tuple[Float32, Float32]]()
            r1.append((Float32(0), Float32(1)))
            g.set_grid_rows(r1)
            var a2 = List[GridTrack]()
            a2.append(GridTrack.fixed(10))
            a2.append(GridTrack.fixed(12))
            g.set_grid_auto_columns(a2)
        var r = add_node(st2, 1, g^, many)
        layout_max(st2, r)
        _finite_box(st2, many[0])
        _finite_box(st2, many[4199])

    # Oversized explicit track lists are clamped (no OOM / hang).
    var st3 = LayoutStore()
    st3.begin_commit()
    var only = add_leaf(st3, 2, _grid())
    var tracks = List[GridTrack]()
    for i in range(4200):
        tracks.append(GridTrack.fixed(2) if i == 0 else GridTrack.fixed(1))
    var gse = _grid()
    gse.set_grid_column_tracks(tracks)
    var rte = add_node(st3, 1, gse^, kids(only))
    layout_max(st3, rte)
    _finite_box(st3, only)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
