# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/sparse/backing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Atlas sparse backing transitions and CPU mask reads."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_raster.lib import Atlas, AtlasBacking
from rune_text_raster.atlas.sparse import SparsePage


def test_cpu_masks_migrate_to_sparse_gpu_storage_and_back() raises:
    var atlas = Atlas.new()
    var mask = List[UInt8](length=6, fill=0)
    mask[1] = 10
    mask[2] = 20
    mask[4] = 30
    mask[5] = 40
    atlas.write_cpu_fill(
        0, (UInt32(1), UInt32(1), UInt32(3), UInt32(2)), mask.copy()
    )
    assert_true(atlas.backing() == AtlasBacking.Cpu)
    var before = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    assert_true(Bool(before))
    assert_equal(before.value(), mask)
    assert_equal(atlas.page_content_rev(0), UInt64(1))

    atlas.set_backing(AtlasBacking.Gpu)
    assert_true(atlas.backing() == AtlasBacking.Gpu)
    assert_equal(len(atlas.data), 0)
    assert_true(atlas.has_sparse_masks(0))
    var sparse_mask = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    assert_true(Bool(sparse_mask))
    assert_equal(sparse_mask.value(), mask)
    assert_true(atlas.page_needs_upload(0))

    var drained = atlas.drain_sparse_uploads(0, False)
    assert_true(drained.did_full)
    assert_equal(len(drained.batches), 1)
    assert_equal(atlas.page_drained_rev(0), atlas.page_content_rev(0))
    assert_false(atlas.page_needs_upload(0))

    atlas.set_backing(AtlasBacking.Cpu)
    assert_true(atlas.backing() == AtlasBacking.Cpu)
    assert_false(atlas.has_sparse_masks(0))
    var restored = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    assert_true(Bool(restored))
    assert_equal(restored.value(), mask)


def test_new_gpu_backed_mask_uses_sparse_queue_without_flat_page() raises:
    var atlas = Atlas.new()
    atlas.set_backing(AtlasBacking.Gpu)
    var mask = List[UInt8](length=4, fill=0)
    mask[0] = 10
    mask[1] = 20
    mask[2] = 30
    mask[3] = 40
    var glyph = atlas.put(2, 2, mask.copy(), 0, 2)
    assert_true(Bool(glyph))
    assert_equal(len(atlas.data), 0)
    assert_true(atlas.has_sparse_masks(0))
    var copied = atlas.copy_mask_bytes(
        Int(glyph.value().page),
        UInt32(glyph.value().x),
        UInt32(glyph.value().y),
        UInt32(glyph.value().w),
        UInt32(glyph.value().h),
    )
    assert_true(Bool(copied))
    assert_equal(copied.value(), mask)
    var drain = atlas.drain_sparse_uploads(0, False)
    assert_false(drain.did_full)
    assert_equal(len(drain.batches), 1)


def test_sparse_full_drain_sorts_and_coalesces_adjacent_masks() raises:
    var sparse = SparsePage()
    var right = List[UInt8]()
    right.append(9)
    var left = List[UInt8]()
    left.append(7)
    sparse.push(4, 1, 1, 1, False, right)
    sparse.push(1, 1, 1, 1, False, left)

    var result = sparse.drain_uploads(True)
    assert_true(result.did_full)
    assert_true(result.non_append)
    assert_equal(len(result.batches), 1)
    assert_equal(result.batches[0].x, 0)
    assert_equal(result.batches[0].y, 0)
    assert_equal(result.batches[0].w, 6)
    assert_equal(result.batches[0].h, 3)
    var expected = List[UInt8](length=18, fill=0)
    expected[7] = 7
    expected[10] = 9
    assert_equal(result.batches[0].bytes, expected)
    assert_false(sparse.has_pending_work())


def test_bordered_overwrite_is_non_append_and_staged_once() raises:
    var sparse = SparsePage()
    var first = List[UInt8](length=4, fill=10)
    sparse.push(2, 2, 2, 2, True, first)
    var full = sparse.drain_uploads(True)
    assert_true(full.did_full)
    var updated = List[UInt8](length=4, fill=20)
    sparse.update_bordered(2, 2, 2, updated)
    assert_true(sparse.has_pending_work())
    var next = sparse.drain_uploads(False)
    assert_false(next.did_full)
    assert_true(next.non_append)
    assert_equal(len(next.batches), 1)
    assert_equal(next.batches[0].bytes[14], UInt8(20))


def test_put_rejects_short_mask_before_reserving_shelf_space() raises:
    var atlas = Atlas.new()
    var short = List[UInt8](length=5, fill=1)
    var glyph = atlas.put(3, 2, short, 0, 0)
    assert_false(Bool(glyph))
    assert_equal(atlas.shelf.x, UInt32(1))
    assert_equal(atlas.shelf.y, UInt32(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
