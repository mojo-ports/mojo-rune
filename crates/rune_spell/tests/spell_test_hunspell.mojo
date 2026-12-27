# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/hunspell_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for per-call word deduplication (capped at `MAX_WORD_CACHE_ENTRIES`) and scratch-reusing
`misspelled` checks."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_hunspell.hunspell_lib import Dictionary
from rune_spell.spell_hunspell import MAX_WORD_CACHE_ENTRIES, WordPredicate, misspelled, misspelled_with, parse
from rune_spell.tests.spell_test_util import assert_ranges, assert_strs, bytes_of, parse_ok, strs, words_at
from rune_spell.spell_util import ByteRange


struct ConstPred(Movable, WordPredicate):
    var val: Bool

    def __init__(out self, val: Bool):
        self.val = val

    def is_correct(mut self, word: String) -> Bool:
        return self.val


struct CountPred(Movable, WordPredicate):
    """Counts calls per word; `target` is the only correct word (or, with `parity`, those whose first
    byte is even)."""

    var target: String
    var parity: Bool
    var counts: Dict[String, Int]

    def __init__(out self, target: String, parity: Bool):
        self.target = target
        self.parity = parity
        self.counts = Dict[String, Int]()

    def is_correct(mut self, word: String) -> Bool:
        var c = self.counts.get(word)
        if c:
            self.counts[word] = c.value() + 1
        else:
            self.counts[word] = 1
        if self.parity:
            return word.as_bytes()[0] % 2 == 0
        return word == self.target

    def calls(self, word: String) -> Int:
        var c = self.counts.get(word)
        if c:
            return c.value()
        return 0


struct DictPred(Movable, WordPredicate):
    var d: Dictionary

    def __init__(out self, var d: Dictionary):
        self.d = d^

    def is_correct(mut self, word: String) -> Bool:
        from rune_hunspell.hunspell_util import SV

        var r = self.d.check(SV.of(word))
        _ = word.byte_length()
        return r


def alpha_word(n_in: Int) -> String:
    var n = n_in
    var b = List[UInt8]()
    for _ in range(4):
        b.append(UInt8(97 + n % 26))
        n //= 26
    return String(unsafe_from_utf8=Span(b))


def test_misspelled_with_deduplicates_repeated_words_and_skips_non_prose() raises:
    var always_bad = ConstPred(False)
    assert_equal(len(misspelled_with("", always_bad)), 0)
    assert_equal(len(misspelled_with("   \t\n  ", always_bad)), 0)

    var text = "hello helo, hello! helo https://example.com foo_bar a::b a 123 HTTP camelCase hello"
    var pred = CountPred("hello", False)
    var bad = misspelled_with(text, pred)
    assert_ranges(bad, (6, 10), (19, 23))
    assert_equal(len(pred.counts), 2)
    assert_equal(pred.calls("hello"), 1)
    assert_equal(pred.calls("helo"), 1)


def test_misspelled_with_caps_word_cache_and_preserves_parity_beyond_limit() raises:
    assert_equal(MAX_WORD_CACHE_ENTRIES, 2048)
    var total = MAX_WORD_CACHE_ENTRIES + 32
    var words = List[String]()
    for i in range(total):
        words.append(alpha_word(i))

    var text = String()
    var expected = List[ByteRange]()
    for pass_ in range(2):
        for i in range(len(words)):
            if pass_ > 0 or i > 0:
                text += " "
            var start = text.byte_length()
            text += words[i]
            if words[i].as_bytes()[0] % 2 != 0:
                expected.append(ByteRange(start, text.byte_length()))

    var pred = CountPred("", True)
    var got = misspelled_with(text, pred)
    assert_equal(len(got), len(expected))
    for i in range(len(got)):
        assert_equal(got[i].a, expected[i].a)
        assert_equal(got[i].b, expected[i].b)
    for i in range(MAX_WORD_CACHE_ENTRIES):
        assert_equal(pred.calls(words[i]), 1)
    for i in range(MAX_WORD_CACHE_ENTRIES, len(words)):
        assert_equal(pred.calls(words[i]), 2)


def test_misspelled_reuses_scratch_and_matches_multilingual_parity() raises:
    var en = parse_ok(bytes_of("SET UTF-8\nSFX S Y 1\nSFX S 0 s .\n"), bytes_of("3\nhello\nworld\ncat/S\n"))
    var de = parse_ok(bytes_of("SET UTF-8\n"), bytes_of("2\nhallo\nwelt\n"))
    var none = List[Dictionary]()
    var r0 = misspelled(none^, "helo wrld")
    assert_equal(len(r0.found), 0)

    var dicts = List[Dictionary]()
    dicts.append(en^)
    dicts.append(de^)
    var text = "Hello hallo helo world welt helo cats CATS"
    var r = misspelled(dicts^, text)
    assert_strs(words_at(text, r.found), strs("helo", "helo"))
    _ = text.byte_length()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
