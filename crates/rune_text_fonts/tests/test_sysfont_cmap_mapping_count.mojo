# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_cmap_mapping_count import cmap_mapping_count_cases
from rune_text_fonts.sysfont_cmap_mapping_count import count_non_notdef_mappings


def test_cmap_non_notdef_mapping_count_matches_rust() raises:
    for glyphs, expected in cmap_mapping_count_cases():
        assert_equal(count_non_notdef_mappings(glyphs), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
