# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/suggest/ngram_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for ASCII n-gram pre-filter parity and `NeedleNgrams` bloom-gated `ngram_3` scoring
against a naive reference."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_hunspell.hunspell_ngram_score import (
    NeedleNgrams,
    ascii_char_mask,
    char_bit,
    fold_lowercase,
    ngram_3,
)
from rune_hunspell.hunspell_suggest_ctx import MAX_SUGGEST_CHARS
from rune_hunspell.hunspell_util import SV


def cps(s: String) -> List[UInt32]:
    return SV.of(s).chars()


def contains(h: List[UInt32], ch: UInt32) -> Bool:
    for k in range(len(h)):
        if h[k] == ch:
            return True
    return False


def window_eq(a: List[UInt32], ai: Int, b: List[UInt32], bi: Int, n: Int) -> Bool:
    for k in range(n):
        if a[ai + k] != b[bi + k]:
            return False
    return True


def ngram_3_ref(needle: List[UInt32], haystack: List[UInt32], hay_mask: UInt64, any_mismatch: Bool) -> Int:
    var l1 = len(needle)
    var l2 = len(haystack)
    var max_n = min(min(l1, l2), 3)
    var score = 0
    for n in range(1, max_n + 1):
        var matches = 0
        if n == 1:
            for i in range(l1):
                var ch = needle[i]
                if (hay_mask & char_bit(ch)) != 0 and contains(haystack, ch):
                    matches += 1
        else:
            for i in range(l1 - n + 1):
                var all_in = True
                for k in range(n):
                    if (hay_mask & char_bit(needle[i + k])) == 0:
                        all_in = False
                if not all_in:
                    continue
                var found = False
                for j in range(l2 - n + 1):
                    if window_eq(needle, i, haystack, j, n):
                        found = True
                        break
                if found:
                    matches += 1
        score += matches
        if matches == 0:
            break
    var excess: Int
    if any_mismatch:
        excess = (l2 - l1 if l2 >= l1 else l1 - l2) - 2
    else:
        excess = l2 - l1 - 2
    if excess > 0:
        score -= excess
    return score


def next_u64(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    state = x
    return x


def slice_mask(chars: List[UInt32]) -> UInt64:
    var m: UInt64 = 0
    for i in range(len(chars)):
        m |= char_bit(chars[i])
    return m


def test_ascii_char_mask_matches_fold_lowercase_for_all_ascii_bytes() raises:
    var lc = List[UInt32]()
    for b in range(128):
        var s = chr(b)
        var expected = fold_lowercase(SV.of(s), lc)
        assert_equal(ascii_char_mask(SV.of(s)), expected, String(b))
        assert_equal(len(lc), 1, String(b))
        var lower = b + 32 if (b >= 65 and b <= 90) else b
        assert_equal(Int(lc[0]), lower, String(b))
    var sample = String("AbCdEfGhIjKlMnOpQrStUvWxYz0123456789'-")
    assert_equal(ascii_char_mask(SV.of(sample)), fold_lowercase(SV.of(sample), lc))


def test_ngram_3_matches_naive_reference_across_ascii_utf8_and_overflow_len() raises:
    var words = List[String]()
    words.append("")
    words.append("a")
    words.append("ab")
    words.append("abc")
    words.append("\u0000\u007f")
    words.append("\u0080\u00ff")
    words.append("tommorow")
    words.append("tomorrow")
    words.append("dissapoint")
    words.append("disappoint")
    words.append("restaraunt")
    words.append("restaurant")
    words.append("caf\u00e9")
    words.append("cafe\u0301")
    words.append("stra\u00dfe")
    words.append("strasse")
    words.append("i\u0307stanbul")
    words.append("\u043f\u0440\u0438\u0432\u0435\u0442")
    words.append("\u4e2d\u6587\u6e2c\u8a66")
    words.append("\U0001f980\U0001f525\u2728")
    words.append("abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz01")
    words.append("abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz01234567")
    var parsed = List[List[UInt32]]()
    for i in range(len(words)):
        parsed.append(cps(words[i]))
    var none_pre = NeedleNgrams()
    for ni in range(len(parsed)):
        var needle = parsed[ni].copy()
        var pre = NeedleNgrams.new(needle)
        assert_equal(pre.valid, len(needle) <= MAX_SUGGEST_CHARS)
        for hi in range(len(parsed)):
            var hay = parsed[hi].copy()
            var hm = slice_mask(hay)
            for mm in range(2):
                var any_mm = mm == 1
                var expected = ngram_3_ref(needle, hay, hm, any_mm)
                assert_equal(ngram_3(needle, pre, hay, hm, any_mm), expected)
                assert_equal(ngram_3(needle, none_pre, hay, hm, any_mm), expected)

    # Mismatched-length precomputed NeedleNgrams falls back safely.
    var ab = List[UInt32]()
    ab.append(97)
    ab.append(98)
    var short_pre = NeedleNgrams.new(ab)
    var long = List[UInt32]()
    long.append(97)
    long.append(98)
    long.append(99)
    long.append(100)
    var hm2 = slice_mask(long)
    assert_equal(ngram_3(long, short_pre, long, hm2, True), ngram_3_ref(long, long, hm2, True))

    # Deterministic randomized parity over ASCII + multi-byte UTF-8 scalars.
    var alphabet = List[UInt32]()
    var alpha_src = List[Int]()
    alpha_src.append(97)
    alpha_src.append(98)
    alpha_src.append(99)
    alpha_src.append(101)
    alpha_src.append(105)
    alpha_src.append(111)
    alpha_src.append(114)
    alpha_src.append(115)
    alpha_src.append(116)
    alpha_src.append(122)
    alpha_src.append(0)
    alpha_src.append(0x7F)
    alpha_src.append(0x80)
    alpha_src.append(0xE9)
    alpha_src.append(0xDF)
    alpha_src.append(0x436)
    alpha_src.append(0x4E2D)
    alpha_src.append(0x1F980)
    for i in range(len(alpha_src)):
        alphabet.append(UInt32(alpha_src[i]))
    var seed: UInt64 = 0x5EEDCAFE12345678
    for i in range(2000):
        var needle = List[UInt32]()
        var hay = List[UInt32]()
        var l1 = Int(next_u64(seed) % 25)
        var l2 = Int(next_u64(seed) % 25)
        for _ in range(l1):
            needle.append(alphabet[Int(next_u64(seed) % UInt64(len(alphabet)))])
        for _ in range(l2):
            hay.append(alphabet[Int(next_u64(seed) % UInt64(len(alphabet)))])
        var pre = NeedleNgrams.new(needle)
        var hm = slice_mask(hay)
        var any_mm = (i & 1) == 1
        assert_equal(ngram_3(needle, pre, hay, hm, any_mm), ngram_3_ref(needle, hay, hm, any_mm))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
