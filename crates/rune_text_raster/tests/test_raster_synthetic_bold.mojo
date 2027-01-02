# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/synthetic_bold.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import abs
from std.testing import TestSuite, assert_equal, assert_true
from rune_svg.geom import CMD_MOVE_TO
from rune_font.sfnt import FontRef
from rune_text_raster.raster.synthetic_bold import (
    BoldPen,
    BoldScratch,
    dilate_alpha,
    rasterize_unhinted_mask,
    stroke,
)


def test_skia_stroke_interpolation_clamps_endpoints() raises:
    assert_true(abs(stroke(9.0) - 9.0 / 24.0) < 1e-6)
    assert_true(abs(stroke(36.0) - 36.0 / 32.0) < 1e-6)
    assert_true(abs(stroke(48.0) - 48.0 / 32.0) < 1e-6)


def test_alpha_dilation_is_separable_and_fractional() raises:
    var src: List[UInt8] = [0, 0, 0, 0, 100, 0, 0, 0, 0]
    var integer = dilate_alpha(src, 3, 3, 1.0)
    var full: List[UInt8] = [100, 100, 100, 100, 100, 100, 100, 100, 100]
    assert_equal(integer, full)
    var fractional = dilate_alpha(src, 3, 3, 0.5)
    assert_equal(fractional[4], UInt8(100))
    assert_equal(fractional[1], UInt8(50))
    assert_equal(fractional[3], UInt8(50))
    assert_equal(fractional[5], UInt8(50))
    assert_equal(fractional[7], UInt8(50))
    assert_equal(fractional[0], UInt8(25))


def test_bold_pen_transforms_outline_points() raises:
    var pen = BoldPen(0.5, 2.0, 3.0)
    pen.move_to(4.0, 6.0)
    assert_equal(len(pen.cmds), 1)
    assert_equal(pen.cmds[0].kind, CMD_MOVE_TO)
    assert_equal(pen.cmds[0].p0.x, Float32(9.0))
    assert_equal(pen.cmds[0].p0.y, Float32(3.0))


def test_outline_mask_entry_point_typechecks() raises:
    try:
        var font = FontRef(List[UInt8]())
        var scratch = BoldScratch()
        _ = rasterize_unhinted_mask(
            font, List[Int16](), 1, 12.0, 0.0, 0.0, 0.0, True, scratch
        )
    except:
        pass


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
