# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/fast_check_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for reusable `CheckScratch`, `Dictionary.check_with_scratch`, and `suggest` n-gram parity."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_hunspell.hunspell_check import CheckScratch
from rune_hunspell.hunspell_error import MAX_WORD_BYTES
from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.tests.hunspell_test_util import chk, dnew, eq_list, rep, suggest
from rune_hunspell.hunspell_util import SV


def assert_scratch_empty(scratch: CheckScratch) raises:
    assert_true(scratch.stem.len() == 0, "stem must be empty")
    assert_true(scratch.mid.len() == 0, "mid must be empty")
    assert_true(scratch.case_a.len() == 0, "case_a must be empty")
    assert_true(scratch.case_b.len() == 0, "case_b must be empty")
    assert_true(scratch.cleaned.len() == 0, "cleaned must be empty")


def cws(d: Dictionary, word: String, mut scratch: CheckScratch) -> Bool:
    return d.check_with_scratch(SV.of(word), scratch)


def test_check_with_scratch_matches_check_across_cases_affixes_compounds_and_ignore() raises:
    var aff = String(
        "SET UTF-8\nIGNORE '\nICONV 1\nICONV \u2019 '\nKEEPCASE K\nFORBIDDENWORD !\nNEEDAFFIX N\nCIRCUMFIX"
        " X\nCOMPOUNDMIN 2\nCOMPOUNDFLAG C\nBREAK 1\nBREAK -\nPFX U Y 1\nPFX U 0 un .\nPFX G Y 1\nPFX G 0 ge/X"
        " .\nSFX E Y 1\nSFX E 0 ed/X .\nSFX S Y 1\nSFX S 0 s .\n"
    )
    var dic = String("10\nhello\ncat/SC\ndog/SC\nhappy/U\nmach/NGE\niPhone/S\nkeep/K\nbad/!\nbadword/!\ncafe\u0301\n")
    var dict = dnew(aff, dic)
    var words = List[String]()
    var expect = List[Bool]()

    def_probe(words, expect, "", False)
    def_probe(words, expect, "hello", True)
    def_probe(words, expect, "Hello", True)
    def_probe(words, expect, "HELLO", True)
    def_probe(words, expect, "hElLo", False)
    def_probe(words, expect, "iPhone", True)
    def_probe(words, expect, "Iphone", False)
    def_probe(words, expect, "IPHONE", True)
    def_probe(words, expect, "iPhones", True)
    def_probe(words, expect, "cats", True)
    def_probe(words, expect, "Cats", True)
    def_probe(words, expect, "CATS", True)
    def_probe(words, expect, "unhappy", True)
    def_probe(words, expect, "Unhappy", True)
    def_probe(words, expect, "UNHAPPY", True)
    def_probe(words, expect, "catdog", True)
    def_probe(words, expect, "CATDOG", True)
    def_probe(words, expect, "cat-dog", True)
    def_probe(words, expect, "cat-missing", False)
    def_probe(words, expect, "keep", True)
    def_probe(words, expect, "Keep", False)
    def_probe(words, expect, "KEEP", False)
    def_probe(words, expect, "bad", False)
    def_probe(words, expect, "Bad", False)
    def_probe(words, expect, "BAD", False)
    def_probe(words, expect, "badword", False)
    def_probe(words, expect, "he'llo", True)
    def_probe(words, expect, "he\u2019llo", True)
    def_probe(words, expect, "'cat's'", True)
    def_probe(words, expect, "'''", False)
    def_probe(words, expect, "gemached", True)
    def_probe(words, expect, "gemach", False)
    def_probe(words, expect, "mached", False)
    def_probe(words, expect, "mach", False)
    def_probe(words, expect, "cafe\u0301", True)
    def_probe(words, expect, "unknown", False)

    var scratch = CheckScratch()
    for i in range(len(words)):
        var via_check = chk(dict, words[i])
        var via_scratch = cws(dict, words[i], scratch)
        assert_equal(via_check, expect[i], words[i])
        assert_equal(via_scratch, via_check, words[i])
        assert_scratch_empty(scratch)
    # Reverse order with the same scratch confirms prior buffers never leak across words.
    for k in range(len(words)):
        var i = len(words) - 1 - k
        assert_equal(cws(dict, words[i], scratch), chk(dict, words[i]), words[i])
        assert_scratch_empty(scratch)


def def_probe(mut words: List[String], mut expect: List[Bool], w: String, e: Bool):
    words.append(w)
    expect.append(e)


def test_check_with_scratch_matches_compoundrule_nfa() raises:
    var aff = String("SET UTF-8\nCOMPOUNDMIN 1\nONLYINCOMPOUND c\nCOMPOUNDRULE 2\nCOMPOUNDRULE n*1t\nCOMPOUNDRULE n*mp\n")
    var dic = String("7\n0/nm\n0th/pt\n1/n1\n1st/p\n1th/tc\n2/nm\n2nd/p\n")
    var dict = dnew(aff, dic)
    var scratch = CheckScratch()
    var words = List[String]()
    words.append("1st")
    words.append("21st")
    words.append("21ST")
    words.append("100th")
    words.append("1th")
    words.append("11st")
    words.append("211st")
    words.append("")
    for i in range(len(words)):
        assert_equal(cws(dict, words[i], scratch), chk(dict, words[i]), words[i])
        assert_scratch_empty(scratch)


def test_check_scratch_clears_stale_contents_and_shrinks_after_oversized_word() raises:
    var dict = dnew(String("SET UTF-8\nIGNORE '\n"), String("1\nhello\n"))
    var scratch = CheckScratch()
    scratch.stem.push_sv(SV.of(String("stale_hello")))
    scratch.mid.push_sv(SV.of(String("stale_mid")))
    scratch.case_a.push_sv(SV.of(String("stale_a")))
    scratch.case_b.push_sv(SV.of(String("stale_b")))
    scratch.cleaned.push_sv(SV.of(String("hello")))

    assert_false(cws(dict, String("nope"), scratch))
    assert_scratch_empty(scratch)

    # Words strictly larger than MAX_WORD_BYTES are rejected and leave scratch empty.
    var too_long = rep(String("A"), MAX_WORD_BYTES + 128)
    assert_false(cws(dict, too_long, scratch))
    assert_scratch_empty(scratch)

    # 2,048 copies of U+0130 are 4,096 UTF-8 bytes and expand to 6,144 bytes when lowercased;
    # check_with_scratch shrinks retained buffers back to at most MAX_WORD_BYTES.
    var expanding = rep(String("\u0130"), MAX_WORD_BYTES // 2)
    assert_equal(expanding.byte_length(), MAX_WORD_BYTES)
    assert_false(cws(dict, expanding, scratch))
    assert_scratch_empty(scratch)
    assert_true(scratch.stem.capacity() <= MAX_WORD_BYTES)
    assert_true(scratch.mid.capacity() <= MAX_WORD_BYTES)
    assert_true(scratch.case_a.capacity() <= MAX_WORD_BYTES)
    assert_true(scratch.case_b.capacity() <= MAX_WORD_BYTES)
    assert_true(scratch.cleaned.capacity() <= MAX_WORD_BYTES)

    # Exercise retained capacity reuse on both case folding and IGNORE stripping, then shrink.
    var long_ascii = rep(String("A"), 1024)
    assert_false(cws(dict, long_ascii, scratch))
    assert_true(scratch.case_a.capacity() >= 1024)
    var long_ignored = rep(String("a"), 512) + String("'")
    assert_false(cws(dict, long_ignored, scratch))
    assert_true(scratch.cleaned.capacity() >= 512)

    scratch.clear_and_shrink(32)
    assert_scratch_empty(scratch)
    assert_true(scratch.case_a.capacity() <= 32)
    assert_true(scratch.cleaned.capacity() <= 32)

    scratch.clear_and_shrink(0)
    assert_equal(scratch.case_a.capacity(), 0)
    assert_equal(scratch.cleaned.capacity(), 0)


def lst1(a: String) -> List[String]:
    var r = List[String]()
    r.append(a)
    return r^


def test_ngram_suggest_preserves_order_and_ascii_length_bound() raises:
    var stem_64 = rep(String("ab"), 32)
    var over_64 = rep(String("cd"), 32) + String("c")
    assert_equal(stem_64.byte_length(), 64)
    assert_equal(over_64.byte_length(), 65)

    var dic = String(
        "10\ntomorrow\ntomorrows\ndisappoint\nrestaurant\nrhythm\nr\u00e9sum\u00e9\n"
        "\u043f\u0440\u0438\u0432\u0435\u0442\nbizarre\n"
    )
    dic += stem_64 + String("\n") + over_64 + String("\n")

    var dict = dnew(String("SET UTF-8\n"), dic)
    var two = List[String]()
    two.append("tomorrow")
    two.append("tomorrows")
    assert_true(eq_list(suggest(dict, String("tommorow")), two))
    assert_true(eq_list(suggest(dict, String("dissapoint")), lst1(String("disappoint"))))
    assert_true(eq_list(suggest(dict, String("r\u00e9summe")), lst1(String("r\u00e9sum\u00e9"))))
    assert_true(
        eq_list(
            suggest(dict, String("\u043f\u0440\u0438\u0435\u0435\u0442")),
            lst1(String("\u043f\u0440\u0438\u0432\u0435\u0442")),
        )
    )
    assert_equal(len(suggest(dict, String("zzzzzz"))), 0)

    # Exact 64-char ASCII stem survives the pre-filter; 65-char ASCII stem is excluded.
    var query_64 = rep(String("ab"), 31) + String("xy")
    assert_true(eq_list(suggest(dict, query_64), lst1(stem_64)))
    var query_over = rep(String("cd"), 32)
    assert_equal(len(suggest(dict, query_over)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
