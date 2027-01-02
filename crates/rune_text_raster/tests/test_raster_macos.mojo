# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_hvgl_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreGraphics grayscale-to-coverage helpers used by the macOS HVGL rasterizer."""

from std.testing import TestSuite, assert_equal
from rune_text_raster.raster.macos.mod import (
    WHITE_BUCKET,
    hvgl_raster_colors,
    recover_hvgl_coverage,
)


def test_hvgl_colors_use_black_or_white_background_by_bucket() raises:
    assert_equal(WHITE_BUCKET, UInt8(4))
    assert_equal(hvgl_raster_colors(False, 0), (1.0, UInt8(0)))
    assert_equal(hvgl_raster_colors(False, 4), (1.0, UInt8(0)))
    assert_equal(hvgl_raster_colors(True, 0), (0.0, UInt8(255)))
    assert_equal(hvgl_raster_colors(True, 1), (0.5, UInt8(255)))
    assert_equal(hvgl_raster_colors(True, 2), (0.75, UInt8(0)))
    assert_equal(hvgl_raster_colors(True, 3), (0.875, UInt8(0)))
    assert_equal(hvgl_raster_colors(True, 4), (1.0, UInt8(0)))
    assert_equal(hvgl_raster_colors(True, 99), (1.0, UInt8(0)))


def test_hvgl_coverage_recovery_handles_endpoints_and_gray_quantization() raises:
    var white_bg = List[UInt8](length=3, fill=0)
    white_bg[0] = 255
    white_bg[1] = 128
    white_bg[2] = 0
    recover_hvgl_coverage(white_bg, 0.5, UInt8(255))
    assert_equal(white_bg[0], UInt8(0))
    assert_equal(white_bg[1], UInt8(255))
    assert_equal(white_bg[2], UInt8(255))

    var black_bg = List[UInt8](length=3, fill=0)
    black_bg[0] = 0
    black_bg[1] = 96
    black_bg[2] = 255
    recover_hvgl_coverage(black_bg, 0.75, UInt8(0))
    assert_equal(black_bg[0], UInt8(0))
    assert_equal(black_bg[1], UInt8(128))
    assert_equal(black_bg[2], UInt8(255))

    var flat = List[UInt8](length=2, fill=23)
    recover_hvgl_coverage(flat, 1.0, UInt8(255))
    assert_equal(flat[0], UInt8(0))
    assert_equal(flat[1], UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
