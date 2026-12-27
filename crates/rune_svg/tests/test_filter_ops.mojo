# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal

from rune_svg.filter_ops import fe_flood, fe_offset, fe_offset_in_place, Rgba8, source_alpha


def assert_bytes(left: List[UInt8], right: List[UInt8]) raises:
    assert_equal(len(left), len(right))
    for i in range(len(left)):
        assert_equal(left[i], right[i])


def test_source_alpha_and_flood() raises:
    var source: List[UInt8] = [10, 20, 30, 40, 50, 60, 70, 0]
    assert_bytes(source_alpha(2, 1, source), [0, 0, 0, 40, 0, 0, 0, 0])
    assert_bytes(fe_flood(2, 1, Rgba8(255, 127, 1, 128)), [128, 64, 1, 128, 128, 64, 1, 128])
    assert_bytes(fe_flood(1, 1, Rgba8(255, 127, 1, 0)), [0, 0, 0, 0])


def test_offset_rounding_and_transparent_pixels() raises:
    var source: List[UInt8] = [1, 0, 0, 255, 2, 0, 0, 255, 3, 0, 0, 0]
    assert_bytes(fe_offset(3, 1, source, 0.5, 0), [0, 0, 0, 0, 1, 0, 0, 255, 2, 0, 0, 255])
    assert_bytes(fe_offset(3, 1, source, -0.5, 0), [2, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0])
    assert_bytes(fe_offset(3, 1, source, 0.49, 0), [1, 0, 0, 255, 2, 0, 0, 255, 0, 0, 0, 0])
    assert_bytes(fe_offset(3, 1, source, 1e30, 0), List[UInt8](length=12, fill=0))
    assert_bytes(fe_offset(3, 1, source, -1e30, 0), List[UInt8](length=12, fill=0))
    assert_bytes(fe_offset(3, 1, source, inf[DType.float32](), 0), source)
    assert_bytes(fe_offset(3, 1, source, 0, nan[DType.float32]()), source)


def test_offset_against_independent_coordinate_reference() raises:
    for h in range(1, 6):
        for w in range(1, 6):
            var source = List[UInt8](length=w * h * 4, fill=0)
            for pixel in range(w * h):
                source[pixel * 4] = UInt8(pixel + 1)
                source[pixel * 4 + 3] = 0 if pixel % 5 == 0 else 128
            for dy in range(-h - 1, h + 2):
                for dx in range(-w - 1, w + 2):
                    var expected = List[UInt8](length=len(source), fill=0)
                    for y in range(h):
                        for x in range(w):
                            var target_x = x + dx
                            var target_y = y + dy
                            var read_at = (y * w + x) * 4
                            if 0 <= target_x and target_x < w and 0 <= target_y and target_y < h and source[read_at + 3] != 0:
                                var write_at = (target_y * w + target_x) * 4
                                expected[write_at] = source[read_at]
                                expected[write_at + 3] = source[read_at + 3]
                    var in_place = source.copy()
                    fe_offset_in_place(UInt32(w), UInt32(h), in_place, Float32(dx), Float32(dy))
                    assert_bytes(in_place, expected)
                    assert_bytes(fe_offset(UInt32(w), UInt32(h), source, Float32(dx), Float32(dy)), expected)


def test_invalid_dimensions_and_buffers() raises:
    var failures = 0
    try:
        _ = fe_flood(0, 1, Rgba8(0))
    except:
        failures += 1
    try:
        _ = fe_flood(0xFFFF_FFFF, 0xFFFF_FFFF, Rgba8(0))
    except:
        failures += 1
    var source: List[UInt8] = [1, 2, 3, 4]
    try:
        fe_offset_in_place(2, 1, source, 1, 0)
    except:
        failures += 1
    assert_equal(failures, 3)
    assert_bytes(source, [1, 2, 3, 4])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
