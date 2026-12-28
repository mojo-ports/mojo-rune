# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_sans_fallback import android_sans_fallback_cases
from rune_text_fonts.sysfont_android_sans_fallback import android_sans_fallback_paths


def test_android_sans_fallback_selection_matches_rust() raises:
    for fonts, expected in android_sans_fallback_cases():
        assert_equal(android_sans_fallback_paths(fonts), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
