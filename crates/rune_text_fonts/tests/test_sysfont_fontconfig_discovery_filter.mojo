# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_fontconfig_discovery_filter import fontconfig_discovery_filter_cases
from rune_text_fonts.sysfont_fontconfig_discovery_filter import fontconfig_sorted_loadable_paths


def test_fontconfig_path_discovery_filter_matches_rust_cases() raises:
    for row in fontconfig_discovery_filter_cases():
        var actual = fontconfig_sorted_loadable_paths(row.paths)
        assert_equal(Bool(actual), Bool(row.expected))
        if Bool(actual) and Bool(row.expected):
            assert_equal(actual.value(), row.expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
