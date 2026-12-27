# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_apple_weight_trait import apple_weight_trait_cases
from rune_text_fonts.sysfont_apple_weight_trait import apple_weight_trait_to_css


def test_apple_weight_trait_mapping_matches_rust_cases() raises:
    for trait_weight, expected in apple_weight_trait_cases():
        assert_equal(apple_weight_trait_to_css(trait_weight), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
