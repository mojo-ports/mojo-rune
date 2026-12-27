# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_segmenter import (
    WORD_WINDOW_HALF,
    is_word_segment,
    non_complex_word_starts,
    tailor_word_ends,
    word_ends,
    word_starts_for_lengths,
    word_window,
)
from rune_unicode.utf8 import is_boundary, utf8_len


def _check_window(text: String, at: Int, half: Int, start: Int, end: Int) raises:
    var window = word_window(text, at, half)
    assert_equal(window[0], start)
    assert_equal(window[1], end)


def test_word_window_cuts_at_safe_outer_ascii_space_edges() raises:
    _check_window("", 0, 8, 0, 0)
    _check_window("", 99, 8, 0, 0)
    _check_window("hello world", 5, 256, 0, 11)
    _check_window("aa bb cc dd", 6, 1, 3, 8)
    _check_window("aa   bb   cc", 3, 0, 0, 7)
    _check_window("aa ́ bb cc", 0, 1, 0, 8)
    var non_ascii = String("xx yy é bb cc")
    _check_window(non_ascii, non_ascii.byte_length(), 4, 3, non_ascii.byte_length())
    _check_window("aa \t bb", 0, 1, 0, 7)
    var vt = String("\x0b") * WORD_WINDOW_HALF + " foo"
    _check_window(vt, 0, WORD_WINDOW_HALF, 0, vt.byte_length())
    var vt_right = "foo " + String("\x0b") * WORD_WINDOW_HALF
    _check_window(vt_right, vt_right.byte_length(), WORD_WINDOW_HALF, 0, vt_right.byte_length())
    var thai = String("ภาษาไทยทดสอบ") * 40
    _check_window(thai, thai.byte_length() // 2, 8, 0, thai.byte_length())
    var wide = "alpha" + String(" ") * 10000 + "omega"
    _check_window(wide, 5000, 16, 0, wide.byte_length())
    var accented = String("aa café bb")
    var window = word_window(accented, 7, 1)
    assert_true(is_boundary(accented.as_bytes(), window[0]))
    assert_true(is_boundary(accented.as_bytes(), window[1]))
    assert_true(window[0] <= 6 and 6 <= window[1])


def _check_starts(text: String, expected: List[UInt8]) raises:
    var lengths = List[UInt8]()
    var bytes = text.as_bytes()
    var ascii = True
    var at = 0
    while at < len(bytes):
        var width = utf8_len(bytes[at])
        lengths.append(UInt8(width))
        ascii = ascii and width == 1
        at += width
    var got = word_starts_for_lengths(text, lengths)
    assert_true(got == expected)
    if ascii:
        assert_true(non_complex_word_starts(text, len(bytes)) == got)


def test_word_starts_skip_whitespace_and_format_only_segments() raises:
    var whitespace: List[String] = [
        "",
        " ",
        "   ",
        "\t",
        "\n",
        "\r\n",
        "\x0b",
        "\x0c",
        " ",
        " \u2066",
    ]
    for value in whitespace:
        assert_false(is_word_segment(value))
    var segments: List[String] = ["a", " ̀", " ls", ",", ".", "(", "你", "п", "👋"]
    for value in segments:
        assert_true(is_word_segment(value))

    _check_starts("ab cd", [3])
    _check_starts("ab   cd", [5])
    _check_starts("  ab  ", [2])
    _check_starts("ab\tcd", [3])
    _check_starts("ab cd", [3])
    _check_starts(" \u2066", [])
    _check_starts("a \u2066b", [3])
    _check_starts(" ̀", [])
    _check_starts("a ̀b", [1, 3])
    _check_starts("hello, world!", [5, 7, 12])
    _check_starts("foo.bar", [])
    _check_starts("a(b)", [1, 2, 3])
    _check_starts("你好世界", [1, 2, 3])
    _check_starts("привет мир", [7])
    _check_starts("hi 👋 bye", [3, 5])
    _check_starts("   ", [])


def test_tailoring_preserves_numbers_and_deduplicates_adjacent_marks() raises:
    var raw_ends: List[Int] = [3, 4, 5]
    assert_true(tailor_word_ends("a.:bc", raw_ends) == [1, 2, 3, 4, 5])
    assert_true(word_ends("foo.bar") == [3, 4, 7])
    assert_true(word_ends("a:b") == [1, 2, 3])
    assert_true(word_ends("1,000.50") == [8])
    assert_true(word_ends("can't") == [5])
    var whole: List[Int] = [8]
    assert_true(tailor_word_ends("Ⅳ.３z", whole) == whole)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
