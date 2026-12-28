# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_parent_path import android_parent_path_cases
from rune_text_fonts.sysfont_android_parent_path import android_font_path_has_parent_component


def test_android_font_parent_path_guard_matches_rust() raises:
    for path, expected in android_parent_path_cases():
        assert_equal(android_font_path_has_parent_component(path), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
