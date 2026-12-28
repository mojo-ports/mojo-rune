# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_family_variant import android_family_variant_cases
from rune_text_fonts.sysfont_android_family_variant import android_family_variant


def test_android_family_variant_matches_rust() raises:
    for raw, expected in android_family_variant_cases():
        assert_equal(android_family_variant(raw), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
