# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_text import android_xml_text_segment_cases
from rune_text_fonts.sysfont_android_xml_text import read_android_xml_text_segment


def test_android_xml_text_segment_matches_rust() raises:
    for source, offset, expected_text, expected_end in android_xml_text_segment_cases():
        var text, end = read_android_xml_text_segment(source, offset)
        assert_equal(text, expected_text)
        assert_equal(end, expected_end)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
