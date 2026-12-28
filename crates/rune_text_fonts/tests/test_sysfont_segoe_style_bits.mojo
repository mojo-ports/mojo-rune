# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_segoe_style_bits import segoe_style_cases
from rune_text_fonts.sysfont_segoe_style_bits import segoe_style_bit


def test_segoe_style_bit_selection_matches_rust() raises:
    for weight, italic, expected in segoe_style_cases():
        assert_equal(segoe_style_bit(weight, italic), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
