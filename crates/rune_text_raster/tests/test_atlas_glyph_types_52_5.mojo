# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_paint.atlas import COVERAGE_LCD_BGR, Fill
from rune_text_raster.atlas.mod import Atlas, AtlasGlyph, ColorGlyph
from rune_text_raster.atlas.fill.mod import Residency
from rune_text_raster.shared.glyph_key import GlyphKey


def _key(id: UInt32) -> GlyphKey:
    return GlyphKey.new(7, 0, id, 16, 0, 0, 0, 0, 0, 0, False)


def _fill(record: UInt32, coverage: UInt32 = 0) -> Fill:
    return Fill(record, 0, 1.0, 0.0, SIMD[DType.float32, 2](0.0, 0.0), coverage)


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


def test_atlas_starts_with_one_empty_page() raises:
    var atlas = Atlas.new()
    assert_equal(atlas.page_count(), 1)
    assert_equal(atlas.resets(), 0)
    assert_equal(atlas.gpu_only_count(0), 0)


def test_reserve_and_upload_rows_evict_gpu_only_masks() raises:
    var atlas = Atlas.new()
    var k0 = _key(1)
    var k1 = _key(2)
    var g0_result = atlas.reserve(k0, 24, 24, 0, 0, _fill(1))
    assert_true(g0_result)
    var g0 = g0_result.value()
    var pixels = List[UInt8]()
    for _ in range(2040 * 2010):
        pixels.append(3)
    var blocker_result = atlas.put(2040, 2010, pixels, 0, 0)
    assert_true(blocker_result)
    assert_equal(Int(blocker_result.value().page), 0)
    var g1_result = atlas.reserve(k1, 20, 20, 0, 0, _fill(2))
    assert_true(g1_result)
    var g1 = g1_result.value()
    assert_equal(Int(g1.page), 1)
    assert_equal(atlas.page_count(), 2)
    var drained = atlas.take_fills()
    assert_equal(len(drained), 2)
    atlas.set_residency(k0, Residency.GpuMask(g0))
    atlas.set_residency(k1, Residency.GpuMask(g1))
    var resets_before = atlas.resets()
    var global_before = atlas.global_clock()
    atlas.rows_uploaded(0, UInt32(g0.y), UInt32(g0.y) + UInt32(g0.h))
    assert_true(not atlas.map.get(k0))
    assert_true(Bool(atlas.map.get(k1)))
    assert_equal(atlas.resets(), resets_before + 1)
    assert_equal(atlas.global_clock(), global_before + 1)
    assert_equal(atlas.gpu_only_count(0), 0)
    assert_equal(atlas.gpu_only_count(1), 1)


def test_unbacked_bgr_fill_is_evicted_when_drained() raises:
    var atlas = Atlas.new()
    var key = _key(3)
    var placed = atlas.reserve(key, 18, 12, 0, 0, _fill(99, COVERAGE_LCD_BGR))
    assert_true(placed)
    var page = Int(placed.value().page)
    var before = atlas.resets()
    var clock_before = atlas.clock()
    var global_before = atlas.global_clock()
    var gen_before = atlas.page_gen(page)
    var packed_before = atlas.shelf_packed_texels(page)
    var drained = atlas.take_fills()
    assert_equal(len(drained), 0)
    assert_true(not atlas.map.get(key))
    assert_equal(atlas.resets(), before + 1)
    assert_equal(atlas.clock(), clock_before + 1)
    assert_equal(atlas.global_clock(), global_before + 1)
    assert_true(atlas.page_gen(page) != gen_before)
    assert_equal(atlas.shelf_packed_texels(page), packed_before - placed.value().texels())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
