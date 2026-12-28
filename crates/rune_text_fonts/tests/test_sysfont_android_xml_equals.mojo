# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_equals import android_xml_attribute_equals_cases
from rune_text_fonts.sysfont_android_xml_equals import read_android_xml_attribute_equals


def test_android_xml_attribute_equals_matches_rust() raises:
    for source, offset, expected_found, expected_end in android_xml_attribute_equals_cases():
        var found, end = read_android_xml_attribute_equals(source, offset)
        assert_equal(found, expected_found)
        assert_equal(end, expected_end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
