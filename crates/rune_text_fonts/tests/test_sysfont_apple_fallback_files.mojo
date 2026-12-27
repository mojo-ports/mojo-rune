# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/apple_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_apple_fallback_files import apple_fallback_files_cases
from rune_text_fonts.sysfont_apple_fallback_files import fallback_files


def test_apple_fallback_file_order_matches_rust() raises:
    for row in apple_fallback_files_cases():
        assert_equal(fallback_files(row.own, row.family, row.by_name), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
