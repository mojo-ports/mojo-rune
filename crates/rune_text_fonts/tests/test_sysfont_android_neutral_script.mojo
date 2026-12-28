# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_neutral_script import android_neutral_script_cases
from rune_text_fonts.sysfont_android_neutral_script import android_char_script_is_common_or_inherited


def test_android_common_inherited_script_policy_matches_rust() raises:
    for ch, expected in android_neutral_script_cases():
        assert_equal(android_char_script_is_common_or_inherited(ch), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
