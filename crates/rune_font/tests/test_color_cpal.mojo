# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/traverse_tests.rs (cpal_palette_slice_matches_bgra_records_and_bounds)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.color.mod import Cpal, Rgba8


def test_cpal_palette_slice_matches_bgra_records_and_bounds() raises:
    # Header: version 0, 2 entries, 2 palettes, 3 records, records at offset 16.
    var raw = List[UInt8]()
    for v in [0, 0, 0, 2, 0, 2, 0, 3, 0, 0, 0, 16, 0, 0, 0, 1]:
        raw.append(UInt8(v))
    for b in [1, 2, 3, 255, 10, 20, 30, 128, 40, 50, 60, 64]:
        raw.append(UInt8(b))
    var fixed = raw^
    var cpal = Cpal.parse(fixed)
    var s0 = cpal.palette_slice(0)
    assert_true(Bool(s0))
    assert_equal(len(s0.value()), 8)
    assert_false(Bool(cpal.palette_slice(2)))
    var pal1 = cpal.palette(1)
    assert_true(Bool(pal1))
    var colors = pal1.value().copy()
    assert_equal(len(colors), 2)
    assert_true(colors[0] == Rgba8(30, 20, 10, 128))
    assert_true(colors[1] == Rgba8(60, 50, 40, 64))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
