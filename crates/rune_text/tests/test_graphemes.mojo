# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter/grapheme_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Grapheme and word-boundary tests of the segmenter facade (`graphemes`, `grapheme_indices`,
`prev/next/ceil/floor_grapheme_boundary`, `split_word_bound_indices`) over the ported unicode/ code."""
from std.testing import assert_equal, assert_true, TestSuite

from rune_unicode.grapheme import (
    grapheme_boundaries, graphemes, grapheme_indices, next_grapheme_boundary,
    prev_grapheme_boundary, ceil_grapheme_boundary, floor_grapheme_boundary,
)
from rune_unicode.word import split_word_bound_indices
from rune_unicode.utf8 import prev_cp_start, utf8_len


def rep(s: String, n: Int) -> String:
    var r = String()
    for _ in range(n):
        r += s
    return r


def floor_char(s: String, at: Int) -> Int:
    var b = s.as_bytes()
    var a = min(at, len(b))
    while a > 0 and a < len(b) and (Int(b[a]) & 0xC0) == 0x80:
        a -= 1
    return a


def ceil_char(s: String, at: Int) -> Int:
    var b = s.as_bytes()
    var a = min(at, len(b))
    while a < len(b) and (Int(b[a]) & 0xC0) == 0x80:
        a += 1
    return a


def ref_ceil(s: String, at: Int) -> Int:
    var a = ceil_char(s, at)
    var bs = grapheme_boundaries(s)
    for i in range(len(bs)):
        if bs[i] >= a:
            return bs[i]
    return s.byte_length()


def ref_floor(s: String, at: Int) -> Int:
    var a = floor_char(s, at)
    var prev = 0
    var bs = grapheme_boundaries(s)
    for i in range(len(bs)):
        if bs[i] > a:
            break
        prev = bs[i]
    return prev


def test_grapheme_indices_and_graphemes_match_uax29_edge_cases() raises:
    assert_equal(len(graphemes("")), 0)
    assert_equal(len(grapheme_indices("")), 0)
    var inputs = List[String]()
    var expected = List[List[String]]()
    inputs.append("hello")
    expected.append(["h", "e", "l", "l", "o"])
    inputs.append("a\r\nb\nc\rd")
    expected.append(["a", "\r\n", "b", "\n", "c", "\r", "d"])
    inputs.append("\r\n")
    expected.append(["\r\n"])
    inputs.append("cafe\u0301")
    expected.append(["c", "a", "f", "e\u0301"])
    inputs.append("a\u0301\u0327b")
    expected.append(["a\u0301\u0327", "b"])
    inputs.append("\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466!")
    expected.append(["\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466", "!"])
    inputs.append("\U0001F469\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466")
    expected.append(["\U0001F469\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466"])
    inputs.append("\U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5\U0001F1EB\U0001F1F7")
    expected.append(["\U0001F1FA\U0001F1F8", "\U0001F1EF\U0001F1F5", "\U0001F1EB\U0001F1F7"])
    inputs.append("\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8")
    expected.append(["\U0001F1FA\U0001F1F8", "\U0001F1FA\U0001F1F8", "\U0001F1FA\U0001F1F8"])
    inputs.append("\U0001F44D\U0001F3FD1\uFE0F\u20E3")
    expected.append(["\U0001F44D\U0001F3FD", "1\uFE0F\u20E3"])
    inputs.append("\u65E5\u672C\u8A9E\u30C6\u30B9\u30C8")
    expected.append(["\u65E5", "\u672C", "\u8A9E", "\u30C6", "\u30B9", "\u30C8"])
    inputs.append("\uD55C\uAE00")
    expected.append(["\uD55C", "\uAE00"])
    inputs.append("\u0928\u092E\u0938\u094D\u0924\u0947")
    expected.append(["\u0928", "\u092E", "\u0938\u094D\u0924\u0947"])
    inputs.append("\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007Fa")
    expected.append(["\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007F", "a"])
    inputs.append("ab\u0600 cd \u0301ef")
    expected.append(["a", "b", "\u0600 ", "c", "d", " \u0301", "e", "f"])
    for k in range(len(inputs)):
        var got = graphemes(inputs[k])
        assert_equal(len(got), len(expected[k]), inputs[k])
        for i in range(len(got)):
            assert_equal(got[i], expected[k][i], inputs[k])
        var gi = grapheme_indices(inputs[k])
        var offset = 0
        assert_equal(len(gi), len(expected[k]))
        for i in range(len(gi)):
            assert_equal(gi[i].start, offset)
            assert_equal(gi[i].text, expected[k][i])
            offset += expected[k][i].byte_length()
        assert_equal(offset, inputs[k].byte_length())

def test_prev_and_next_grapheme_boundary_round_trip() raises:
    var samples = List[String]()
    samples.append("")
    samples.append("a")
    samples.append("\r\n")
    samples.append("a\r\nb\r\n")
    samples.append("cafe\u0301 \U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466 \U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5\U0001F1EB\U0001F1F7 \u65E5\u672C\u8A9E \u0928\u092E\u0938\u094D\u0924\u0947")
    samples.append("\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8")
    samples.append("aaaa\r\nbbbb\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466cccc\U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5dddd")
    samples.append("e\u0301e\u0301e\u0301")
    samples.append("ab\u0600 cd \u0301ef")
    samples.append("x1\uFE0F\u20E3y")
    samples.append("xx1\uFE0F\u20E3yy")
    samples.append("\r\n\u0301a")
    samples.append("\u0600\r\n\u0301")
    samples.append("\u65E5\r\n\u672C\r\n\u8A9E")
    samples.append("\U0001F44D\U0001F3FD\U0001F44D\U0001F3FD\U0001F44D\U0001F3FD")
    samples.append("\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466")
    samples.append("\uD55C\uAE00\uD14C\uC2A4\uD2B8")
    for si in range(len(samples)):
        var sample = samples[si]
        var expected_bounds = grapheme_boundaries(sample)
        var forward = List[Int]()
        forward.append(0)
        var cur = 0
        while cur < sample.byte_length():
            var nx = next_grapheme_boundary(sample, cur)
            assert_true(nx > cur, "next stalled")
            forward.append(nx)
            cur = nx
        assert_equal(len(forward), len(expected_bounds), sample)
        for i in range(len(forward)):
            assert_equal(forward[i], expected_bounds[i], sample)
        assert_equal(next_grapheme_boundary(sample, sample.byte_length()), sample.byte_length())
        var backward = List[Int]()
        backward.append(sample.byte_length())
        cur = sample.byte_length()
        while cur > 0:
            var pv = prev_grapheme_boundary(sample, cur)
            assert_true(pv < cur, "prev stalled")
            backward.append(pv)
            cur = pv
        backward.reverse()
        assert_equal(len(backward), len(expected_bounds), sample)
        for i in range(len(backward)):
            assert_equal(backward[i], expected_bounds[i], sample)
        assert_equal(prev_grapheme_boundary(sample, 0), 0)

def test_ceil_and_floor_grapheme_boundary_match_reference_at_every_byte() raises:
    var samples = List[String]()
    samples.append("")
    samples.append("hello\r\nworld")
    samples.append("aa\r\nbb")
    samples.append("cafe\u0301 \U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466 \U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5\U0001F1EB\U0001F1F7")
    samples.append("prefix__\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8__suffix")
    samples.append("ab\u0600 cd \u0301ef")
    samples.append("1\uFE0F\u20E32\uFE0F\u20E3")
    samples.append("xx1\uFE0F\u20E3yy")
    samples.append("\u0928\u092E\u0938\u094D\u0924\u0947!")
    samples.append("\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007F!")
    samples.append("\u65E5\u672C\u8A9E\u30C6\u30B9\u30C8")
    samples.append("\U0001F44D\U0001F3FD\U0001F44D\U0001F3FD\U0001F44D\U0001F3FD")
    samples.append("\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466")
    samples.append("\uD55C\uAE00\uD14C\uC2A4\uD2B8")
    for si in range(len(samples)):
        var sample = samples[si]
        for byte in range(sample.byte_length() + 3):
            assert_equal(ceil_grapheme_boundary(sample, byte), ref_ceil(sample, byte), sample + " ceil " + String(byte))
            assert_equal(floor_grapheme_boundary(sample, byte), ref_floor(sample, byte), sample + " floor " + String(byte))

def test_next_and_prev_grapheme_boundary_match_whole_string_at_mid_cluster_offsets() raises:
    var pair = String("\U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5")
    assert_equal(next_grapheme_boundary(pair, 0), 8)
    assert_equal(next_grapheme_boundary(pair, 4), 8)
    assert_equal(next_grapheme_boundary(pair, 8), 16)
    assert_equal(next_grapheme_boundary(pair, 12), 16)
    assert_equal(prev_grapheme_boundary(pair, 4), 0)
    assert_equal(prev_grapheme_boundary(pair, 8), 0)
    assert_equal(prev_grapheme_boundary(pair, 12), 8)
    assert_equal(prev_grapheme_boundary(pair, 16), 8)
    var flags = String("\U0001F1FA\U0001F1F8\U0001F1FA\U0001F1F8\U0001F1FA")
    var ri = 4
    assert_equal(prev_grapheme_boundary(flags, flags.byte_length()), 4 * ri)
    assert_equal(prev_grapheme_boundary(flags, 4 * ri), 2 * ri)
    assert_equal(prev_grapheme_boundary(flags, 2 * ri), 0)
    var samples: List[String] = [
        "\U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5",
        "\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466!",
        "\u0928\u092E\u0938\u094D\u0924\u0947!", "cafe\u0301!", "a\r\nb",
    ]
    for si in range(len(samples)):
        var sample = samples[si]
        var bounds = grapheme_boundaries(sample)
        var n = sample.byte_length()
        for byte in range(n + 1):
            var expected_next = n
            for i in range(len(bounds)):
                if bounds[i] > byte:
                    expected_next = bounds[i]
                    break
            assert_equal(next_grapheme_boundary(sample, byte), expected_next, sample + " next " + String(byte))
            var expected_prev = 0
            var lim = min(byte, n)
            for i in range(len(bounds) - 1, -1, -1):
                if bounds[i] < lim:
                    expected_prev = bounds[i]
                    break
            if floor_char(sample, byte) == byte:
                assert_equal(prev_grapheme_boundary(sample, byte), expected_prev, sample + " prev " + String(byte))

def test_unicode_random_access_boundaries_on_long_cjk_hangul_and_emoji_runs() raises:
    var cjk = rep("\u65E5\u672C\u8A9E", 1000)
    var mid = floor_char(cjk, cjk.byte_length() // 2)
    assert_equal(mid - prev_grapheme_boundary(cjk, mid), 3)
    assert_equal(next_grapheme_boundary(cjk, mid) - mid, 3)
    var hangul = rep("\uD55C\uAE00", 1000)
    var h_mid = floor_char(hangul, hangul.byte_length() // 2)
    assert_equal(h_mid - prev_grapheme_boundary(hangul, h_mid), 3)
    assert_equal(next_grapheme_boundary(hangul, h_mid) - h_mid, 3)
    var skin = rep("\U0001F44D\U0001F3FD", 1000)
    var e_mid = (skin.byte_length() // 16) * 8
    assert_equal(e_mid - prev_grapheme_boundary(skin, e_mid), 8)
    assert_equal(next_grapheme_boundary(skin, e_mid) - e_mid, 8)
    assert_equal(next_grapheme_boundary(skin, e_mid + 4), e_mid + 8)
    var jamo = rep("\u1100\u1161", 1000)
    var j_mid = (jamo.byte_length() // 12) * 6
    assert_equal(j_mid - prev_grapheme_boundary(jamo, j_mid), 6)
    assert_equal(next_grapheme_boundary(jamo, j_mid) - j_mid, 6)
    var deva = rep("\u0915\u0916\u0917\u0918", 500)
    var d_mid = floor_char(deva, deva.byte_length() // 2)
    assert_equal(d_mid - prev_grapheme_boundary(deva, d_mid), 3)
    assert_equal(next_grapheme_boundary(deva, d_mid) - d_mid, 3)
    var conjunct = String("\u0915\u0916\u0928\u092E\u0938\u094D\u0924\u0947\u0917\u0918")
    for byte in range(conjunct.byte_length() + 1):
        assert_equal(ceil_grapheme_boundary(conjunct, byte), ref_ceil(conjunct, byte))
        assert_equal(floor_grapheme_boundary(conjunct, byte), ref_floor(conjunct, byte))

def test_split_word_bound_indices_matches_uax29_including_cjk() raises:
    assert_equal(len(split_word_bound_indices("")), 0)
    var inputs = List[String]()
    var expected = List[List[String]]()
    inputs.append("hello world")
    expected.append(["hello", " ", "world"])
    inputs.append("can't stop, won't stop!")
    expected.append(["can't", " ", "stop", ",", " ", "won't", " ", "stop", "!"])
    inputs.append("foo_bar 1,000.50 baz")
    expected.append(["foo_bar", " ", "1,000.50", " ", "baz"])
    inputs.append("caf\u00E9 r\u00E9sum\u00E9 na\u00EFve")
    expected.append(["caf\u00E9", " ", "r\u00E9sum\u00E9", " ", "na\u00EFve"])
    inputs.append("\U0001F680 hello world")
    expected.append(["\U0001F680", " ", "hello", " ", "world"])
    inputs.append("\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466 \U0001F1FA\U0001F1F8\U0001F1EF\U0001F1F5!")
    expected.append(["\U0001F468\u200D\U0001F469\u200D\U0001F467\u200D\U0001F466", " ", "\U0001F1FA\U0001F1F8", "\U0001F1EF\U0001F1F5", "!"])
    inputs.append("  leading and trailing  ")
    expected.append(["  ", "leading", " ", "and", " ", "trailing", "  "])
    inputs.append("alpha\r\nbeta\ngamma")
    expected.append(["alpha", "\r\n", "beta", "\n", "gamma"])
    inputs.append("\u65E5\u672C\u8A9E")
    expected.append(["\u65E5", "\u672C", "\u8A9E"])
    inputs.append("hello \u4E16\u754C test")
    expected.append(["hello", " ", "\u4E16", "\u754C", " ", "test"])
    inputs.append("\u65E5\u672C\u8A9E\u3001\u30AB\u30BF\u30AB\u30CA\u3068\u3072\u3089\u304C\u306A\uFF01123\u5186")
    expected.append(["\u65E5", "\u672C", "\u8A9E", "\u3001", "\u30AB\u30BF\u30AB\u30CA", "\u3068", "\u3072", "\u3089", "\u304C", "\u306A", "\uFF01", "123", "\u5186"])
    inputs.append("\u05E9\u05DC\u05D5\u05DD \u05E2\u05D5\u05DC\u05DD \"\u05D1\u05D3\u05D9\u05E7\u05D4\" '\u05D0'")
    expected.append(["\u05E9\u05DC\u05D5\u05DD", " ", "\u05E2\u05D5\u05DC\u05DD", " ", "\"", "\u05D1\u05D3\u05D9\u05E7\u05D4", "\"", " ", "'", "\u05D0'"])
    inputs.append("a\u0301b\u0301 c\u200Dd")
    expected.append(["a\u0301b\u0301", " ", "c\u200Dd"])
    inputs.append("\u200D\u2139a")
    expected.append(["\u200D\u2139a"])
    inputs.append("foo.bar:baz 1.5 1,000")
    expected.append(["foo.bar:baz", " ", "1.5", " ", "1,000"])
    for k in range(len(inputs)):
        var got = split_word_bound_indices(inputs[k])
        var offset = 0
        assert_equal(len(got), len(expected[k]), inputs[k])
        for i in range(len(got)):
            assert_equal(got[i].start, offset, inputs[k])
            assert_equal(got[i].text, expected[k][i], inputs[k])
            offset += expected[k][i].byte_length()
        assert_equal(offset, inputs[k].byte_length())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
