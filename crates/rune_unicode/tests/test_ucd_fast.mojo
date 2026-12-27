# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/word_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of the ASCII fast paths in `word.mojo` and `normalize.mojo`: the private SWAR mask tests of
`word_fast_tests.rs` plus checks that the public functions equal the `_general` ones on the cases of
`word_fast_tests.rs` and `normalize_fast_tests.rs` and on a generated corpus."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_unicode.lookup import lookup
from rune_unicode.enums import WordBreak
from rune_unicode.word import split_word_bound_indices, word_break_boundaries
from rune_unicode.normalize import to_nfc, to_nfd, normalize_nfc, decompose_nfd
from rune_unicode.word import (
    SWAR_HI,
    SWAR_LO7,
    in_range_lo7,
    eq_byte,
    not_ident_mask,
    not_space_mask,
    is_ascii_ident,
    expected_ascii_wb,
    load_le64,
    split_word_bound_indices_general,
    word_break_boundaries_general,
)
from rune_unicode.normalize import (
    ascii_prefix_len,
    to_nfc_general,
    to_nfd_general,
    normalize_nfc_general,
    decompose_nfd_general,
)
from rune_unicode.utf8 import encode_all


def test_ascii_word_break_table_matches_fast_path() raises:
    for b in range(128):
        var p = lookup(UInt32(b))
        assert_true(p.word_break() == expected_ascii_wb(UInt8(b)), "WordBreak " + String(b))
        assert_true(not p.is_extended_pictographic())


def lanes_word(lanes: List[UInt8]) -> UInt64:
    return load_le64(Span(lanes), 0)


def test_swar_masks_are_carry_free_and_exact() raises:
    var boundaries: List[UInt8] = [
        0x00, 0x01, 0x1F, 0x20, 0x21, 0x2F, 0x30, 0x39, 0x3A, 0x40, 0x41, 0x5A, 0x5B, 0x5E,
        0x5F, 0x60, 0x61, 0x7A, 0x7B, 0x7F, 0x80, 0xA0, 0xBF, 0xC1, 0xDF, 0xE1, 0xFE, 0xFF,
    ]
    for b in range(256):
        for lane in range(8):
            var lanes = List[UInt8](length=8, fill=97)
            lanes[lane] = UInt8(b)
            var w = lanes_word(lanes)
            var want = UInt64(0) if is_ascii_ident(UInt8(b)) else (UInt64(0x80) << UInt64(lane * 8))
            assert_equal(not_ident_mask(w), want, "b=" + String(b) + " lane=" + String(lane))
    for ai in range(len(boundaries)):
        for bi in range(len(boundaries)):
            var a = boundaries[ai]
            var b = boundaries[bi]
            var lanes: List[UInt8] = [a, b, a, b, 0xFF, 0x00, 0x7F, 0x80]
            var w = lanes_word(lanes)
            var exp_ident = UInt64(0)
            var exp_space = UInt64(0)
            var exp_eq = UInt64(0)
            var exp_range = UInt64(0)
            for i in range(8):
                var x = lanes[i]
                var bit = UInt64(0x80) << UInt64(i * 8)
                if not is_ascii_ident(x):
                    exp_ident |= bit
                if x != 32:
                    exp_space |= bit
                if x == a:
                    exp_eq |= bit
                var lo = x & 0x7F
                if lo >= 65 and lo <= 90:
                    exp_range |= bit
            assert_equal(not_ident_mask(w), exp_ident)
            assert_equal(not_space_mask(w), exp_space)
            assert_equal(eq_byte(w, a), exp_eq)
            assert_equal(in_range_lo7(w & SWAR_LO7, 65, 90), exp_range)
            assert_equal(not_ident_mask(w) & ~SWAR_HI, UInt64(0))
            assert_equal(not_space_mask(w) & ~SWAR_HI, UInt64(0))


def rep(s: String, n: Int) -> String:
    var o = String()
    for _ in range(n):
        o += s
    return o^


def same_words(input: String) raises:
    var a = split_word_bound_indices_general(input)
    var b = split_word_bound_indices(input)
    assert_equal(len(a), len(b), "segment count for " + input)
    for i in range(len(a)):
        assert_equal(a[i].start, b[i].start)
        assert_equal(a[i].text, b[i].text)
    var x = word_break_boundaries_general(input)
    var y = word_break_boundaries(input)
    assert_equal(len(x), len(y))
    for i in range(len(x)):
        assert_equal(x[i], y[i])


def same_norm(input: String) raises:
    var c1 = to_nfc_general(input)
    var c2 = to_nfc(input)
    assert_equal(c1.borrowed, c2.borrowed, "nfc borrowed for " + input)
    assert_equal(c1.text, c2.text)
    var d1 = to_nfd_general(input)
    var d2 = to_nfd(input)
    assert_equal(d1.borrowed, d2.borrowed)
    assert_equal(d1.text, d2.text)
    var o = String("stale")
    normalize_nfc(input, o)
    assert_equal(o, c1.text)
    var o2 = String("stale")
    decompose_nfd(input, o2)
    assert_equal(o2, d1.text)


def test_ascii_prefix_len() raises:
    for n in range(0, 40):
        var s = rep("a", n)
        assert_equal(ascii_prefix_len(s.as_bytes()), n)
        var t = s + "\u00E9tail"
        assert_equal(ascii_prefix_len(t.as_bytes()), n)
        assert_equal(ascii_prefix_len(t.as_bytes(), 1) if n > 0 else n, n - 1 if n > 0 else 0)


def test_fast_words_on_upstream_cases() raises:
    var cases: List[String] = [
        "", "a.b", "a..b", "a.", ".a", "a.1", "1.a", "a_b.c", "a_.c", "1_2,3", "1_,3", "a1.2",
        "1a.b", "1a,2", "1,234.56", "can't", "'quoted'", "1'2", "1'a", "a'1", "a:b", "a:1",
        "1:2", "a;b", "1;2", "a,b", "a\"b", "1\"2", "\"hello\"", "\"\u05E9\u05DC\u05D5\u05DD\"",
        "\u05E9\"\u05DD", "a\u05E9\"\u05DD", "a\u05E9'", "a'", "a\"\u05E9", "foo_\u30AB\u30BF",
        "foo\u00E9", "foo\u65E5", " \u200D ", "  \u0301", "  \u0301 ", "  \u2000 ", ".\u0301",
        ".\u200D\U0001F600", "a:\u200D\U0001F600", "12345678:\u200D\U0001F600", "abcdefgh:\u200D\U0001F600",
        "\u200D\U0001F600a", "a.\u0301b", "a:\u0301", "1,\u03012", "\r\n", "\r", "\n", "\r\r\n",
        "\n\r", "\x0B", "\x0C", "\r\u0301", "\n\u0301", "\x0B\u0301", "\x0C\u0301", "a\r\nb",
        "\t\t", "!!", "\t ", " \t", "\u65E5hello", "\u65E5   !", "\u65E5\r\n", "\u65E5!",
        "\u65E5a.b", "\u65E5a\u00E9", "\u65E5  \u0301 ", "a..", "a.\u0301", "a:\u65E5",
        "\U0001F1FA\U0001F1F8hello", "\u200Dhello", "a.\u200D\U0001F600",
    ]
    for i in range(len(cases)):
        same_words(cases[i])
    for ln in [1, 7, 8, 9, 15, 16, 17, 24]:
        var letters = rep("x", ln)
        var digits = rep("1", ln)
        var sp = rep(" ", ln)
        same_words(letters + ".y")
        same_words(letters + ".")
        same_words(letters + "..")
        same_words(digits + ",2")
        same_words(digits + ",a")
        same_words(letters + "\r\n")
        same_words(sp + letters + " ")
        same_words(letters + "\u0301")
        same_words(letters + "\u0301!")
        same_words(sp + "\u0301")
        same_words(sp + "\u200D ")
        same_words(letters + "_" + digits + "!")


def test_fast_normalize_on_upstream_cases() raises:
    var cases: List[String] = [
        "", "a", "a\u0301", "ba\u0301", "hello\u0301", "a\u0301b", "hello\u0301 world",
        "1234567e\u0301", "12345678e\u0301", "123456789e\u0301", "caf\u00E9",
        "na\u00EFve fa\u00E7ade r\u00E9sum\u00E9", "caf\u00E9 \u2014 great", "Wait\u2026 don\u2019t go!",
        "\u65E5\u672C\u8A9E\u30C6\u30B9\u30C8", "\uD55C\uAD6D\uC5B4 \uAC00\uB098\uB2E4 \uAC01",
        "emoji \U0001F389\U0001F680 ok", "ab\u0301", "x\u00E9\u0301y", "boundary\u02FFok",
        "\u00E9\u0323", "caf\u00E9\u0323!", "\u1E0A\u0323", "e\u0301\u0301", "\u00E9\u0301",
        "a\u0302\u0301", "a\u0301\u0302", "e\u0302\u0323", "\u1100\u1161", "\u1100\u1161\u11A8",
        "\uAC00\u11A8", "\uAC00", "\uAC01\u11A8", "\uAC00\u0301\u11A8", "\u1100\u0301\u1161",
        "hi \u1100\u1161\u11A8 bye", "\u09C7\u09BE", "\u09CB", "\u0F43", "x\u0F43y", "\U0001D15E",
        "\u2126", "\u212B", "\u212A", "\uF900", "\U0002F800", "\u0344", "a\u0344b", "\u0F73",
        "a\u0301\u0F73b", "\u0301", "\u0301a", "\u0301\u0323", "\u0301\u0323 \u2014 ok",
        "long ASCII prefix \u2014 caf\u00E9 \u2014 \uAC01 \U0001F389 e\u0301",
        "prefix0123456789 \u00E9 middle0123456789 \uAC01 end",
    ]
    for i in range(len(cases)):
        same_norm(cases[i])
    for ln in range(0, 66):
        same_norm(rep("a", ln))
    for off in range(0, 18):
        same_norm(rep("x", off) + "\u2014tail0123456789")
        same_norm(rep("x", off) + "e\u0301tail0123456789")
    for count in [31, 32, 33, 34, 40, 45]:
        same_norm("\u00E1" + rep("\u0301", count))
        same_norm("a" + rep("\u0301", count))
        same_norm("a" + rep("\u0301", count) + "\u0323z")
        same_norm(rep("\u0301", count) + "\u0323")


def test_fast_equals_slow_on_generated_corpus() raises:
    var alphabet: List[UInt32] = [
        0x61, 0x5A, 0x37, 0x5F, 0x20, 0x0D, 0x0A, 0x0B, 0x2E, 0x2C, 0x3A, 0x3B, 0x27, 0x22,
        0x21, 0x09, 0xE9, 0x301, 0x323, 0x200D, 0x1F600, 0x65E5, 0x5E9, 0x30AB, 0x1100, 0x1161,
        0x11A8, 0xAC00, 0x1F1FA, 0x2014, 0x2000, 0x2126,
    ]
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for _ in range(4000):
        seed = seed * 6364136223846793005 + 1442695040888963407
        var n = Int((seed >> 33) % 24)
        var cps = List[UInt32]()
        for _ in range(n):
            seed = seed * 6364136223846793005 + 1442695040888963407
            cps.append(alphabet[Int((seed >> 33) % UInt64(len(alphabet)))])
        var s = encode_all(cps)
        same_words(s)
        same_norm(s)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
