# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/bin.rs (Bins, Layer, Show, Turn, TILE_W, TILE_H, TOP), crates/rune-cpu-boot/src/bin/cutout.rs (InlineCutoutSpec, detect_inline_cutouts, layer_counts), crates/rune-cpu-boot/src/cache.rs (CacheKey, CacheRef, CacheEntry, LayerCache), crates/rune-cpu-boot/src/pool.rs (Pool)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types of the rune-cpu-boot import cycle (bin, bin/cutout, cache, pool).

Part 75.1. Items here need nothing from later parts. Fields whose types belong to later parts
(Bins.blurs, Bins.barriers, Bins.effect_members, Bins.scope; CacheEntry.flags) are not ported
yet and are named in the part's State.

Pool: upstream runs jobs on threads; Mojo 1.3 has no threads, so Pool keeps only the thread count.
"""
from std.collections import Dict
from std.hash import Hasher
from rune_paint.types import V4, U4
from rune_paint.instance import Instance, Kind, NO_CLIP
from rune_core.blend_mode import BlendMode

comptime I4 = SIMD[DType.int32, 4]
comptime TILE_W: Int = 64
comptime TILE_H: Int = 32
comptime TOP: UInt32 = 0xFFFFFFFF
comptime DEFAULT_CACHE_BUDGET: UInt64 = 64 * 1024 * 1024
comptime MAX_INLINE_CUTOUT_HOLES: Int = 4


enum Show(Copyable, ImplicitlyCopyable, Equatable):
    """How a layer scope draws, as `Renderer::prepare_layers` decides (Show::InlineCutout keeps its slot in `Layer.slot`)."""
    case Hidden
    case Flat
    case InlineCutout
    case Render


@fieldwise_init
struct Turn(Copyable, ImplicitlyCopyable):
    """A layer turned a multiple of 90 degrees (`Instance::turned`)."""
    var cs: SIMD[DType.float32, 2]
    var pivot: SIMD[DType.float32, 2]
    var target: I4
    var offset: SIMD[DType.float32, 2]
    var unrotated: Bool


@fieldwise_init
struct CacheKey(Copyable, ImplicitlyCopyable, Equatable, Hashable):
    """`(node_id, signature)` identifying a cached `El::cache()` layer raster."""
    var node_id: UInt64
    var signature: UInt64

    def __hash__[H: Hasher](self, mut hasher: H):
        self.node_id.__hash__(hasher)
        self.signature.__hash__(hasher)


@fieldwise_init
struct CacheRef(Copyable, ImplicitlyCopyable):
    """Reference to a cached layer entry guaranteed resident for the current frame.

    Equality ignores `slot`, as upstream's `PartialEq` does.
    """
    var key: CacheKey
    var generation: UInt64
    var width: UInt32
    var height: UInt32
    var slot: UInt32

    def __eq__(self, other: CacheRef) -> Bool:
        return (
            self.key == other.key
            and self.generation == other.generation
            and self.width == other.width
            and self.height == other.height
        )

    def __ne__(self, other: CacheRef) -> Bool:
        return not (self == other)


@fieldwise_init
struct Layer(Copyable, ImplicitlyCopyable):
    var begin: UInt32
    var end: UInt32
    var show: Show
    var slot: UInt32
    var bounds: I4
    var vis: I4
    var edges: I4
    var additive: Bool
    var blend_mode: BlendMode
    var hole: V4
    var has_turn: Bool
    var turn: Turn
    var has_cache: Bool
    var cache: CacheKey
    var has_cache_ref: Bool
    var cache_ref: CacheRef
    var cpu_effect: Bool


@fieldwise_init
struct InlineCutoutSpec(Copyable, ImplicitlyCopyable):
    """One resolved inline leaf cutout spec. `holes` lanes: hole i is lanes 4i..4i+3 as [cx, cy, r_in, r_out]."""
    var leaf: UInt32
    var hole_count: UInt8
    var holes: SIMD[DType.float32, 16]


@fieldwise_init
struct Bins(Copyable, Movable):
    """Instances by tile: tile t's are `index[start[t]..start[t + 1]]`."""
    var cols: UInt32
    var rows: UInt32
    var start: List[UInt32]
    var index: List[UInt32]
    var bounds: List[I4]
    var covered: List[Bool]
    var within: List[UInt32]
    var has_effects: Bool
    var quiet: List[Bool]
    var culled: Int
    var layers: List[Layer]
    var inline_cutouts: List[InlineCutoutSpec]

    @staticmethod
    def default() -> Bins:
        return Bins(
            0, 0, List[UInt32](), List[UInt32](), List[I4](), List[Bool](),
            List[UInt32](), False, List[Bool](), 0, List[Layer](), List[InlineCutoutSpec](),
        )


@fieldwise_init
struct CacheEntry(Copyable, Movable):
    """One retained premultiplied sRGB Bgra8 bitmap for an `El::cache()` subtree (flags not ported yet)."""
    var key: CacheKey
    var generation: UInt64
    var width: UInt32
    var height: UInt32
    var px: List[UInt8]
    var opaque: Bool
    var has_glyphs: Bool
    var atlas_resets: UInt64
    var last_used: UInt64

    def bytes(self) -> UInt64:
        return UInt64(self.width) * UInt64(self.height) * 4


@fieldwise_init
struct LayerCache(Copyable, Movable):
    """LRU-bounded offscreen raster cache. Starts empty: no allocation for non-cached scenes."""
    var entries: List[CacheEntry]
    var by_key: Dict[CacheKey, UInt32]
    var bytes: UInt64
    var budget: UInt64
    var frame_stamp: UInt64
    var next_gen: UInt64
    var hits: UInt64
    var misses: UInt64
    var rasterized_primitives: UInt64
    var evictions: UInt64

    @staticmethod
    def default() -> LayerCache:
        return LayerCache(
            List[CacheEntry](), Dict[CacheKey, UInt32](), 0, DEFAULT_CACHE_BUDGET,
            0, 0, 0, 0, 0, 0,
        )

    def set_budget(mut self, bytes: UInt64):
        self.budget = bytes


@fieldwise_init
struct Pool(Copyable, ImplicitlyCopyable):
    """Painting pool. Single-threaded in Mojo: `threads` is kept for reporting only."""
    var threads: Int

    def count(self) -> Int:
        return self.threads


def is_render(s: Show) -> Bool:
    return s == Show.Render


def layer_is_plain_cutout(l: Layer, begin: Instance) -> Bool:
    """Port of `layer_is_plain_cutout` in bin/cutout.rs."""
    if not is_render(l.show):
        return False
    if not (l.hole[3] > 0.0):
        return False
    for i in range(4):
        if not (l.hole[i] == l.hole[i]) or l.hole[i] - l.hole[i] != 0.0:
            return False
    if l.has_cache or l.has_cache_ref or l.additive or l.has_turn:
        return False
    if l.blend_mode != BlendMode.Normal:
        return False
    if begin.layer_isolated():
        return False
    var a = begin.fill[3]
    if a < 0.0:
        a = 0.0
    if a > 1.0:
        a = 1.0
    if a != 1.0:
        return False
    if begin.layer_fade_stops():
        return False
    return True


def detect_inline_cutouts(
    instances: List[Instance], mut layers: List[Layer], mut out: List[InlineCutoutSpec]
):
    """Port of `detect_inline_cutouts` (bin/cutout.rs): promotes eligible single-leaf circular
    cutout scopes from Show::Render to Show::InlineCutout, hiding the absorbed inner cutouts."""
    out.clear()
    var len_layers = len(layers)
    var open_end = List[UInt32]()
    var open_add = List[Bool]()
    for index in range(len_layers):
        var begin_idx = layers[index].begin
        while len(open_end) > 0 and open_end[len(open_end) - 1] < begin_idx:
            _ = open_end.pop()
            _ = open_add.pop()
        var parent_additive = len(open_add) > 0 and open_add[len(open_add) - 1]
        var l = layers[index]
        open_end.append(l.end)
        open_add.append(l.additive)
        if parent_additive:
            continue
        if Int(l.begin) >= len(instances):
            continue
        var begin_inst = instances[Int(l.begin)]
        if not layer_is_plain_cutout(l, begin_inst) or l.end <= l.begin + 1:
            continue
        var holes = SIMD[DType.float32, 16](0)
        var hole_count = 0
        var cur = index
        var matched_leaf = False
        var leaf: UInt32 = 0
        while True:
            var h = layers[cur].hole
            for k in range(4):
                holes[4 * hole_count + k] = h[k]
            hole_count += 1
            var cur_begin = layers[cur].begin
            var cur_end = layers[cur].end
            if cur_end == cur_begin + 2:
                var leaf_idx = cur_begin + 1
                if Int(leaf_idx) < len(instances):
                    var k = instances[Int(leaf_idx)].kind()
                    if k and (k.value() == Kind.Rect or k.value() == Kind.Image):
                        matched_leaf = True
                        leaf = leaf_idx
                break
            if hole_count >= MAX_INLINE_CUTOUT_HOLES:
                break
            var nxt = cur + 1
            if nxt >= len_layers:
                break
            var nl = layers[nxt]
            if Int(nl.begin) >= len(instances):
                break
            var next_inst = instances[Int(nl.begin)]
            if (
                nl.begin == cur_begin + 1
                and nl.end == cur_end - 1
                and next_inst.clip == NO_CLIP
                and next_inst.fade == U4(0)
                and layer_is_plain_cutout(nl, next_inst)
            ):
                cur = nxt
                continue
            break
        if matched_leaf:
            var slot = UInt32(len(out))
            out.append(InlineCutoutSpec(leaf, UInt8(hole_count), holes))
            layers[index].show = Show.InlineCutout
            layers[index].slot = slot
            for c in range(index + 1, cur + 1):
                layers[c].show = Show.Hidden


def layer_counts(layers: List[Layer]) -> Tuple[Int, Int]:
    """Counts `(isolated_render_layers, inline_cutout_layers)`."""
    var isolated = 0
    var inline_cutouts = 0
    for l in layers:
        if l.show == Show.Render:
            isolated += 1
        elif l.show == Show.InlineCutout:
            inline_cutouts += 1
    return (isolated, inline_cutouts)
