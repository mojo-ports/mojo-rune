# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_resolve_path import android_resolve_path_cases
from rune_text_fonts.sysfont_android_resolve_path import resolve_android_font_path


def test_android_font_path_resolution_matches_rust() raises:
    for file, dirs, existing, expected in android_resolve_path_cases():
        assert_equal(resolve_android_font_path(file, dirs, existing), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
