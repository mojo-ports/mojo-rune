# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/direct_write.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_directwrite_locale import directwrite_locale_cases
from rune_text_fonts.sysfont_directwrite_locale import directwrite_locale_name


def test_directwrite_locale_name_matches_rust_cases() raises:
    for row in directwrite_locale_cases():
        assert_equal(directwrite_locale_name(row.locale, row.user_locale), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
