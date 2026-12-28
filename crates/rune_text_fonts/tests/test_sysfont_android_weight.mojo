# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_weight import android_weight_cases
from rune_text_fonts.sysfont_android_weight import parse_android_font_weight


def test_android_config_weight_matches_rust() raises:
    for raw, expected in android_weight_cases():
        assert_equal(parse_android_font_weight(raw), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
