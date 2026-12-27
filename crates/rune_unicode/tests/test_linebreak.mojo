# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/linebreak.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Line break tests (the line-break cases of `tests/ucd_conformance.rs`)."""
from std.testing import assert_equal, TestSuite
from rune_unicode.linebreak import (
    line_break_boundaries,
    LineBreakOptions,
    LineBreakStrictness,
    LineBreakWordOption,
)
from rune_unicode.lib import line_break_class
from rune_unicode.enums import LineBreakClass


def seg(
    s: String, strictness: LineBreakStrictness, word_option: LineBreakWordOption, ja_zh: Bool
) -> List[String]:
    var bs = line_break_boundaries(s, LineBreakOptions(strictness, word_option, ja_zh))
    var b = s.as_bytes()
    var out = List[String]()
    for i in range(len(bs) - 1):
        out.append(String(unsafe_from_utf8=b[bs[i] : bs[i + 1]]))
    return out^


def segn(s: String, strictness: LineBreakStrictness, ja_zh: Bool) -> List[String]:
    return seg(s, strictness, LineBreakWordOption.Normal, ja_zh)


def check(got: List[String], expected: List[String]) raises:
    assert_equal(len(got), len(expected))
    for i in range(len(got)):
        assert_equal(got[i], expected[i])


def test_basic_vectors() raises:
    assert_true_class()
    var d = LineBreakOptions.default()
    var a = line_break_boundaries("\u2014\u2014", d)
    assert_equal(len(a), 2)
    assert_equal(a[1], 6)
    # LB10 + LB19a: orphan EastAsian CM after LF resolves to plain AL (not $EastAsian)
    var b = line_break_boundaries("\n\u302B\u00AB\u3096", d)
    assert_equal(len(b), 3)
    assert_equal(b[1], 1)
    assert_equal(b[2], 9)
    var e = line_break_boundaries("", d)
    assert_equal(len(e), 1)
    assert_equal(e[0], 0)


def assert_true_class() raises:
    assert_equal(line_break_class(0x1F8FF), LineBreakClass.Unknown)


def test_css_modes() raises:
    var N = LineBreakWordOption.Normal
    check(seg("サぁサ", LineBreakStrictness.Strict, N, False), ["サぁ", "サ"])
    check(seg("サぁサ", LineBreakStrictness.Normal, N, False), ["サ", "ぁ", "サ"])
    check(seg("サ〜サ", LineBreakStrictness.Normal, N, True), ["サ", "〜", "サ"])
    # Non-tailorable LB11 (WJ) beats CSS Normal/Loose tailoring (but not Anywhere).
    var modes: List[LineBreakStrictness] = [
        LineBreakStrictness.Strict,
        LineBreakStrictness.Normal,
        LineBreakStrictness.Loose,
    ]
    for mi in range(3):
        var m = modes[mi]
        check(seg("\u2060〜", m, N, True), ["\u2060〜"])
        check(seg("サ\u2060〜サ", m, N, True), ["サ\u2060〜", "サ"])
        check(seg("文\u2060‐文", m, N, True), ["文\u2060‐", "文"])
    check(seg("サ々サ", LineBreakStrictness.Loose, N, True), ["サ", "々", "サ"])
    check(seg("‥‥サ", LineBreakStrictness.Loose, N, True), ["‥", "‥", "サ"])
    check(seg("文€文", LineBreakStrictness.Loose, N, True), ["文", "€", "文"])
    check(seg("文€文", LineBreakStrictness.Loose, N, False), ["文", "€文"])
    check(seg("文‐文", LineBreakStrictness.Loose, N, True), ["文", "‐", "文"])
    check(seg("aa‐", LineBreakStrictness.Loose, N, False), ["aa‐"])
    check(seg("latin", LineBreakStrictness.Strict, LineBreakWordOption.BreakAll, False), ["l", "a", "t", "i", "n"])
    check(seg("日本語", LineBreakStrictness.Strict, LineBreakWordOption.KeepAll, False), ["日本語"])
    check(seg("しょう。", LineBreakStrictness.Strict, LineBreakWordOption.KeepAll, False), ["しょう。"])
    check(
        seg("XX\u2060XX", LineBreakStrictness.Anywhere, N, False),
        ["X", "X", "\u2060", "X", "X"],
    )


def test_css_normal_and_loose_respect_non_tailorable_rules() raises:
    var Lo = LineBreakStrictness.Loose
    var No = LineBreakStrictness.Normal
    # Wave dash tailored in Normal and Loose when ja_zh must still obey LB14 and LB12.
    var modes: List[LineBreakStrictness] = [No, Lo]
    for mi in range(2):
        var m = modes[mi]
        check(segn("「〜」", m, True), ["「〜」"])
        check(segn("( 〜)", m, True), ["( 〜)"])
        check(segn("\u00A0〜", m, True), ["\u00A0〜"])
    # Iteration mark tailored unconditionally in Loose must still obey LB14, LB12, LB15a.
    for k in range(2):
        var ja = k == 1
        check(segn("「々」", Lo, ja), ["「々」"])
        check(segn("( 々)", Lo, ja), ["( 々)"])
        check(segn("\u00A0々", Lo, ja), ["\u00A0々"])
        check(segn("\u201C 々\u201D", Lo, ja), ["\u201C 々\u201D"])
    check(segn("「！」", Lo, True), ["「！」"])
    check(segn("「℃」", Lo, True), ["「℃」"])
    check(segn("a ！", Lo, True), ["a ", "！"])
    check(segn("100℃", Lo, True), ["100", "℃"])
    check(segn("100℃", Lo, False), ["100℃"])
    # Tailored PR in Loose still obeys LB12a, LB13, LB15b, LB15d, LB19/LB19a, LB21, and LB22.
    check(segn("€)", Lo, True), ["€)"])
    check(segn("￥」", Lo, True), ["￥」"])
    check(segn("€,", Lo, True), ["€,"])
    check(segn("€\u00A0", Lo, True), ["€\u00A0"])
    check(segn("€\u201D", Lo, True), ["€\u201D"])
    check(segn("€\u201C文", Lo, True), ["€\u201C文"])
    check(segn("￥\u201D文", Lo, True), ["￥\u201D", "文"])
    check(segn("€-", Lo, True), ["€-"])
    check(segn("￥…", Lo, True), ["￥…"])
    check(segn("\u05D0-々", Lo, False), ["\u05D0-々"])
    check(segn("文\u201D℃", Lo, True), ["文\u201D℃"])
    # Non-CJK (ja_zh == false) falls through to base UAX #14 instead of suppressing LB18/LB31.
    check(segn("a 〜", No, False), ["a ", "〜"])
    check(segn("a 〜", Lo, False), ["a ", "〜"])
    check(segn("100 ℃", Lo, False), ["100 ", "℃"])
    check(segn("€—", Lo, False), ["€", "—"])
    check(segn("€€", Lo, False), ["€", "€"])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
