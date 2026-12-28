# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_generic_script import android_generic_script_cases
from rune_text_fonts.sysfont_android_generic_script import is_android_generic_lang_for_script


def test_android_generic_language_script_pairs_match_rust() raises:
    for lang, script, expected in android_generic_script_cases():
        assert_equal(is_android_generic_lang_for_script(lang, script), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
