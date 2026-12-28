# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_lang_script import android_lang_script_cases
from rune_text_fonts.sysfont_android_lang_script import android_default_script_for_lang


def test_android_default_language_script_matches_rust() raises:
    for lang, expected in android_lang_script_cases():
        assert_equal(android_default_script_for_lang(lang), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
