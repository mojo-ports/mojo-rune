# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_segoe_request import segoe_request_cases
from rune_text_fonts.sysfont_segoe_request import request_segoe_styles


def test_segoe_request_decision_matches_rust() raises:
    for kind, loaded, pending, symbols_pending, held_back, styles, needs_symbols, symbols_loaded, expected in segoe_request_cases():
        assert_equal(request_segoe_styles(kind, loaded, pending, symbols_pending, held_back, styles, needs_symbols, symbols_loaded), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
