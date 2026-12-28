# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_query import android_font_query_cases
from rune_text_fonts.sysfont_android_query import (
    android_font_query_matches_stem,
    normalize_android_font_base_stem,
    normalize_android_font_query,
)


def test_android_font_query_normalization_matches_rust() raises:
    for query, normalized, file_name, matches in android_font_query_cases():
        assert_equal(normalize_android_font_query(query), normalized)
        var stem = normalize_android_font_base_stem(file_name)
        assert_equal(android_font_query_matches_stem(stem, query), matches)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
