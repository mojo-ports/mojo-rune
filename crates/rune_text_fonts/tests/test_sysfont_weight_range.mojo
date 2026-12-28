# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_weight_range import installed_weight_range_cases
from rune_text_fonts.sysfont_weight_range import css_weights_in_range


def test_installed_css_weight_range_matches_rust() raises:
    for minimum, maximum, expected in installed_weight_range_cases():
        assert_equal(css_weights_in_range(minimum, maximum), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
