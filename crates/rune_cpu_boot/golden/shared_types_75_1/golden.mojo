# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/{bin,bin/cutout,cache,pool}.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for part 75.1: prints the same lines as golden_rust.rs; the two outputs must be
identical. Run by run.sh in this directory."""

from rune_cpu_boot.shared_types_75_1 import (
    TILE_W, TILE_H, TOP, DEFAULT_CACHE_BUDGET, MAX_INLINE_CUTOUT_HOLES, I4, Show, Layer, CacheKey, CacheRef,
    LayerCache, Bins, Pool, InlineCutoutSpec, CacheEntry, CacheFlags, detect_inline_cutouts, layer_counts,
)
from rune_text_types.tt_raster import FontSmoothing
from rune_paint.types import V4
from rune_paint.instance import Instance
from rune_core.blend_mode import BlendMode
from rune_cpu_boot.shared_types_75_1 import Turn


def show_name(s: Show) -> String:
    if s == Show.Hidden:
        return "Hidden"
    if s == Show.Flat:
        return "Flat"
    if s == Show.InlineCutout:
        return "InlineCutout"
    return "Render"


def plain_layer(begin: UInt32, end: UInt32, show: Show, hole: V4) -> Layer:
    return Layer(
        begin, end, show, 0, I4(0), I4(0), I4(0), False, BlendMode.Normal,
        hole, False, Turn(SIMD[DType.float32, 2](0), SIMD[DType.float32, 2](0), I4(0), SIMD[DType.float32, 2](0), False),
        False, CacheKey(0, 0), False,
        CacheRef(CacheKey(0, 0), 0, 0, 0, 0), False,
    )


def main() raises:
    print("TILE_W", TILE_W)
    print("TILE_H", TILE_H)
    print("TOP", TOP)
    print("DEFAULT_CACHE_BUDGET", DEFAULT_CACHE_BUDGET)
    print("MAX_INLINE_CUTOUT_HOLES", MAX_INLINE_CUTOUT_HOLES)

    for s in [Show.Hidden, Show.Flat, Show.InlineCutout, Show.Render]:
        print("show", show_name(s))

    var a = CacheRef(CacheKey(7, 9), 3, 16, 8, 0)
    var b = CacheRef(CacheKey(7, 9), 3, 16, 8, 5)
    var c = CacheRef(CacheKey(7, 9), 4, 16, 8, 0)
    print("cache_ref_eq_ignores_slot", Int(a == b))
    print("cache_ref_ne_generation", Int(a != c))

    var cache = LayerCache.default()
    print("layer_cache_entries", len(cache.entries))
    print("layer_cache_by_key", len(cache.by_key))
    print("layer_cache_bytes", cache.bytes)
    print("layer_cache_budget", cache.budget)
    cache.set_budget(1024)
    print("layer_cache_budget_set", cache.budget)

    var bins = Bins.default()
    print("bins_cols", bins.cols)
    print("bins_rows", bins.rows)
    print("bins_start", len(bins.start))
    print("bins_index", len(bins.index))
    print("bins_layers", len(bins.layers))
    print("bins_inline_cutouts", len(bins.inline_cutouts))
    print("bins_has_effects", Int(bins.has_effects))
    print("bins_culled", bins.culled)

    print("pool_threads", Pool(4).count())

    var layers = List[Layer]()
    layers.append(plain_layer(0, 3, Show.Render, V4(0, 0, 0, 0)))
    layers.append(plain_layer(4, 6, Show.InlineCutout, V4(0, 0, 0, 0)))
    layers.append(plain_layer(7, 9, Show.Hidden, V4(0, 0, 0, 0)))
    layers.append(plain_layer(10, 12, Show.Flat, V4(0, 0, 0, 0)))
    var counts = layer_counts(layers)
    print("layer_counts", counts[0], counts[1])

    # Promoted: one opaque scope [0, 2) around the leaf Rect at index 1, with one circular hole.
    var begin = Instance.zeroed()
    begin.fill[3] = 1.0
    var instances = List[Instance]()
    instances.append(begin)
    instances.append(Instance.zeroed())
    var promoted = List[Layer]()
    promoted.append(plain_layer(0, 2, Show.Render, V4(10, 10, 4, 5)))
    var out = List[InlineCutoutSpec]()
    detect_inline_cutouts(instances, promoted, out)
    var spec = out[0]
    var slot = -1
    if promoted[0].show == Show.InlineCutout:
        slot = Int(promoted[0].slot)
    print("detect_promoted", show_name(promoted[0].show), slot, len(out), spec.leaf, Int(spec.hole_count))
    var holes = String()
    for i in range(16):
        if i > 0:
            holes += " "
        holes += String(Int(spec.holes[i]))
    print("detect_holes", holes)

    # Not promoted: three instances under one scope, so no single leaf.
    var three = List[Instance]()
    three.append(Instance.zeroed())
    three.append(Instance.zeroed())
    three.append(Instance.zeroed())
    var none = List[Layer]()
    none.append(plain_layer(0, 3, Show.Render, V4(10, 10, 4, 5)))
    var out2 = List[InlineCutoutSpec]()
    detect_inline_cutouts(three, none, out2)
    print("detect_none", len(out2), show_name(none[0].show))
    var t = Turn(
        SIMD[DType.float32, 2](0, 1), SIMD[DType.float32, 2](5, 6), I4(0, 0, 64, 32),
        SIMD[DType.float32, 2](2.5, -2.0), True,
    )
    print("turn_cs", Int(t.cs[0]), Int(t.cs[1]))
    print("turn_pivot", Int(t.pivot[0]), Int(t.pivot[1]))
    print("turn_target", Int(t.target[0]), Int(t.target[1]), Int(t.target[2]), Int(t.target[3]))
    print("turn_offset", Int(t.offset[0]), Int(t.offset[1]))
    print("turn_unrotated", Int(t.unrotated))

    var e = CacheEntry(
        CacheKey(7, 9), 3, 16, 8, List[UInt8](), True, False, 0, False, 0,
        CacheFlags(False, False, FontSmoothing.Off, SIMD[DType.uint32, 2](0, 0), False, 0), 5,
    )
    print("entry_key", e.key.node_id, e.key.signature)
    print("entry_generation", e.generation)
    print("entry_size", e.width, e.height)
    print("entry_opaque", Int(e.opaque))
    print("entry_has_glyphs", Int(e.has_glyphs))
    print("entry_last_used", e.last_used)
    print("entry_bytes", e.bytes())
