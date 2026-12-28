# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/{bin_tests,cache,pool}.rs (shared types only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 75.1 shared types.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I crates tests/test_shared_types_75_1.mojo
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_cpu_boot.shared_types_75_1 import (
    TILE_W, TILE_H, TOP, DEFAULT_CACHE_BUDGET, I4, Show, Turn, CacheKey, CacheRef,
    Layer, InlineCutoutSpec, Bins, CacheEntry, LayerCache, Pool,
    detect_inline_cutouts, layer_counts,
)
from rune_paint.types import V4, U4
from rune_paint.instance import Instance, Kind, NO_CLIP
from rune_core.blend_mode import BlendMode


def plain_layer(begin: UInt32, end: UInt32, show: Show) -> Layer:
    return Layer(
        begin, end, show, 0, I4(0), I4(0), I4(0), False, BlendMode.Normal,
        V4(0, 0, 0, 0), False, Turn(SIMD[DType.float32, 2](0), SIMD[DType.float32, 2](0), I4(0), SIMD[DType.float32, 2](0), False),
        False, CacheKey(0, 0), False,
        CacheRef(CacheKey(0, 0), 0, 0, 0, 0), False,
    )


def test_constants() raises:
    assert_equal(TILE_W, 64)
    assert_equal(TILE_H, 32)
    assert_true(TOP == UInt32(0xFFFFFFFF))
    assert_true(DEFAULT_CACHE_BUDGET == UInt64(64 * 1024 * 1024))


def test_cache_ref_eq_ignores_slot() raises:
    var a = CacheRef(CacheKey(7, 9), 3, 16, 8, 0)
    var b = CacheRef(CacheKey(7, 9), 3, 16, 8, 5)
    assert_true(a == b)
    var c = CacheRef(CacheKey(7, 9), 4, 16, 8, 0)
    assert_true(a != c)


def test_layer_cache_default_is_empty() raises:
    var c = LayerCache.default()
    assert_equal(len(c.entries), 0)
    assert_equal(len(c.by_key), 0)
    assert_true(c.budget == DEFAULT_CACHE_BUDGET)
    c.set_budget(1024)
    assert_true(c.budget == UInt64(1024))


def test_bins_default_is_empty() raises:
    var b = Bins.default()
    assert_equal(b.cols, 0)
    assert_equal(b.rows, 0)
    assert_equal(len(b.index), 0)
    assert_equal(len(b.layers), 0)
    assert_equal(len(b.inline_cutouts), 0)


def test_layer_counts() raises:
    var layers = List[Layer]()
    layers.append(plain_layer(0, 3, Show.Render))
    layers.append(plain_layer(4, 6, Show.InlineCutout))
    layers.append(plain_layer(7, 9, Show.Hidden))
    layers.append(plain_layer(10, 12, Show.Flat))
    var counts = layer_counts(layers)
    assert_equal(counts[0], 1)
    assert_equal(counts[1], 1)


def test_pool_threads() raises:
    var p = Pool(4)
    assert_equal(p.count(), 4)


def test_detect_inline_cutout_single_leaf() raises:
    # Layer scope [0, 3) around one leaf Rect at index 1; the scope's begin is an isolated
    # layer instance with an opaque fill and a circular hole.
    var instances = List[Instance]()
    instances.append(Instance.zeroed())
    instances.append(Instance.zeroed())
    instances.append(Instance.zeroed())
    var layers = List[Layer]()
    var l = plain_layer(0, 3, Show.Render)
    l.hole = V4(10, 10, 4, 5)
    layers.append(l)
    var out = List[InlineCutoutSpec]()
    detect_inline_cutouts(instances, layers, out)
    # The scope has 3 instances, not the 2-instance single-leaf shape, so nothing is promoted.
    assert_equal(len(out), 0)
    assert_true(layers[0].show == Show.Render)


def test_pool_and_cache_entry_types() raises:
    var e = CacheEntry(CacheKey(1, 2), 1, 2, 2, List[UInt8](), True, False, 0, 0)
    assert_equal(e.bytes(), UInt64(16))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
