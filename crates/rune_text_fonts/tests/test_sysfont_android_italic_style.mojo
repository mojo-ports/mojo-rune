# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_italic_style import android_italic_style_cases
from rune_text_fonts.sysfont_android_italic_style import android_font_style_is_italic


def test_android_italic_style_matches_rust() raises:
    for raw, expected in android_italic_style_cases():
        assert_equal(android_font_style_is_italic(raw), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
