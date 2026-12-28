# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/backdrop_math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Backdrop-blur pyramid geometry, Jimenez 13-tap downsample, colour-matrix filter descriptor and
bounded `El::effect_backdrop` coalescing helpers.

Deviations from upstream:
- `SmallBuf`/`SmallVec` are `List`s (same order and contents).
- The `layer_at` closure is a dense `List[LayerStep]` indexed by instance index (`kind == 4`
  stands for Rust `None`); instances past the end of the table are also `None`.
- `summarize_gap`, `scan_gap_range` and the walk collect the writes first and then decide. This is
  equivalent: Rust stops at the first barrier and returns true on the first overlap, and both
  answers are the same boolean when the whole list is examined.
- `EffectBackdropState::heap_bytes` (allocator capacity) is not ported.
- `level_scissor` and `plan_region` wrap u32 arithmetic like the release build of the Rust crate.
"""
from std.math import ceil, floor, isfinite
from std.memory import bitcast
from rune_core.color_matrix import ColorMatrix
from rune_paint.bounds import damage_quad_bounds
from rune_paint.instance import Instance, Kind
from rune_paint.types import V4
from rune_paint.spatial import SPATIAL_PARAMS_TAG
import rune_paint.shader_consts as sc

comptime MAX_BACKDROP_BLURS: Int = 4
comptime MIPS: Int = 7
comptime SLOT: UInt64 = 256
comptime SLOTS: Int = MIPS + 1
comptime STEP: UInt32 = 1 << 6
comptime BACKDROP_FILTER_PARAM: Float32 = 1.0
comptime MAX_EFFECT_BACKDROP_BATCH: Int = 32
comptime EFFECT_GAP_INLINE_CAP: Int = 8
comptime EFFECT_GAP_BUCKETS: Int = 8
comptime U32_MAX: UInt32 = 0xFFFFFFFF


def sigmas() -> SIMD[DType.float32, 8]:
    """`SIGMAS`: lanes 0..6 hold the seven pyramid sigmas."""
    return SIMD[DType.float32, 8](1.58, 4.53, 9.62, 19.51, 39.15, 78.36, 156.2, 0.0)


@always_inline
def _clampf(v: Float32, lo: Float32, hi: Float32) -> Float32:
    """Rust `clamp` for non-NaN bounds (NaN passes through)."""
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


@always_inline
def _canon(v: Float32) -> Float32:
    if v == 0.0:
        return 0.0
    return v


@always_inline
def _sat_u32(v: Float32) -> UInt32:
    """Rust `f32 as u32`: saturating, NaN to 0."""
    if not (v > 0.0):
        return 0
    if v >= 4294967295.0:
        return U32_MAX
    return UInt32(Int(v))


@always_inline
def _wrap_add2(v: UInt32) -> UInt32:
    """`v + 2` with release-build wrapping."""
    return UInt32((UInt64(v) + 2) & 0xFFFFFFFF)


def jimenez_down13(taps: List[V4]) -> V4:
    """Jimenez 13-tap downsample: taps `[a .. m]` in the order of the Rust doc comment."""
    var a = taps[0]
    var b = taps[1]
    var c = taps[2]
    var d = taps[3]
    var e = taps[4]
    var f = taps[5]
    var g = taps[6]
    var h = taps[7]
    var i = taps[8]
    var j = taps[9]
    var k = taps[10]
    var l = taps[11]
    var m = taps[12]
    var inner = sc.BACKDROP_DOWN_INNER_WEIGHT
    var outer = sc.BACKDROP_DOWN_OUTER_WEIGHT
    var out = V4(0)
    for ch in range(4):
        out[ch] = (
            (d[ch] + e[ch] + i[ch] + j[ch]) * inner
            + (a[ch] + b[ch] + g[ch] + f[ch]) * outer
            + (b[ch] + c[ch] + h[ch] + g[ch]) * outer
            + (f[ch] + g[ch] + l[ch] + k[ch]) * outer
            + (g[ch] + h[ch] + m[ch] + l[ch]) * outer
        )
    return out


def _cm_hash_words(matrix: ColorMatrix) -> List[UInt64]:
    """The 20 canonical hash words of `ColorMatrix::hash` (`[u32; 20]` as a length-prefixed slice
    whose bytes go through `Fx::write` in 8-byte chunks, then the byte count)."""
    var m = matrix.to_array()
    var bits = List[UInt32]()
    for k in range(20):
        var v = m[k]
        if v == 0.0:
            bits.append(0)
        elif v != v:
            bits.append(UInt32(0x7FC00000))
        else:
            bits.append(bitcast[DType.uint32](v))
    var words = List[UInt64]()
    words.append(20)  # write_length_prefix -> write_usize(20)
    for c in range(10):
        words.append(UInt64(bits[2 * c]) | (UInt64(bits[2 * c + 1]) << 32))
    words.append(80)  # Fx::write appends the byte count
    return words^


def _fx_add(state: UInt64, word: UInt64) -> UInt64:
    var rot = (state << 5) | (state >> 59)
    return (rot ^ word) * 0x517CC1B727220A95


struct BackdropFilterDraw(Copyable, Movable):
    """Per-record 5x4 sRGB colour-matrix filter for a non-identity `Kind::BackdropBlur`."""

    var instance: UInt32
    var matrix: ColorMatrix
    var state_hash: UInt64

    def __init__(out self, instance: UInt32, matrix: ColorMatrix):
        self.instance = instance
        self.matrix = matrix.canonicalize()
        var st: UInt64 = 0
        for w in _cm_hash_words(self.matrix):
            st = _fx_add(st, w)
        self.state_hash = st


struct BackdropCompositeUniform(Copyable, ImplicitlyCopyable):
    """std140 uniform: pyramid placement plus the colour matrix as six `vec4` rows (96 bytes)."""

    var place: V4
    var r_row: V4
    var g_row: V4
    var b_row: V4
    var a_row: V4
    var bias: V4

    def __init__(
        out self, place: V4, r_row: V4, g_row: V4, b_row: V4, a_row: V4, bias: V4
    ):
        self.place = place
        self.r_row = r_row
        self.g_row = g_row
        self.b_row = b_row
        self.a_row = a_row
        self.bias = bias

    @staticmethod
    def from_matrix(place: V4, matrix: ColorMatrix) -> BackdropCompositeUniform:
        var m = matrix.to_array()
        return BackdropCompositeUniform(
            place,
            V4(m[0], m[1], m[2], m[3]),
            V4(m[5], m[6], m[7], m[8]),
            V4(m[10], m[11], m[12], m[13]),
            V4(m[15], m[16], m[17], m[18]),
            V4(m[4], m[9], m[14], m[19]),
        )

    def preserves_alpha(self) -> Bool:
        return self.a_row == V4(0.0, 0.0, 0.0, 1.0) and self.bias[3] == 0.0


def levels(sigma_in: Float32, top_in: Int) -> Tuple[Int, Float32]:
    """Up-chain start level `n` (`1..=top`) and the share of level `n` that gives `sigma`."""
    var top = min(max(top_in, 1), 6)
    var sg = sigmas()
    var sigma = _clampf(sigma_in, sg[0], sg[top])
    var n = top
    for k in range(1, top + 1):
        if sigma <= sg[k]:
            n = k
            break
    var a = sg[n - 1]
    var b = sg[n]
    return (n, _clampf((sigma * sigma - a * a) / (b * b - a * a), 0.0, 1.0))


@fieldwise_init
struct Plan(Copyable, ImplicitlyCopyable):
    """Planned pyramid geometry for one `KIND_BACKDROP_BLUR` record."""

    var levels: Int
    var share: Float32
    var region: V4
    var origin: SIMD[DType.float32, 2]
    var size: SIMD[DType.uint32, 2]


def plan_region(i: Instance, vw: UInt32, vh: UInt32) -> Optional[Plan]:
    """Region, aligned origin, start level and minimum pyramid size, or None when empty."""
    var sigma = i.params[0]
    if not isfinite(sigma):
        return None
    for k in range(4):
        if not isfinite(i.rect[k]):
            return None
    var lv = levels(sigma, MIPS - 1)
    var n = lv[0]
    var sg = sigmas()
    var reach = _clampf(sigma, 0.0, sg[n]) * 3.0 + 2.0
    var v0 = Float32(vw)
    var v1 = Float32(vh)
    var region = V4(
        max(i.rect[0] - reach, 0.0),
        max(i.rect[1] - reach, 0.0),
        min(i.rect[0] + i.rect[2] + reach, v0),
        min(i.rect[1] + i.rect[3] + reach, v1),
    )
    if not (region[2] > region[0] and region[3] > region[1]):
        return None
    var align = Float32(UInt32(2) << UInt32(n))
    var origin = SIMD[DType.float32, 2](
        floor(region[0] / align) * align,
        floor(region[1] / align) * align,
    )
    var size = SIMD[DType.uint32, 2](0)
    for k in range(2):
        var raw = _sat_u32(ceil((region[k + 2] - origin[k]) / 2.0))
        var rem = raw % STEP
        var mult = raw if rem == 0 else raw + (STEP - rem)
        size[k] = max(mult, STEP)
    return Plan(n, lv[1], region, origin, size)


def blur_source_reach(inst: Instance) -> Optional[V4]:
    """Conservative source reach of a backdrop blur (unclamped)."""
    var sigma = inst.params[0]
    if not isfinite(sigma):
        return None
    for k in range(4):
        if not isfinite(inst.rect[k]):
            return None
    var r = inst.rect
    var reach = max(sigma, 0.0) * 3.0 + 2.0
    var rx0 = min(r[0], r[0] + r[2])
    var rx1 = max(r[0], r[0] + r[2])
    var ry0 = min(r[1], r[1] + r[3])
    var ry1 = max(r[1], r[1] + r[3])
    var out = V4(
        floor(rx0 - reach) - 1.0,
        floor(ry0 - reach) - 1.0,
        ceil(rx1 + reach) + 1.0,
        ceil(ry1 + reach) + 1.0,
    )
    for k in range(4):
        if not isfinite(out[k]):
            return None
    return out


def level_scissor(
    region: V4, origin: SIMD[DType.float32, 2], pyramid: SIMD[DType.uint32, 2], m: Int
) -> SIMD[DType.uint32, 4]:
    """Texel bounds `(x0, y0, x1, y1)` of pyramid level `m` covering `region` plus two texels."""
    var k = Float32(UInt32(2) << UInt32(m))
    var w = max(pyramid[0] >> UInt32(m), UInt32(1))
    var h = max(pyramid[1] >> UInt32(m), UInt32(1))
    var x0 = _sat_u32(floor((region[0] - origin[0]) / k))
    var x = (x0 - 2 if x0 >= 2 else UInt32(0))
    x = min(x, w - 1)
    var y0 = _sat_u32(floor((region[1] - origin[1]) / k))
    var y = (y0 - 2 if y0 >= 2 else UInt32(0))
    y = min(y, h - 1)
    var r = min(_wrap_add2(_sat_u32(ceil((region[2] - origin[0]) / k))), w)
    var b = min(_wrap_add2(_sat_u32(ceil((region[3] - origin[1]) / k))), h)
    return SIMD[DType.uint32, 4](x, y, max(r, x + 1), max(b, y + 1))


@fieldwise_init
struct LayerStep(Copyable, ImplicitlyCopyable):
    """How a `Kind::Layer` record inside a pass executes. `kind`: 0 Skip, 1 Inline,
    2 Composite, 3 Barrier, 4 None (unresolvable; a barrier for the walk)."""

    var kind: UInt8
    var end: UInt32
    var bounds: V4


@fieldwise_init
struct GapSummary(Copyable, ImplicitlyCopyable):
    var start: UInt32
    var end: UInt32
    var barrier: Bool
    var has_bounds: Bool
    var bounds: V4


@always_inline
def rects_overlap(a: V4, b: V4) -> Bool:
    """NaN-safe half-open overlap: non-finite coordinates make the test conservatively true."""
    return not (a[2] <= b[0] or a[0] >= b[2] or a[3] <= b[1] or a[1] >= b[3])


@always_inline
def _union(has: Bool, cur: V4, r: V4) -> V4:
    if has:
        return V4(min(cur[0], r[0]), min(cur[1], r[1]), max(cur[2], r[2]), max(cur[3], r[3]))
    return r


def _instance_write(inst: Instance) -> Tuple[UInt8, V4]:
    """Write bounds: kind 0 empty, 1 rect, 2 barrier."""
    var k = inst.kind()
    if Bool(k):
        if k.value() == Kind.LayerEnd:
            return (UInt8(0), V4(0))
        if k.value() == Kind.Effect:
            return (UInt8(2), V4(0))
    var db = damage_quad_bounds(inst)
    if not db.some:
        return (UInt8(0), V4(0))
    var x0 = db.b[0]
    var y0 = db.b[1]
    var x1 = db.b[2]
    var y1 = db.b[3]
    var c = inst.clip
    if not (
        isfinite(x0) and isfinite(y0) and isfinite(x1) and isfinite(y1)
        and isfinite(c[0]) and isfinite(c[1]) and isfinite(c[2]) and isfinite(c[3])
    ):
        return (UInt8(2), V4(0))
    var pad: Float32 = 1.0
    var ix0 = max(x0 - pad, c[0] - pad)
    var iy0 = max(y0 - pad, c[1] - pad)
    var ix1 = min(x1 + pad, c[2] + pad)
    var iy1 = min(y1 + pad, c[3] + pad)
    if not (ix1 > ix0 and iy1 > iy0):
        return (UInt8(0), V4(0))
    return (UInt8(1), V4(ix0, iy0, ix1, iy1))


@fieldwise_init
struct _Walk(Copyable, Movable):
    var barrier: Bool
    var idx: List[UInt32]
    var rect: List[V4]


def _walk(
    start: UInt32,
    end: UInt32,
    reject_blur: Bool,
    instances: List[Instance],
    layer_at: List[LayerStep],
) -> _Walk:
    """Top-level writes in `[start, end)` in order, stopping at the first barrier."""
    var out = _Walk(False, List[UInt32](), List[V4]())
    var idx = start
    while idx < end:
        if Int(idx) >= len(instances):
            out.barrier = True
            return out^
        var inst = instances[Int(idx)].copy()
        var k = inst.kind()
        var is_layer = Bool(k) and k.value() == Kind.Layer
        var is_blur = Bool(k) and k.value() == Kind.BackdropBlur
        if is_layer:
            var ls = layer_at[Int(idx)] if Int(idx) < len(layer_at) else LayerStep(UInt8(4), 0, V4(0))
            if ls.kind == 0 and ls.end >= idx:
                idx = ls.end + 1 if ls.end < U32_MAX else U32_MAX
                continue
            if ls.kind == 1:
                idx += 1
                continue
            if ls.kind == 2 and ls.end >= idx:
                var lb = ls.bounds
                if lb[2] > lb[0] and lb[3] > lb[1]:
                    out.idx.append(idx)
                    out.rect.append(lb)
                idx = ls.end + 1 if ls.end < U32_MAX else U32_MAX
                continue
            out.barrier = True
            return out^
        if is_blur and reject_blur:
            out.barrier = True
            return out^
        var w = _instance_write(inst)
        if w[0] == 2:
            out.barrier = True
            return out^
        if w[0] == 1:
            out.idx.append(idx)
            out.rect.append(w[1])
        idx += 1
    return out^


def summarize_gap(
    start: UInt32,
    end: UInt32,
    instances: List[Instance],
    surfaces: List[UInt32],
    layer_at: List[LayerStep],
) -> GapSummary:
    for k in range(len(surfaces)):
        var before = surfaces[k]
        if before > start and before <= end:
            return GapSummary(start, end, True, False, V4(0))
    var w = _walk(start, end, False, instances, layer_at)
    if w.barrier:
        return GapSummary(start, end, True, False, V4(0))
    var has = False
    var b = V4(0)
    for k in range(len(w.rect)):
        b = _union(has, b, w.rect[k])
        has = True
    return GapSummary(start, end, False, has, b)


def _scan_gap_range(
    idx: UInt32,
    end: UInt32,
    region: V4,
    instances: List[Instance],
    layer_at: List[LayerStep],
) -> Bool:
    var w = _walk(idx, end, False, instances, layer_at)
    for k in range(len(w.rect)):
        if rects_overlap(w.rect[k], region):
            return True
    return w.barrier


def gap_touches_region(
    gap: GapSummary, region: V4, instances: List[Instance], layer_at: List[LayerStep]
) -> Bool:
    if gap.barrier:
        return True
    if not gap.has_bounds:
        return False
    return rects_overlap(gap.bounds, region) and _scan_gap_range(gap.start, gap.end, region, instances, layer_at)


struct EffectBackdropDraw(Copyable, ImplicitlyCopyable):
    """Sparse per-slot configuration for an opted-in bounded `El::effect_backdrop(true)`."""

    var at: UInt32
    var has_rect: Bool
    var rect_px: V4
    var coalesce: Bool

    def __init__(out self, at: UInt32, has_rect: Bool, rect_px: V4, coalesce: Bool):
        self.at = at
        self.has_rect = has_rect
        self.rect_px = rect_px
        self.coalesce = coalesce

    @staticmethod
    def new(at: UInt32, has_rect: Bool, rect_in: V4, coalesce: Bool) -> EffectBackdropDraw:
        if not has_rect:
            return EffectBackdropDraw(at, False, V4(0), coalesce)
        var ok = isfinite(rect_in[0]) and isfinite(rect_in[1]) and isfinite(rect_in[2]) and isfinite(rect_in[3])
        ok = ok and rect_in[2] > rect_in[0] and rect_in[3] > rect_in[1]
        if ok:
            return EffectBackdropDraw(at, True, V4(_canon(rect_in[0]), _canon(rect_in[1]), _canon(rect_in[2]), _canon(rect_in[3])), coalesce)
        return EffectBackdropDraw(at, True, V4(0), coalesce)

    @staticmethod
    def bounded(at: UInt32) -> EffectBackdropDraw:
        return EffectBackdropDraw(at, False, V4(0), False)

    @staticmethod
    def coalesced(at: UInt32) -> EffectBackdropDraw:
        return EffectBackdropDraw(at, False, V4(0), True)

    def translate(mut self, dx: Float32, dy: Float32):
        if self.has_rect:
            self.rect_px[0] = _canon(self.rect_px[0] + dx)
            self.rect_px[1] = _canon(self.rect_px[1] + dy)
            self.rect_px[2] = _canon(self.rect_px[2] + dx)
            self.rect_px[3] = _canon(self.rect_px[3] + dy)


@fieldwise_init
struct PlannedEffectBackdrop(Copyable, ImplicitlyCopyable):
    var at: UInt32
    var batch: UInt32


def slot_unclipped_rect_px(instance: Instance, draw: EffectBackdropDraw) -> Optional[V4]:
    """Unclipped non-empty device-pixel bounds of a bounded effect slot."""
    var raw: V4
    if draw.has_rect:
        raw = draw.rect_px
    else:
        var bleed: Float32 = 0.0
        if isfinite(instance.params[2]):
            bleed = max(instance.params[2], 0.0)
        var r = instance.rect
        raw = V4(r[0] - bleed, r[1] - bleed, r[0] + max(r[2], 0.0) + bleed, r[1] + max(r[3], 0.0) + bleed)
    for k in range(4):
        if not isfinite(raw[k]):
            return None
    if raw[2] > raw[0] and raw[3] > raw[1]:
        return raw
    return None


@always_inline
def _edge(v: Float32, o: Float32, mx: UInt32) -> UInt32:
    """`((v - o).clamp(0, max) as u32).min(max)`."""
    var t = _clampf(v - o, 0.0, Float32(mx))
    return min(_sat_u32(t), mx)


@fieldwise_init
struct SlotScissor(Copyable, ImplicitlyCopyable):
    var scissor: SIMD[DType.uint32, 4]
    var has_copy: Bool
    var copy_px: V4


def slot_scissor(
    instance: Instance,
    has_draw: Bool,
    draw: EffectBackdropDraw,
    origin: SIMD[DType.float32, 2],
    size: SIMD[DType.uint32, 2],
    has_outer: Bool,
    outer: SIMD[DType.uint32, 4],
    has_bound: Bool,
    bound: SIMD[DType.uint32, 4],
) -> Optional[SlotScissor]:
    """Target-local draw scissor `[x, y, w, h]` and optional window copy rect."""
    var c = instance.clip
    for k in range(4):
        if not isfinite(c[k]):
            return None
    if not (isfinite(origin[0]) and isfinite(origin[1])):
        return None
    var x0 = _edge(floor(c[0]), origin[0], size[0])
    var y0 = _edge(floor(c[1]), origin[1], size[1])
    var x1 = _edge(ceil(c[2]), origin[0], size[0])
    var y1 = _edge(ceil(c[3]), origin[1], size[1])
    if has_outer:
        x0 = max(x0, outer[0])
        y0 = max(y0, outer[1])
        x1 = min(x1, _sat_add(outer[0], outer[2]))
        y1 = min(y1, _sat_add(outer[1], outer[3]))
    if has_bound:
        x0 = max(x0, bound[0])
        y0 = max(y0, bound[1])
        x1 = min(x1, _sat_add(bound[0], bound[2]))
        y1 = min(y1, _sat_add(bound[1], bound[3]))
    if x1 <= x0 or y1 <= y0:
        return None
    if instance.params[0] != 0.0 and has_draw:
        var un = slot_unclipped_rect_px(instance, draw)
        if not un:
            return None
        var u = un.value()
        var bx0 = _edge(floor(u[0]), origin[0], size[0])
        var by0 = _edge(floor(u[1]), origin[1], size[1])
        var bx1 = _edge(ceil(u[2]), origin[0], size[0])
        var by1 = _edge(ceil(u[3]), origin[1], size[1])
        x0 = max(x0, bx0)
        y0 = max(y0, by0)
        x1 = min(x1, bx1)
        y1 = min(y1, by1)
        if x1 <= x0 or y1 <= y0:
            return None
        var copy_px = V4(
            floor(origin[0]) + Float32(x0),
            floor(origin[1]) + Float32(y0),
            ceil(origin[0]) + Float32(x1),
            ceil(origin[1]) + Float32(y1),
        )
        return SlotScissor(SIMD[DType.uint32, 4](x0, y0, x1 - x0, y1 - y0), True, copy_px)
    return SlotScissor(SIMD[DType.uint32, 4](x0, y0, x1 - x0, y1 - y0), False, V4(0))


@always_inline
def _sat_add(a: UInt32, b: UInt32) -> UInt32:
    return UInt32(min(UInt64(a) + UInt64(b), UInt64(U32_MAX)))


@fieldwise_init
struct EffectBackdropInput(Copyable, ImplicitlyCopyable):
    """One bounded backdrop slot candidate for the batch planner. `target` -1 is `None`."""

    var at: UInt32
    var target: Int
    var region_px: V4
    var coalesce: Bool


@fieldwise_init
struct _IndexedGap(Copyable, ImplicitlyCopyable):
    """Effect-backdrop gap summary. `kind`: 0 Barrier, 1 Empty, 2 Inline, 3 Buckets."""

    var kind: UInt8
    var start: UInt32
    var end: UInt32
    var bounds: V4
    var inline_len: UInt8
    var inline_rects: SIMD[DType.float32, 32]
    var boxes: SIMD[DType.float32, 32]
    var first: SIMD[DType.uint32, 8]


def _summarize_effect_gap(
    prev_at: UInt32,
    next_at: UInt32,
    instances: List[Instance],
    surfaces: List[UInt32],
    layer_at: List[LayerStep],
) -> _IndexedGap:
    var empty = _IndexedGap(UInt8(1), 0, 0, V4(0), 0, SIMD[DType.float32, 32](0), SIMD[DType.float32, 32](0), SIMD[DType.uint32, 8](0))
    var barrier = _IndexedGap(UInt8(0), 0, 0, V4(0), 0, SIMD[DType.float32, 32](0), SIMD[DType.float32, 32](0), SIMD[DType.uint32, 8](0))
    var start = _sat_add(prev_at, 1)
    if start > next_at:
        return barrier
    for k in range(len(surfaces)):
        var before = surfaces[k]
        if before > prev_at and before <= next_at:
            return barrier
    if start == next_at:
        return empty
    var gap_len = UInt64(next_at - start)
    var w = _walk(start, next_at, True, instances, layer_at)
    if w.barrier:
        return barrier
    var has = False
    var bounds = V4(0)
    var inl = SIMD[DType.float32, 32](0)
    var inl_idx = SIMD[DType.uint32, 8](0)
    var inl_len = 0
    var boxes = SIMD[DType.float32, 32](0)
    var first = SIMD[DType.uint32, 8](U32_MAX)
    for n in range(len(w.rect)):
        var write_idx = w.idx[n]
        var r = w.rect[n]
        bounds = _union(has, bounds, r)
        has = True
        if inl_len < EFFECT_GAP_INLINE_CAP:
            for q in range(4):
                inl[4 * inl_len + q] = r[q]
            inl_idx[inl_len] = write_idx
            inl_len += 1
        else:
            if inl_len == EFFECT_GAP_INLINE_CAP:
                for z in range(EFFECT_GAP_INLINE_CAP):
                    _insert_bucket(inl_idx[z], _lane4(inl, z), start, gap_len, first, boxes)
                inl_len = EFFECT_GAP_INLINE_CAP + 1
            _insert_bucket(write_idx, r, start, gap_len, first, boxes)
    if not has:
        return empty
    if inl_len <= EFFECT_GAP_INLINE_CAP:
        return _IndexedGap(UInt8(2), start, next_at, bounds, UInt8(inl_len), inl, boxes, first)
    return _IndexedGap(UInt8(3), start, next_at, bounds, UInt8(inl_len), inl, boxes, first)


@always_inline
def _lane4(v: SIMD[DType.float32, 32], z: Int) -> V4:
    return V4(v[4 * z], v[4 * z + 1], v[4 * z + 2], v[4 * z + 3])


def _insert_bucket(
    write_idx: UInt32,
    r: V4,
    start: UInt32,
    gap_len: UInt64,
    mut first: SIMD[DType.uint32, 8],
    mut boxes: SIMD[DType.float32, 32],
):
    var b = Int((UInt64(write_idx - start) * UInt64(EFFECT_GAP_BUCKETS)) // gap_len)
    if first[b] == U32_MAX:
        for q in range(4):
            boxes[4 * b + q] = r[q]
        first[b] = write_idx
    else:
        var cur = _lane4(boxes, b)
        var u = _union(True, cur, r)
        for q in range(4):
            boxes[4 * b + q] = u[q]


def _indexed_gap_touches(
    gap: _IndexedGap, region: V4, instances: List[Instance], layer_at: List[LayerStep]
) -> Bool:
    if gap.kind == 0:
        return True
    if gap.kind == 1:
        return False
    if gap.kind == 2:
        if not rects_overlap(gap.bounds, region):
            return False
        if gap.inline_len == 1:
            return True
        for z in range(Int(gap.inline_len)):
            if rects_overlap(_lane4(gap.inline_rects, z), region):
                return True
        return False
    # Buckets
    if not rects_overlap(gap.bounds, region):
        return False
    var gap_len = UInt64(gap.end - gap.start)
    for b in range(EFFECT_GAP_BUCKETS):
        if gap.first[b] == U32_MAX:
            continue
        if not rects_overlap(_lane4(gap.boxes, b), region):
            continue
        var stop_raw = (UInt64(b + 1) * gap_len + UInt64(EFFECT_GAP_BUCKETS) - 1) // UInt64(EFFECT_GAP_BUCKETS)
        var stop = UInt32(UInt64(gap.start) + stop_raw)
        if _scan_gap_range(gap.first[b], stop, region, instances, layer_at):
            return True
    return False


def plan_effect_backdrop_batches(
    inputs: List[EffectBackdropInput],
    instances: List[Instance],
    surfaces: List[UInt32],
    layer_at: List[LayerStep],
) -> List[List[Int]]:
    """Groups of indices into `inputs` (sorted by each group's first `at`) that may share a pass."""
    var out = List[List[Int]]()
    if len(inputs) == 0:
        return out^
    if len(inputs) == 1:
        var one = List[Int]()
        one.append(0)
        out.append(one^)
        return out^
    # by_target keeps first-appearance order
    var tgt_keys = List[Int]()
    var tgt_lists = List[List[Int]]()
    for idx in range(len(inputs)):
        var t = inputs[idx].target
        var found = -1
        for g in range(len(tgt_keys)):
            if tgt_keys[g] == t:
                found = g
                break
        if found >= 0:
            tgt_lists[found].append(idx)
        else:
            tgt_keys.append(t)
            var fresh = List[Int]()
            fresh.append(idx)
            tgt_lists.append(fresh^)
    var r_ti = List[Int]()
    var r_s = List[Int]()
    var r_e = List[Int]()
    for ti in range(len(tgt_keys)):
        var lst = tgt_lists[ti].copy()
        if len(lst) == 1:
            r_ti.append(ti)
            r_s.append(0)
            r_e.append(1)
            continue
        var gaps = List[_IndexedGap]()
        var batch_start = 0
        for pos in range(1, len(lst)):
            var cand = inputs[lst[pos]]
            var members_n = pos - batch_start
            var cond = inputs[lst[batch_start]].coalesce and cand.coalesce and members_n < MAX_EFFECT_BACKDROP_BATCH
            if cond:
                for m in range(batch_start, pos):
                    if rects_overlap(inputs[lst[m]].region_px, cand.region_px):
                        cond = False
                        break
            if cond:
                for g in range(len(gaps)):
                    if _indexed_gap_touches(gaps[g], cand.region_px, instances, layer_at):
                        cond = False
                        break
            if cond:
                var gap = _summarize_effect_gap(inputs[lst[pos - 1]].at, cand.at, instances, surfaces, layer_at)
                if gap.kind == 1:
                    continue
                if gap.kind != 0:
                    var touches = _indexed_gap_touches(gap, cand.region_px, instances, layer_at)
                    var any_member = False
                    for m in range(batch_start, pos):
                        if _indexed_gap_touches(gap, inputs[lst[m]].region_px, instances, layer_at):
                            any_member = True
                            break
                    if not touches and not any_member:
                        gaps.append(gap)
                        continue
            r_ti.append(ti)
            r_s.append(batch_start)
            r_e.append(pos)
            batch_start = pos
            gaps = List[_IndexedGap]()
        r_ti.append(ti)
        r_s.append(batch_start)
        r_e.append(len(lst))
    # sort ranges by the `at` of their first member (keys are distinct)
    var n = len(r_ti)
    for a in range(1, n):
        var j = a
        while j > 0:
            var ka = inputs[tgt_lists[r_ti[j - 1]][r_s[j - 1]]].at
            var kb = inputs[tgt_lists[r_ti[j]][r_s[j]]].at
            if ka <= kb:
                break
            var t1 = r_ti[j - 1]; r_ti[j - 1] = r_ti[j]; r_ti[j] = t1
            var s1 = r_s[j - 1]; r_s[j - 1] = r_s[j]; r_s[j] = s1
            var e1 = r_e[j - 1]; r_e[j - 1] = r_e[j]; r_e[j] = e1
            j -= 1
    for q in range(n):
        var grp = List[Int]()
        var src = tgt_lists[r_ti[q]].copy()
        for z in range(r_s[q], r_e[q]):
            grp.append(src[z])
        out.append(grp^)
    return out^
