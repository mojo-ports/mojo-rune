# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/side.rs (section_key)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_knobs.side import INSET, section_key


def test_section_key_format() raises:
    assert_equal(section_key(0), "knobs-sec-0")
    assert_equal(section_key(12), "knobs-sec-12")


def test_inset_value() raises:
    assert_equal(INSET, Float32(12.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
