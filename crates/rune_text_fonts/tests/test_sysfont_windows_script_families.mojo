# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/script_fallbacks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_script_families import windows_script_families_cases
from rune_text_fonts.sysfont_windows_script_families import windows_script_default_families


def test_windows_script_fallback_families_match_rust_cases() raises:
    for row in windows_script_families_cases():
        assert_equal(windows_script_default_families(row.script), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
