# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/coverage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_family_filter import non_emoji_family_cases, non_emoji_filter_cases
from rune_text_fonts.sysfont_family_filter import filter_non_emoji_families, is_non_emoji_family


def test_non_emoji_predicate_matches_rust_cases() raises:
    for name, emoji_name, expected in non_emoji_family_cases():
        var emoji = Optional[String](emoji_name) if emoji_name else Optional[String]()
        assert_equal(is_non_emoji_family(name, emoji), expected)


def test_non_emoji_filter_preserves_family_order() raises:
    for row in non_emoji_filter_cases():
        var emoji = Optional[String](row.emoji_name) if row.emoji_name else Optional[String]()
        assert_equal(filter_non_emoji_families(row.names, emoji), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
