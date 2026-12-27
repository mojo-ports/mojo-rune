# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze_punct_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers of the analyzer tests: the no-dictionary segmenter, info comparison and the
fast-path vs full-oracle `assert_parity`."""
from std.testing import assert_equal, assert_true

from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.segmenter import RunSegmenter
from rune_text.bidi import ParaBase
from rune_text.analyze_core import (
    Analyzer, Analysis, AnalysisMode, LineBreakConfig, NoWrapRange, CharInfo,
)
from rune_text.bidi_ascii import PUNCT_COUNT, UI_PUNCT_COUNT, punct_char
from rune_text.analyze import analyze_with, analyze, analyze_with_hint_with, AnalysisScanHint
from rune_text.segmenter_os import OsSegmenter


struct NoDict(RunSegmenter, Movable):
    """`|_, _, _| false`: the dictionary backend is unavailable."""

    def __init__(out self):
        pass

    def segment_run(mut self, run: String, lang: String, mut out: List[Int]) -> Bool:
        return False


def infos_equal(a: List[CharInfo], b: List[CharInfo]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not a[i].same_as(b[i]):
            return False
    return True


def levels_equal(a: List[BidiLevel], b: List[BidiLevel]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def paras_equal(a: List[ParaBase], b: List[ParaBase]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].start != b[i].start or a[i].level != b[i].level:
            return False
    return True


def no_ranges() -> List[NoWrapRange]:
    return List[NoWrapRange]()


def expected_plain_flags(text: String) -> Tuple[Bool, Bool]:
    var b = text.as_bytes()
    if len(b) == 0:
        return (False, False)
    var ascii_only = True
    for i in range(len(b)):
        if b[i] >= 0x80:
            ascii_only = False
    if ascii_only:
        var plain = True
        for i in range(len(b)):
            var c = b[i]
            if not ((c >= 0x20 and c <= 0x7E) or c == 0x0D or c == 0x0A):
                plain = False
        return (plain, plain)
    var ui_only = True
    for cp in text.codepoints():
        var c = cp.to_u32()
        var ok = (c >= 0x20 and c <= 0x7E) or c == 0x0D or c == 0x0A
        for s in range(UI_PUNCT_COUNT):
            if punct_char(s) == c:
                ok = True
        if not ok:
            ui_only = False
    return (False, ui_only)


def run_oracle(
    mut oracle: Analyzer,
    text: String,
    dir: BaseDirection,
    mode: AnalysisMode,
    lb: LineBreakConfig,
    ranges: List[NoWrapRange],
    mut want: Analysis,
):
    if text.byte_length() == 0:
        if (not mode.byte_order_ltr) and dir == BaseDirection.Rtl:
            want.paragraph_level = BidiLevel(1)
    elif mode.no_wrap:
        oracle.analyze_no_wrap(text, dir, mode.byte_order_ltr, want)
    else:
        var nd = NoDict()
        oracle.analyze_full(text, 0, dir, mode.byte_order_ltr, lb, ranges, want, nd)


def assert_same(got: Analysis, want: Analysis, text: String) raises:
    assert_true(infos_equal(got.info, want.info), "info mismatch for " + text)
    assert_true(levels_equal(got.levels, want.levels), "levels mismatch for " + text)
    assert_true(got.paragraph_level == want.paragraph_level, "paragraph_level for " + text)
    assert_true(paras_equal(got.para_levels, want.para_levels), "para_levels for " + text)
    assert_true(paras_equal(got.para_byte_levels, want.para_byte_levels), "para_byte_levels for " + text)


def assert_parity(
    mut fast: Analyzer,
    mut oracle: Analyzer,
    text: String,
    dir: BaseDirection,
    mode: AnalysisMode,
    lb: LineBreakConfig,
    ranges: List[NoWrapRange],
    expect_fast_hit: Bool,
) raises:
    var got = Analysis()
    var want = Analysis()
    var hits_before = fast.fast_punct_hits
    var nd = NoDict()
    analyze_with(fast, text, dir, mode, lb, ranges, got, nd)
    var hit = fast.fast_punct_hits - hits_before
    assert_equal(hit, 1 if expect_fast_hit else 0, "fast-path hit mismatch for " + text)
    run_oracle(oracle, text, dir, mode, lb, ranges, want)
    var plain = expected_plain_flags(text)
    assert_equal(got.is_plain_ascii, plain[0], "is_plain_ascii for " + text)
    assert_equal(got.is_plain_ascii_or_ui_punct, plain[1], "is_plain_ascii_or_ui_punct for " + text)
    assert_true(Bool(got.analyzed_text_len) and got.analyzed_text_len.value() == text.byte_length())
    assert_same(got, want, text)


def an_nd(
    mut an: Analyzer, text: String, dir: BaseDirection, mode: AnalysisMode,
    lb: LineBreakConfig, ranges: List[NoWrapRange], mut out: Analysis,
):
    var nd = NoDict()
    analyze_with(an, text, dir, mode, lb, ranges, out, nd)


def an_hint_nd(
    mut an: Analyzer, text: String, dir: BaseDirection, mode: AnalysisMode,
    lb: LineBreakConfig, ranges: List[NoWrapRange], hint: AnalysisScanHint, mut out: Analysis,
):
    var nd = NoDict()
    analyze_with_hint_with(an, text, dir, mode, lb, ranges, Optional[AnalysisScanHint](hint), out, nd)
