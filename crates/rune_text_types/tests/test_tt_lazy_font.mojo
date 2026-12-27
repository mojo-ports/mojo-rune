# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from std.math import nan
from rune_text_types.tt_lazy_font import LazyFont


def test_family_weight_and_italic_filters() raises:
    var font = LazyFont.for_family("Noto Sans", "/fonts/noto.woff2")
    font.set_weight_range(500.0, 700.0)
    font.set_italic(False)
    assert_true(font.matches_family("nOtO sAnS"))
    assert_false(font.matches_family("Noto Sans CJK"))
    assert_true(font.matches_weight(500.0))
    assert_true(font.matches_weight(700.0))
    assert_false(font.matches_weight(499.0))
    assert_false(font.matches_weight(Float32(1.0e30)))
    assert_false(font.matches_weight(nan[DType.float32]()))
    assert_true(font.matches_italic(False))
    assert_false(font.matches_italic(True))


def test_fallback_ranges_are_inclusive_and_empty_matches_any() raises:
    var ranges: List[Tuple[UInt32, UInt32]] = [(UInt32(0x3000), UInt32(0x303F)), (UInt32(0x4E00), UInt32(0x9FFF))]
    var font = LazyFont.for_ranges("/fonts/cjk.woff2", Span(ranges))
    assert_true(font.matches_codepoint(UInt32(0x3000)))
    assert_true(font.matches_codepoint(UInt32(0x9FFF)))
    assert_false(font.matches_codepoint(UInt32(0x3040)))
    assert_true(font.matches_family("anything"))
    var any = LazyFont.for_family("Any", "any.ttf")
    assert_true(any.matches_codepoint(UInt32(0x10FFFF)))
    assert_true(any.matches_italic(True))
    assert_true(any.matches_weight(Float32(-1.0)))


def test_setters_replace_range_filter() raises:
    var empty: List[Tuple[UInt32, UInt32]] = []
    var font = LazyFont.for_ranges("x", Span(empty))
    var replacement: List[Tuple[UInt32, UInt32]] = [(UInt32(65), UInt32(90))]
    font.set_unicode_ranges(Span(replacement))
    assert_true(font.matches_codepoint(UInt32(65)))
    assert_false(font.matches_codepoint(UInt32(97)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
