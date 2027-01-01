# Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-text-raster/src/atlas/fill_index_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_paint.atlas import COVERAGE_LCD_BGR, Fill
from rune_text_raster.atlas.mod import Atlas, AtlasBacking, MAX_OVERFLOW_PAGES
from rune_text_raster.atlas.fill.mod import (
    CpuFlushScratchPool,
    Residency,
)
from rune_text_raster.outline.store.mod import OutlineStore
from rune_text_raster.shared.glyph_key import GlyphKey


def _key(id: UInt32) -> GlyphKey:
    return GlyphKey.new(19, 0, id, 16, 0, 0, 0, 0, 0, 0, False)


def _fill(record: UInt32, coverage: UInt32 = 0) -> Fill:
    return Fill(record, 0, 1.0, 0.0, SIMD[DType.float32, 2](0.0, 0.0), coverage)


struct _Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def below(mut self, bound: Int) -> Int:
        self.state = self.state ^ (self.state >> 12)
        self.state = self.state ^ (self.state << 25)
        self.state = self.state ^ (self.state >> 27)
        return Int(self.state % UInt64(bound))


def _assert_index_matches_map(atlas: Atlas) raises:
    var gpu_only = List[UInt32](length=MAX_OVERFLOW_PAGES, fill=0)
    var gpu_masks = List[UInt32](length=MAX_OVERFLOW_PAGES, fill=0)
    var pending: UInt32 = 0
    var total_gpu: Int = 0
    for item in atlas.map.items():
        var state = item.value
        match state:
            case Residency.Pending(g, _):
                var page = Int(g.page)
                if page < MAX_OVERFLOW_PAGES:
                    gpu_only[page] += 1
                    pending += 1
                    total_gpu += 1
            case Residency.Filled(g, _):
                var page = Int(g.page)
                if page < MAX_OVERFLOW_PAGES:
                    gpu_only[page] += 1
                    total_gpu += 1
            case Residency.GpuMask(g):
                var page = Int(g.page)
                if page < MAX_OVERFLOW_PAGES:
                    gpu_only[page] += 1
                    gpu_masks[page] += 1
                    total_gpu += 1
            case _:
                pass

    assert_true(len(atlas.gpu_keys) <= atlas.page_count())
    assert_equal(len(atlas.gpu_key_index), total_gpu)
    assert_equal(atlas.pending_fill_total, pending)
    var any_gpu = False
    var any_masks = False
    for page in range(MAX_OVERFLOW_PAGES):
        any_gpu = any_gpu or gpu_only[page] > 0
        any_masks = any_masks or gpu_masks[page] > 0
        assert_equal(atlas.gpu_only_count(page), gpu_only[page])
        assert_equal(atlas.gpu_mask_counts[page], gpu_masks[page])
        assert_equal(atlas.has_gpu_masks_on_page(page), gpu_masks[page] > 0)
        var key_count = 0
        if page < len(atlas.gpu_keys):
            key_count = len(atlas.gpu_keys[page])
        assert_equal(key_count, Int(gpu_only[page]))
        if page < len(atlas.gpu_keys):
            for i in range(key_count):
                var key = atlas.gpu_keys[page][i]
                var entry = atlas.map.get(key)
                assert_true(entry)
                var mask = entry.value().mask()
                assert_true(mask)
                assert_equal(Int(mask.value().page), page)
                var indexed = atlas.gpu_key_index.get(key)
                assert_true(indexed)
                assert_equal(Int(indexed.value()), i)
                for prior in range(i):
                    assert_true(atlas.gpu_keys[page][prior] != key)
    assert_equal(atlas.outline_fills, any_gpu)
    assert_equal(atlas.has_gpu_masks(), any_masks)


def _backed_outlines() -> OutlineStore:
    var texels = List[SIMD[DType.uint32, 4]]()
    for _ in range(4):
        texels.append(SIMD[DType.uint32, 4](0, 0, 0, 0))
    return OutlineStore.from_texels(texels^)


def test_randomized_residency_index_matches_full_map_reference() raises:
    var seeds: List[UInt64] = [
        1,
        0x9E37_79B9_7F4A_7C15,
        0xD1B5_4A32_D192_ED03,
        42,
    ]
    var pixels = List[UInt8](length=12 * 12, fill=7)
    for seed in seeds:
        var rng = _Rng(seed)
        var atlas = Atlas.new()
        atlas.set_backing(AtlasBacking.Gpu)
        atlas.outlines = _backed_outlines()
        for _step in range(240):
            var op = rng.below(16)
            var key = _key(UInt32(rng.below(20)))
            match op:
                case 0 | 1 | 2 | 3:
                    var bgr = rng.below(5) == 0
                    var w: UInt32 = 12
                    var h: UInt32 = 12
                    if not bgr and rng.below(6) == 0:
                        w = 1800
                        h = 1200
                    var record = UInt32(1 if rng.below(4) != 0 else 99)
                    var coverage = COVERAGE_LCD_BGR if bgr else UInt32(0)
                    _ = atlas.reserve(key, w, h, 0, 0, _fill(record, coverage))
                case 4:
                    if rng.below(3) == 0:
                        atlas.set_residency(key, Residency.Blank())
                    else:
                        var placed = atlas.put(12, 12, pixels, 0, 0)
                        if placed:
                            atlas.set_residency(key, Residency.Uploaded(placed.value()))
                case 5:
                    _ = atlas.take_fills()
                case 6:
                    _ = atlas.take_cpu_fills()
                case 7:
                    _ = atlas.flush_cpu_only_fills()
                case 8 | 9:
                    var page = rng.below(min(MAX_OVERFLOW_PAGES, 4) + 1)
                    var y0: UInt32 = 0
                    var y1: UInt32 = 2048
                    if rng.below(3) == 1:
                        y0 = UInt32(rng.below(2048))
                        y1 = min(y0 + UInt32(16), UInt32(2048))
                    elif rng.below(3) == 2:
                        y0 = 2044
                        y1 = 2048
                    atlas.rows_uploaded(page, y0, y1)
                case 10:
                    _ = atlas.promote_settled_outlines()
                case 11:
                    atlas.refill_gpu_masks()
                case 12:
                    atlas.evict_page(rng.below(min(MAX_OVERFLOW_PAGES, 4) + 1))
                case 13:
                    atlas.forget_outline_records()
                case 14:
                    atlas.forget_outline_masks()
                case _:
                    var final_op = rng.below(4)
                    if final_op == 0:
                        atlas.release_masks_keeping_backing()
                    elif final_op == 1:
                        atlas.begin_frame(0)
                    elif final_op == 2:
                        _ = atlas.reclaim_idle_pages()
                    else:
                        atlas.trim_unused()
                        atlas.outlines = _backed_outlines()
            _assert_index_matches_map(atlas)


def test_duplicates_cross_page_overwrites_and_flush_all_keep_index_exact() raises:
    var atlas = Atlas.new()
    atlas.set_backing(AtlasBacking.Gpu)
    atlas.outlines = _backed_outlines()
    var anchor = _key(1)
    var ca = _key(2)
    var cb = _key(5)
    assert_true(atlas.reserve(anchor, 12, 12, 0, 0, _fill(1)))
    assert_equal(len(atlas.take_fills()), 1)
    for _ in range(20):
        assert_true(atlas.reserve(ca, 12, 12, 0, 0, _fill(1)))
        assert_true(atlas.reserve(ca, 12, 12, 0, 0, _fill(1)))
        assert_true(atlas.reserve(cb, 12, 12, 0, 0, _fill(1)))
        assert_equal(atlas.pending_fill_total, 2)
        assert_true(atlas.flush_all_fills_on_cpu())
    assert_equal(len(atlas.gpu_keys[0]), 1)
    assert_true(atlas.gpu_keys[0][0] == anchor)
    assert_true(atlas.reserve(ca, 12, 12, 0, 0, _fill(1)))
    assert_true(atlas.reserve(cb, 12, 12, 0, 0, _fill(1)))
    assert_equal(len(atlas.take_fills()), 1)
    assert_true(atlas.promote_settled_outlines())
    assert_equal(atlas.gpu_mask_counts[0], 3)
    atlas.rows_uploaded(0, 0, 2048)
    _assert_index_matches_map(atlas)
    assert_true(not atlas.has_gpu_masks())

    atlas.evict_page(0)
    var k = _key(3)
    assert_true(atlas.reserve(k, 12, 12, 0, 0, _fill(1)))
    var blocker = atlas.reserve(_key(4), 2040, 2025, 0, 0, _fill(1))
    assert_true(blocker)
    assert_equal(Int(blocker.value().page), 0)
    var cross_page = atlas.reserve(k, 12, 12, 0, 0, _fill(1))
    assert_true(cross_page)
    assert_equal(Int(cross_page.value().page), 1)
    _assert_index_matches_map(atlas)
    atlas.fills.clear()
    assert_true(not atlas.promote_settled_outlines())
    atlas.evict_page(0)
    atlas.forget_outline_records()
    atlas.trim_unused()
    _assert_index_matches_map(atlas)

    atlas.evict_page(0)
    var ka = _key(10)
    var kb = _key(11)
    assert_true(atlas.reserve(ka, 12, 12, 0, 0, _fill(1)))
    assert_true(atlas.reserve(kb, 12, 12, 0, 0, _fill(1)))
    assert_true(atlas.reserve(ka, 12, 12, 0, 0, _fill(1)))
    assert_equal(len(atlas.gpu_keys[0]), 2)
    assert_true(atlas.gpu_keys[0][0] == ka)
    assert_true(atlas.gpu_keys[0][1] == kb)
    var ga = atlas.map.get(ka).value().mask().value()
    atlas.set_residency(ka, Residency.Uploaded(ga))
    assert_equal(len(atlas.gpu_keys[0]), 1)
    assert_true(atlas.gpu_keys[0][0] == kb)
    assert_true(not atlas.gpu_key_index.get(ka))
    _assert_index_matches_map(atlas)


def test_cpu_flush_scratch_rest_trim_epoch_and_reentrancy() raises:
    var pool = CpuFlushScratchPool()
    assert_equal(pool.retained_units(), 0)
    var a = pool.take()
    a.scratch.reserve_pages(4096)
    var a_units = a.scratch.retained_units()
    pool.rest()
    var b = pool.take()
    b.scratch.reserve_pages(64)
    var b_units = b.scratch.retained_units()
    assert_true(a_units > b_units and b_units > 0)
    pool.release(a)
    assert_equal(pool.retained_units(), 0)
    pool.release(b)
    assert_equal(pool.retained_units(), b_units)

    var c = pool.take()
    c.scratch.reserve_pages(8192)
    pool.rest()
    var d = pool.take()
    d.scratch.reserve_pages(64)
    var d_units = d.scratch.retained_units()
    pool.release(d)
    pool.release(c)
    assert_equal(pool.retained_units(), d_units)

    var e = pool.take()
    e.scratch.reserve_pages(4096)
    pool.trim()
    pool.release(e)
    assert_equal(pool.retained_units(), 0)

    var f = pool.take()
    f.scratch.reserve_pages(4096)
    f.scratch.reserve_queued(4096)
    f.scratch.reserve_evicted(4096)
    pool.release(f)
    assert_true(pool.retained_units() > 0)
    pool.trim()
    assert_equal(pool.retained_units(), 0)

    var g = pool.take()
    g.scratch.reserve_pages(256)
    var g_units = g.scratch.retained_units()
    var h = pool.take()
    h.scratch.reserve_pages(256)
    var h_units = h.scratch.retained_units()
    pool.release(h)
    pool.release(g)
    assert_equal(pool.retained_units(), h_units)
    pool.trim()
    assert_equal(pool.retained_units(), 0)
    assert_true(g_units > 0)


def test_cpu_flush_scratch_discards_on_failed_exit() raises:
    var pool = CpuFlushScratchPool()
    var warm = pool.take()
    warm.scratch.reserve_pages(256)
    pool.release(warm)
    assert_equal(pool.retained_units(), 256)

    # Mojo 1.3 has no catch_unwind; an explicit failed-exit discard checks the same pool rule.
    var failed = pool.take()
    failed.scratch.reserve_pages(4096)
    pool.discard(failed)
    assert_equal(pool.retained_units(), 0)
    var after = pool.take()
    after.scratch.reserve_pages(128)
    var after_units = after.scratch.retained_units()
    pool.release(after)
    assert_equal(pool.retained_units(), after_units)
    pool.trim()
    assert_equal(pool.retained_units(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
