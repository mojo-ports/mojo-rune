# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_sfnt_weight import sfnt_weight_cases
from rune_text_fonts.sysfont_sfnt_weight import normalize_sfnt_weight_class


def test_sfnt_weight_class_normalization_matches_rust_boundaries() raises:
    for weight, expected in sfnt_weight_cases():
        var actual = normalize_sfnt_weight_class(weight)
        assert_equal(Bool(actual), Bool(expected))
        if Bool(actual) and Bool(expected):
            assert_equal(actual.value(), expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
