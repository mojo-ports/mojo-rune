# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/lib.rs (color_reexport_tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 1 upstream test: crate_root_hex_matches_color_srgb_constructors, through the rune.lib facade."""
from std.testing import assert_true, TestSuite
from rune.lib import Color, hex


def test_crate_root_hex_matches_color_srgb_constructors() raises:
    assert_true(hex("#000000").value() == Color.BLACK())
    assert_true(hex("#ffffff").value() == Color.WHITE())
    assert_true(hex("#808080").value() == Color.srgb(0x808080))
    assert_true(hex("#3b63fb").value() == Color.srgb_u8(0x3B, 0x63, 0xFB))
    assert_true(hex("#ff880080").value() == Color.srgba(0xFF880080))
    assert_true(hex("#ff880080").value() == Color.srgba_u8(0xFF, 0x88, 0x00, 0x80))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
