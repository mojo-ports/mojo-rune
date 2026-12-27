# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/word_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Word segmentation tests (`word_fast_tests.rs` minus the private SWAR mask tests, which test
fast paths the port does not have) plus the word cases of `tests/ucd_conformance.rs`."""
from std.testing import assert_equal, assert_true, TestSuite
from rune_unicode.word import split_word_bound_indices, word_break_boundaries
from rune_unicode.lookup import lookup
from rune_unicode.enums import WordBreak


def assert_words(input: String, expected: List[String]) raises:
    var pairs = split_word_bound_indices(input)
    assert_equal(len(pairs), len(expected), "segment count for " + input)
    var pos = 0
    var bounds = List[Int]()
    bounds.append(0)
    for i in range(len(pairs)):
        assert_equal(pairs[i].text, expected[i], "segment " + String(i) + " of " + input)
        assert_equal(pairs[i].start, pos)
        pos += pairs[i].text.byte_length()
        bounds.append(pos)
    assert_equal(pos, input.byte_length())
    var got = word_break_boundaries(input)
    assert_equal(len(got), len(bounds))
    for i in range(len(bounds)):
        assert_equal(got[i], bounds[i])


def rep(s: String, n: Int) -> String:
    var o = String()
    for _ in range(n):
        o += s
    return o^


def expected_ascii_wb(b: Int) -> WordBreak:
    if (b >= 65 and b <= 90) or (b >= 97 and b <= 122):
        return WordBreak.ALetter
    if b >= 48 and b <= 57:
        return WordBreak.Numeric
    if b == 95:
        return WordBreak.ExtendNumLet
    if b == 32:
        return WordBreak.WSegSpace
    if b == 13:
        return WordBreak.CR
    if b == 10:
        return WordBreak.LF
    if b == 0x0B or b == 0x0C:
        return WordBreak.Newline
    if b == 58:
        return WordBreak.MidLetter
    if b == 44 or b == 59:
        return WordBreak.MidNum
    if b == 46:
        return WordBreak.MidNumLet
    if b == 39:
        return WordBreak.SingleQuote
    if b == 34:
        return WordBreak.DoubleQuote
    return WordBreak.Other


def test_ascii_word_break_table() raises:
    for b in range(128):
        var p = lookup(UInt32(b))
        assert_true(p.word_break() == expected_ascii_wb(b), "WordBreak mismatch for ASCII " + String(b))
        assert_true(not p.is_extended_pictographic())


def test_ident_and_space_alignment_sweeps() raises:
    assert_words("", List[String]())
    for length in range(1, 25):
        var ident = String()
        for i in range(length):
            var m = i % 4
            if m == 0:
                ident += "a"
            elif m == 1:
                ident += "Z"
            elif m == 2:
                ident += "7"
            else:
                ident += "_"
        assert_words(ident, [ident])
        assert_words(ident + "!", [ident, "!"])
        assert_words(ident + "\r\n", [ident, "\r\n"])
        var spaces = rep(" ", length)
        assert_words(spaces, [spaces])
        assert_words(spaces + ident + " ", [spaces, ident, " "])


def check(input: String, expected: List[String]) raises:
    assert_words(input, expected)


def test_ascii_bridges_and_non_bridges() raises:
    check("a.b", ["a.b"])
    check("a..b", ["a", ".", ".", "b"])
    check("a.", ["a", "."])
    check(".a", [".", "a"])
    check("a.1", ["a", ".", "1"])
    check("1.a", ["1", ".", "a"])
    check("a_b.c", ["a_b.c"])
    check("a_.c", ["a_", ".", "c"])
    check("1_2,3", ["1_2,3"])
    check("1_,3", ["1_", ",", "3"])
    check("a1.2", ["a1.2"])
    check("1a.b", ["1a.b"])
    check("1a,2", ["1a", ",", "2"])
    check("1,234.56", ["1,234.56"])
    check("can't", ["can't"])
    check("'quoted'", ["'", "quoted", "'"])
    check("1'2", ["1'2"])
    check("1'a", ["1", "'", "a"])
    check("a'1", ["a", "'", "1"])
    check("a:b", ["a:b"])
    check("a:1", ["a", ":", "1"])
    check("1:2", ["1", ":", "2"])
    check("a;b", ["a", ";", "b"])
    check("1;2", ["1;2"])
    check("a,b", ["a", ",", "b"])
    check('a"b', ["a", '"', "b"])
    check('1"2', ["1", '"', "2"])
    check('"hello"', ['"', "hello", '"'])
    var lens: List[Int] = [7, 8, 9, 15, 16, 17]
    for li in range(len(lens)):
        var n = lens[li]
        var letters = rep("x", n)
        check(letters + ".y", [letters + ".y"])
        check(letters + ".", [letters, "."])
        check(letters + "..", [letters, ".", "."])
        var digits = rep("1", n)
        check(digits + ",2", [digits + ",2"])
        check(digits + ",a", [digits, ",", "a"])


def test_non_ascii_hebrew_combining_and_zwj_transitions() raises:
    check('"\u05E9\u05DC\u05D5\u05DD"', ['"', "\u05E9\u05DC\u05D5\u05DD", '"'])
    check('\u05E9"\u05DD', ['\u05E9"\u05DD'])
    check('a\u05E9"\u05DD', ['a\u05E9"\u05DD'])
    check("a\u05E9'", ["a\u05E9'"])
    check("a'", ["a", "'"])
    check('a"\u05E9', ["a", '"', "\u05E9"])
    check("foo_\u30AB\u30BF", ["foo_\u30AB\u30BF"])
    check("foo\u00E9", ["foo\u00E9"])
    check("foo\u65E5", ["foo", "\u65E5"])
    check(" \u200D ", [" \u200D", " "])
    check("  \u0301", ["  \u0301"])
    check("  \u0301 ", ["  \u0301", " "])
    check("  \u2000 ", ["  \u2000 "])
    check(".\u0301", [".\u0301"])
    check(".\u200D\U0001F600", [".\u200D\U0001F600"])
    check("a:\u200D\U0001F600", ["a", ":\u200D\U0001F600"])
    check("12345678:\u200D\U0001F600", ["12345678", ":\u200D\U0001F600"])
    check("abcdefgh:\u200D\U0001F600", ["abcdefgh", ":\u200D\U0001F600"])
    check("\u200D\U0001F600a", ["\u200D\U0001F600", "a"])
    check("a.\u0301b", ["a.\u0301b"])
    check("a:\u0301", ["a", ":\u0301"])
    check("1,\u03012", ["1,\u03012"])
    var lens: List[Int] = [1, 7, 8, 9, 15, 16, 17]
    for li in range(len(lens)):
        var n = lens[li]
        var word_mark = rep("a", n) + "\u0301"
        check(word_mark, [word_mark])
        check(word_mark + "!", [word_mark, "!"])
        var sp_mark = rep(" ", n) + "\u0301"
        check(sp_mark, [sp_mark])
        var sp_zwj = rep(" ", n) + "\u200D"
        check(sp_zwj + " ", [sp_zwj, " "])


def test_linebreaks_and_cached_lookahead_handoffs() raises:
    check("\r\n", ["\r\n"])
    check("\r", ["\r"])
    check("\n", ["\n"])
    check("\r\r\n", ["\r", "\r\n"])
    check("\n\r", ["\n", "\r"])
    check("\x0B", ["\x0B"])
    check("\x0C", ["\x0C"])
    check("\r\u0301", ["\r", "\u0301"])
    check("\n\u0301", ["\n", "\u0301"])
    check("\x0B\u0301", ["\x0B", "\u0301"])
    check("\x0C\u0301", ["\x0C", "\u0301"])
    check("a\r\nb", ["a", "\r\n", "b"])
    check("\t\t", ["\t", "\t"])
    check("!!", ["!", "!"])
    check("\t ", ["\t", " "])
    check(" \t", [" ", "\t"])
    check("\u65E5hello", ["\u65E5", "hello"])
    check("\u65E5   !", ["\u65E5", "   ", "!"])
    check("\u65E5\r\n", ["\u65E5", "\r\n"])
    check("\u65E5!", ["\u65E5", "!"])
    check("\u65E5a.b", ["\u65E5", "a.b"])
    check("\u65E5a\u00E9", ["\u65E5", "a\u00E9"])
    check("\u65E5  \u0301 ", ["\u65E5", "  \u0301", " "])
    check("a..", ["a", ".", "."])
    check("a.\u0301", ["a", ".\u0301"])
    check("\u05E9\u05DC\u05D5\u05DD..", ["\u05E9\u05DC\u05D5\u05DD", ".", "."])
    check("a:\u65E5", ["a", ":", "\u65E5"])
    check("\U0001F1FA\U0001F1F8hello", ["\U0001F1FA\U0001F1F8", "hello"])
    check("\u200Dhello", ["\u200D", "hello"])
    check("a.\u200D\U0001F600", ["a", ".\u200D\U0001F600"])


def test_conformance_word_vectors() raises:
    var e = word_break_boundaries("")
    assert_equal(len(e), 1)
    assert_equal(e[0], 0)
    check(
        "don't stop 1,234.56! 日本",
        ["don't", " ", "stop", " ", "1,234.56", "!", " ", "日", "本"],
    )
    # WB3d: WSegSpace without intervening Extend joins; with Extend splits
    check("a  b \u0300 c", ["a", "  ", "b", " \u0300", " ", "c"])
    # WB6 + WB3c rewind for non-ALetter ExtPict, and preserve ALetter state for ExtPict+ALetter
    check("a:\u200D😀", ["a", ":\u200D😀"])
    check("\u200D\u24C2\u24C2", ["\u200D\u24C2\u24C2"])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
