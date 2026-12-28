# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_cdata import android_xml_cdata_cases
from rune_text_fonts.sysfont_android_xml_cdata import read_android_xml_cdata


def test_android_xml_cdata_read_matches_rust() raises:
    for source, offset, expected_value, expected_end in android_xml_cdata_cases():
        var value, end = read_android_xml_cdata(source, offset)
        assert_equal(value, expected_value)
        assert_equal(end, expected_end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
