# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_msyh_known_weights import msyh_known_weight_cases
from rune_text_fonts.sysfont_msyh_known_weights import known_msyh_weights


def test_msyh_known_weight_mask_matches_rust() raises:
    for kind, loaded, pending, expected in msyh_known_weight_cases():
        assert_equal(known_msyh_weights(kind, loaded, pending), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
