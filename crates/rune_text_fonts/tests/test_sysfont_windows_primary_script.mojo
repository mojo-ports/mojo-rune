# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_primary_script import windows_primary_script_cases
from rune_text_fonts.sysfont_windows_primary_script import windows_primary_files_for_script


def test_windows_primary_script_files_match_rust() raises:
    for script, expected in windows_primary_script_cases():
        assert_equal(windows_primary_files_for_script(script), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
