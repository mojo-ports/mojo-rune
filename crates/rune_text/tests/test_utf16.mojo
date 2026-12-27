# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Focused upstream conformance cases for UTF-16 boundary conversion."""
from std.testing import assert_equal, TestSuite
from rune_text.utf16 import utf16_to_utf8_offsets


def test_utf16_to_utf8_empty_and_ascii() raises:
    var empty: List[Int] = []
    assert_equal(utf16_to_utf8_offsets("", empty), empty)
    var zero: List[Int] = [0]
    assert_equal(utf16_to_utf8_offsets("", zero), zero)
    var ascii_units: List[Int] = [5, 6, 11]
    assert_equal(utf16_to_utf8_offsets("hello world", ascii_units), ascii_units)


def test_utf16_to_utf8_bmp_complex_scripts() raises:
    var thai: List[Int] = [4, 7]
    var want_thai: List[Int] = [12, 21]
    assert_equal(utf16_to_utf8_offsets("ภาษาไทย", thai), want_thai)
    var japanese: List[Int] = [3, 6]
    var want_japanese: List[Int] = [9, 18]
    assert_equal(utf16_to_utf8_offsets("日本語テスト", japanese), want_japanese)
    var lao: List[Int] = [4, 7]
    var want_lao: List[Int] = [12, 21]
    assert_equal(utf16_to_utf8_offsets("ພາສາລາວ", lao), want_lao)
    var khmer: List[Int] = [4, 9]
    var want_khmer: List[Int] = [12, 27]
    assert_equal(utf16_to_utf8_offsets("ភាសាខ្មែរ", khmer), want_khmer)
    var myanmar: List[Int] = [4, 6]
    var want_myanmar: List[Int] = [12, 18]
    assert_equal(utf16_to_utf8_offsets("မြန်မာ", myanmar), want_myanmar)


def test_utf16_to_utf8_surrogates_and_invalid_offsets() raises:
    var text = "😀日𠮷a"
    var units: List[Int] = [0, 1, 2, 2, 3, 4, 5, 6, 7, 99]
    var expected: List[Int] = [0, 4, 7, 11, 12]
    assert_equal(utf16_to_utf8_offsets(text, units), expected)

    var emoji_units: List[Int] = [4, 5, 16, 17]
    var emoji_expected: List[Int] = [8, 9, 34, 35]
    assert_equal(utf16_to_utf8_offsets("🇯🇵a👩‍👩‍👧‍👦b", emoji_units), emoji_expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
