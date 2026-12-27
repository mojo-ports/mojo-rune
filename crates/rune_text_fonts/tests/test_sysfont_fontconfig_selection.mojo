# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_fontconfig_selection import FallbackCandidate, capability_has_otlayout, select_fallback_candidate


def test_otlayout_capability_matches_exact_tokens() raises:
    assert_true(capability_has_otlayout("otlayout:latn　otlayout:arab\totlayout:hebr", "arab"))
    assert_false(capability_has_otlayout("otlayout:arabic otlayout:Arab notlayout:arab", "arab"))
    assert_false(capability_has_otlayout("otlayout:", ""))


def test_candidate_ranking_clamps_coverage_and_preserves_sort_order() raises:
    var candidates: List[FallbackCandidate] = [
        FallbackCandidate(None, True, 10),
        FallbackCandidate(0, False, 8),
        FallbackCandidate(1, True, 7),
        FallbackCandidate(2, True, 9),
        FallbackCandidate(3, True, 100),
    ]
    assert_equal(select_fallback_candidate(candidates, 8, True).value(), 2)
    assert_equal(select_fallback_candidate(candidates, 8, False).value(), 0)
    assert_equal(select_fallback_candidate(candidates, 10, True).value(), 3)
    assert_false(Bool(select_fallback_candidate([], 8, True)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
