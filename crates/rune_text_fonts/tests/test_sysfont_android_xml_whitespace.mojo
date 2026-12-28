# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_whitespace import android_xml_whitespace_cases
from rune_text_fonts.sysfont_android_xml_whitespace import skip_android_xml_ascii_whitespace


def test_android_xml_ascii_whitespace_skip_matches_rust() raises:
    for source, offset, expected in android_xml_whitespace_cases():
        assert_equal(skip_android_xml_ascii_whitespace(source, offset), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
