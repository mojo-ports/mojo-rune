# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_end_tag import android_xml_end_tag_cases
from rune_text_fonts.sysfont_android_xml_end_tag import read_android_xml_end_tag


def test_android_xml_end_tag_reader_matches_rust() raises:
    for source, offset, expected_name, expected_end in android_xml_end_tag_cases():
        var name, end = read_android_xml_end_tag(source, offset)
        assert_equal(name, expected_name)
        assert_equal(end, expected_end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
