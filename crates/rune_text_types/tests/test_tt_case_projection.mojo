# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/{mod,project}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.tt_case_source import CaseBoundary, CaseReplacement, TextCase
from rune_text_types.tt_case_projection import CaseOverride, case_source, project, project_with


def test_final_sigma_context() raises:
    var source = String("Σ ΟΣ ΟΣΑ A\u0301Σ\u0301 AΣ\u0301A AΣ'A AΣ-A")
    var result = case_source(TextCase.Lowercase, source)
    assert_equal(result[0], "σ ος οσα a\u0301ς\u0301 aσ\u0301a aσ'a aς-a")


def test_expansions_and_source_boundaries() raises:
    var upper = case_source(TextCase.Uppercase, "ßﬃ")
    assert_equal(upper[0], "SSFFI")
    assert_equal(upper[1].shown(2, False), UInt32(2))
    assert_equal(upper[1].source(1, True), UInt32(2))
    assert_equal(upper[1].source(4, False), UInt32(2))
    var lower = case_source(TextCase.Lowercase, "İZ")
    assert_equal(lower[0], "i\u0307z")
    assert_equal(lower[1].shown(2, False), UInt32(3))
    assert_equal(lower[1].source(2, True), UInt32(2))


def test_equal_case_regions_share_context() raises:
    var hidden = List[CaseBoundary]()
    var replacements = List[CaseReplacement]()
    var cases: List[CaseOverride] = [
        (UInt32(0), UInt32(1), TextCase.Lowercase),
        (UInt32(1), UInt32(3), TextCase.Lowercase),
        (UInt32(2), UInt32(3), TextCase.Uppercase),
    ]
    var joined = project("AΣ", None, Span(cases), Span(hidden), Span(replacements))
    assert_equal(joined[0], "aς")
    var split_cases: List[CaseOverride] = [
        (UInt32(0), UInt32(1), TextCase.Uppercase),
        (UInt32(1), UInt32(3), TextCase.Lowercase),
    ]
    var split = project("AΣ", None, Span(split_cases), Span(hidden), Span(replacements))
    assert_equal(split[0], "Aσ")


def test_projection_combines_case_breaks_and_literal_replacements() raises:
    var hidden: List[CaseBoundary] = [(UInt32(0), UInt32(1))]
    var replacements: List[CaseReplacement] = [(UInt32(6), UInt32(7), "ß")]
    var cases = List[CaseOverride]()
    var p = project_with("|fi\r\nA!ﬃ", TextCase.Uppercase, Span(cases), Span(hidden), Span(replacements), True)
    assert_equal(p[0], "FI AßFFI")
    assert_true(p[1].has_concealed())
    assert_equal(p[1].shown(7, False), UInt32(6))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
