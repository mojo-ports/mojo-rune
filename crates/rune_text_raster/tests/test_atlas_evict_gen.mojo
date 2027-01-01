# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/evict_gen_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_paint.atlas import COVERAGE_LCD_BGR, Fill
from rune_text_raster.atlas.mod import Atlas
from rune_text_raster.atlas.fill.mod import Residency
from rune_text_raster.shared.glyph_key import GlyphKey


def _key(id: UInt32) -> GlyphKey:
    return GlyphKey.new(7, 0, id, 16, 0, 0, 0, 0, 0, 0, False)


def _fill(record: UInt32, coverage: UInt32 = 0) -> Fill:
    return Fill(record, 0, 1.0, 0.0, SIMD[DType.float32, 2](0.0, 0.0), coverage)


def _place_page_zero_blocker(mut atlas: Atlas) raises:
    var placed = atlas.place(2040, 2010)
    assert_true(placed)
    assert_equal(placed.value()[0], 0)


def test_rows_uploaded_and_evict_pending_fills_advance_page_gen_and_resets() raises:
    var atlas = Atlas.new()
    var k0 = _key(1)
    var k1 = _key(2)
    var g0_result = atlas.reserve(k0, 24, 24, 0, 0, _fill(1))
    assert_true(g0_result)
    var g0 = g0_result.value()
    _place_page_zero_blocker(atlas)
    var g1_result = atlas.reserve(k1, 20, 20, 0, 0, _fill(2))
    assert_true(g1_result)
    var g1 = g1_result.value()
    assert_equal(Int(g1.page), 1)
    assert_equal(atlas.page_count(), 2)

    var drained = atlas.take_fills()
    assert_equal(len(drained), 2)
    atlas.set_residency(k0, Residency.GpuMask(g0))
    atlas.set_residency(k1, Residency.GpuMask(g1))

    var resets0 = atlas.resets()
    var clock0 = atlas.clock()
    var global0 = atlas.global_clock()
    var gen0 = atlas.page_gen(0)
    var gen1 = atlas.page_gen(1)
    var outlines_gen0 = atlas.outlines.generation
    var packed0 = atlas.shelf_packed_texels(0)
    var packed1 = atlas.shelf_packed_texels(1)

    atlas.rows_uploaded(0, UInt32(g0.y), UInt32(g0.y) + UInt32(g0.h))
    assert_true(not atlas.map.get(k0))
    assert_true(Bool(atlas.map.get(k1)))
    assert_equal(atlas.resets(), resets0 + 1)
    assert_equal(atlas.clock(), clock0 + 1)
    assert_equal(atlas.global_clock(), global0 + 1)
    assert_true(atlas.page_gen(0) != gen0)
    assert_equal(atlas.page_gen(1), gen1)
    assert_true(atlas.outlines.generation != outlines_gen0)
    assert_equal(atlas.shelf_packed_texels(0), packed0 - g0.texels())
    assert_equal(atlas.shelf_packed_texels(1), packed1)
    assert_equal(atlas.gpu_only_count(0), 0)
    assert_equal(atlas.gpu_only_count(1), 1)

    var resets1 = atlas.resets()
    var global1 = atlas.global_clock()
    var gen0_mid = atlas.page_gen(0)
    var gen1_mid = atlas.page_gen(1)
    atlas.rows_uploaded(1, UInt32(g1.y), UInt32(g1.y) + UInt32(g1.h))
    assert_true(not atlas.map.get(k1))
    assert_equal(atlas.resets(), resets1 + 1)
    assert_equal(atlas.global_clock(), global1 + 1)
    assert_equal(atlas.page_gen(0), gen0_mid)
    assert_true(atlas.page_gen(1) != gen1_mid)
    assert_equal(atlas.shelf_packed_texels(1), packed1 - g1.texels())
    assert_equal(atlas.gpu_only_count(1), 0)

    var bgr_key = _key(3)
    var bgr = atlas.reserve(bgr_key, 18, 12, 0, 0, _fill(99, COVERAGE_LCD_BGR))
    assert_true(bgr)
    var bgr_page = Int(bgr.value().page)
    var resets2 = atlas.resets()
    var clock2 = atlas.clock()
    var global2 = atlas.global_clock()
    var gen_bgr = atlas.page_gen(bgr_page)
    var packed_bgr = atlas.shelf_packed_texels(bgr_page)
    _ = atlas.take_fills()
    assert_true(not atlas.map.get(bgr_key))
    assert_equal(atlas.resets(), resets2 + 1)
    assert_equal(atlas.clock(), clock2 + 1)
    assert_equal(atlas.global_clock(), global2 + 1)
    assert_true(atlas.page_gen(bgr_page) != gen_bgr)
    assert_equal(atlas.shelf_packed_texels(bgr_page), packed_bgr - bgr.value().texels())
    assert_equal(atlas.gpu_only_count(bgr_page), 0)


def test_forget_outline_masks_records_and_refill_reclaim_packed_texels() raises:
    var atlas = Atlas.new()
    var cpu_pixels = List[UInt8](length=16 * 16, fill=9)
    var cpu_mask = atlas.put(16, 16, cpu_pixels, 0, 0)
    assert_true(cpu_mask)
    var cpu_key = _key(10)
    atlas.set_residency(cpu_key, Residency.Uploaded(cpu_mask.value()))

    var settled_key = _key(11)
    var settled = atlas.reserve(settled_key, 20, 20, 0, 0, _fill(11))
    assert_true(settled)
    _ = atlas.take_fills()
    atlas.set_residency(settled_key, Residency.GpuMask(settled.value()))
    var packed_a = atlas.shelf_packed_texels(0)
    var resets_a = atlas.resets()
    var global_a = atlas.global_clock()
    var gen_a = atlas.page_gen(0)
    atlas.refill_gpu_masks()
    assert_true(not atlas.map.get(settled_key))
    assert_equal(atlas.shelf_packed_texels(0), packed_a - settled.value().texels())
    assert_equal(atlas.resets(), resets_a + 1)
    assert_equal(atlas.global_clock(), global_a + 1)
    assert_true(atlas.page_gen(0) != gen_a)
    assert_equal(atlas.gpu_only_count(0), 0)

    var kept_key = _key(12)
    var kept = atlas.reserve(kept_key, 14, 14, 0, 0, _fill(12))
    var filled_key = _key(13)
    var filled = atlas.reserve(filled_key, 18, 18, 0, 0, _fill(13))
    assert_true(kept)
    assert_true(filled)
    _ = atlas.take_fills()
    atlas.set_residency(kept_key, Residency.GpuMask(kept.value()))
    var pending_key = _key(14)
    var pending = atlas.reserve(pending_key, 22, 22, 0, 0, _fill(14))
    assert_true(pending)
    var packed_b = atlas.shelf_packed_texels(0)
    var resets_b = atlas.resets()
    var global_b = atlas.global_clock()
    var gen_b = atlas.page_gen(0)
    atlas.forget_outline_records()
    assert_true(Bool(atlas.map.get(kept_key)))
    assert_true(not atlas.map.get(filled_key))
    assert_true(not atlas.map.get(pending_key))
    assert_equal(
        atlas.shelf_packed_texels(0),
        packed_b - filled.value().texels() - pending.value().texels(),
    )
    assert_equal(atlas.gpu_only_count(0), 1)
    assert_equal(atlas.resets(), resets_b + 1)
    assert_equal(atlas.global_clock(), global_b + 1)
    assert_true(atlas.page_gen(0) != gen_b)

    _place_page_zero_blocker(atlas)
    var page_one_key = _key(15)
    var page_one = atlas.reserve(page_one_key, 24, 24, 0, 0, _fill(15))
    assert_true(page_one)
    assert_equal(Int(page_one.value().page), 1)
    var packed0 = atlas.shelf_packed_texels(0)
    var packed1 = atlas.shelf_packed_texels(1)
    var resets_c = atlas.resets()
    var global_c = atlas.global_clock()
    var gen0_c = atlas.page_gen(0)
    var gen1_c = atlas.page_gen(1)
    atlas.forget_outline_masks()
    assert_true(Bool(atlas.map.get(cpu_key)))
    assert_true(not atlas.map.get(kept_key))
    assert_true(not atlas.map.get(page_one_key))
    assert_equal(atlas.shelf_packed_texels(0), packed0 - kept.value().texels())
    assert_equal(atlas.shelf_packed_texels(1), packed1 - page_one.value().texels())
    assert_equal(atlas.gpu_only_count(0), 0)
    assert_equal(atlas.gpu_only_count(1), 0)
    assert_equal(atlas.resets(), resets_c + 1)
    assert_equal(atlas.global_clock(), global_c + 1)
    assert_true(atlas.page_gen(0) != gen0_c)
    assert_true(atlas.page_gen(1) != gen1_c)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
