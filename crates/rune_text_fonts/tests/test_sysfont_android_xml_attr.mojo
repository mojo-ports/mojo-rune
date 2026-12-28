# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_attr import android_xml_attr_cases
from rune_text_fonts.sysfont_android_xml_attr import android_xml_attr_value


def test_android_xml_attribute_lookup_matches_rust() raises:
    for attrs, key, expected in android_xml_attr_cases():
        assert_equal(android_xml_attr_value(attrs, key), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
