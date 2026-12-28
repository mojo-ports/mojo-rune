# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_entry_resolution import msyh_entry_table, windows_entry_resolution_cases
from rune_text_fonts.sysfont_windows_entry_resolution import resolve_windows_font_entries


def test_windows_font_entry_resolution_matches_rust() raises:
    var table = msyh_entry_table()
    for requested, available, expected in windows_entry_resolution_cases():
        assert_equal(resolve_windows_font_entries(table, requested, UInt16(1), available), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
