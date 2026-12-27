# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/lib.rs (native_menu::normalize_access_key)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false
from rune_el.native_menu import normalize_access_key


def test_keeps_printable_scalars_unchanged() raises:
    var keys: List[UInt32] = [0x41, 0x61, 0xE9, 0x200B, 0x65E5, 0x1F600]
    for key in keys:
        assert_equal(normalize_access_key(key).value(), key)


def test_rejects_invalid_access_keys() raises:
    var keys: List[UInt32] = [0, 0x1F, 0x20, 0x26, 0x7F, 0x9F, 0xA0, 0x202F, 0x3000, 0xD800, 0xDFFF, 0x110000, 0xFFFFFFFF]
    for key in keys:
        assert_false(Bool(normalize_access_key(key)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
