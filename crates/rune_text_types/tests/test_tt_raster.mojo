# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_raster import ApplePipeline, Coverage, FontSmoothing, GlyphEffect, OutlineHint, SmoothingSupportKind, SubpixelOrder, browser_default


def test_glyph_key_rounding_and_limits() raises:
    assert_equal(GlyphEffect.stroke(2.03125).key_bits()[1], UInt32(33 << 16))
    var below_half = bitcast[DType.float32](UInt32(0x3DBFFFFF))
    assert_equal(GlyphEffect.stroke(below_half).key_bits()[1], UInt32(1 << 16))
    assert_equal(GlyphEffect.stroke(0.000001).key_bits()[1], UInt32(1 << 16))
    assert_equal(GlyphEffect.stroke(1e38).key_bits()[1], UInt32(65535 << 16))
    var combined = GlyphEffect.shadow(2.03125, 1.0).key_bits()
    assert_equal(combined[0], UInt8(0x21))
    assert_equal(combined[1], UInt32((33 << 16) | 16))
    assert_equal(GlyphEffect.shadow(inf[DType.float32](), nan[DType.float32]()).key_bits()[1], UInt32(0))
    assert_equal(GlyphEffect.shadow(-0.0, -1.0).key_bits()[1], UInt32(0))


def test_pipeline_and_outline_modes() raises:
    assert_true(FontSmoothing.default() == FontSmoothing.Off)
    assert_true(FontSmoothing.classic() == FontSmoothing.Off)
    assert_equal(FontSmoothing.On.pipeline().bits(), UInt8(7))
    assert_equal(FontSmoothing.Windfoil.pipeline().bits(), UInt8(6))
    assert_equal(FontSmoothing.Windfoil.pipeline_with_user_smoothing(False).bits(), UInt8(7))
    assert_equal(FontSmoothing.On.pipeline_with_user_smoothing(False).bits(), UInt8(6))
    assert_equal(ApplePipeline(False, False, True).bits(), UInt8(4))
    var rgb = FontSmoothing.WindfoilRgb
    assert_equal(rgb.outline_key().value(), UInt8(0x45))
    assert_true(rgb.look().value().coverage == Coverage.Rgb)
    assert_true(rgb.look().value().hint == OutlineHint.DirectWrite)
    assert_true(rgb.drawn(False) == FontSmoothing.WindfoilChromium)
    assert_true(FontSmoothing.ClearType.drawn(False) == FontSmoothing.DirectWrite)
    assert_true(FontSmoothing.ClearType.lcd())
    assert_false(FontSmoothing.Off.lcd())
    assert_true(FontSmoothing.On.support().kind == SmoothingSupportKind.Yes)
    assert_true(rgb.support().kind == SmoothingSupportKind.No)
    assert_equal(String(rgb.support().reason), "requires text-full")


def test_browser_platform_and_subpixel_tags() raises:
    assert_true(browser_default("mAcIntel", 1) == FontSmoothing.On)
    assert_true(browser_default("macOS", 2) == FontSmoothing.Off)
    assert_true(browser_default("Ma🚀", 0) == FontSmoothing.Off)
    assert_true(SubpixelOrder.default() == SubpixelOrder.Rgb)
    assert_true(SubpixelOrder.from_tag(2).value().is_bgr())
    assert_true(SubpixelOrder.Bgr.allows_lcd())
    assert_false(SubpixelOrder.Flat.allows_lcd())
    assert_equal(SubpixelOrder.Flat.to_tag(), UInt8(3))
    assert_false(Bool(SubpixelOrder.from_tag(0)))
    assert_false(Bool(SubpixelOrder.from_tag(255)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
