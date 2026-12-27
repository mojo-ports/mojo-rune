# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/{mod,tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_a11y import a11y_lines


def test_chunk_cap_and_crlf_are_counted_by_character() raises:
    var rects = List[PositionedRect]()
    for i in range(255):
        rects.append(PositionedRect(Float32(i * 5), 10, 5, 14))
    var page = PositionedText.new(String("é") * 255 + "\r\n", rects^)
    var chunks = a11y_lines(page)
    var first_chunk = chunks.next()
    var first = first_chunk.take()
    var second_chunk = chunks.next()
    var second = second_chunk.take()
    assert_equal(len(first.lengths), 254)
    assert_equal(len(second.lengths), 2)
    assert_equal(second.lengths[1], UInt8(2))
    assert_equal(first.range[1], second.range[0])
    assert_equal(second.range[1], len(page))
    assert_false(first.continues_line)
    assert_true(second.continues_line)
    assert_false(Bool(chunks.next()))


def test_mixed_direction_geometry_splits_monotonic_chunks() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(30, 20, 10, 14), PositionedRect(20, 20, 10, 14),
        PositionedRect(0, 20, 10, 14), PositionedRect(10, 20, 10, 14),
    ]
    var page = PositionedText.new("אב12", rects^)
    var chunks = a11y_lines(page)
    var rtl_chunk = chunks.next()
    var rtl = rtl_chunk.take()
    var ltr_chunk = chunks.next()
    var ltr = ltr_chunk.take()
    assert_equal(rtl.range[1], 4)
    assert_equal(ltr.range[0], 4)
    assert_true(rtl.rtl)
    assert_false(ltr.rtl)
    assert_equal(rtl.rect, PositionedRect(20, 20, 20, 14))
    assert_equal(ltr.rect, PositionedRect(0, 20, 20, 14))
    assert_equal(rtl.positions[1], Float32(10))
    assert_equal(ltr.positions[1], Float32(10))
    assert_false(Bool(chunks.next()))


def test_blank_lines_borrow_nearby_geometry() raises:
    var rects: List[PositionedRect] = [
        PositionedRect(0), PositionedRect(100, 20, 10, 10), PositionedRect(0),
        PositionedRect(0), PositionedRect(120, 35, 10, 14),
    ]
    var page = PositionedText.new("\nא\n\nב", rects^)
    var chunks = a11y_lines(page)
    var leading = chunks.next()
    assert_equal(leading.value().rect, PositionedRect(110, 10, 0, 10))
    _ = chunks.next()
    var middle = chunks.next()
    assert_equal(middle.value().rect, PositionedRect(110, 30, 0, 5))
    assert_true(middle.value().rtl)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
