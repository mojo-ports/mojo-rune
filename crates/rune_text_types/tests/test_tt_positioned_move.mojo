# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf
from std.testing import TestSuite, assert_equal, assert_false
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_move import edge_line_hit, hit_on_line, move_line_strict


def test_moves_preserve_goal_across_blank_lines() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(10, 10, 8, 12), PositionedRect(18, 10, 8, 12),
        PositionedRect(0), PositionedRect(0), PositionedRect(11, 30, 8, 12), PositionedRect(19, 30, 8, 12),
    ]
    var page = PositionedText.new("ab\n\ncd", rects^)
    assert_false(Bool(move_line_strict(page, 0, False, None)))
    var blank = move_line_strict(page, 1, True, None).value()
    assert_equal(blank[0], UInt(3))
    assert_equal(blank[1], Float32(18))
    var next = move_line_strict(page, blank[0], True, blank[1]).value()
    assert_equal(next[0], UInt(5))
    assert_equal(next[1], Float32(18))
    assert_false(Bool(move_line_strict(page, next[0], True, None)))


def test_hits_respect_mixed_direction_and_inline_edges() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(30, 20, 10, 14), PositionedRect(20, 20, 10, 14),
        PositionedRect(0, 20, 10, 14), PositionedRect(10, 20, 10, 14),
    ]
    var page = PositionedText.new("אב12", rects^)
    assert_equal(hit_on_line(page, 0, -10, 24)[0], UInt(4))
    assert_equal(hit_on_line(page, 0, 46, 24)[0], UInt(0))
    assert_equal(hit_on_line(page, 0, 28, 24)[0], UInt(2))
    assert_equal(hit_on_line(page, 0, 8, 24)[0], UInt(5))
    assert_equal(edge_line_hit(page, 38, True), UInt(0))
    assert_equal(edge_line_hit(page, inf[DType.float32](), True), UInt(0))


def test_line_hit_selects_nearby_disjoint_column() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(10, 20, 10, 12), PositionedRect(20, 20, 10, 12),
        PositionedRect(100, 40, 10, 12), PositionedRect(110, 40, 10, 12),
    ]
    var page = PositionedText.new("abcd", rects^)
    assert_equal(hit_on_line(page, 0, 105, 25)[0], UInt(2))
    assert_equal(hit_on_line(page, 0, 15, 42)[0], UInt(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
