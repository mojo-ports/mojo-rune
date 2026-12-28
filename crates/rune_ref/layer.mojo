# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Bounded layer planning matching `rune::render::layers` and `Instance::layer_bounds`.

from std.math import isfinite
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_libm.libm_bits import ceilf, floorf, roundf
from rune_libm.libm_trig import sinf, cosf
from rune_ref.lib import NO_CLIP, Primitive
from rune_ref.shader.sdf import F2, F4, fmin, fmax, clampf
from rune_ref.shader.mod import pack_clip_radii

# A 6-lane `[a, b, c, d, tx, ty]` affine lives in lanes 0..6 of an 8-lane vector.
comptime F6 = SIMD[DType.float32, 8]
# A 9-lane row-major 3x3 homography lives in lanes 0..9 of a 16-lane vector.
comptime F9 = SIMD[DType.float32, 16]
comptime D9 = SIMD[DType.float64, 16]
comptime D2 = SIMD[DType.float64, 2]
comptime D4 = SIMD[DType.float64, 4]
comptime I4 = SIMD[DType.int32, 4]

# Maximum offscreen dimension for a cached subtree (`layers::MAX_CACHE_DIM`).
comptime MAX_CACHE_DIM: Float32 = 4096.0
comptime PERSPECTIVE_W_EPS: Float64 = 1e-6
comptime MAX_PROJECTED_COORD: Float64 = 1e7


struct LayerCtx(Copyable, ImplicitlyCopyable):
    var vw: UInt32
    var vh: UInt32
    var limit: F4
    var free: Bool
    var frame: F4

    def __init__(out self, vw: UInt32, vh: UInt32, limit: F4, free: Bool, frame: F4):
        self.vw = vw
        self.vh = vh
        self.limit = limit
        self.free = free
        self.frame = frame

    @staticmethod
    def root(vw: UInt32, vh: UInt32) -> LayerCtx:
        return LayerCtx(vw, vh, NO_CLIP(), False, F4(0.0))

    def inline_child(self, clip: F4) -> LayerCtx:
        if self.free:
            var frame = F4(
                fmax(self.frame[0], clip[0]),
                fmax(self.frame[1], clip[1]),
                fmin(self.frame[2], clip[2]),
                fmin(self.frame[3], clip[3]),
            )
            return LayerCtx(self.vw, self.vh, self.limit, True, frame)
        var limit = F4(
            fmax(clip[0], self.limit[0]),
            fmax(clip[1], self.limit[1]),
            fmin(clip[2], self.limit[2]),
            fmin(clip[3], self.limit[3]),
        )
        return LayerCtx(self.vw, self.vh, limit, False, self.frame)


struct PlannedScope(Copyable, ImplicitlyCopyable):
    var child_ctx: LayerCtx
    # Exact `f32` target edges `[x0, y0, x1, y1]` in device pixels before `i32` clamping.
    var target_edges: F4
    # Integer-aligned target edges `[x0, y0, x1, y1]`, clamped to `i32`.
    var target: I4
    # Edges propagated to an enclosing uncached parent (after any turn).
    var outer: F4
    var visible: Bool

    def __init__(out self, child_ctx: LayerCtx, target_edges: F4, target: I4, outer: F4, visible: Bool):
        self.child_ctx = child_ctx
        self.target_edges = target_edges
        self.target = target
        self.outer = outer
        self.visible = visible


def find_layer_close(primitives: List[Primitive], start: Int, end: Int) -> Int:
    var depth = 1
    var close = start + 1
    while close < end and depth > 0:
        if primitives[close].params[1] == 8.0:
            depth += 1
        elif primitives[close].params[1] == 9.0:
            depth -= 1
        if depth > 0:
            close += 1
    return close


def is_scissor_clip(clip: F4, fade: F4) -> Bool:
    """Whether a layer's clip matches a hardware scissor (`layers/plan.rs` `is_scissor_clip`)."""
    if clip == NO_CLIP():
        return True
    if fade != F4(0.0):
        return False
    for k in range(4):
        if abs(clip[k] - roundf(clip[k])) >= 1e-3:
            return False
    return True


def is_inline_layer(p: Primitive, additive: Bool) -> Bool:
    """Whether a layer open (`kind == 8`) can render inline with a scissor clip instead of an
    offscreen target."""
    var clip_radii: F4
    if p.params[3] == 3.0 or p.params[3] == 5.0:
        clip_radii = p.clip_radii.value() if p.clip_radii else F4(0.0)
    else:
        clip_radii = p.clip_radii.value() if p.clip_radii else p.border
    return (
        not additive
        and p.params[3] == 0.0
        and p.fill[3] == 1.0
        and p.params[0] == 0.0
        and p.params[2] == 0.0
        and pack_clip_radii(p.clip, clip_radii) == 0
        and is_scissor_clip(p.clip, p.fade)
        and p.radii[3] == 0.0
        and not p.turn
    )


def affine_bounds(r: F4, m: F6) -> F4:
    """Upright bounds of edges `r` (`[x0, y0, x1, y1]`) under row-major 2x3 affine `m`."""
    var inf = Float32(1.0) / Float32(0.0)
    var out = F4(inf, inf, -inf, -inf)
    var xs = F4(r[0], r[2], r[0], r[2])
    var ys = F4(r[1], r[1], r[3], r[3])
    for k in range(4):
        var x = xs[k]
        var y = ys[k]
        var qx = m[0] * x + m[1] * y + m[4]
        var qy = m[2] * x + m[3] * y + m[5]
        out = F4(fmin(out[0], qx), fmin(out[1], qy), fmax(out[2], qx), fmax(out[3], qy))
    return out


def invert_affine(m: F6) -> Optional[F6]:
    """Inverts a row-major 2x3 affine `[a, b, c, d, tx, ty]`, or returns `None` if singular."""
    var a = Float64(m[0])
    var b = Float64(m[1])
    var c = Float64(m[2])
    var d = Float64(m[3])
    var tx = Float64(m[4])
    var ty = Float64(m[5])
    var det = a * d - b * c
    var norm_sq = a * a + b * b + c * c + d * d
    if not isfinite(det) or abs(det) <= 1e-12 * max(norm_sq, 1.0):
        return None
    var inv = 1.0 / det
    var ia = d * inv
    var ib = -b * inv
    var ic = -c * inv
    var id = a * inv
    var out = F6(
        Float32(ia),
        Float32(ib),
        Float32(ic),
        Float32(id),
        Float32(-(ia * tx + ib * ty)),
        Float32(-(ic * tx + id * ty)),
        0.0,
        0.0,
    )
    for k in range(6):
        if not isfinite(out[k]):
            return None
    return out


def layer_perspective(p: Primitive) -> Optional[F9]:
    """Extracts the row-major 3x3 projective homography from a perspective layer primitive
    (`params[3] == 5.0`)."""
    if p.params[3] != 5.0:
        return None
    return F9(
        p.border[0], p.border[1], p.uv[0],
        p.border[2], p.border[3], p.uv[1],
        p.fill[0], p.fill[1], p.fill[2],
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    )


def invert_homography(h: F9) -> Optional[D9]:
    """Inverts a row-major 3x3 homography in `f64`, or returns `None` if singular or non-finite."""
    for k in range(9):
        if not isfinite(h[k]):
            return None
    var h00 = Float64(h[0])
    var h01 = Float64(h[1])
    var h02 = Float64(h[2])
    var h10 = Float64(h[3])
    var h11 = Float64(h[4])
    var h12 = Float64(h[5])
    var h20 = Float64(h[6])
    var h21 = Float64(h[7])
    var h22 = Float64(h[8])
    var c00 = h11 * h22 - h12 * h21
    var c01 = h12 * h20 - h10 * h22
    var c02 = h10 * h21 - h11 * h20
    var c10 = h02 * h21 - h01 * h22
    var c11 = h00 * h22 - h02 * h20
    var c12 = h01 * h20 - h00 * h21
    var c20 = h01 * h12 - h02 * h11
    var c21 = h02 * h10 - h00 * h12
    var c22 = h00 * h11 - h01 * h10
    var t0 = h00 * c00
    var t1 = h01 * c01
    var t2 = h02 * c02
    var det = t0 + t1 + t2
    var scale = max(abs(t0) + abs(t1) + abs(t2), 1.0)
    if not isfinite(det) or not isfinite(scale) or abs(det) <= 1e-12 * scale:
        return None
    var inv = 1.0 / det
    var out = D9(
        c00 * inv, c10 * inv, c20 * inv,
        c01 * inv, c11 * inv, c21 * inv,
        c02 * inv, c12 * inv, c22 * inv,
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    )
    for k in range(9):
        if not isfinite(out[k]):
            return None
    return out


def unturn_perspective(inv: D9, qx: Float32, qy: Float32) -> Optional[F2]:
    """Maps screen-space point `q` through the inverse homography, or `None` when behind the
    camera plane (`inv_w <= PERSPECTIVE_W_EPS`)."""
    var x = Float64(qx)
    var y = Float64(qy)
    var inv_w = inv[6] * x + inv[7] * y + inv[8]
    if not isfinite(inv_w) or inv_w <= PERSPECTIVE_W_EPS:
        return None
    var ux = Float32((inv[0] * x + inv[1] * y + inv[2]) / inv_w)
    var uy = Float32((inv[3] * x + inv[4] * y + inv[5]) / inv_w)
    if not (isfinite(ux) and isfinite(uy)):
        return None
    return F2(ux, uy)


def homography_bounds_f64(r: F4, h: D9) -> Optional[F4]:
    """Upright bounds of edges `r` under `f64` row-major 3x3 homography `h`, clipping against
    `w >= PERSPECTIVE_W_EPS`."""
    for k in range(4):
        if not isfinite(r[k]):
            return None
    for k in range(9):
        if not isfinite(h[k]):
            return None
    var x0 = Float64(r[0])
    var y0 = Float64(r[1])
    var x1 = Float64(r[2])
    var y1 = Float64(r[3])
    var poly = List[D2]()
    poly.append(D2(x0, y0))
    poly.append(D2(x1, y0))
    poly.append(D2(x1, y1))
    poly.append(D2(x0, y1))
    var ws = List[Float64]()
    for k in range(4):
        ws.append(h[6] * poly[k][0] + h[7] * poly[k][1] + h[8])
    var clipped = List[D2]()
    var all_in = True
    var any_in = False
    for k in range(4):
        if ws[k] >= PERSPECTIVE_W_EPS:
            any_in = True
        else:
            all_in = False
    if all_in:
        for k in range(4):
            clipped.append(poly[k])
    elif any_in:
        var prev = poly[3]
        var prev_w = ws[3]
        var prev_in = prev_w >= PERSPECTIVE_W_EPS
        for k in range(4):
            var cur = poly[k]
            var cur_w = ws[k]
            var cur_in = cur_w >= PERSPECTIVE_W_EPS
            if cur_in != prev_in:
                var denom = cur_w - prev_w
                if abs(denom) > 0.0:
                    var t = min(max((PERSPECTIVE_W_EPS - prev_w) / denom, 0.0), 1.0)
                    clipped.append(D2(prev[0] + (cur[0] - prev[0]) * t, prev[1] + (cur[1] - prev[1]) * t))
            if cur_in:
                clipped.append(cur)
            prev = cur
            prev_w = cur_w
            prev_in = cur_in
    if len(clipped) == 0:
        return None
    var mx0 = Float64.max_finite
    var my0 = Float64.max_finite
    var mx1 = -Float64.max_finite
    var my1 = -Float64.max_finite
    for k in range(len(clipped)):
        var x = clipped[k][0]
        var y = clipped[k][1]
        var w = max(h[6] * x + h[7] * y + h[8], PERSPECTIVE_W_EPS)
        var qx = min(max((h[0] * x + h[1] * y + h[2]) / w, -MAX_PROJECTED_COORD), MAX_PROJECTED_COORD)
        var qy = min(max((h[3] * x + h[4] * y + h[5]) / w, -MAX_PROJECTED_COORD), MAX_PROJECTED_COORD)
        if not (isfinite(qx) and isfinite(qy)):
            return None
        mx0 = min(mx0, qx)
        my0 = min(my0, qy)
        mx1 = max(mx1, qx)
        my1 = max(my1, qy)
    return F4(Float32(mx0), Float32(my0), Float32(mx1), Float32(my1))


def perspective_bounds(r: F4, h: F9) -> F4:
    """Upright bounds of edges `r` under row-major 3x3 homography `h`, or `[0; 4]` if singular or
    entirely behind the camera."""
    if not Bool(invert_homography(h)):
        return F4(0.0)
    var fwd = D9()
    for k in range(9):
        fwd[k] = Float64(h[k])
    var bounds = homography_bounds_f64(r, fwd)
    return bounds.value() if bounds else F4(0.0)


def turned_bounds(r: F4, angle: Float32, p: F2) -> F4:
    """Upright bounds of edges `r` turned `angle` radians clockwise about `p`."""
    var sn = sinf(angle)
    var c = cosf(angle)
    var inf = Float32(1.0) / Float32(0.0)
    var out = F4(inf, inf, -inf, -inf)
    var xs = F4(r[0], r[2], r[0], r[2])
    var ys = F4(r[1], r[1], r[3], r[3])
    for k in range(4):
        var dx = xs[k] - p[0]
        var dy = ys[k] - p[1]
        var qx = p[0] + c * dx - sn * dy
        var qy = p[1] + sn * dx + c * dy
        out = F4(fmin(out[0], qx), fmin(out[1], qy), fmax(out[2], qx), fmax(out[3], qy))
    return out


def _union(mut a: F4, b: F4):
    if b[2] <= b[0] or b[3] <= b[1]:
        return
    if a[2] <= a[0] or a[3] <= a[1]:
        a = b
        return
    a = F4(fmin(a[0], b[0]), fmin(a[1], b[1]), fmax(a[2], b[2]), fmax(a[3], b[3]))


def _clamp_band(rect: F4, uv: F4, b: F4) -> F4:
    var x0 = fmax(b[0], rect[0] + uv[0])
    var y0 = fmax(b[1], rect[1] + uv[1])
    var x1 = fmax(fmin(b[2], rect[0] - uv[2]), x0)
    var y1 = fmax(fmin(b[3], rect[1] + uv[3]), y0)
    return F4(x0, y0, x1, y1)


def primitive_layer_bounds(p: Primitive) -> F4:
    """Device-pixel bounds `[x0, y0, x1, y1]` a non-scope primitive contributes to an enclosing
    uncached layer (`render/instance/bounds.rs` `layer_bounds_non_scope`)."""
    var kind = -1
    var raw = p.params[1]
    if isfinite(raw) and raw >= 0.0 and raw <= 13.0 and raw == floorf(raw):
        kind = Int(raw)
    var b: F4
    if kind == 2:
        if p.params[0] != 0.0:
            var sn = sinf(p.params[0])
            var cs = cosf(p.params[0])
            var w = abs(cs) * p.rect[2] + abs(sn) * p.rect[3]
            var h = abs(sn) * p.rect[2] + abs(cs) * p.rect[3]
            var x0 = p.rect[0] + (p.rect[2] - w) * 0.5
            var y0 = p.rect[1] + (p.rect[3] - h) * 0.5
            b = F4(x0, y0, x0 + w, y0 + h)
        else:
            b = F4(p.rect[0], p.rect[1], p.rect[0] + p.rect[2], p.rect[1] + p.rect[3])
    else:
        var grow: Float32
        if kind == 0 or kind == 4 or kind == 10 or kind == 11:
            grow = 1.0 + p.params[2] * 2.0
        elif kind == 1:
            grow = 1.0 + p.params[2] * 3.0
        elif kind == 12:
            grow = 1.0 + p.params[2]
        else:
            # Inset (3), Segment (5), Triangle (6), Image (7, whose `params[2]` is a flags bitmask),
            # BackdropBlur (13), intermediate layers (8, 9) and unknown kinds grow by a flat 1 px.
            grow = 1.0
        var grown = F4(
            p.rect[0] - grow,
            p.rect[1] - grow,
            p.rect[0] + p.rect[2] + grow,
            p.rect[1] + p.rect[3] + grow,
        )
        if (kind == 0 or kind == 1) and p.uv[2] < 0.0:
            b = _clamp_band(p.rect, p.uv, grown)
        else:
            b = grown
    return F4(
        fmax(b[0], p.clip[0]),
        fmax(b[1], p.clip[1]),
        fmin(b[2], p.clip[2]),
        fmin(b[3], p.clip[3]),
    )


def plan_scope(primitives: List[Primitive], start: Int, close: Int, parent: LayerCtx) -> PlannedScope:
    """Plans a layer scope at `start` (`close` is its matching kind 9) matching `layers.rs`."""
    ref p = primitives[start]
    var has_affine = p.params[3] == 3.0
    var affine = F6(p.border[0], p.border[1], p.border[2], p.border[3], p.uv[0], p.uv[1], 0.0, 0.0)
    var perspective = layer_perspective(p)
    var has_persp = Bool(perspective)
    var persp = perspective.value() if perspective else F9(0.0)
    var persp_inv: Optional[D9] = None
    if has_persp:
        persp_inv = invert_homography(persp)
    var has_turn = False
    var turn_angle: Float32 = 0.0
    var turn_pivot = F2(0.0)
    if not (has_affine or has_persp) and Bool(p.turn) and p.turn.value()[0] != 0.0:
        var t = p.turn.value()
        has_turn = True
        turn_angle = t[0]
        turn_pivot = F2(t[1], t[2])
    var affine_inv: Optional[F6] = None
    if has_affine:
        affine_inv = invert_affine(affine)
    var singular = (has_affine and not affine_inv) or (has_persp and not persp_inv)
    var free = has_affine or has_persp or has_turn or parent.free
    var frame = F4(0.0)
    if singular:
        frame = F4(0.0)
    elif free:
        var outer = parent.frame if parent.free else F4(0.0, 0.0, Float32(parent.vw), Float32(parent.vh))
        var shown = F4(
            fmax(outer[0], p.clip[0]),
            fmax(outer[1], p.clip[1]),
            fmin(outer[2], p.clip[2]),
            fmin(outer[3], p.clip[3]),
        )
        var shown_ok = shown[2] > shown[0] and shown[3] > shown[1]
        if has_persp and shown_ok:
            var bounds = homography_bounds_f64(shown, persp_inv.value())
            frame = bounds.value() if bounds else F4(0.0)
        elif has_affine and shown_ok:
            frame = affine_bounds(shown, affine_inv.value()) if affine_inv else F4(0.0)
        elif has_turn and shown_ok:
            frame = turned_bounds(shown, -turn_angle, turn_pivot)
        else:
            frame = shown
    var limit = NO_CLIP() if parent.free else parent.limit
    var child_limit: F4
    if free:
        child_limit = NO_CLIP()
    else:
        child_limit = F4(
            fmax(p.clip[0], limit[0]),
            fmax(p.clip[1], limit[1]),
            fmin(p.clip[2], limit[2]),
            fmin(p.clip[3], limit[3]),
        )
    var child_ctx = LayerCtx(parent.vw, parent.vh, child_limit, free, frame)

    var cached = p.params[3] == 1.0
    var edges = F4(p.rect[0], p.rect[1], p.rect[0] + p.rect[2], p.rect[1] + p.rect[3])
    if not cached:
        var cursor = start + 1
        while cursor < close:
            ref child = primitives[cursor]
            if child.params[1] == 8.0:
                var sub_close = find_layer_close(primitives, cursor, close)
                var sub = plan_scope(primitives, cursor, sub_close, child_ctx)
                _union(edges, sub.outer)
                cursor = sub_close + 1
            elif child.params[1] == 9.0:
                cursor += 1
            else:
                _union(edges, primitive_layer_bounds(child))
                cursor += 1

    var vis: F4
    if free:
        vis = F4(
            floorf(fmax(edges[0], frame[0])),
            floorf(fmax(edges[1], frame[1])),
            ceilf(fmin(edges[2], frame[2])),
            ceilf(fmin(edges[3], frame[3])),
        )
    else:
        vis = F4(
            floorf(fmax(fmax(edges[0], fmax(p.clip[0], limit[0])), 0.0)),
            floorf(fmax(fmax(edges[1], fmax(p.clip[1], limit[1])), 0.0)),
            ceilf(fmin(fmin(edges[2], fmin(p.clip[2], limit[2])), Float32(parent.vw))),
            ceilf(fmin(fmin(edges[3], fmin(p.clip[3], limit[3])), Float32(parent.vh))),
        )

    var visible = True
    var target_edges = vis
    if cached:
        if vis[2] <= vis[0] or vis[3] <= vis[1]:
            visible = False
        var full = F4(floorf(edges[0]), floorf(edges[1]), ceilf(edges[2]), ceilf(edges[3]))
        if full[2] - full[0] <= MAX_CACHE_DIM and full[3] - full[1] <= MAX_CACHE_DIM:
            target_edges = full
        else:
            target_edges = vis
    if singular or target_edges[2] <= target_edges[0] or target_edges[3] <= target_edges[1]:
        visible = False

    var nonempty = target_edges[2] > target_edges[0] and target_edges[3] > target_edges[1]
    var outer = target_edges
    if has_persp:
        if not singular and nonempty:
            outer = perspective_bounds(target_edges, persp)
    elif has_affine:
        if not singular and nonempty:
            outer = affine_bounds(target_edges, affine)
    elif has_turn:
        if nonempty:
            outer = turned_bounds(target_edges, turn_angle, turn_pivot)

    var target = I4(
        _clamp_i32(target_edges[0]),
        _clamp_i32(target_edges[1]),
        _clamp_i32(target_edges[2]),
        _clamp_i32(target_edges[3]),
    )
    return PlannedScope(child_ctx, target_edges, target, outer, visible)


def _clamp_i32(v: Float32) -> Int32:
    """Rust `v.clamp(i32::MIN as f32, i32::MAX as f32) as i32`, with NaN as zero."""
    if isnan_f32(v):
        return 0
    if v >= 2147483647.0:
        return 2147483647
    if v <= -2147483648.0:
        return -2147483648
    return Int32(v)


def isnan_f32(v: Float32) -> Bool:
    return v != v


def test_non_image_layer_bounds_stay_unchanged() raises:
    assert_equal(primitive_layer_bounds(_prim(0.0, 0.0, 3.0)), F4(13.0, 23.0, 67.0, 87.0))
    assert_equal(primitive_layer_bounds(_prim(1.0, 0.0, 4.0)), F4(7.0, 17.0, 73.0, 93.0))
    assert_equal(primitive_layer_bounds(_prim(2.0, 0.0, 5.0)), F4(20.0, 30.0, 60.0, 80.0))
    var inset_kinds: List[Float32] = [3.0, 5.0, 6.0]
    for kind in inset_kinds:
        assert_equal(primitive_layer_bounds(_prim(kind, 0.0, 9.0)), F4(19.0, 29.0, 61.0, 81.0))
    var radial_kinds: List[Float32] = [4.0, 10.0, 11.0]
    for kind in radial_kinds:
        assert_equal(primitive_layer_bounds(_prim(kind, 0.0, 2.5)), F4(14.0, 24.0, 66.0, 86.0))
    assert_equal(primitive_layer_bounds(_prim(12.0, 0.0, 6.0)), F4(13.0, 23.0, 67.0, 87.0))
    var banded = _prim(1.0, 0.0, 10.0)
    banded.uv = F4(2.0, 4.0, -30.0, 40.0)
    assert_equal(primitive_layer_bounds(banded), F4(22.0, 34.0, 50.0, 70.0))


def test_image_flags_backdrop_blur_and_unknown_kinds_grow_by_flat_one() raises:
    assert_equal(primitive_layer_bounds(_prim(7.0, 0.0, 7.0)), F4(19.0, 29.0, 61.0, 81.0))
    assert_equal(primitive_layer_bounds(_prim(13.0, 6.0, 12.0)), F4(19.0, 29.0, 61.0, 81.0))
    var bads: List[Float32] = [-1.0, 1.5, 14.0, 99.0]
    for bad in bads:
        var p = _prim(bad, 0.0, 10.0)
        p.uv = F4(2.0, 4.0, -30.0, 40.0)
        assert_equal(primitive_layer_bounds(p), F4(19.0, 29.0, 61.0, 81.0))


def test_plan_scope_ignores_empty_declared_rect_when_unioning_children() raises:
    var open = _prim(8.0, 0.0, 4.0)
    open.rect = F4(0.0)
    var child = _prim(0.0, 0.0, 0.0)
    child.rect = F4(500.0, 500.0, 40.0, 40.0)
    var close = _prim(9.0, 0.0, 0.0)
    close.rect = F4(0.0)

    var prims: List[Primitive] = [open.copy(), child.copy(), close.copy()]
    var scope = plan_scope(prims, 0, 2, LayerCtx.root(1024, 1024))
    assert_true(scope.visible)
    assert_equal(scope.target, I4(499, 499, 541, 541))
    assert_equal(scope.outer, F4(499.0, 499.0, 541.0, 541.0))

    var offset_open = open.copy()
    offset_open.rect = F4(20.0, 20.0, 0.0, 0.0)
    var offset_prims: List[Primitive] = [offset_open^, child.copy(), close.copy()]
    var offset_scope = plan_scope(offset_prims, 0, 2, LayerCtx.root(1024, 1024))
    assert_true(offset_scope.visible)
    assert_equal(offset_scope.target, I4(499, 499, 541, 541))

    var empty_prims: List[Primitive] = [open^, close^]
    var empty_scope = plan_scope(empty_prims, 0, 1, LayerCtx.root(1024, 1024))
    assert_false(empty_scope.visible)


def test_plan_scope_preserves_exact_f32_target_edges_and_clamps_i32_target() raises:
    var open = _prim(8.0, 0.0, 0.0)
    open.rect = F4(0.0)
    open.params[3] = 3.0
    open.border = F4(1e-8, 0.0, 0.0, 1.0)

    var child = _prim(0.0, 0.0, 0.0)
    child.rect = F4(3_000_000_000.0, 10.0, 512.0, 20.0)
    child.clip = F4(-4e9, -4e9, 4e9, 4e9)

    var close = _prim(9.0, 0.0, 0.0)
    close.rect = F4(0.0)

    var pos: List[Primitive] = [open.copy(), child.copy(), close.copy()]
    var scope = plan_scope(pos, 0, 2, LayerCtx.root(64, 64))
    assert_true(scope.visible)
    assert_equal(scope.target_edges, F4(3_000_000_000.0, 9.0, 3_000_000_512.0, 31.0))
    assert_equal(scope.target, I4(2147483647, 9, 2147483647, 31))

    open.border = F4(-1e-8, 0.0, 0.0, 1.0)
    child.rect = F4(-3_000_000_512.0, 10.0, 512.0, 20.0)
    var neg: List[Primitive] = [open^, child^, close^]
    var neg_scope = plan_scope(neg, 0, 2, LayerCtx.root(64, 64))
    assert_true(neg_scope.visible)
    assert_equal(neg_scope.target_edges, F4(-3_000_000_512.0, 9.0, -3_000_000_000.0, 31.0))
    assert_equal(neg_scope.target, I4(-2147483648, 9, -2147483648, 31))


def _prim(kind: Float32, p0: Float32, p2: Float32) -> Primitive:
    return Primitive(
        0,
        String(""),
        F4(20.0, 30.0, 40.0, 50.0),
        F4(0.0),
        F4(1.0),
        F4(0.0),
        F4(p0, kind, p2, 0.0),
        F4(0.0),
        NO_CLIP(),
        F4(0.0),
        None,
        None,
        None,
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
