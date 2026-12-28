# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_msyh_request import msyh_request_cases
from rune_text_fonts.sysfont_msyh_request import request_msyh_weights


def test_msyh_request_effect_matches_rust() raises:
    for kind, loaded, used, pending, held_back, requested, expected in msyh_request_cases():
        assert_equal(request_msyh_weights(kind, loaded, used, pending, held_back, requested), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
