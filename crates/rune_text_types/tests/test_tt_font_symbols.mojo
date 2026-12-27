# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_false, assert_true
from rune_text_types.tt_font_symbols import is_keyboard_symbol, is_pictographic


def test_keyboard_symbol_inventory_and_arrow_exclusions() raises:
    for cp in [0x2318, 0x21E7, 0x2325, 0x2303, 0x23CE, 0x21A9, 0x21B5, 0x232B, 0x2326, 0x238B, 0x21E5, 0x21E4, 0x21EA, 0x21DE, 0x21DF, 0x2324, 0x2327, 0x23CF]:
        assert_true(is_keyboard_symbol(UInt32(cp)))
    for cp in [0x2190, 0x2192, 0x2191, 0x2193, 0x2196, 0x2198, 0x41, 0x1F600]:
        assert_false(is_keyboard_symbol(UInt32(cp)))


def test_extended_pictographic_delegation() raises:
    assert_true(is_pictographic(UInt32(0x1F600)))
    assert_true(is_pictographic(UInt32(0x2600)))
    assert_false(is_pictographic(UInt32(0x41)))
    assert_false(is_pictographic(UInt32(0x2192)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
