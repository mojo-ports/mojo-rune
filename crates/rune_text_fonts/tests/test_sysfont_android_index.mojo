# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_index import android_font_index_cases
from rune_text_fonts.sysfont_android_index import parse_android_font_index


def test_android_font_index_matches_rust() raises:
    for raw, expected in android_font_index_cases():
        assert_equal(parse_android_font_index(raw), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
