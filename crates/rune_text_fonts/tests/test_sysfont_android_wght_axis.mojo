# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_wght_axis import android_wght_axis_cases
from rune_text_fonts.sysfont_android_wght_axis import parse_android_wght_axis


def test_android_wght_axis_matches_rust() raises:
    for tag, value, expected in android_wght_axis_cases():
        assert_equal(parse_android_wght_axis(tag, value), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
