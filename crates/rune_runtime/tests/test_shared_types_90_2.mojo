# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/batch/recycle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 90.2 shared types: recycled batch buffers and geometry patches."""

from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_runtime.a11y.batch.recycle import RecycledBatchBufs as _RecycleCheck
from rune_runtime.shared_types_90_2 import (
    BatchGeomPatch,
    LocalAffine,
    LocalRect,
    MAX_RECYCLED_BATCH_CAP,
    RecycledBatchBufs,
    ensure_runtime_tooling_hooks,
)


def _patch(id: UInt64) -> BatchGeomPatch:
    return BatchGeomPatch(
        id,
        7,
        True,
        LocalRect(1.0, 2.0, 3.0, 4.0),
        False,
        LocalAffine(1.0, 0.0, 0.0, 1.0, 0.0, 0.0),
    )


def test_new_bufs_are_empty() raises:
    var bufs = RecycledBatchBufs[Int]()
    assert_true(bufs.is_empty())


def test_push_keeps_larger_warm_buffer() raises:
    var bufs = RecycledBatchBufs[Int]()
    var nodes = List[Int]()
    nodes.reserve(64)
    bufs.push(nodes^, List[BatchGeomPatch]())
    assert_false(bufs.is_empty())
    assert_true(bufs.nodes.capacity() >= 64)
    # A smaller incoming buffer must not replace the warm one.
    var small = List[Int]()
    small.reserve(8)
    bufs.push(small^, List[BatchGeomPatch]())
    assert_true(bufs.nodes.capacity() >= 64)


def test_push_drops_oversized_spike() raises:
    var bufs = RecycledBatchBufs[Int]()
    var huge = List[Int]()
    huge.reserve(MAX_RECYCLED_BATCH_CAP + 1)
    bufs.push(huge^, List[BatchGeomPatch]())
    assert_true(bufs.nodes.capacity() <= MAX_RECYCLED_BATCH_CAP or bufs.nodes.capacity() == 0)


def test_take_nodes_zero_is_unallocated() raises:
    var bufs = RecycledBatchBufs[Int]()
    var nodes = bufs.take_nodes(0)
    assert_equal(len(nodes), 0)
    assert_equal(nodes.capacity(), 0)


def test_trim_oversized_clears_geom_patches() raises:
    var bufs = RecycledBatchBufs[Int]()
    bufs.geom_patches.append(_patch(1))
    bufs.geom_patches.append(_patch(2))
    bufs.trim_oversized()
    assert_equal(len(bufs.geom_patches), 0)


def test_ensure_runtime_tooling_hooks_is_callable() raises:
    ensure_runtime_tooling_hooks()


def test_recycle_module_reexports_types() raises:
    var bufs = _RecycleCheck[Int]()
    assert_true(bufs.is_empty())
    assert_equal(LocalRect(1.0, 2.0, 3.0, 4.0).w, 3.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
