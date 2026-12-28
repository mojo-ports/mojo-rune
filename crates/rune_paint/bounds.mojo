# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/bounds.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Where an instance's quad reaches (`quad_bounds`), what an isolated layer counts
(`layer_bounds`) and the pixels it covers (`pixel_bounds`).

Layer composites: Affine, Perspective (homography.mojo) and Rotate; `LayerTransform` as an enum is not ported.
Optional results use a `Bool` flag in `Bounds4` so callers read `.ok` before the lanes.
"""
from std.math import isfinite, isnan, ceil, floor, inf, sin, cos
from std.memory import bitcast
from rune_paint.instance import Instance, Kind
from rune_paint.types import V4
from rune_paint.homography import perspective_bounds
import rune_paint.shader_consts as sc

comptime SINGULAR_DET_REL: Float64 = 1e-12


@always_inline
def _nan() -> Float32:
    return bitcast[DType.float32](UInt32(0x7FC00000))


def _any_nan4(v: V4) -> Bool:
    return isnan(v[0]) or isnan(v[1]) or isnan(v[2]) or isnan(v[3])


def affine_bounds(r: V4, m: SIMD[DType.float32, 8]) -> V4:
    """Upright bounds of edges `r` (x0, y0, x1, y1) transformed by row-major 2x3 affine `m`
    (`[a, b, c, d, tx, ty]`). NaN input or corner gives all-NaN; inverted `r` gives zeros."""
    for k in range(6):
        if isnan(m[k]):
            return V4(_nan())
    if _any_nan4(r):
        return V4(_nan())
    if r[2] < r[0] or r[3] < r[1]:
        return V4(0)
    var a = m[0]
    var b = m[1]
    var c = m[2]
    var d = m[3]
    var tx = m[4]
    var ty = m[5]
    var out = V4(inf[DType.float32](), inf[DType.float32](), -inf[DType.float32](), -inf[DType.float32]())
    for corner in range(4):
        var x = r[0] if (corner & 1) == 0 else r[2]
        var y = r[1] if corner < 2 else r[3]
        var qx = a * x + b * y + tx
        var qy = c * x + d * y + ty
        if isnan(qx) or isnan(qy):
            return V4(_nan())
        out = V4(min(out[0], qx), min(out[1], qy), max(out[2], qx), max(out[3], qy))
    return out


def turned_bounds(r: V4, angle: Float32, px: Float32, py: Float32) -> V4:
    """Upright bounds of `r` turned `angle` radians clockwise about `(px, py)`."""
    if _any_nan4(r) or (not isfinite(angle)) or isnan(px) or isnan(py):
        return V4(_nan())
    if r[2] < r[0] or r[3] < r[1]:
        return V4(0)
    var sn = sin(angle)
    var c = cos(angle)
    var out = V4(inf[DType.float32](), inf[DType.float32](), -inf[DType.float32](), -inf[DType.float32]())
    for corner in range(4):
        var x = r[0] if (corner & 1) == 0 else r[2]
        var y = r[1] if corner < 2 else r[3]
        var dx = x - px
        var dy = y - py
        var qx = px + c * dx - sn * dy
        var qy = py + sn * dx + c * dy
        if isnan(qx) or isnan(qy):
            return V4(_nan())
        out = V4(min(out[0], qx), min(out[1], qy), max(out[2], qx), max(out[3], qy))
    return out


@fieldwise_init
struct Affine6(Copyable, ImplicitlyCopyable):
    """`invert_affine_2x3` result: `ok` false means singular / non-finite."""
    var ok: Bool
    var m: SIMD[DType.float32, 8]


def invert_affine_2x3(m: SIMD[DType.float32, 8]) -> Affine6:
    for k in range(6):
        if not isfinite(m[k]):
            return Affine6(False, SIMD[DType.float32, 8](0))
    var a = Float64(m[0])
    var b = Float64(m[1])
    var c = Float64(m[2])
    var d = Float64(m[3])
    var tx = Float64(m[4])
    var ty = Float64(m[5])
    var det = a * d - b * c
    var norm_sq = a * a + b * b + c * c + d * d
    if (not isfinite(det)) or abs(det) <= SINGULAR_DET_REL * max(norm_sq, Float64(1.0)):
        return Affine6(False, SIMD[DType.float32, 8](0))
    var inv_det = 1.0 / det
    var ia = d * inv_det
    var ib = -b * inv_det
    var ic = -c * inv_det
    var id = a * inv_det
    var itx = -(ia * tx + ib * ty)
    var ity = -(ic * tx + id * ty)
    var out = SIMD[DType.float32, 8](Float32(ia), Float32(ib), Float32(ic), Float32(id), Float32(itx), Float32(ity), 0.0, 0.0)
    for k in range(6):
        if not isfinite(out[k]):
            return Affine6(False, SIMD[DType.float32, 8](0))
    return Affine6(True, out)


def _turned_glyph_bounds(rect: V4, angle: Float32) -> V4:
    if _any_nan4(rect) or (not isfinite(angle)):
        return V4(_nan())
    if rect[2] <= 0.0 or rect[3] <= 0.0:
        return V4(0)
    var s = sin(angle)
    var c = cos(angle)
    var w = abs(c) * rect[2] + abs(s) * rect[3]
    var h = abs(s) * rect[2] + abs(c) * rect[3]
    var lo0 = rect[0] + (rect[2] - w) * 0.5
    var lo1 = rect[1] + (rect[3] - h) * 0.5
    return V4(lo0, lo1, lo0 + w, lo1 + h)


def _clamp_band(rect: V4, uv: V4, b: V4) -> V4:
    """Band window clamp for a big shadow or border ring (`uv[2] < 0`)."""
    var bx0 = rect[0] + uv[0]
    var by0 = rect[1] + uv[1]
    var bx1 = rect[0] - uv[2]
    var by1 = rect[1] + uv[3]
    if _any_nan4(b) or isnan(bx0) or isnan(by0) or isnan(bx1) or isnan(by1):
        return V4(_nan())
    var lo0 = max(b[0], bx0)
    var lo1 = max(b[1], by0)
    var hi0 = max(min(b[2], bx1), lo0)
    var hi1 = max(min(b[3], by1), lo1)
    return V4(lo0, lo1, hi0, hi1)


def _grow_base_scale(kind: Optional[Kind], damage: Bool) -> Tuple[Float32, Float32]:
    """The `(base, scale)` grow of a kind's quad (`grow_spec`)."""
    if not kind:
        return (sc.GROW_RECT_PAD, sc.GROW_RECT_SOFT)
    var k = kind.value()
    if damage and k == Kind.Effect:
        return (sc.GROW_FLAT, Float32(1.0))
    if damage and k == Kind.BackdropBlur:
        return (sc.BACKDROP_COMPOSITE_GROW, Float32(0.0))
    match k:
        case Kind.Shadow:
            return (sc.GROW_SHADOW_PAD, sc.GROW_SHADOW_SIGMA)
        case Kind.Glyph:
            return (sc.GROW_GLYPH, Float32(0.0))
        case Kind.Inset | Kind.Segment | Kind.Triangle | Kind.Image | Kind.Layer:
            return (sc.GROW_FLAT, Float32(0.0))
        case Kind.Rect | Kind.Gradient | Kind.Dashed | Kind.Radial:
            return (sc.GROW_RECT_PAD, sc.GROW_RECT_SOFT)
        case Kind.LayerEnd | Kind.Effect | Kind.BackdropBlur:
            return (Float32(0.0), Float32(0.0))


@fieldwise_init
struct MaybeBounds(Copyable, ImplicitlyCopyable):
    var some: Bool
    var b: V4


def _expanded_rect(rect: V4, grow: Float32, direct_hi: Bool) -> V4:
    var lo0 = rect[0] - grow
    var lo1 = rect[1] - grow
    if direct_hi:
        return V4(lo0, lo1, rect[0] + rect[2] + grow, rect[1] + rect[3] + grow)
    return V4(lo0, lo1, lo0 + rect[2] + 2.0 * grow, lo1 + rect[3] + 2.0 * grow)


def _bounds_core(i: Instance, damage: Bool, glyph_rot_pad: Float32) -> MaybeBounds:
    var none = MaybeBounds(False, V4(0))
    var kind = i.kind()
    var bits = bitcast[DType.uint32](i.params[1])
    # `Rect` and `Glyph` fast path (untagged and spatial-tagged).
    if kind:
        var k0 = kind.value()
        if k0 == Kind.Glyph:
            if i.params[0] != 0.0:
                var t = _turned_glyph_bounds(i.rect, i.params[0])
                if glyph_rot_pad != 0.0 and t[2] > t[0] and t[3] > t[1]:
                    return MaybeBounds(True, V4(t[0] - glyph_rot_pad, t[1] - glyph_rot_pad, t[2] + glyph_rot_pad, t[3] + glyph_rot_pad))
                return MaybeBounds(True, t)
            return MaybeBounds(True, V4(i.rect[0], i.rect[1], i.rect[0] + i.rect[2], i.rect[1] + i.rect[3]))
        if k0 == Kind.Rect:
            var grow = sc.GROW_RECT_PAD + i.params[2] * sc.GROW_RECT_SOFT
            var e = _expanded_rect(i.rect, grow, damage)
            if i.uv[2] < 0.0:
                return MaybeBounds(True, _clamp_band(i.rect, i.uv, e))
            return MaybeBounds(True, e)
    else:
        # Invalid kinds above the uber threshold draw nothing; others grow like a rect.
        if bits > bitcast[DType.uint32](sc.UBER_MAX_KIND_THRESHOLD) and bits <= UInt32(0x7F800000):
            return none
    if kind:
        var k = kind.value()
        if (not damage) and (k == Kind.LayerEnd or k == Kind.Effect or k == Kind.BackdropBlur):
            return none
        if damage and k == Kind.LayerEnd:
            return none
    var p2 = i.params[2]
    if damage and Bool(kind) and kind.value() == Kind.Effect:
        p2 = max(p2, Float32(0.0))
    var gs = _grow_base_scale(kind, damage)
    var p2m = p2 if gs[1] != 0.0 else Float32(0.0)
    var grow = gs[0] + p2m * gs[1]
    var e = _expanded_rect(i.rect, grow, damage)
    if Bool(kind) and kind.value() == Kind.Shadow and i.uv[2] < 0.0:
        return MaybeBounds(True, _clamp_band(i.rect, i.uv, e))
    if Bool(kind) and kind.value() == Kind.Layer:
        if i.is_affine_layer():
            var m = SIMD[DType.float32, 8](i.border[0], i.border[1], i.border[2], i.border[3], i.uv[0], i.uv[1], 0.0, 0.0)
            return MaybeBounds(True, affine_bounds(e, m))
        if i.is_perspective_layer():
            return MaybeBounds(True, perspective_bounds(e, i.perspective_matrix()))
        if i.border[1] != 0.0:
            return MaybeBounds(True, turned_bounds(e, i.border[1], i.border[2], i.border[3]))
    return MaybeBounds(True, e)


def quad_bounds(i: Instance) -> MaybeBounds:
    """Pre-clip device-pixel bounds `[x0, y0, x1, y1]` of the quad the uber vertex shader emits;
    `some == False` for records that rasterize no quad."""
    return _bounds_core(i, False, 0.0)


def damage_quad_bounds(i: Instance) -> MaybeBounds:
    """Bounds used for damage tracking (`damage_quad_bounds`): `quad_bounds` with the damage grow rules."""
    return _bounds_core(i, True, 0.0)


def pixel_bounds(i: Instance, w: Int32, h: Int32) -> SIMD[DType.int32, 4]:
    """The pixels `[x0, y0, x1, y1)` whose centres lie in the quad drawn for `i`, within its clip
    and a `w x h` target. All zeros when nothing is drawn."""
    var zero = SIMD[DType.int32, 4](0)
    if w <= 0 or h <= 0:
        return zero
    var bb = _bounds_core(i, False, 1.0)
    if not bb.some:
        return zero
    var x0 = bb.b[0]
    var y0 = bb.b[1]
    var x1 = bb.b[2]
    var y1 = bb.b[3]
    var c = i.clip
    if not (x1 > x0 and y1 > y0 and c[2] > c[0] and c[3] > c[1]):
        return zero
    var x0_ceil = ceil(x0 - 0.5)
    var y0_ceil = ceil(y0 - 0.5)
    var px0 = x0_ceil if (x0 >= c[0] or c[0] <= 0.5) else max(x0_ceil, floor(c[0] - 0.5))
    px0 = max(px0, Float32(0.0))
    var py0 = y0_ceil if (y0 >= c[1] or c[1] <= 0.5) else max(y0_ceil, floor(c[1] - 0.5))
    py0 = max(py0, Float32(0.0))
    var px1 = ceil(min(x1 - 0.5, c[2] + 0.5))
    var py1 = ceil(min(y1 - 0.5, c[3] + 0.5))
    var ix0 = _sat_i32(px0, w)
    var iy0 = _sat_i32(py0, h)
    var ix1 = _sat_i32(px1, w)
    var iy1 = _sat_i32(py1, h)
    if not (ix1 > ix0 and iy1 > iy0):
        return zero
    return SIMD[DType.int32, 4](ix0, iy0, ix1, iy1)


def _sat_i32(v: Float32, hi: Int32) -> Int32:
    """Saturating `f32 as i32` (NaN is 0) then clamp to `0..=hi`."""
    if isnan(v):
        return 0
    if v <= 0.0:
        return 0
    if v >= Float32(hi):
        return hi
    return Int32(v)


def layer_bounds(i: Instance) -> V4:
    """Bounds this instance contributes to an enclosing isolated layer, clipped to `i.clip`."""
    var kind = i.kind()
    if Bool(kind) and (kind.value() == Kind.Layer or kind.value() == Kind.LayerEnd):
        return V4(0)
    var bb: V4
    if Bool(kind) and kind.value() == Kind.Glyph:
        bb = _bounds_core(i, True, 0.0).b
    else:
        var gs: Tuple[Float32, Float32]
        if Bool(kind) and kind.value() == Kind.Rect or (not kind):
            gs = (sc.GROW_RECT_PAD, sc.GROW_RECT_SOFT)
        elif kind.value() == Kind.Effect:
            gs = (sc.GROW_FLAT, Float32(1.0))
        elif kind.value() == Kind.BackdropBlur:
            gs = (sc.BACKDROP_COMPOSITE_GROW, Float32(0.0))
        else:
            gs = _grow_base_scale(kind, False)
        var p2 = i.params[2]
        if Bool(kind) and kind.value() == Kind.Effect:
            p2 = max(p2, Float32(0.0))
        var p2m = p2 if gs[1] != 0.0 else Float32(0.0)
        bb = _expanded_rect(i.rect, gs[0] + p2m * gs[1], True)
        if (not kind or kind.value() == Kind.Rect) and i.uv[2] < 0.0:
            bb = _clamp_band(i.rect, i.uv, bb)
        elif Bool(kind) and kind.value() == Kind.Shadow and i.uv[2] < 0.0:
            bb = _clamp_band(i.rect, i.uv, bb)
    var c = i.clip
    if not (bb[2] > bb[0] and bb[3] > bb[1] and c[2] > c[0] and c[3] > c[1]):
        return V4(0)
    var ox0 = max(bb[0], c[0])
    var oy0 = max(bb[1], c[1])
    var ox1 = min(bb[2], c[2])
    var oy1 = min(bb[3], c[3])
    if not (ox1 > ox0 and oy1 > oy0):
        return V4(0)
    return V4(ox0, oy0, ox1, oy1)
