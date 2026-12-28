# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_segoe_clear_pending import segoe_clear_pending_cases
from rune_text_fonts.sysfont_segoe_clear_pending import clear_segoe_pending


def test_segoe_clear_pending_transition_matches_rust() raises:
    for kind, loaded, pending, symbols, held_back, styles, clear_symbols, expected in segoe_clear_pending_cases():
        assert_equal(clear_segoe_pending(kind, loaded, pending, symbols, held_back, styles, clear_symbols), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
