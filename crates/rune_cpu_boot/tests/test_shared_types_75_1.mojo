# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/{bin_tests,cache,pool}.rs (shared types only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 75.1 shared types.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I crates tests/test_shared_types_75_1.mojo
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_cpu_boot.shared_types_75_1 import (
    TILE_W, TILE_H, TOP, DEFAULT_CACHE_BUDGET, I4, Show, Turn, CacheKey, CacheRef,
    Layer, InlineCutoutSpec, Bins, CacheEntry, CacheFlags, LayerCache, Pool,
    BarrierKind, Barrier, EffectMember, ScopeMark, ScopeMarks, BlurEntry,
    detect_inline_cutouts, layer_counts,
)
from rune_text_types.tt_raster import FontSmoothing
from rune_paint.backdrop_math import Plan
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
    assert_equal(len(b.blurs), 0)
    assert_equal(len(b.barriers), 0)
    assert_equal(len(b.effect_members), 0)
    assert_equal(len(b.scope.marks), 0)
    assert_false(b.has_effects)


def test_scope_marks_get() raises:
    var m = ScopeMarks(List[ScopeMark]())
    m.marks.append(ScopeMark(2, 10))
    m.marks.append(ScopeMark(5, 11))
    m.marks.append(ScopeMark(9, 12))
    assert_equal(m.get(5).value(), UInt32(11))
    assert_equal(m.get(9).value(), UInt32(12))
    assert_false(Bool(m.get(3)))
    assert_false(Bool(ScopeMarks.default().get(0)))


def test_barrier_and_effect_member_fields() raises:
    var b = Barrier(BarrierKind.Effect, 7, 0, 2)
    assert_true(b.kind == BarrierKind.Effect)
    assert_equal(b.at, UInt32(7))
    assert_equal(b.end, 2)
    var e = EffectMember(3, SIMD[DType.uint32, 4](1, 2, 3, 4), True, SIMD[DType.uint32, 4](0, 0, 8, 8))
    assert_true(e.needs_backdrop)
    assert_equal(e.local_idx, UInt32(3))
    var bl = BlurEntry(4, Plan(1, 0.5, V4(0, 0, 8, 8), SIMD[DType.float32, 2](0, 0), SIMD[DType.uint32, 2](4, 4)))
    assert_equal(bl.at, UInt32(4))
    assert_equal(bl.plan.levels, 1)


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
    var e = CacheEntry(
        CacheKey(1, 2), 1, 2, 2, List[UInt8](), True, False, 0, False, 0,
        CacheFlags(False, False, FontSmoothing.Off, SIMD[DType.uint32, 2](0, 0), False, 0), 0,
    )
    assert_equal(e.bytes(), UInt64(16))
    assert_false(e.has_image_hash)


def test_cache_flags_eq() raises:
    var a = CacheFlags(True, True, FontSmoothing.On, SIMD[DType.uint32, 2](1, 2), False, 7)
    var b = CacheFlags(True, True, FontSmoothing.On, SIMD[DType.uint32, 2](1, 2), False, 7)
    assert_true(a == b)
    var c = CacheFlags(True, True, FontSmoothing.On, SIMD[DType.uint32, 2](1, 2), True, 7)
    assert_true(a != c)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
