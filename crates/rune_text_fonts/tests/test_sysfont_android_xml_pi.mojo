# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_pi import android_xml_processing_instruction_cases
from rune_text_fonts.sysfont_android_xml_pi import skip_android_xml_processing_instruction


def test_android_xml_processing_instruction_skip_matches_rust() raises:
    for source, offset, expected_found, expected_end in android_xml_processing_instruction_cases():
        var found, end = skip_android_xml_processing_instruction(source, offset)
        assert_equal(found, expected_found)
        assert_equal(end, expected_end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
