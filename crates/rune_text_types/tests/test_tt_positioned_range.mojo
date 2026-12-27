# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_range import for_each_range_box, range_boxes


def _width(mut total: Float32, box: PositionedRect):
    total += box[2]


def test_merges_touching_glyphs_and_keeps_column_gaps() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(90, 21, 7, 12), PositionedRect(83, 21, 7, 12),
        PositionedRect(0), PositionedRect(10, 21, 6, 12), PositionedRect(16, 21, 6, 12),
    ]
    var page = PositionedText.new("אב 12", rects^)
    var boxes = range_boxes(page, 0, UInt.max)
    assert_equal(len(boxes), 2)
    assert_equal(boxes[0], PositionedRect(83, 21, 14, 12))
    assert_equal(boxes[1], PositionedRect(10, 21, 12, 12))
    var width = Float32(0)
    for_each_range_box(page, 0, UInt.max, width, _width)
    assert_equal(width, Float32(26))


def test_utf8_ranges_round_outward_and_ignore_line_breaks() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(0, 0, 4, 9), PositionedRect(4, 0, 7, 9), PositionedRect(100),
        PositionedRect(100), PositionedRect(0, 10, 6, 10),
    ]
    var page = PositionedText.new("é🙂\r\na", rects^)
    var boxes = range_boxes(page, 1, 3)
    assert_equal(len(boxes), 1)
    assert_equal(boxes[0], PositionedRect(0, 0, 11, 9))
    assert_equal(len(range_boxes(page, 6, 8)), 0)
    assert_equal(len(range_boxes(page, 8, 2)), 0)


def test_overlap_clamps_both_reading_orders() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(0, 10, 10, 12), PositionedRect(0), PositionedRect(0, 2, 10, 12),
        PositionedRect(0), PositionedRect(40, 12, 10, 12),
    ]
    var page = PositionedText.new("a\nb\nc", rects^)
    var boxes = range_boxes(page, 0, UInt.max)
    assert_equal(len(boxes), 3)
    assert_equal(boxes[0], PositionedRect(0, 12, 10, 10))
    assert_equal(boxes[1], PositionedRect(0, 2, 10, 10))
    assert_equal(boxes[2], PositionedRect(40, 12, 10, 12))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
