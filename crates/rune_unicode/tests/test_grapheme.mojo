# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/grapheme.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Grapheme cluster tests (the `grapheme_clusters_and_random_access` test of
`tests/ucd_conformance.rs`)."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_unicode.grapheme import (
    grapheme_boundaries,
    grapheme_indices,
    graphemes,
    prev_grapheme_boundary,
    next_grapheme_boundary,
    floor_grapheme_boundary,
    ceil_grapheme_boundary,
)


def assert_graphemes(s: String, expected: List[String]) raises:
    var g = graphemes(s)
    assert_equal(len(g), len(expected))
    for i in range(len(g)):
        assert_equal(g[i], expected[i])


def test_basic_clusters() raises:
    var e = grapheme_boundaries("")
    assert_equal(len(e), 1)
    assert_equal(e[0], 0)
    assert_equal(len(graphemes("")), 0)
    assert_graphemes("a\r\nb", ["a", "\r\n", "b"])
    var gi = grapheme_indices("e\u0301x")
    assert_equal(len(gi), 2)
    assert_equal(gi[0].start, 0)
    assert_equal(gi[0].text, "e\u0301")
    assert_equal(gi[1].start, 3)
    assert_equal(gi[1].text, "x")
    assert_graphemes("👨‍👩‍👧‍👦!", ["👨‍👩‍👧‍👦", "!"])
    assert_graphemes("🇺🇸🇯🇵🇺", ["🇺🇸", "🇯🇵", "🇺"])
    assert_graphemes("क\u094Dष!", ["क\u094Dष", "!"])
    assert_graphemes("👋🏽ok", ["👋🏽", "o", "k"])
    assert_graphemes("각a", ["각", "a"])


def test_cursor_stepping_basics() raises:
    assert_equal(prev_grapheme_boundary("aé", 2), 1)
    assert_equal(floor_grapheme_boundary("aé", 2), 1)
    assert_equal(prev_grapheme_boundary("aé", 1), 0)
    assert_equal(prev_grapheme_boundary("aé", 3), 1)
    assert_equal(prev_grapheme_boundary("aé", 99), 1)


def test_random_access_matches_boundaries() raises:
    var samples: List[String] = [
        "👨‍👩‍👧‍👦!",
        "👋🏽ok",
        "🇺🇸🇯🇵🇺",
        "각a",
        "क\u094Dष!",
        "a\r\nb\nc",
        "aé",
    ]
    for si in range(len(samples)):
        var s = samples[si]
        var n = s.byte_length()
        var bounds = grapheme_boundaries(s)
        for at in range(n + 1):
            var expected_floor = 0
            var expected_prev = 0
            var expected_ceil = -1
            var expected_next = n
            for bi in range(len(bounds)):
                var b = bounds[bi]
                if b <= at:
                    expected_floor = b
                if b < at:
                    expected_prev = b
                if b >= at and expected_ceil < 0:
                    expected_ceil = b
            for bi in range(len(bounds) - 1, -1, -1):
                if bounds[bi] > at:
                    expected_next = bounds[bi]
            assert_equal(floor_grapheme_boundary(s, at), expected_floor, "floor " + s + String(at))
            assert_equal(ceil_grapheme_boundary(s, at), expected_ceil, "ceil " + s + String(at))
            assert_equal(prev_grapheme_boundary(s, at), expected_prev, "prev " + s + String(at))
            assert_equal(next_grapheme_boundary(s, at), expected_next, "next " + s + String(at))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
