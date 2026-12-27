# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_caret import caret, line_edge


def test_caret_rounds_utf8_and_uses_local_direction() raises:
    var boxes: List[PositionedRect] = [
        PositionedRect(30, 20, 10, 14), PositionedRect(20, 20, 10, 14),
        PositionedRect(0, 20, 10, 14), PositionedRect(10, 20, 10, 14),
    ]
    var page = PositionedText.new("אב12", boxes^)
    assert_equal(caret(page, 0).value()[0], Float32(40))
    assert_equal(caret(page, 1).value()[0], Float32(40))
    assert_equal(caret(page, 2).value()[0], Float32(30))
    assert_equal(caret(page, 4).value()[0], Float32(0))
    assert_equal(caret(page, 5).value()[0], Float32(10))
    assert_equal(caret(page, UInt.max).value()[0], Float32(20))


def test_line_edges_exclude_break_and_blank_caret_uses_geometry() raises:
    var boxes: List[PositionedRect] = [
        PositionedRect(3, 6, 5, 12), PositionedRect(0), PositionedRect(0),
        PositionedRect(0), PositionedRect(3, 22, 5, 12),
    ]
    var page = PositionedText.new("a\r\n\nb", boxes^)
    assert_equal(line_edge(page, 1, True), UInt(1))
    assert_equal(line_edge(page, 2, False), UInt(0))
    assert_equal(line_edge(page, 3, True), UInt(3))
    assert_equal(caret(page, 3).value(), PositionedRect(3, 18, 0, 4))
    assert_equal(line_edge(page, UInt.max, False), UInt(4))
    assert_equal(line_edge(page, UInt.max, True), UInt(5))


def test_unpainted_page_keeps_line_offsets() raises:
    var page = PositionedText.new("é🙂\n", [])
    assert_false(Bool(caret(page, 2)))
    assert_equal(line_edge(page, UInt.max, True), UInt(6))
    var empty = PositionedText.new("", [])
    assert_false(Bool(caret(empty, 0)))
    assert_equal(line_edge(empty, UInt.max, True), UInt(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
