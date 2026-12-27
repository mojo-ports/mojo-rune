# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/whitespace_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Whitespace collapsing tests (Cow::Borrowed checks become is_whitespace_collapsed)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_text.whitespace import (
    collapse_alloc,
    collapse_whitespace,
    collapse_whitespace_owned,
    is_whitespace_collapsed,
)


def test_fast_path_borrows_normalized_strings() raises:
    var cases: List[String] = [
        "",
        "hello",
        "hello world",
        "a b c",
        "cafe\u0301 latte",
        "10\u202F000\u00A0€",
        "\u00A0padded\u00A0",
        "a \u00A0 b",
        "1\u2007234",
        " \u0301",
        " \u0301abc",
        " \u20DDring",
        " \u093Esign",
        "family \U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466",
        "zero\u200Bwidth",
    ]
    for i in range(len(cases)):
        var s = cases[i]
        assert_true(is_whitespace_collapsed(s))
        assert_equal(collapse_alloc(s), s)
        assert_equal(collapse_whitespace(s), s)
        assert_equal(collapse_whitespace_owned(s), s)


def check_pairs(inputs: List[String], wants: List[String], unnormalized: Bool) raises:
    for i in range(len(inputs)):
        var input = inputs[i]
        var want = wants[i]
        var out = collapse_whitespace(input)
        assert_equal(out, want)
        assert_equal(collapse_whitespace_owned(input), want)
        assert_equal(is_whitespace_collapsed(input), input == want)
        if unnormalized:
            assert_false(is_whitespace_collapsed(input))
        assert_true(is_whitespace_collapsed(out))
        assert_equal(collapse_whitespace(out), want)


def test_collapses_ascii_newlines_tabs_and_vertical_whitespace() raises:
    var i: List[String] = [
        " ",
        "   \t\r\n\x0B\x0C  ",
        "  hello  ",
        "hello   world",
        "line1\nline2",
        "line1\r\nline2",
        "line1\rline2",
        "line1\r\n\r\n  \tline2\n",
        "col1\t\tcol2\tcol3",
        "a\x0Bb",
        "a\x0Cb",
        "\x0Blead",
        "trail\x0B",
    ]
    var w: List[String] = [
        "",
        "",
        "hello",
        "hello world",
        "line1 line2",
        "line1 line2",
        "line1 line2",
        "line1 line2",
        "col1 col2 col3",
        "a b",
        "a b",
        "lead",
        "trail",
    ]
    check_pairs(i, w, True)


def test_handles_unicode_whitespace_and_preserves_non_breaking_spaces() raises:
    var i: List[String] = [
        "a\u0085b",
        "a\u2028b",
        "a\u2029b",
        "\u2028only\u2029",
        "a\u1680b",
        "a\u2000\u2001\u2002\u2003b",
        "a\u2004\u2005\u2006b",
        "a\u2008\u2009\u200Ab",
        "a\u205Fb",
        "\u3000hello\u3000\u3000world\u3000",
        "  10\u202F000\u00A0€ \n next  ",
        "  \u00A0  ",
        "a\u00A0\u00A0b",
        "a   \u00A0\t\nb",
        "1\u2007234\n5\u2007678",
        "  a\u200Bb  \t  c\uFEFFd  ",
    ]
    var w: List[String] = [
        "a b",
        "a b",
        "a b",
        "only",
        "a b",
        "a b",
        "a b",
        "a b",
        "a b",
        "hello world",
        "10\u202F000\u00A0€ next",
        "\u00A0",
        "a\u00A0\u00A0b",
        "a \u00A0 b",
        "1\u2007234 5\u2007678",
        "a\u200Bb c\uFEFFd",
    ]
    check_pairs(i, w, False)


def test_preserves_combining_marks_and_space_bases() raises:
    var i: List[String] = [
        "  cafe\u0301\r\n  cre\u0300me  ",
        "a\u0301\u0327   b\u0308",
        "   \u0301accent",
        "\u2003\u0301accent",
        "\t \u0301accent",
        "   \u20DD  ",
        "   \u093E  ",
        "\n\u0301accent",
        "\r\n\u0301accent",
        "\t\u0301accent",
        " \t\u0301accent",
        "\u0085\u0301accent",
        "\u2028\u0301accent",
        "\u2029\u0301accent",
        "foo   \u0301bar",
        "foo\n\u0301bar",
        "  \u0301",
        " \u0301 ",
    ]
    var w: List[String] = [
        "cafe\u0301 cre\u0300me",
        "a\u0301\u0327 b\u0308",
        " \u0301accent",
        " \u0301accent",
        " \u0301accent",
        " \u20DD",
        " \u093E",
        "\u0301accent",
        "\u0301accent",
        "\u0301accent",
        "\u0301accent",
        "\u0301accent",
        "\u0301accent",
        "\u0301accent",
        "foo \u0301bar",
        "foo \u0301bar",
        " \u0301",
        " \u0301",
    ]
    check_pairs(i, w, False)
    for k in range(len(i)):
        assert_equal(collapse_alloc(i[k]), w[k])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
