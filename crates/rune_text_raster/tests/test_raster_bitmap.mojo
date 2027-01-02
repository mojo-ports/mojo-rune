# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/bitmap_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_raster.raster.bitmap import (
    decode_bgra,
    decode_mask,
    bilinear_alpha,
    bilinear_rgba,
)


def test_mask_decode_packed_and_byte_aligned_depths() raises:
    var one_packed: List[UInt8] = [0xA8]
    assert_equal(
        decode_mask(one_packed, 1, True, 3, 2).value(), [255, 0, 255, 0, 255, 0]
    )
    var one_aligned: List[UInt8] = [0xA0, 0x40]
    assert_equal(
        decode_mask(one_aligned, 1, False, 3, 2).value(),
        [255, 0, 255, 0, 255, 0],
    )
    var two_packed: List[UInt8] = [0x1B]
    assert_equal(
        decode_mask(two_packed, 2, True, 4, 1).value(), [0, 85, 170, 255]
    )
    var two_aligned: List[UInt8] = [0xE4, 0x18]
    assert_equal(
        decode_mask(two_aligned, 2, False, 3, 2).value(),
        [255, 170, 85, 0, 85, 170],
    )
    var four_packed: List[UInt8] = [0xF8, 0x10, 0xF7]
    assert_equal(
        decode_mask(four_packed, 4, True, 3, 2).value(),
        [255, 136, 17, 0, 255, 119],
    )
    var four_aligned: List[UInt8] = [0xF8, 0x10, 0x0F, 0x70]
    assert_equal(
        decode_mask(four_aligned, 4, False, 3, 2).value(),
        [255, 136, 17, 0, 255, 119],
    )
    var eight: List[UInt8] = [10, 20, 30, 40]
    assert_equal(decode_mask(eight, 8, False, 2, 2).value(), [10, 20, 30, 40])
    var short: List[UInt8] = [1, 2]
    assert_true(not decode_mask(short, 8, True, 2, 2))


def test_decode_bgra_swaps_red_and_blue_channels() raises:
    var bgra: List[UInt8] = [10, 20, 30, 255, 40, 50, 60, 128]
    var decoded_opt = decode_bgra(bgra, 2, 1)
    var decoded = decoded_opt.take()
    assert_equal((decoded[0], decoded[1]), (2, 1))
    assert_equal(decoded[2], [30, 20, 10, 255, 60, 50, 40, 128])
    var short: List[UInt8] = [10, 20, 30, 255]
    assert_true(not decode_bgra(short, 2, 1))


def test_bilinear_resamplers_preserve_solid_fills_and_dimensions() raises:
    var solid_rgba: List[UInt8] = [
        200,
        100,
        50,
        255,
        200,
        100,
        50,
        255,
        200,
        100,
        50,
        255,
        200,
        100,
        50,
        255,
    ]
    var up = bilinear_rgba(2, 2, solid_rgba, 5, 4)
    assert_equal(len(up), 5 * 4 * 4)
    for i in range(0, len(up), 4):
        assert_equal(
            (Int(up[i]), Int(up[i + 1]), Int(up[i + 2]), Int(up[i + 3])),
            (200, 100, 50, 255),
        )
    var alpha: List[UInt8] = [180, 180, 180, 180]
    assert_equal(
        bilinear_alpha(2, 2, alpha, 5, 3), List[UInt8](length=15, fill=180)
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
