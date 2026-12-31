# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/style_track_bounds.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Grid track bounds, `set_grid_cell` clamping and track-builder caps (upstream style_track_bounds.rs, step 60.7).

Ported: `set_grid_cell_clamps_i16_boundary_and_usize_max_without_overflow_or_negative_lines` (full),
and the first two thirds of `track_builders_and_repeat_count_cap_at_max_grid_tracks_without_oom`
(builders, repeat caps and the uniform-grid implicit-row case).

Not ported, with reasons:
- Raw `Style` / `from_style` / `from_style_ref` inputs (the tail of the track-builders test, and
  `from_style_ref_caps_...`, `zero_min_auto_repeat_...`, `grid_auto_track_setters_...`): the Mojo port has
  no `Style` struct or `from_style`, and no `grid_style()` accessor (read `style.grid` fields instead).
- `take_box_placement_...`: the Mojo port has no `take_box_placement`.
- `multi_span_4096_...`: ported in two tests, the sparse-span part (`test_multi_span_4096_sparse_spans_...`) and
  the fit-content part (`test_multi_span_4096_staggered_fit_content_...`), whose width-dependent measure closure
  is passed as an erased `LeafMeasure` (`rune_port_rt.dyn_fn.DynFn1`) through `LayoutStore.set_leaf_measure`.
- `grid_measure_sanitizes_...`, `zero_min_auto_repeat_...`: not ported yet (closure-based measure and
  `from_style` inputs respectively).
- `grid_negative_baseline_...`: needs a per-context baseline measure closure (Mojo 1.3 has no closures).
- Auto-track setter caps in the track-builders test (`set_grid_auto_columns/rows` with more than
  `MAX_GRID_TRACKS` entries): the Mojo setters copy the list without clamping (style.mojo is not owned by
  this step), so those assertions are left out.
- The `rejected` / `valid_fit` lists use `from_style`, so they are left out too.
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.length import GridTrack, GridPlacement, GridPlacementKind, Line, MAX_GRID_TRACKS, evenly_sized_tracks
from rune_layout.types import FlexDirection, Display
from rune_layout.style import LayoutStyle
from rune_layout.geom import Sz
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure
from rune_layout.testkit import approx, add_node, add_leaf, layout_max, kids, px


def _place_eq(a: Line[GridPlacement], line_idx: Int, span_n: Int) -> Bool:
    return (
        a.start.kind == GridPlacementKind.Line
        and Int(a.start.value) == line_idx
        and a.end.kind == GridPlacementKind.Span
        and Int(a.end.value) == span_n
    )


def test_set_grid_cell_clamps_i16_boundary_and_int_max_without_overflow_or_negative_lines() raises:
    var cases = List[Int]()
    cases.append(0)
    cases.append(1)
    cases.append(7)
    cases.append(32764)
    cases.append(32765)
    cases.append(32766)
    cases.append(32767)
    cases.append(65535)
    cases.append(1 << 40)
    cases.append(Int.max)
    for col in cases:
        var cell = LayoutStyle.rune_base(FlexDirection.Row)
        cell.set_grid_cell(col)
        var placed = LayoutStyle.rune_base(FlexDirection.Row)
        placed.set_grid_place(col, 1, 0, 1)

        var expected = min(col, 32766) + 1
        assert_true(expected >= 1)
        assert_true(_place_eq(cell.grid_column, expected, 1), "grid_column for col")
        assert_true(_place_eq(cell.grid_row, 1, 1), "grid_row for col")
        assert_true(_place_eq(cell.grid_column, Int(placed.grid_column.start.value), 1), "matches set_grid_place")
        assert_true(_place_eq(cell.grid_row, Int(placed.grid_row.start.value), 1), "row matches set_grid_place")


def test_track_builders_and_repeat_count_cap_at_max_grid_tracks_without_oom() raises:
    assert_equal(MAX_GRID_TRACKS, 4096)
    assert_equal(len(evenly_sized_tracks(0)), 1)
    assert_equal(len(evenly_sized_tracks(1)), 1)
    assert_equal(len(evenly_sized_tracks(Int.max)), MAX_GRID_TRACKS)

    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_equal_columns(0)
    assert_equal(s.grid.cols.explicit_len(), 1)
    s.set_equal_columns(Int.max)
    assert_equal(s.grid.cols.explicit_len(), MAX_GRID_TRACKS)
    s.set_equal_rows(0)
    assert_equal(s.grid.rows.explicit_len(), 1)
    s.set_equal_rows(Int.max)
    assert_equal(s.grid.rows.explicit_len(), MAX_GRID_TRACKS)

    var over = MAX_GRID_TRACKS + 512
    var pairs = List[Tuple[Float32, Float32]]()
    var tracks = List[GridTrack]()
    for _ in range(over):
        pairs.append((Float32(10.0), Float32(1.0)))
        tracks.append(GridTrack.fixed(5.0))
    s.set_grid_columns(pairs)
    assert_equal(s.grid.cols.explicit_len(), MAX_GRID_TRACKS)
    s.set_grid_rows(pairs)
    assert_equal(s.grid.rows.explicit_len(), MAX_GRID_TRACKS)
    s.set_grid_column_tracks(tracks)
    assert_equal(s.grid.cols.explicit_len(), MAX_GRID_TRACKS)
    s.set_grid_row_tracks(tracks)
    assert_equal(s.grid.rows.explicit_len(), MAX_GRID_TRACKS)

    # Uniform grid still allows more than MAX_GRID_TRACKS implicit rows when backed by `auto_rows`.
    var count = MAX_GRID_TRACKS + 100
    var st = LayoutStore()
    st.begin_commit()
    var kids = List[SlotId]()
    for i in range(count):
        kids.append(add_leaf(st, UInt64(i + 2), LayoutStyle.rune_base(FlexDirection.Row)))
    var last = kids[count - 1]
    var ug = LayoutStyle.rune_base(FlexDirection.Row)
    var one_col = List[GridTrack]()
    one_col.append(GridTrack.fixed(20.0))
    ug.set_grid_column_tracks(one_col)
    var two = List[GridTrack]()
    two.append(GridTrack.fixed(2.0))
    ug.set_grid_auto_rows(two)
    var root = add_node(st, 1, ug^, kids)
    layout_max(st, root)
    approx(st.box_layout(root).h, Float32(count) * 2.0)
    approx(st.box_layout(last).y, Float32(count - 1) * 2.0)


def test_multi_span_4096_sparse_spans_skip_empty_intermediate_spans() raises:
    var st = LayoutStore()
    st.set_retain_grid_info(True)
    st.begin_commit()
    var s0 = LayoutStyle.rune_base(FlexDirection.Row)
    s0.set_grid_place(0, 1, 0, 1)
    s0.set_size(px(10.0), px(10.0))
    var c0 = add_leaf(st, 2, s0^)
    var s1 = LayoutStyle.rune_base(FlexDirection.Row)
    s1.set_grid_column(Line[GridPlacement](GridPlacement.line(1), GridPlacement.span(Int32(MAX_GRID_TRACKS))))
    s1.set_grid_row(Line[GridPlacement](GridPlacement.line(2), GridPlacement.span(1)))
    s1.set_size(px(4106.0), px(10.0))
    var c1 = add_leaf(st, 3, s1^)
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_display(Display.Grid)
    var auto_one = List[GridTrack]()
    auto_one.append(GridTrack.auto())
    gs.set_grid_auto_columns(auto_one.copy())
    gs.set_grid_auto_rows(auto_one)
    var root = add_node(st, 1, gs^, kids(c0, c1))
    layout_max(st, root)
    var info = st.detailed_grid_info(root)
    assert_true(Bool(info))
    var pos = info.value().columns.positions.copy()
    assert_equal(len(pos), MAX_GRID_TRACKS)
    approx(pos[0].end - pos[0].start, 11.0)
    approx(pos[1].end - pos[1].start, 1.0)
    approx(pos[MAX_GRID_TRACKS - 1].end - pos[MAX_GRID_TRACKS - 1].start, 1.0)
    approx(st.box_layout(root).w, 4106.0)
    approx(st.box_layout(c1).w, 4106.0)


def test_multi_span_4096_staggered_fit_content_distribution() raises:
    # 511 halving `fit-content` tracks + 1 `auto` track require 10 clamping passes (> old cap 8).
    comptime BITS = 9
    var total_tracks = 1 << BITS
    var total_width = Float32(total_tracks) * 16.0
    var tracks = List[GridTrack]()
    var expected = List[Float32]()
    var cum = Float32(0.0)
    var share = Float32(16.0)
    for p in range(BITS):
        var group = 1 << (BITS - 1 - p)
        var cap = cum + 1.0
        for _ in range(group):
            tracks.append(GridTrack.fit_content_px(cap))
            expected.append(cap)
        cum += share
        share -= 1.0
    tracks.append(GridTrack.auto())
    expected.append(cum + share)

    var st = LayoutStore()
    st.set_retain_grid_info(True)
    st.begin_commit()
    var sp = LayoutStyle.rune_base(FlexDirection.Row)
    sp.set_grid_place(0, total_tracks, 0, 1)
    var spanner = add_leaf(st, 2, sp^, measure=1)
    var gfc = LayoutStyle.rune_base(FlexDirection.Row)
    gfc.set_grid_column_tracks(tracks)
    var rows = List[Tuple[Float32, Float32]]()
    rows.append((Float32(20.0), Float32(0.0)))
    gfc.set_grid_rows(rows)
    var root = add_node(st, 1, gfc^, kids(spanner))

    def measure(a: MeasureArgs) {var total_width} -> Sz:
        if a.ctx == 1:
            return Sz(total_width if a.avail.width.is_max_content() else Float32(0.0), 20.0)
        return Sz(0.0, 0.0)

    st.set_leaf_measure(LeafMeasure(measure))
    layout_max(st, root)
    var info = st.detailed_grid_info(root)
    assert_true(Bool(info))
    var pos = info.value().columns.positions.copy()
    assert_equal(len(pos), total_tracks)
    for i in range(total_tracks):
        var got = pos[i].end - pos[i].start
        assert_true(abs(got - expected[i]) <= 1e-2, String("col ", i, ": expected ", expected[i], ", got ", got))
    approx(st.box_layout(root).w, total_width)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
