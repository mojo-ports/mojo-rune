# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cursor_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.breaker.mod import (
    GlyphSliceRecord,
    LineRecord,
    VisualItem,
)
from rune_text.engine.shaped.mod import (
    ShapedCluster,
    ShapedInlineBox,
    ShapedParagraph,
    ShapedRun,
)
from rune_text.engine.unicode import Whitespace
from rune_text.engine.views.mod import get
from rune_text.layout.cursor.mod import (
    Cursor,
    cursor_from_point,
    cursor_geometry,
    line_edge_with_affinity,
    move_line,
    move_line_strict,
)
from rune_text.layout.cursor.selection import (
    new_range_box_cache,
    range_boxes,
    range_boxes_cached_into,
    line_stops,
    space_ahead,
    visual_step,
)
from rune_text_types.engine_types import (
    BidiLevel,
    BoundingBox,
    BreakReason,
    InlineBox,
)
from rune_text_types.tt_span import PILL_BOX


def sample_ltr_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(3, BidiLevel(0), False)
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 97, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1, 1, 4.0, 98, 1, True, Whitespace.Space, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            2, 1, 6.0, 99, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(
            0,
            3,
            0,
            3,
            0,
            3,
            0,
            0,
            12.0,
            15.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    layout.items.append(VisualItem.text_run(0.0, 15.0, 0, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 3))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.NoBreak, 0.0, 8.0, 12.0, 15.0
        ).with_byte_range(0, 3)
    )
    layout.width = 15.0
    layout.full_width = 15.0
    return layout^


def sample_wrapped_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(4, BidiLevel(0), False)
    for i in range(4):
        layout.shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i),
                1,
                5.0,
                UInt32(97 + i),
                1,
                True,
                Whitespace.None_,
                False,
                False,
                False,
                True,
            )
        )
    layout.shaped.runs.append(
        ShapedRun(
            0,
            4,
            0,
            4,
            0,
            4,
            0,
            0,
            12.0,
            20.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    layout.items.append(VisualItem.text_run(0.0, 10.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.text_run(0.0, 10.0, 1, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    layout.glyph_slices.append(GlyphSliceRecord(0, 2, 4))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.Regular, 0.0, 8.0, 12.0, 10.0
        ).with_byte_range(0, 2)
    )
    layout.lines.append(
        LineRecord.new(
            1, 1, BreakReason.NoBreak, 12.0, 20.0, 24.0, 10.0
        ).with_byte_range(2, 4)
    )
    layout.width = 10.0
    layout.full_width = 10.0
    return layout^


def sample_rtl_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(2, BidiLevel(1), False)
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 97, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1, 1, 5.0, 98, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(
            0,
            2,
            0,
            2,
            0,
            2,
            0,
            0,
            12.0,
            10.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(1),
            False,
            0,
        )
    )
    layout.items.append(VisualItem.text_run(0.0, 10.0, 0, 0, BidiLevel(1)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.NoBreak, 0.0, 8.0, 12.0, 10.0
        ).with_byte_range(0, 2)
    )
    layout.width = 10.0
    layout.full_width = 10.0
    return layout^


def sample_multibyte_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(3, BidiLevel(0), False)
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0,
            2,
            8.0,
            0xE9,
            1,
            True,
            Whitespace.None_,
            False,
            False,
            False,
            True,
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            2, 1, 5.0, 97, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(
            0,
            3,
            0,
            2,
            0,
            2,
            0,
            0,
            12.0,
            13.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    layout.items.append(VisualItem.text_run(0.0, 13.0, 0, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.NoBreak, 0.0, 8.0, 12.0, 13.0
        ).with_byte_range(0, 3)
    )
    layout.width = 13.0
    layout.full_width = 13.0
    return layout^


def sample_explicit_break_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(2, BidiLevel(0), False)
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 97, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1,
            1,
            0.0,
            10,
            0,
            False,
            Whitespace.Newline,
            False,
            False,
            False,
            True,
        )
    )
    layout.shaped.runs.append(
        ShapedRun(
            0,
            2,
            0,
            2,
            0,
            2,
            0,
            0,
            12.0,
            5.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    layout.items.append(VisualItem.text_run(0.0, 5.0, 0, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.Explicit, 0.0, 8.0, 12.0, 5.0
        ).with_byte_range(0, 2)
    )
    layout.width = 5.0
    layout.full_width = 5.0
    return layout^


def sample_pill_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(3, BidiLevel(0), False)
    var leading = InlineBox.new(PILL_BOX | UInt64(2), 0, 5.0, 5.0)
    var trailing = InlineBox.new(PILL_BOX | UInt64(3), 2, 3.0, 5.0)
    layout.shaped.inline_boxes.append(
        ShapedInlineBox(leading, BidiLevel(0), 0, 2.0, 3.0, 0.0)
    )
    layout.shaped.inline_boxes.append(
        ShapedInlineBox(trailing, BidiLevel(0), 0, 2.0, 3.0, 0.0)
    )
    layout.items.append(VisualItem.inline_box(0.0, 5.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(5.0, 3.0, 1, 0, BidiLevel(0)))
    layout.lines.append(
        LineRecord.new(
            0, 2, BreakReason.NoBreak, 0.0, 8.0, 12.0, 8.0
        ).with_byte_range(0, 3)
    )
    layout.width = 8.0
    layout.full_width = 8.0
    return layout^


def test_empty_layout_cursor_is_zero_and_downstream() raises:
    var layout = BrokenParagraph.empty()
    var cursor = Cursor.from_byte_index(layout, 5, Affinity.Upstream)
    assert_equal(cursor.index(), 0)
    assert_equal(cursor.affinity().value(), Affinity.Downstream.value())


def test_empty_layout_hit_and_geometry_are_default() raises:
    var layout = BrokenParagraph.empty()
    var cursor = cursor_from_point(layout, 20.0, 30.0)
    assert_equal(cursor.index(), 0)
    assert_equal(cursor.affinity().value(), Affinity.Downstream.value())
    var actual = cursor_geometry(cursor, layout, 2.0)
    var expected = BoundingBox.default()
    assert_equal(actual.x0, expected.x0)
    assert_equal(actual.y0, expected.y0)
    assert_equal(actual.x1, expected.x1)
    assert_equal(actual.y1, expected.y1)


def test_empty_selection_and_cursor_step_return_no_geometry() raises:
    var layout = BrokenParagraph.empty()
    assert_equal(len(range_boxes(layout, 0, 4, False)), 0)
    var cache = new_range_box_cache()
    var rects = List[Tuple[BoundingBox, UInt]]()
    range_boxes_cached_into(cache, layout, UInt(0), 0, 4, False, rects)
    assert_equal(len(rects), 0)
    assert_false(visual_step(layout, 0, Affinity.Downstream, True, False))


def test_ltr_cursor_geometry_hit_testing_and_visual_stops() raises:
    var layout = sample_ltr_layout()
    var at_space = Cursor.from_byte_index(layout, 1, Affinity.Downstream)
    assert_equal(at_space.index(), 1)
    var box = cursor_geometry(at_space, layout, 1.0)
    assert_equal(box.x0, 5.0)
    assert_equal(box.y0, 0.0)
    assert_equal(box.y1, 12.0)
    var at_leading = cursor_from_point(layout, 2.0, 5.0)
    var at_trailing = cursor_from_point(layout, 3.0, 5.0)
    assert_equal(at_leading.index(), 0)
    assert_equal(at_trailing.index(), 1)
    var line = get(layout, 0).value()
    var stops = line_stops(line, False)
    assert_equal(len(stops), 4)
    assert_equal(stops[0][0], 0)
    assert_equal(stops[0][1], Float32(0.0))
    assert_equal(stops[1][0], 1)
    assert_equal(stops[1][1], Float32(5.0))
    assert_equal(stops[2][0], 2)
    assert_equal(stops[2][1], Float32(9.0))
    assert_equal(stops[3][0], 3)
    assert_equal(stops[3][1], Float32(15.0))
    var moved = visual_step(layout, 1, Affinity.Downstream, True, False)
    assert_true(Bool(moved))
    assert_equal(moved.value()[0], 2)
    assert_true(space_ahead(layout, 1, Affinity.Downstream, True))
    var direct_boxes = range_boxes(layout, 0, 3, False)
    assert_equal(len(direct_boxes), 1)
    var cache = new_range_box_cache()
    var cached_boxes = List[Tuple[BoundingBox, UInt]]()
    range_boxes_cached_into(cache, layout, UInt(2), 0, 3, False, cached_boxes)
    assert_equal(len(cached_boxes), 1)
    assert_equal(cached_boxes[0][0].x0, direct_boxes[0][0].x0)
    assert_equal(cached_boxes[0][0].x1, direct_boxes[0][0].x1)
    assert_equal(cached_boxes[0][0].y0, direct_boxes[0][0].y0)
    assert_equal(cached_boxes[0][0].y1, direct_boxes[0][0].y1)
    range_boxes_cached_into(cache, layout, UInt(2), 0, 3, False, cached_boxes)
    assert_equal(len(cached_boxes), 1)


def test_wrapped_affinity_selects_previous_or_next_line_and_moves_vertically() raises:
    var layout = sample_wrapped_layout()
    var upstream = Cursor.from_byte_index(layout, 2, Affinity.Upstream)
    var downstream = Cursor.from_byte_index(layout, 2, Affinity.Downstream)
    var up_box = cursor_geometry(upstream, layout, 1.0)
    var down_box = cursor_geometry(downstream, layout, 1.0)
    assert_equal(up_box.y0, 0.0)
    assert_equal(down_box.y0, 12.0)
    var edge = line_edge_with_affinity(layout, 1, Affinity.Downstream, True)
    assert_equal(edge[0], 2)
    assert_equal(edge[1].value(), Affinity.Upstream.value())
    var moved = move_line(layout, 0, True, None)
    assert_true(Bool(moved))
    assert_equal(moved.value()[0], 2)


def test_utf8_cursor_snaps_inside_cluster_and_preserves_end_affinity() raises:
    var layout = sample_multibyte_layout()
    var inside = Cursor.from_byte_index(layout, 1, Affinity.Upstream)
    assert_equal(inside.index(), 0)
    assert_equal(inside.affinity().value(), Affinity.Upstream.value())
    var end = Cursor.from_byte_index(layout, 8, Affinity.Upstream)
    assert_equal(end.index(), 3)
    assert_equal(end.affinity().value(), Affinity.Upstream.value())


def test_selection_boxes_clamp_overlapping_line_seam_without_losing_outer_edges() raises:
    var layout = sample_wrapped_layout()
    layout.lines[1].top = 10.0
    layout.lines[1].baseline = 18.0
    layout.lines[1].bottom = 22.0
    var boxes = range_boxes(layout, 0, 4, False)
    assert_equal(len(boxes), 2)
    assert_equal(boxes[0][0].y0, 0.0)
    assert_equal(boxes[0][0].y1, 10.0)
    assert_equal(boxes[1][0].y0, 10.0)
    assert_equal(boxes[1][0].y1, 22.0)


def test_explicit_newline_edge_stays_before_break() raises:
    var layout = sample_explicit_break_layout()
    var edge = line_edge_with_affinity(layout, 0, Affinity.Downstream, True)
    assert_equal(edge[0], 1)
    assert_equal(edge[1].value(), Affinity.Downstream.value())
    var hit = cursor_from_point(layout, 100.0, 5.0)
    assert_equal(hit.index(), 1)
    assert_equal(hit.affinity().value(), Affinity.Downstream.value())


def test_pill_carets_stay_outside_leading_and_trailing_boxes() raises:
    var layout = sample_pill_layout()
    var start = Cursor.from_byte_index(layout, 0, Affinity.Downstream)
    var end = Cursor.from_byte_index(layout, 2, Affinity.Downstream)
    assert_equal(cursor_geometry(start, layout, 1.0).x0, 0.0)
    assert_equal(cursor_geometry(end, layout, 1.0).x0, 8.0)


def test_rtl_visual_stops_hit_testing_and_caret_geometry_follow_visual_order() raises:
    var layout = sample_rtl_layout()
    var line = get(layout, 0).value()
    var stops = line_stops(line, True)
    assert_equal(len(stops), 3)
    assert_equal(stops[0][0], 2)
    assert_equal(stops[0][1], Float32(0.0))
    assert_equal(stops[1][0], 1)
    assert_equal(stops[1][1], Float32(5.0))
    assert_equal(stops[2][0], 0)
    assert_equal(stops[2][1], Float32(10.0))
    var left = cursor_from_point(layout, 1.0, 5.0)
    var right = cursor_from_point(layout, 9.0, 5.0)
    assert_equal(left.index(), 2)
    assert_equal(right.index(), 0)
    assert_equal(
        cursor_geometry(
            Cursor.from_byte_index(layout, 0, Affinity.Downstream), layout, 1.0
        ).x0,
        10.0,
    )


def test_strict_vertical_moves_stop_at_layout_edges_and_keep_goal_x() raises:
    var layout = sample_wrapped_layout()
    assert_false(move_line_strict(layout, 0, Affinity.Downstream, False, None))
    assert_false(move_line_strict(layout, 4, Affinity.Downstream, True, None))
    var moved = move_line_strict(
        layout, 0, Affinity.Downstream, True, Optional[Float32](3.0)
    )
    assert_true(Bool(moved))
    assert_equal(moved.value()[0], 3)
    assert_equal(moved.value()[1].value(), Affinity.Downstream.value())
    assert_equal(moved.value()[2], Float32(3.0))


def test_zero_and_negative_caret_widths_produce_zero_width_geometry() raises:
    var layout = sample_ltr_layout()
    var cursor = Cursor.from_byte_index(layout, 1, Affinity.Downstream)
    var zero = cursor_geometry(cursor, layout, 0.0)
    var negative = cursor_geometry(cursor, layout, -2.0)
    assert_equal(zero.x0, zero.x1)
    assert_equal(negative.x0, negative.x1)
    assert_equal(zero.x0, negative.x0)


def test_cached_range_boxes_clear_output_and_keep_paragraph_queries_separate() raises:
    var layout = sample_ltr_layout()
    var cache = new_range_box_cache()
    var rects = List[Tuple[BoundingBox, UInt]]()
    range_boxes_cached_into(cache, layout, UInt(2), 0, 3, False, rects)
    assert_equal(len(rects), 1)
    range_boxes_cached_into(cache, layout, UInt(3), 1, 1, False, rects)
    assert_equal(len(rects), 0)
    range_boxes_cached_into(cache, layout, UInt(3), 0, 3, False, rects)
    assert_equal(len(rects), 1)
    assert_equal(len(cache.lines), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
