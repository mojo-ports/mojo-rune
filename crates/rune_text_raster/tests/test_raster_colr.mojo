# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/colr_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import abs
from std.testing import TestSuite, assert_equal, assert_true
from rune_font.color.mod import (
    Affine2D,
    Brush,
    ColorStop,
    CompositeMode,
    Extend,
)
from rune_font.color.brush import LinearBrush, Point2D, SolidBrush
from rune_font.sfnt import FontRef
from rune_svg.aaa.raster import Scratch
from rune_svg.geom import CMD_CLOSE, CMD_LINE_TO, CMD_MOVE_TO, Command, Point
from rune_text_raster.raster.colr import (
    Pixel,
    _clip_box_path,
    _composite,
    _concat,
    _fill,
    _gradient_color,
    _invert,
    _mask_path,
    _blend_over,
    _palette_color,
    rasterize_rgba,
)
from rune_font.color.mod import ClipBox


def test_affine_transform_composition_and_inverse() raises:
    var scale = Affine2D(2.0, 0.0, 0.0, 3.0, 0.0, 0.0)
    var shift = Affine2D(1.0, 0.0, 0.0, 1.0, 4.0, -2.0)
    var composed = _concat(scale, shift)
    var p = composed.apply(5.0, 7.0)
    assert_equal(p, (Float32(18.0), Float32(15.0)))
    var inv = _invert(composed)
    assert_true(Bool(inv))
    var back = inv.value().apply(p[0], p[1])
    assert_true(abs(back[0] - 5.0) < 1e-5)
    assert_true(abs(back[1] - 7.0) < 1e-5)


def test_palette_color_is_bgra_decoded_and_premultiplied() raises:
    var palette: List[UInt8] = [12, 34, 56, 128]
    var color = _palette_color(palette, 0, 0.5)
    assert_true(abs(color[0] - (56.0 / 255.0 * 128.0 / 255.0 * 0.5)) < 1e-6)
    assert_true(abs(color[1] - (34.0 / 255.0 * 128.0 / 255.0 * 0.5)) < 1e-6)
    assert_true(abs(color[2] - (12.0 / 255.0 * 128.0 / 255.0 * 0.5)) < 1e-6)
    assert_true(abs(color[3] - (128.0 / 255.0 * 0.5)) < 1e-6)


def test_gradient_lookup_uses_pad_repeat_and_reflect() raises:
    var palette: List[UInt8] = [0, 0, 255, 255, 255, 0, 0, 255]
    var stops: List[ColorStop] = [
        ColorStop(0.0, 0, 1.0),
        ColorStop(1.0, 1, 1.0),
    ]
    var pad_low = _gradient_color(palette, stops, Extend.Pad, -0.2)
    var pad_high = _gradient_color(palette, stops, Extend.Pad, 1.2)
    assert_true(pad_low[0] > 0.99 and pad_low[2] < 0.01)
    assert_true(pad_high[0] < 0.01 and pad_high[2] > 0.99)
    var repeat = _gradient_color(palette, stops, Extend.Repeat, 1.25)
    var reflect = _gradient_color(palette, stops, Extend.Reflect, 1.25)
    assert_true(repeat[0] > repeat[2])
    assert_true(reflect[2] > reflect[0])


def test_layer_composites_handle_clear_source_and_source_over() raises:
    var src = Pixel(0.2, 0.1, 0.05, 0.5)
    var dst = Pixel(0.1, 0.2, 0.3, 0.6)
    assert_equal(_composite(CompositeMode.Clear, src, dst), Pixel(0.0))
    assert_equal(_composite(CompositeMode.Src, src, dst), src)
    var over = _composite(CompositeMode.SrcOver, src, dst)
    assert_true(abs(over[0] - 0.25) < 1e-6)
    assert_true(abs(over[1] - 0.20) < 1e-6)
    assert_true(abs(over[2] - 0.20) < 1e-6)
    assert_true(abs(over[3] - 0.80) < 1e-6)


def test_mask_path_clears_outside_and_rasterizes_shape() raises:
    var commands: List[Command] = [
        Command(CMD_MOVE_TO, Point(2.0, 2.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(6.0, 2.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(6.0, 6.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(2.0, 6.0), Point.zero(), Point.zero()),
        Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()),
    ]
    var scratch = Scratch()
    var mask = _mask_path(commands, 8, 8, scratch)
    assert_equal(len(mask), 64)
    assert_equal(mask[0], 0)
    assert_true(mask[3 * 8 + 3] > 0)


def test_clip_box_path_transforms_each_corner() raises:
    var path = _clip_box_path(
        ClipBox(1.0, 2.0, 5.0, 7.0), Affine2D(2.0, 0.0, 0.0, 2.0, 3.0, 4.0)
    )
    assert_equal(len(path), 5)
    assert_equal((path[0].p0.x, path[0].p0.y), (Float32(5.0), Float32(8.0)))
    assert_equal((path[2].p0.x, path[2].p0.y), (Float32(13.0), Float32(18.0)))
    assert_equal(path[4].kind, CMD_CLOSE)


def test_empty_font_has_no_color_glyph() raises:
    var font = FontRef([0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 0)
    assert_true(not rasterize_rgba(font, 1, 16.0, List[Int16]()))


def _assert_layers_equal(actual: List[Pixel], expected: List[Pixel]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(actual)):
        assert_equal(actual[i], expected[i])


def _check_solid_clip_bounds(x0: Int, y0: Int, x1: Int, y1: Int) raises:
    var width = 8
    var height = 6
    var initial = List[Pixel](length=width * height, fill=Pixel(0.0))
    for i in range(len(initial)):
        var v = Float32(i + 1) / 100.0
        initial[i] = Pixel(v, v * 0.5, v * 0.25, 0.5)

    # Mojo stores even a full clip as dense per-pixel coverage. This checks the same
    # source-over values as Rust's full-clip fast path against an explicit unit cover.
    var full_cover = List[Float32](length=width * height, fill=0.0)
    var unit_cover = List[Float32](length=(x1 - x0) * (y1 - y0), fill=1.0)
    for y in range(y0, y1):
        for x in range(x0, x1):
            full_cover[y * width + x] = 1.0

    var got = initial.copy()
    var expected = initial.copy()
    var palette: List[UInt8] = [20, 80, 160, 255]
    var brush = Brush.Solid(SolidBrush(UInt16(0), 1.0))
    var identity = Affine2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
    _fill(got, full_cover, brush, identity, palette, width, height)
    var color = _palette_color(palette, UInt16(0), 1.0)
    var bw = x1 - x0
    for y in range(y0, y1):
        for x in range(x0, x1):
            var cover = unit_cover[(y - y0) * bw + x - x0]
            _blend_over(expected, y * width + x, color, cover)
    _assert_layers_equal(got, expected)


def test_full_clip_matches_explicit_unit_cover_bit_for_bit() raises:
    _check_solid_clip_bounds(0, 0, 8, 6)
    _check_solid_clip_bounds(1, 2, 7, 5)
    _check_solid_clip_bounds(3, 3, 3, 3)


def test_gradient_fill_matches_pixel_center_reference_with_clips() raises:
    var width = 8
    var height = 6
    var initial = List[Pixel](length=width * height, fill=Pixel(0.0))
    for i in range(len(initial)):
        var v = Float32(i + 1) / 100.0
        initial[i] = Pixel(v, v * 0.5, v * 0.25, 0.5)

    var palette: List[UInt8] = [0, 0, 255, 255, 255, 0, 0, 255]
    var stops: List[ColorStop] = [
        ColorStop(0.0, 0, 1.0),
        ColorStop(1.0, 1, 1.0),
    ]
    var identity = Affine2D(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
    var extends: List[Extend] = [Extend.Pad, Extend.Repeat, Extend.Reflect]
    for extend in extends:
        var brush = Brush.LinearGradient(
            LinearBrush(
                Point2D(0.0, 0.0),
                Point2D(Float32(width), 0.0),
                stops.copy(),
                extend,
            )
        )
        var cover = List[Float32](length=width * height, fill=0.0)
        var expected = initial.copy()
        for y in range(1, 5):
            for x in range(1, 7):
                cover[y * width + x] = 1.0
                var t = (Float32(x) + 0.5) / Float32(width)
                _blend_over(
                    expected,
                    y * width + x,
                    _gradient_color(palette, stops, extend, t),
                    1.0,
                )
        var got = initial.copy()
        _fill(got, cover, brush, identity, palette, width, height)
        _assert_layers_equal(got, expected)


def test_mask_path_reuse_matches_fresh_scratch_and_clears_outside() raises:
    var rect: List[Command] = [
        Command(CMD_MOVE_TO, Point(4.0, 5.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(12.0, 5.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(12.0, 13.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(4.0, 13.0), Point.zero(), Point.zero()),
        Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()),
    ]
    var fresh_scratch = Scratch()
    var fresh = _mask_path(rect.copy(), 20, 20, fresh_scratch)
    var reused_scratch = Scratch()
    var first = _mask_path(rect.copy(), 20, 20, reused_scratch)
    var second = _mask_path(rect.copy(), 20, 20, reused_scratch)
    assert_equal(len(first), len(fresh))
    assert_equal(len(second), len(fresh))
    for i in range(len(fresh)):
        assert_equal(first[i], fresh[i])
        assert_equal(second[i], fresh[i])

    var outside: List[Command] = [
        Command(CMD_MOVE_TO, Point(30.0, 30.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(40.0, 30.0), Point.zero(), Point.zero()),
        Command(CMD_LINE_TO, Point(40.0, 40.0), Point.zero(), Point.zero()),
        Command(CMD_CLOSE, Point.zero(), Point.zero(), Point.zero()),
    ]
    var empty = _mask_path(outside, 20, 20, reused_scratch)
    assert_equal(len(empty), 20 * 20)
    for pixel in empty:
        assert_equal(pixel, UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
