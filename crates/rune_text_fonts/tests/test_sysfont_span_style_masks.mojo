# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_span_style_masks import windows_span_style_mask_cases
from rune_text_fonts.sysfont_span_style_masks import aggregate_windows_span_style_masks


def test_windows_span_style_masks_match_rust() raises:
    for weight, italic, spans, expected in windows_span_style_mask_cases():
        assert_equal(aggregate_windows_span_style_masks(weight, italic, spans), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
