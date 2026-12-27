# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_positioned import PositionedRect, PositionedText, ViewSize


def test_utf8_lines_padding_and_shared_text() raises:
    var rects: List[PositionedRect] = [PositionedRect(3.0, 5.0, 10.0, 12.0), PositionedRect(100.0)]
    var page = PositionedText.new("é\r\n🦀", rects^)
    var clone = page.copy()
    assert_equal(String(page.text()), "é\r\n🦀")
    assert_equal(len(page), 8)
    assert_equal(page.char_count(), 4)
    assert_equal(page.line_count(), 2)
    assert_equal(page.bounds(), PositionedRect(3.0, 5.0, 10.0, 12.0))
    assert_equal(page._inner[].lines[0].vis_byte_end, UInt32(2))
    assert_equal(page._inner[].rects[1], PositionedRect(0.0))
    assert_equal(page._inner[].rects[2], PositionedRect(0.0))
    assert_equal(page._inner[].rects[3], PositionedRect(0.0))
    assert_equal(Int(page.text().as_bytes().unsafe_ptr()), Int(clone.text().as_bytes().unsafe_ptr()))


def test_ligature_subdivision_and_visual_direction() raises:
    var rect = PositionedRect(3.0, 5.0, 10.0, 12.0)
    var boxes: List[PositionedRect] = [rect, rect]
    var left = PositionedText.new("fi", boxes.copy())
    var right = PositionedText.new("אב", boxes^)
    assert_equal(left._inner[].rects[0], PositionedRect(3, 5, 5, 12))
    assert_equal(left._inner[].rects[1], PositionedRect(8, 5, 5, 12))
    assert_equal(right._inner[].rects[0], PositionedRect(8, 5, 5, 12))
    assert_equal(right._inner[].rects[1], PositionedRect(3, 5, 5, 12))
    assert_false(left._inner[].lines[0].rtl)
    assert_true(right._inner[].lines[0].rtl)


def test_view_box_scaling_and_visual_index() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(10, 20, 6, 15), PositionedRect(0),
        PositionedRect(-5, 10, 4, 2), PositionedRect(0),
        PositionedRect(-7, 10, 2, 3), PositionedRect(0),
    ]
    var page = PositionedText.new("a\nb\nc\n", rects^)
    assert_equal(page._inner[].y_order[0].line_idx, UInt32(2))
    assert_equal(page._inner[].y_order[1].line_idx, UInt32(1))
    assert_equal(page._inner[].y_order[1].max_y1, Float32(13))
    assert_equal(page._inner[].y_order[2].max_y1, Float32(35))
    assert_equal(page.bounds(), PositionedRect(-7, 10, 23, 25))
    var scaled = (page^).view_box(600, 800)
    assert_equal(scaled.scale_for(300, 400), ViewSize(0.5, 0.5))
    assert_equal(scaled.scale_for(inf[DType.float32](), -1), ViewSize(0.0))
    var reset = (scaled^).view_box(0, 800)
    assert_false(Bool(reset.view_box_size()))
    assert_equal(reset.scale_for(300, 400), ViewSize(1.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
