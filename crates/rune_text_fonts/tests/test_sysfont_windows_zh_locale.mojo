# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_zh_locale import windows_zh_locale_cases
from rune_text_fonts.sysfont_windows_zh_locale import is_simplified_chinese_locale


def test_windows_simplified_chinese_locale_policy_matches_rust() raises:
    for locale, expected in windows_zh_locale_cases():
        assert_equal(is_simplified_chinese_locale(locale), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
