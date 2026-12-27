# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_edit import IsolateRange, content_offset, shaped_offset


def test_single_isolate_boundaries() raises:
    var isolates: List[IsolateRange] = [(UInt32(2), UInt32(5))]
    var span = Span(isolates)
    assert_equal(shaped_offset(span, 2), UInt(2))
    assert_equal(shaped_offset(span, 3), UInt(6))
    assert_equal(shaped_offset(span, 5), UInt(11))
    for at in range(2, 6):
        assert_equal(content_offset(span, UInt(at)), UInt(2))
    assert_equal(content_offset(span, 6), UInt(3))
    assert_equal(content_offset(span, 7), UInt(4))
    for at in range(8, 12):
        assert_equal(content_offset(span, UInt(at)), UInt(5))
    assert_equal(content_offset(span, 12), UInt(6))


def test_adjacent_and_empty_isolates() raises:
    var isolates: List[IsolateRange] = [
        (UInt32(0), UInt32(0)), (UInt32(0), UInt32(8)),
        (UInt32(8), UInt32(12)), (UInt32(12), UInt32(12)),
    ]
    var span = Span(isolates)
    assert_equal(shaped_offset(span, 0), UInt(3))
    assert_equal(shaped_offset(span, 8), UInt(20))
    assert_equal(shaped_offset(span, 12), UInt(33))
    for local in range(16):
        assert_equal(content_offset(span, shaped_offset(span, UInt(local))), UInt(local))
    var empty = List[IsolateRange]()
    assert_equal(shaped_offset(Span(empty), UInt.max), UInt.max)
    assert_equal(content_offset(Span(empty), UInt.max), UInt.max)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
