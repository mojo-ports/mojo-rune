# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_numeric_weight import numeric_weight_cases
from rune_text_fonts.sysfont_numeric_weight import clamp_installed_weight


def test_installed_weight_clamp_matches_rust_boundaries() raises:
    for weight, expected in numeric_weight_cases():
        assert_equal(clamp_installed_weight(weight), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
