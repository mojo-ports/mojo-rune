# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_xml_entities import android_xml_entity_cases
from rune_text_fonts.sysfont_android_xml_entities import unescape_android_xml_entities


def test_android_xml_entities_match_rust() raises:
    for source, expected in android_xml_entity_cases():
        assert_equal(unescape_android_xml_entities(source), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
