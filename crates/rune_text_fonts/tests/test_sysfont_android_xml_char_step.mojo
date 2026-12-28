# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_char_step import android_xml_recovery_char_step_cases
from rune_text_fonts.sysfont_android_xml_char_step import android_xml_recovery_char_step


def test_android_xml_recovery_char_step_matches_rust() raises:
    for source, offset, expected_step in android_xml_recovery_char_step_cases():
        assert_equal(android_xml_recovery_char_step(source, offset), expected_step)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
