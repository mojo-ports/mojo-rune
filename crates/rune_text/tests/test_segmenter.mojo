# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform segmenter helper tests (Windows state machine, Apple and unix backends excluded)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_text.segmenter import (
    RunSegmenter,
    utf16_to_utf8_offsets,
    push_cf_token_boundaries,
    is_valid_dictionary_boundary,
    complex_script_runs,
    words_with_complex_segmenter,
    words,
    slice_str,
)


def slices(text: String, ends: List[Int]) raises -> List[String]:
    var out = List[String]()
    var prev = 0
    for i in range(len(ends)):
        assert_true(ends[i] > prev)
        assert_true(ends[i] <= text.byte_length())
        out.append(slice_str(text, prev, ends[i]))
        prev = ends[i]
    return out^


def assert_strs(got: List[String], *want: String) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def il(*v: Int) -> List[Int]:
    var out = List[Int]()
    for x in v:
        out.append(x)
    return out^


def assert_ints(got: List[Int], *want: Int) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def test_utf16_to_utf8_empty_and_ascii() raises:
    assert_equal(len(utf16_to_utf8_offsets("", il())), 0)
    assert_ints(utf16_to_utf8_offsets("", il(0)), 0)
    assert_ints(utf16_to_utf8_offsets("hello world", il(5, 6, 11)), 5, 6, 11)


def test_utf16_to_utf8_bmp_complex_scripts() raises:
    var thai = "ภาษาไทย"
    assert_ints(utf16_to_utf8_offsets(thai, il(4, 7)), 12, 21)
    assert_strs(slices(thai, il(12, 21)), "ภาษา", "ไทย")
    var jp = "日本語テスト"
    assert_ints(utf16_to_utf8_offsets(jp, il(3, 6)), 9, 18)
    assert_strs(slices(jp, il(9, 18)), "日本語", "テスト")


def test_utf16_to_utf8_surrogate_pairs_and_invalid_offsets() raises:
    var text = "😀日𠮷a"
    assert_equal(text.byte_length(), 12)
    assert_ints(
        utf16_to_utf8_offsets(text, il(0, 1, 2, 2, 3, 4, 5, 6, 7, 99)),
        0, 4, 7, 11, 12,
    )
    var emoji = "🇯🇵a👩‍👩‍👧‍👦b"
    # flag = 4 UTF-16 units, family ZWJ sequence = 11 units
    var flag_units = 4
    var fam_end_units = 4 + 1 + 11
    var total_units = fam_end_units + 1
    assert_ints(
        utf16_to_utf8_offsets(emoji, il(flag_units, flag_units + 1, fam_end_units, total_units)),
        "🇯🇵".byte_length(),
        "🇯🇵a".byte_length(),
        "🇯🇵a👩‍👩‍👧‍👦".byte_length(),
        emoji.byte_length(),
    )


def collect(ranges: List[List[Int]], max_unit: Int) -> List[Int]:
    var units = List[Int]()
    var last = 0
    for i in range(len(ranges)):
        push_cf_token_boundaries(ranges[i][0], ranges[i][1], max_unit, last, units)
    if last < max_unit:
        units.append(max_unit)
    return units^


def test_push_cf_token_boundaries_handles_contiguous_gaps_invalid_and_surrogates() raises:
    assert_ints(collect([il(0, 4), il(4, 3)], 7), 4, 7)
    assert_ints(collect([il(0, 2), il(3, 2)], 6), 2, 3, 5, 6)
    var imax = Int.max
    assert_ints(
        collect(
            [il(-1, 2), il(0, 0), il(1, -3), il(0, 4), il(2, 1), il(2, 3), il(imax, imax)],
            6,
        ),
        4, 5, 6,
    )
    var text = "😀日𠮷a"
    var units = collect([il(0, 2), il(2, 1), il(3, 2), il(5, 1)], 6)
    assert_ints(utf16_to_utf8_offsets(text, units), 4, 7, 11, 12)
    assert_strs(slices(text, il(4, 7, 11, 12)), "😀", "日", "𠮷", "a")


def test_valid_dictionary_boundary_enforces_uax14_no_break_rules() raises:
    var thai = "ภาษาไทย"
    assert_false(is_valid_dictionary_boundary(thai, 0))
    assert_false(is_valid_dictionary_boundary(thai, 1))
    assert_false(is_valid_dictionary_boundary(thai, thai.byte_length()))
    assert_true(is_valid_dictionary_boundary(thai, 12))
    var marks = "\u0E31\u0308"
    assert_false(is_valid_dictionary_boundary(marks, "\u0E31".byte_length()))
    var khmer_ns = "\u17D6\u17D6"
    assert_false(is_valid_dictionary_boundary(khmer_ns, "\u17D6".byte_length()))
    var with_mark = "ก\u0301"
    assert_false(is_valid_dictionary_boundary(with_mark, "ก".byte_length()))
    var with_zwj = "ก\u200Dข"
    assert_false(is_valid_dictionary_boundary(with_zwj, "ก".byte_length()))


def run_pairs(text: String) -> List[String]:
    var out = List[String]()
    var runs = complex_script_runs(text)
    for i in range(len(runs)):
        out.append(slice_str(text, runs[i].start, runs[i].end))
        out.append(runs[i].lang)
    return out^


def test_complex_script_runs_groups_scripts_and_skips_single_chars() raises:
    assert_equal(len(complex_script_runs("")), 0)
    assert_equal(len(complex_script_runs("plain ascii 123")), 0)
    assert_equal(len(complex_script_runs("café 😀 שלום привет 한국어")), 0)
    assert_strs(run_pairs("a日bกc"), "日", "ja", "ก", "th")
    assert_strs(
        run_pairs("😀ภาษาไทย𠮷日本語 ພາສາ ភាសា မြန်မာ コーヒー"),
        "ภาษาไทย", "th",
        "𠮷日本語", "ja",
        "ພາສາ", "lo",
        "ភាសា", "km",
        "မြန်မာ", "my",
        "コーヒー", "ja",
    )


struct Count(RunSegmenter, Movable):
    var calls: Int
    var ret: Bool

    def __init__(out self, ret: Bool):
        self.calls = 0
        self.ret = ret

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        self.calls += 1
        return self.ret


struct Expect(RunSegmenter, Movable):
    """Records the run/lang seen and optionally pushes fixed interior breaks for one lang."""
    var only_lang: String
    var push: List[Int]
    var seen_run: String
    var seen_lang: String
    var calls: Int

    def __init__(out self, only_lang: String, var push: List[Int]):
        self.only_lang = only_lang
        self.push = push^
        self.seen_run = String()
        self.seen_lang = String()
        self.calls = 0

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        self.calls += 1
        self.seen_run = run
        self.seen_lang = lang
        if self.only_lang.byte_length() == 0 or lang == self.only_lang:
            for i in range(len(self.push)):
                out.append(self.push[i])
        return True


def test_words_with_complex_segmenter_fast_paths_and_splicing() raises:
    var c = Count(True)
    assert_equal(len(words_with_complex_segmenter("", c)), 0)
    assert_equal(c.calls, 0)

    var ascii = "hello, world! v1.2.3 can't"
    var ae = words_with_complex_segmenter(ascii, c)
    assert_equal(c.calls, 0)
    assert_equal(ae[len(ae) - 1], ascii.byte_length())

    var nc = "café 😀😀 🇯🇵"
    var ne = words_with_complex_segmenter(nc, c)
    assert_equal(c.calls, 0)
    assert_equal(ne[len(ne) - 1], nc.byte_length())

    var jp = "xx 日本語 yy"
    var e1 = Expect("", List[Int]())
    var jp_ends = words_with_complex_segmenter(jp, e1)
    assert_equal(e1.seen_run, "日本語")
    assert_equal(e1.seen_lang, "ja")
    assert_strs(slices(jp, jp_ends), "xx", " ", "日本語", " ", "yy")

    var single = "a日bกc"
    var se = words_with_complex_segmenter(single, c)
    assert_equal(c.calls, 0)
    assert_strs(slices(single, se), "a", "日", "b", "ก", "c")

    var f = Count(False)
    var fe = words_with_complex_segmenter(jp, f)
    assert_strs(slices(jp, fe), "xx", " ", "日本語", " ", "yy")

    var adjacent = "日本語ภาษาไทย"
    var e2 = Expect("th", il(12))
    var adj = words_with_complex_segmenter(adjacent, e2)
    assert_strs(slices(adjacent, adj), "日本語", "ภาษา", "ไทย")

    var kata = "foo_カタカナ_bar"
    var ke = words_with_complex_segmenter(kata, c)
    assert_strs(slices(kata, ke), "foo_カタカナ_bar")

    var thai = "a ภาษาไทย b"
    var e3 = Expect("", il(0, 1, 12, 12, 6, 21, 99))
    var te = words_with_complex_segmenter(thai, e3)
    assert_equal(e3.seen_run, "ภาษาไทย")
    assert_equal(e3.seen_lang, "th")
    assert_strs(slices(thai, te), "a", " ", "ภาษา", "ไทย", " ", "b")


def test_words_fallback() raises:
    assert_strs(slices("hello world", words("hello world")), "hello", " ", "world")


def test_mixed_script_digits_preserve_wb8_boundaries() raises:
    var c = Count(True)
    var samples: List[String] = ["1๑2", "1๑๒2", "a1๑2b", "1.๑", "a\u0E31b", "1\u0E31" + "2"]
    for i in range(len(samples)):
        var sample = samples[i]
        assert_equal(len(complex_script_runs(sample)), 0)
        var ends = words_with_complex_segmenter(sample, c)
        assert_strs(slices(sample, ends), sample)
    assert_equal(c.calls, 0)

    var spaced = "a\u0E31 b"
    var se = words_with_complex_segmenter(spaced, c)
    assert_strs(slices(spaced, se), "a\u0E31", " ", "b")

    var mixed = "ภาษา๑๒๓ไทย"
    assert_strs(run_pairs(mixed), "ภาษา", "th", "ไทย", "th")
    var ends = words_with_complex_segmenter(mixed, c)
    assert_strs(slices(mixed, ends), "ภาษา", "๑๒๓", "ไทย")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
