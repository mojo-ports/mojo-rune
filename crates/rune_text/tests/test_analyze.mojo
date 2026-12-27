# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of `analyze.rs`'s `mod tests`: dictionary runs, `no_wrap_ranges` against a naive oracle,
`analyze_window` seams, and linear-scale multi-phrase SA runs.

Not ported: assertions on scratch-buffer capacity/pointer reuse (`no_wrap_scratch.capacity()`,
`as_ptr()`, `dict_scratch.capacity()`): Rust allocator contracts that Mojo lists do not offer.
`scratch_buffers_shrink_after_spike_above_retained_cap` keeps its behavioural asserts."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_text_types.engine_types import BaseDirection
from rune_unicode.utf8 import cp_at, utf8_len
from rune_text.segmenter import RunSegmenter, slice_str
from rune_text.analyze_core import (
    Analyzer, Analysis, AnalysisMode, LineBreakConfig, LineBreakStrictness,
    WordBreakMode, NoWrapRange, CharInfo,
)
from rune_text.analyze import analyze, analyze_with, analyze_window
from rune_text.segmenter_os import OsSegmenter
from rune_text.tests.analyze_test_util import NoDict, no_ranges, an_nd

comptime LTR = BaseDirection.Ltr


struct ExpectOk(RunSegmenter, Movable):
    """`|run, lang, _| { assert (run, lang) == expected; true }`."""

    var run: String
    var lang: String
    var bad: Int

    def __init__(out self, run: String, lang: String):
        self.run = run
        self.lang = lang
        self.bad = 0

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        if run != self.run or lang != self.lang:
            self.bad += 1
        return True


struct ThaiAt12(RunSegmenter, Movable):
    def __init__(out self):
        pass

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        if lang == "th":
            out.append(12)
        return True


struct Phrases(RunSegmenter, Movable):
    """The multi-phrase SA/non-SA backend of `large_no_wrap_ranges_and_multi_phrase_sa_...`."""

    var calls: Int

    def __init__(out self):
        self.calls = 0

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        self.calls += 1
        if lang == "th" and run == "ภาษาไทย":
            out.append(12)
            return True
        if lang == "th" and run == "ไทย":
            return self.calls % 2 == 0
        if lang == "ja" and run == "日本語":
            out.append(3)
            out.append(6)
            return True
        return False


struct JaAt3(RunSegmenter, Movable):
    var bad: Int

    def __init__(out self):
        self.bad = 0

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        if lang != "ja":
            self.bad += 1
        out.append(3)
        return True


struct Spike(RunSegmenter, Movable):
    var n: Int
    var seen_len: Int

    def __init__(out self, n: Int):
        self.n = n
        self.seen_len = 0

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        self.seen_len = run.byte_length()
        for i in range(1, self.n + 1):
            out.append(i * 3)
        return True


def words_of(text: String, info: List[CharInfo]) -> List[String]:
    var b = text.as_bytes()
    var starts = List[Int]()
    var pos = 0
    var ci = 0
    while pos < len(b):
        if info[ci].is_word_boundary():
            starts.append(pos)
        pos += utf8_len(b[pos])
        ci += 1
    starts.append(len(b))
    var out = List[String]()
    for k in range(len(starts) - 1):
        out.append(slice_str(text, starts[k], starts[k + 1]))
    return out^


def eq_words(got: List[String], want: List[String]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(got)):
        assert_equal(got[i], want[i])


def soft_wrap_bytes(text: String, info: List[CharInfo]) -> List[Int]:
    var b = text.as_bytes()
    var out = List[Int]()
    var pos = 0
    var ci = 0
    while pos < len(b):
        if info[ci].is_soft_wrap_before():
            out.append(pos)
        pos += utf8_len(b[pos])
        ci += 1
    return out^


def word_boundary_bytes(text: String, info: List[CharInfo]) -> List[Int]:
    var b = text.as_bytes()
    var out = List[Int]()
    var pos = 0
    var ci = 0
    while pos < len(b):
        if info[ci].is_word_boundary():
            out.append(pos)
        pos += utf8_len(b[pos])
        ci += 1
    return out^


def eq_ints(got: List[Int], want: List[Int], msg: String = "") raises:
    assert_equal(len(got), len(want), msg)
    for i in range(len(got)):
        assert_equal(got[i], want[i], msg)


def contains(v: List[Int], x: Int) -> Bool:
    for i in range(len(v)):
        if v[i] == x:
            return True
    return False


def dflt() -> LineBreakConfig:
    return LineBreakConfig.default()


def test_single_word_dictionary_run_stays_unified_while_unavailable_falls_back() raises:
    var an = Analyzer()
    var out = Analysis()
    var sample = String("xx 日本語 yy")
    var ok = ExpectOk("日本語", "ja")
    an.analyze_full(sample, 0, LTR, False, dflt(), no_ranges(), out, ok)
    assert_equal(ok.bad, 0)
    eq_words(words_of(sample, out.info), ["xx", " ", "日本語", " ", "yy"])
    var singles: List[String] = ["日本語", "ไทย"]
    var langs: List[String] = ["ja", "th"]
    for k in range(2):
        out.clear()
        var e = ExpectOk(singles[k], langs[k])
        an.analyze_full(singles[k], 0, LTR, False, dflt(), no_ranges(), out, e)
        assert_equal(e.bad, 0)
        eq_words(words_of(singles[k], out.info), [singles[k]])
        if langs[k] == "th":
            for i in range(len(out.info)):
                assert_false(out.info[i].is_soft_wrap_before())
    var mixed = String("日本語ภาษาไทย")
    out.clear()
    var t12 = ThaiAt12()
    an.analyze_full(mixed, 0, LTR, False, dflt(), no_ranges(), out, t12)
    eq_words(words_of(mixed, out.info), ["日本語", "ภาษา", "ไทย"])
    out.clear()
    var nd = NoDict()
    an.analyze_full(sample, 0, LTR, False, dflt(), no_ranges(), out, nd)
    eq_words(words_of(sample, out.info), ["xx", " ", "日", "本", "語", " ", "yy"])
    # End to end through the platform backend (Apple's CFStringTokenizer splits 日本語 as 日本+語).
    var os = OsSegmenter()
    var probe = List[Int]()
    if os.segment_run("日本語", "ja", probe):
        analyze(an, sample, LTR, AnalysisMode.default(), dflt(), no_ranges(), out)
        var actual = words_of(sample, out.info)
        var a1 = len(actual) == 5 and actual[2] == "日本語"
        var a2 = len(actual) == 6 and actual[2] == "日本" and actual[3] == "語"
        assert_true(a1 or a2)


def naive_apply_no_wrap(
    text: String, win_offset: Int, ranges: List[NoWrapRange], mut info: List[CharInfo]
):
    var b = text.as_bytes()
    var pos = 0
    var ci = 0
    while pos < len(b):
        if pos != 0:
            var g = win_offset + pos
            for k in range(len(ranges)):
                if ranges[k].start < g and g < ranges[k].end:
                    info[ci].set_soft_wrap(False)
        pos += utf8_len(b[pos])
        ci += 1


def R(s: Int, e: Int) -> NoWrapRange:
    return NoWrapRange(s, e)


def test_no_wrap_ranges_unsorted_overlapping_touching_and_oob_match_naive_oracle() raises:
    var an = Analyzer()
    var oracle = Analysis()
    var actual = Analysis()
    var default_cfg = dflt()
    var anywhere = LineBreakConfig(LineBreakStrictness.Anywhere, WordBreakMode.Normal, False)
    var big = 9223372036854775807
    var ascii_text = String("aa bb cc dd ee ff gg")
    var ascii_cases = List[List[NoWrapRange]]()
    ascii_cases.append(List[NoWrapRange]())
    ascii_cases.append([R(5, 5), R(9, 2), R(3, 4), R(0, 1)])
    ascii_cases.append([R(15, 20), R(0, 4), R(6, 10)])
    ascii_cases.append([R(2, 7), R(5, 10)])
    ascii_cases.append([R(1, 13), R(4, 8), R(1, 13)])
    ascii_cases.append([R(0, 6), R(6, 12)])
    ascii_cases.append([R(6, 12), R(0, 6)])
    ascii_cases.append([R(0, 7), R(6, 12)])
    ascii_cases.append([R(100, 200), R(14, big), R(big, big), R(big - 1, big)])
    ascii_cases.append([R(18, 25), R(3, 3), R(8, 4), R(11, 15), R(5, 9), R(9, 12), R(0, 2)])
    for cfg in [default_cfg, anywhere]:
        for ci in range(len(ascii_cases)):
            an_nd(an, ascii_text, LTR, AnalysisMode.default(), cfg, no_ranges(), oracle)
            naive_apply_no_wrap(ascii_text, 0, ascii_cases[ci], oracle.info)
            an_nd(an, ascii_text, LTR, AnalysisMode.default(), cfg, ascii_cases[ci], actual)
            eq_ints(soft_wrap_bytes(ascii_text, actual.info), soft_wrap_bytes(ascii_text, oracle.info), "ascii case " + String(ci))
    an_nd(an, "aa bb cc dd", LTR, AnalysisMode.default(), default_cfg, [R(0, 6), R(6, 11)], actual)
    eq_ints(soft_wrap_bytes("aa bb cc dd", actual.info), [6])
    an_nd(an, "aa bb cc dd", LTR, AnalysisMode.default(), default_cfg, [R(0, 7), R(6, 11)], actual)
    assert_equal(len(soft_wrap_bytes("aa bb cc dd", actual.info)), 0)
    an_nd(an, "aa bb cc dd", LTR, AnalysisMode.default(), default_cfg, no_ranges(), actual)
    eq_ints(soft_wrap_bytes("aa bb cc dd", actual.info), [3, 6, 9])
    var uni = String("a é b ü c d")
    var uni_cases = List[List[NoWrapRange]]()
    uni_cases.append(List[NoWrapRange]())
    uni_cases.append([R(3, 8)])
    uni_cases.append([R(2, 4), R(3, 4)])
    uni_cases.append([R(0, 5), R(5, 13)])
    uni_cases.append([R(5, 13), R(0, 5)])
    uni_cases.append([R(0, 6), R(5, 13)])
    uni_cases.append([R(10, 2), R(9, 9), R(7, 11), R(1, 8), R(11, big)])
    uni_cases.append([R(50, 80), R(big - 2, big)])
    for cfg in [default_cfg, anywhere]:
        for ci in range(len(uni_cases)):
            an_nd(an, uni, LTR, AnalysisMode.default(), cfg, no_ranges(), oracle)
            naive_apply_no_wrap(uni, 0, uni_cases[ci], oracle.info)
            an_nd(an, uni, LTR, AnalysisMode.default(), cfg, uni_cases[ci], actual)
            eq_ints(soft_wrap_bytes(uni, actual.info), soft_wrap_bytes(uni, oracle.info), "uni case " + String(ci))
    an_nd(an, uni, LTR, AnalysisMode.default(), default_cfg, [R(0, 5), R(5, 13)], actual)
    eq_ints(soft_wrap_bytes(uni, actual.info), [5])


def _window(
    mut an: Analyzer, text: String, ws: Int, we: Int, cfg: LineBreakConfig,
    ranges: List[NoWrapRange], plain: Bool, mut out: Analysis,
):
    var nd = NoDict()
    analyze_window(an, text, ws, we, LTR, AnalysisMode.default(), cfg, ranges, plain, out, nd)


def test_analyze_window_projects_global_no_wrap_ranges_across_seams() raises:
    var an = Analyzer()
    var full_out = Analysis()
    var win_out = Analysis()
    var cfg = dflt()
    var anywhere = LineBreakConfig(LineBreakStrictness.Anywhere, WordBreakMode.Normal, False)
    var ascii_text = String("p0 p1 a0 b0 c0 d0 e0 f0 s0 s1")
    var ws = 5
    var we = 24
    var big = 9223372036854775807
    var rs = List[List[NoWrapRange]]()
    var ex = List[List[Int]]()
    rs.append([R(0, 4)]); ex.append([6, 9, 12, 15, 18, 21])
    rs.append([R(0, 5)]); ex.append([6, 9, 12, 15, 18, 21])
    rs.append([R(0, 6)]); ex.append([6, 9, 12, 15, 18, 21])
    rs.append([R(0, 7)]); ex.append([9, 12, 15, 18, 21])
    rs.append([R(5, 7)]); ex.append([9, 12, 15, 18, 21])
    rs.append([R(2, 10)]); ex.append([12, 15, 18, 21])
    rs.append([R(12, 16)]); ex.append([6, 9, 12, 18, 21])
    rs.append([R(11, 15), R(15, 19)]); ex.append([6, 9, 15, 21])
    rs.append([R(20, 29)]); ex.append([6, 9, 12, 15, 18])
    rs.append([R(21, 29)]); ex.append([6, 9, 12, 15, 18, 21])
    rs.append([R(24, 29)]); ex.append([6, 9, 12, 15, 18, 21])
    rs.append([R(0, 29)]); ex.append(List[Int]())
    rs.append([R(0, big)]); ex.append(List[Int]())
    rs.append([R(20, 29), R(0, 7), R(11, 15), R(15, 19), R(25, 28), R(1, 3)]); ex.append([9, 15])
    for k in range(len(rs)):
        an_nd(an, ascii_text, LTR, AnalysisMode.default(), cfg, rs[k], full_out)
        _window(an, ascii_text, ws, we, cfg, rs[k], True, win_out)
        assert_false(win_out.info[0].is_soft_wrap_before())
        var wt = slice_str(ascii_text, ws, we)
        var got = soft_wrap_bytes(wt, win_out.info)
        for i in range(len(got)):
            got[i] += ws
        var full_slice = List[Int]()
        var fs = soft_wrap_bytes(ascii_text, full_out.info)
        for i in range(len(fs)):
            if fs[i] > ws and fs[i] < we:
                full_slice.append(fs[i])
        eq_ints(got, ex[k], "ascii window " + String(k))
        eq_ints(got, full_slice, "ascii full/window " + String(k))
    var wlen = we - ws
    _window(an, ascii_text, ws, we, anywhere, [R(0, 6), R(23, 29)], True, win_out)
    assert_false(win_out.info[0].is_soft_wrap_before())
    assert_true(win_out.info[1].is_soft_wrap_before())
    assert_true(win_out.info[wlen - 1].is_soft_wrap_before())
    _window(an, ascii_text, ws, we, anywhere, [R(0, 7), R(22, 29)], True, win_out)
    assert_false(win_out.info[0].is_soft_wrap_before())
    assert_false(win_out.info[1].is_soft_wrap_before())
    assert_true(win_out.info[2].is_soft_wrap_before())
    assert_true(win_out.info[wlen - 2].is_soft_wrap_before())
    assert_false(win_out.info[wlen - 1].is_soft_wrap_before())
    var uni = String("é0 aé b0 cé d0 ü0")
    var us = 3
    var ue = 18
    var urs = List[List[NoWrapRange]]()
    var uex = List[List[Int]]()
    urs.append([R(0, 4)]); uex.append([4, 8, 11, 15])
    urs.append([R(1, 5)]); uex.append([8, 11, 15])
    urs.append([R(6, 12)]); uex.append([4, 15])
    urs.append([R(6, 11), R(11, 16)]); uex.append([4, 11])
    urs.append([R(14, 21)]); uex.append([4, 8, 11])
    urs.append([R(15, 21)]); uex.append([4, 8, 11, 15])
    urs.append([R(17, 21)]); uex.append([4, 8, 11, 15])
    for k in range(len(urs)):
        an_nd(an, uni, LTR, AnalysisMode.default(), cfg, urs[k], full_out)
        _window(an, uni, us, ue, cfg, urs[k], False, win_out)
        assert_false(win_out.info[0].is_soft_wrap_before())
        var wt = slice_str(uni, us, ue)
        var got = soft_wrap_bytes(wt, win_out.info)
        for i in range(len(got)):
            got[i] += us
        var full_slice = List[Int]()
        var fs = soft_wrap_bytes(uni, full_out.info)
        for i in range(len(fs)):
            if fs[i] > us and fs[i] < ue:
                full_slice.append(fs[i])
        eq_ints(got, uex[k], "uni window " + String(k))
        eq_ints(got, full_slice, "uni full/window " + String(k))


def test_large_no_wrap_ranges_and_multi_phrase_sa_dictionary_runs_scale_linearly() raises:
    var pairs = 8000
    var asc = String()
    var ranges = List[NoWrapRange]()
    var expected_ascii = List[Int]()
    for i in range(pairs):
        var base = asc.byte_length()
        asc += "a b "
        if i > 0:
            expected_ascii.append(base)
        ranges.append(R(base, base + 4))
        if i % 4 == 0:
            ranges.append(R(base + 1, base + 3))
    ranges.reverse()
    var an = Analyzer()
    var out = Analysis()
    an_nd(an, asc, LTR, AnalysisMode.default(), dflt(), ranges, out)
    eq_ints(soft_wrap_bytes(asc, out.info), expected_ascii)
    assert_equal(len(an.no_wrap_scratch), 0)
    var warm = List[NoWrapRange]()
    for i in range(4000):
        warm.append(ranges[i])
    an_nd(an, asc, LTR, AnalysisMode.default(), dflt(), warm, out)
    assert_equal(len(an.no_wrap_scratch), 0)

    var uni_pairs = 4000
    var uni = String()
    var uni_ranges = List[NoWrapRange]()
    var expected_uni = List[Int]()
    for i in range(uni_pairs):
        var base = uni.byte_length()
        uni += "é b "
        if i > 0:
            expected_uni.append(base)
        uni_ranges.append(R(base, base + 5))
    uni_ranges.reverse()
    an_nd(an, uni, LTR, AnalysisMode.default(), dflt(), uni_ranges, out)
    eq_ints(soft_wrap_bytes(uni, out.info), expected_uni)

    var runs = 2000
    var dict_text = String()
    var expected_sa = List[Int]()
    var th_starts = List[Int]()
    var ja_starts = List[Int]()
    for i in range(runs):
        if i > 0:
            dict_text += " "
        var th = dict_text.byte_length()
        dict_text += "ภาษาไทย"
        th_starts.append(th)
        expected_sa.append(th + 12)
        dict_text += " "
        ja_starts.append(dict_text.byte_length())
        dict_text += "日本語"
        if i % 5 == 0:
            dict_text += " ไทย"
    out.clear()
    var nd = NoDict()
    an.analyze_full(dict_text, 0, LTR, False, dflt(), no_ranges(), out, nd)
    var expected_lb = an.line_bounds.copy()
    for i in range(len(expected_sa)):
        expected_lb.append(expected_sa[i])
    var sorted_lb = expected_lb.copy()
    from rune_text.analyze_core import sort_ints
    sort_ints(sorted_lb)
    var dedup = List[Int]()
    for i in range(len(sorted_lb)):
        if len(dedup) == 0 or dedup[len(dedup) - 1] != sorted_lb[i]:
            dedup.append(sorted_lb[i])
    var seg = Phrases()
    out.clear()
    an.analyze_full(dict_text, 0, LTR, False, dflt(), no_ranges(), out, seg)
    for i in range(len(an.dict_runs) - 1):
        assert_true(an.dict_runs[i].start < an.dict_runs[i].end and an.dict_runs[i].end <= an.dict_runs[i + 1].start)
    for i in range(len(an.dict_bounds) - 1):
        assert_true(an.dict_bounds[i] < an.dict_bounds[i + 1])
    eq_ints(an.line_bounds, dedup, "line_bounds")
    var sw = soft_wrap_bytes(dict_text, out.info)
    var wb = word_boundary_bytes(dict_text, out.info)
    for i in range(len(th_starts)):
        assert_true(contains(sw, th_starts[i] + 12))
        assert_true(contains(wb, th_starts[i] + 12))
        for d in [3, 6, 9, 15, 18]:
            assert_false(contains(sw, th_starts[i] + d))
    for i in range(len(ja_starts)):
        assert_true(contains(wb, ja_starts[i] + 3))
        assert_true(contains(wb, ja_starts[i] + 6))
    var seg2 = Phrases()
    out.clear()
    an.analyze_full(dict_text, 0, LTR, False, dflt(), no_ranges(), out, seg2)
    eq_ints(an.line_bounds, dedup, "line_bounds second run")
    assert_equal(seg.calls, runs * 2 + runs // 5)
    assert_equal(seg2.calls, runs * 2 + runs // 5)

    var ja_mark = String("日\u3099")
    out.clear()
    an.analyze_full(ja_mark, 0, LTR, False, dflt(), no_ranges(), out, nd)
    var ja_base = an.line_bounds.copy()
    var j3 = JaAt3()
    out.clear()
    an.analyze_full(ja_mark, 0, LTR, False, dflt(), no_ranges(), out, j3)
    assert_equal(j3.bad, 0)
    eq_ints(an.line_bounds, ja_base)


def test_scratch_buffers_shrink_after_spike_above_retained_cap() raises:
    var spike = 8192
    var text = String()
    var ranges = List[NoWrapRange]()
    var expected = List[Int]()
    for i in range(spike):
        var base = text.byte_length()
        text += "a b "
        if i > 0:
            expected.append(base)
        ranges.append(R(base, base + 4))
    var an = Analyzer()
    var out = Analysis()
    an_nd(an, text, LTR, AnalysisMode.default(), dflt(), ranges, out)
    eq_ints(soft_wrap_bytes(text, out.info), expected)
    assert_equal(len(an.no_wrap_scratch), 0)
    var dict_run = String()
    for _ in range(spike + 1):
        dict_run += "日"
    var sp = Spike(spike)
    out.clear()
    an.analyze_full(dict_run, 0, LTR, False, dflt(), no_ranges(), out, sp)
    assert_equal(sp.seen_len, (spike + 1) * 3)
    assert_equal(len(an.dict_scratch), 0)
    assert_equal(len(an.dict_bounds), spike)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
