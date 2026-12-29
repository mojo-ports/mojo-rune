# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_raster.atlas.mod import AtlasGlyph, ColorGlyph


def test_atlas_glyph_fields_clamp_bearings_and_compute_texels() raises:
    var glyph = AtlasGlyph.new(2, 10, 20, 8, 12, -40000, 40000, True)
    assert_equal(glyph.x, 10)
    assert_equal(glyph.y, 20)
    assert_equal(glyph.w, 8)
    assert_equal(glyph.h, 12)
    assert_equal(glyph.left, -32768)
    assert_equal(glyph.top, 32767)
    assert_equal(glyph.page, 2)
    assert_true(glyph.lcd)
    assert_equal(glyph.texels(), 96)


def test_color_glyph_keeps_cache_and_geometry_fields() raises:
    var glyph = ColorGlyph(123456, True, -24, 64, 96, 48)
    assert_equal(glyph.index, 123456)
    assert_true(glyph.used)
    assert_equal(glyph.left, -24)
    assert_equal(glyph.top, 64)
    assert_equal(glyph.w, 96)
    assert_equal(glyph.h, 48)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
