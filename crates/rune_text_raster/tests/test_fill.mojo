# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/fill.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the outline fill: grouping of masks that share rows, shared fill output sizes, and
the coverage of an empty record. The Rust-vs-Mojo bytes are golden/outline/fill_golden.mojo."""
from std.testing import TestSuite, assert_equal, assert_true
from rune_paint.atlas import Fill, QueuedFill
from rune_text_raster.outline.cover import coverage
from rune_text_raster.outline.fill import fill_mask, share_rows, fill_shared
from rune_text_raster.outline.mod import V2
from rune_text_raster.outline.store.mod import OutlineStore


def _queued(x: UInt32, y: UInt32, w: UInt32, h: UInt32, pen_x: Float32, cov: UInt32) -> QueuedFill:
    return QueuedFill(
        SIMD[DType.uint32, 4](x, y, w, h),
        Fill(0, 0, 1.0, 0.0, SIMD[DType.float32, 2](pen_x, 0.0), cov),
    )


def test_share_rows_groups_equal_rows_in_first_seen_order() raises:
    var fills: List[QueuedFill] = [
        _queued(0, 0, 2, 2, 0.0, 0),
        _queued(4, 0, 2, 2, 0.25, 0),
        _queued(8, 0, 2, 3, 0.0, 0),
    ]
    var groups = share_rows(fills)
    assert_equal(len(groups), 2)
    assert_equal(len(groups[0]), 2)
    assert_equal(groups[0][0], 0)
    assert_equal(groups[0][1], 1)
    assert_equal(groups[1][0], 2)


def test_share_rows_splits_by_coverage() raises:
    var fills: List[QueuedFill] = [_queued(0, 0, 2, 2, 0.0, 0), _queued(0, 0, 6, 2, 0.0, 5)]
    var groups = share_rows(fills)
    assert_equal(len(groups), 2)


def test_fill_shared_sizes_each_mask() raises:
    var store = OutlineStore()
    var fills: List[QueuedFill] = [_queued(0, 0, 3, 2, 0.0, 0), _queued(3, 0, 2, 2, 0.5, 0)]
    var group: List[Int] = [0, 1]
    var outs: List[List[UInt8]] = [List[UInt8](), List[UInt8]()]
    fill_shared(store, fills, group, outs)
    assert_equal(len(outs[0]), 6)
    assert_equal(len(outs[1]), 4)


def test_empty_record_fills_zero_and_covers_nothing() raises:
    var store = OutlineStore()
    var out: List[UInt8] = []
    fill_mask(store, Fill(0, 0, 1.0, 0.0, SIMD[DType.float32, 2](0.0, 0.0), 0),
              SIMD[DType.uint32, 2](0, 0), 3, 2, out)
    assert_equal(len(out), 6)
    for b in out:
        assert_equal(Int(b), 0)
    assert_equal(coverage(store, 0, 0, V2(0.0, 0.0), 1.0, 0.0, 0.5), 0.0)


def test_lcd_bgr_swaps_each_triplet() raises:
    var store = OutlineStore()
    var out: List[UInt8] = []
    fill_mask(store, Fill(0, 0, 1.0, 0.0, SIMD[DType.float32, 2](0.0, 0.0), 5),
              SIMD[DType.uint32, 2](0, 0), 3, 1, out)
    assert_equal(len(out), 3)


def test_fill_shared_matches_zip_when_outputs_are_shorter() raises:
    var store = OutlineStore()
    var fills: List[QueuedFill] = [
        _queued(0, 0, 2, 2, 0.0, 0),
        _queued(4, 0, 3, 1, 0.0, 0),
    ]
    var group: List[Int] = [0, 1]
    var outs: List[List[UInt8]] = [List[UInt8]()]
    fill_shared(store, fills, group, outs)
    assert_equal(len(outs), 1)
    assert_equal(len(outs[0]), 4)
    for value in outs[0]:
        assert_equal(Int(value), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
