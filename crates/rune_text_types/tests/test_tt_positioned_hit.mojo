# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_hit import hit


def test_exact_clusters_respect_direction() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(30, 20, 10, 14), PositionedRect(20, 20, 10, 14),
        PositionedRect(0, 20, 10, 14), PositionedRect(10, 20, 10, 14),
    ]
    var page = PositionedText.new("אב12", rects^)
    assert_equal(hit(page, 38, 24)[0], UInt(0))
    assert_equal(hit(page, 32, 24)[0], UInt(2))
    assert_equal(hit(page, 2, 24)[0], UInt(4))
    assert_equal(hit(page, 8, 24)[0], UInt(5))
    assert_equal(hit(page, 8, 24)[1].value(), UInt(4))


def test_paragraph_gap_uses_column_and_gutter_uses_horizontal_distance() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(0, 0, 20, 12), PositionedRect(0),
        PositionedRect(100, 8, 20, 12), PositionedRect(0),
        PositionedRect(0, 22, 20, 12),
    ]
    var page = PositionedText.new("a\nb\nc", rects^)
    assert_equal(hit(page, 10, 18)[1].value(), UInt(4))
    assert_equal(hit(page, 29, 10)[1].value(), UInt(0))
    assert_equal(hit(page, 95, 10)[0], UInt(2))
    assert_equal(hit(page, 2, -40)[0], UInt(0))


def test_nonfinite_or_empty_hits_have_no_cluster() raises:
    var rects: List[PositionedRect] = [PositionedRect(1, 2, 8, 12)]
    var page = PositionedText.new("a", rects^)
    var bad_x = hit(page, nan[DType.float32](), 3.0)
    var bad_y = hit(page, 4.0, inf[DType.float32]())
    assert_equal(bad_x[0], UInt(0))
    assert_false(Bool(bad_x[1]))
    assert_equal(bad_y[0], UInt(0))
    assert_false(Bool(bad_y[1]))
    var empty = PositionedText.new("\n\n", [])
    assert_equal(hit(empty, 12.0, 15.0)[0], UInt(0))
    assert_false(Bool(hit(empty, 12.0, 15.0)[1]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
