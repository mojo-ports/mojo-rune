# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_msyh_used import msyh_used_cases
from rune_text_fonts.sysfont_msyh_used import msyh_state_used


def test_msyh_used_state_observer_matches_rust() raises:
    for kind, used, expected in msyh_used_cases():
        assert_equal(msyh_state_used(kind, used), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
