# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_primary_attempt import windows_primary_attempt_cases
from rune_text_fonts.sysfont_windows_primary_attempt import try_windows_primary_candidate


def test_windows_primary_attempt_mask_matches_rust() raises:
    for attempted, bit, candidates, existing, expected in windows_primary_attempt_cases():
        assert_equal(try_windows_primary_candidate(attempted, bit, candidates, existing), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
