# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/script_fallbacks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_fallback_retry_locales import fallback_retry_locale_cases
from rune_text_fonts.sysfont_fallback_retry_locales import fallback_retry_locales


def test_fallback_retry_locales_match_rust_cases() raises:
    for row in fallback_retry_locale_cases():
        assert_equal(fallback_retry_locales(row.chars, row.locale), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
