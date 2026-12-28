# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_segoe_state_info import segoe_state_info_cases
from rune_text_fonts.sysfont_segoe_state_info import segoe_state_info


def test_segoe_state_observers_match_rust() raises:
    for kind, loaded, pending, symbols_pending, expected in segoe_state_info_cases():
        assert_equal(segoe_state_info(kind, loaded, pending, symbols_pending), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
