# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/homography.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure f64 3x3 projective homography math for perspective-rotated isolated layers.

Matrices are row-major `[h00, h01, h02, h10, h11, h12, h20, h21, h22]` in device pixels.
Rust `[f32; 9]` is `Mat9f`, `[f64; 9]` is `Mat9d`; `Option<..>` is `Optional[..]`.
"""
from std.math import inf, isfinite
from rune_paint.types import V4

comptime LAYER_PERSPECTIVE_PARAM: Float32 = 5.0
comptime PERSPECTIVE_W_EPS: Float64 = 1e-6
comptime SINGULAR_DET_REL: Float64 = 1e-12
comptime MAX_PROJECTED_COORD: Float64 = 1e7

comptime Mat9f = SIMD[DType.float32, 16]
comptime Mat9d = SIMD[DType.float64, 16]


@always_inline
def m9f(a: Float32, b: Float32, c: Float32, d: Float32, e: Float32, f: Float32, g: Float32, h: Float32, i: Float32) -> Mat9f:
    """Row-major 3x3 f32 matrix (lanes 9..15 are zero)."""
    return Mat9f(a, b, c, d, e, f, g, h, i, 0, 0, 0, 0, 0, 0, 0)


@always_inline
def m9d(a: Float64, b: Float64, c: Float64, d: Float64, e: Float64, f: Float64, g: Float64, h: Float64, i: Float64) -> Mat9d:
    """Row-major 3x3 f64 matrix (lanes 9..15 are zero)."""
    return Mat9d(a, b, c, d, e, f, g, h, i, 0, 0, 0, 0, 0, 0, 0)


def _all_finite_f32(h: Mat9f) -> Bool:
    for k in range(9):
        if not isfinite(h[k]):
            return False
    return True


def _all_finite_f64(h: Mat9d) -> Bool:
    for k in range(9):
        if not isfinite(h[k]):
            return False
    return True


@always_inline
def _clamp64(v: Float64, lo: Float64, hi: Float64) -> Float64:
    """Rust `f64::clamp` for non-NaN bounds: NaN passes through unchanged."""
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def invert_homography_3x3(h: Mat9f) -> Optional[Mat9d]:
    """Exact scaled inverse `adj(H) / det(H)` in f64; None when non-finite or singular."""
    if not _all_finite_f32(h):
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
    var scale = max(abs(t0) + abs(t1) + abs(t2), Float64(1.0))
    if not isfinite(det) or not isfinite(scale) or abs(det) <= SINGULAR_DET_REL * scale:
        return None
    var inv_det = 1.0 / det
    var out = m9d(
        c00 * inv_det, c10 * inv_det, c20 * inv_det,
        c01 * inv_det, c11 * inv_det, c21 * inv_det,
        c02 * inv_det, c12 * inv_det, c22 * inv_det,
    )
    if not _all_finite_f64(out):
        return None
    return out


def unturn_point_3x3(h: Mat9f, qx: Float32, qy: Float32) -> Optional[SIMD[DType.float32, 2]]:
    """Maps device point `q` back through the exact inverse of `h`; None if singular, non-finite,
    or the preimage lies at/behind the camera plane."""
    if not isfinite(qx) or not isfinite(qy):
        return None
    var inv_opt = invert_homography_3x3(h)
    if not inv_opt:
        return None
    var inv = inv_opt.value()
    var x = Float64(qx)
    var y = Float64(qy)
    var inv_w = inv[6] * x + inv[7] * y + inv[8]
    if not isfinite(inv_w) or inv_w <= PERSPECTIVE_W_EPS:
        return None
    var ux = Float32((inv[0] * x + inv[1] * y + inv[2]) / inv_w)
    var uy = Float32((inv[3] * x + inv[4] * y + inv[5]) / inv_w)
    if not isfinite(ux) or not isfinite(uy):
        return None
    return SIMD[DType.float32, 2](ux, uy)


@fieldwise_init
struct _Vert(Copyable, ImplicitlyCopyable):
    """Homogeneous vertex (x, y, w) in f64."""
    var x: Float64
    var y: Float64
    var w: Float64


def homography_bounds_f64(r: V4, h: Mat9d) -> Optional[V4]:
    """Upright AABB of rect edges `r` under f64 homography `h`, clipped against
    `w >= PERSPECTIVE_W_EPS` (Sutherland-Hodgman). None if inverted, all behind the camera, or
    non-finite."""
    for k in range(4):
        if not isfinite(r[k]):
            return None
    if not _all_finite_f64(h):
        return None
    if r[2] < r[0] or r[3] < r[1]:
        return None
    var px = SIMD[DType.float64, 4](Float64(r[0]), Float64(r[2]), Float64(r[2]), Float64(r[0]))
    var py = SIMD[DType.float64, 4](Float64(r[1]), Float64(r[1]), Float64(r[3]), Float64(r[3]))
    var verts = List[_Vert]()
    for k in range(4):
        var x = px[k]
        var y = py[k]
        var v = _Vert(x, y, h[6] * x + h[7] * y + h[8])
        if not isfinite(v.w):
            return None
        verts.append(v)
    var clipped = List[_Vert]()
    var all_in = True
    var any_in = False
    for k in range(4):
        if verts[k].w >= PERSPECTIVE_W_EPS:
            any_in = True
        else:
            all_in = False
    if all_in:
        clipped = verts.copy()
    elif any_in:
        var prev = verts[3].copy()
        var prev_in = prev.w >= PERSPECTIVE_W_EPS
        for k in range(4):
            var cur = verts[k].copy()
            var cur_in = cur.w >= PERSPECTIVE_W_EPS
            if cur_in != prev_in:
                var prev_w = prev.w
                var cur_w = cur.w
                var raw_num = PERSPECTIVE_W_EPS - prev_w
                var raw_denom = cur_w - prev_w
                var num: Float64
                var denom: Float64
                if isfinite(raw_num) and isfinite(raw_denom):
                    num = raw_num
                    denom = raw_denom
                else:
                    num = 0.5 * PERSPECTIVE_W_EPS - 0.5 * prev_w
                    denom = 0.5 * cur_w - 0.5 * prev_w
                if abs(denom) > 0.0:
                    var t = _clamp64(num / denom, 0.0, 1.0)
                    clipped.append(
                        _Vert(
                            prev.x + (cur.x - prev.x) * t,
                            prev.y + (cur.y - prev.y) * t,
                            PERSPECTIVE_W_EPS,
                        )
                    )
            if cur_in:
                clipped.append(cur.copy())
            prev = cur.copy()
            prev_in = cur_in
    if len(clipped) == 0:
        return None
    var x0 = inf[DType.float64]()
    var y0 = inf[DType.float64]()
    var x1 = -inf[DType.float64]()
    var y1 = -inf[DType.float64]()
    for k in range(len(clipped)):
        var x = clipped[k].x
        var y = clipped[k].y
        var w = clipped[k].w
        var qx = _clamp64((h[0] * x + h[1] * y + h[2]) / w, -MAX_PROJECTED_COORD, MAX_PROJECTED_COORD)
        var qy = _clamp64((h[3] * x + h[4] * y + h[5]) / w, -MAX_PROJECTED_COORD, MAX_PROJECTED_COORD)
        if not isfinite(qx) or not isfinite(qy):
            return None
        x0 = min(x0, qx)
        y0 = min(y0, qy)
        x1 = max(x1, qx)
        y1 = max(y1, qy)
    return V4(Float32(x0), Float32(y0), Float32(x1), Float32(y1))


def perspective_bounds(r: V4, h: Mat9f) -> V4:
    """Upright bounds under f32 homography `h`; zeros if singular, non-finite or fully behind."""
    if not invert_homography_3x3(h):
        return V4(0)
    var h64 = m9d(
        Float64(h[0]), Float64(h[1]), Float64(h[2]), Float64(h[3]), Float64(h[4]),
        Float64(h[5]), Float64(h[6]), Float64(h[7]), Float64(h[8]),
    )
    var b = homography_bounds_f64(r, h64)
    if not b:
        return V4(0)
    return b.value()


def mul_homography_3x3(a: Mat9f, b: Mat9f) -> Mat9f:
    """`a * b` in f64, collapsing any non-finite entry to the zero matrix."""
    var out = Mat9f(0)
    for row in range(3):
        var r = row * 3
        for col in range(3):
            var v = Float32(
                Float64(a[r]) * Float64(b[col])
                + Float64(a[r + 1]) * Float64(b[3 + col])
                + Float64(a[r + 2]) * Float64(b[6 + col])
            )
            if not isfinite(v):
                return Mat9f(0)
            out[r + col] = v
    return out


def translate_homography_3x3(h: Mat9f, dx: Float32, dy: Float32) -> Mat9f:
    """`T(dx, dy) * H * T(-dx, -dy)` in f64, no division by h22."""
    var h00 = Float64(h[0])
    var h01 = Float64(h[1])
    var h02 = Float64(h[2])
    var h10 = Float64(h[3])
    var h11 = Float64(h[4])
    var h12 = Float64(h[5])
    var h20 = Float64(h[6])
    var h21 = Float64(h[7])
    var h22 = Float64(h[8])
    var fx = Float64(dx)
    var fy = Float64(dy)
    var n22 = h22 - h20 * fx - h21 * fy
    var out = m9f(
        Float32(h00 + fx * h20),
        Float32(h01 + fx * h21),
        Float32(h02 - h00 * fx - h01 * fy + fx * n22),
        Float32(h10 + fy * h20),
        Float32(h11 + fy * h21),
        Float32(h12 - h10 * fx - h11 * fy + fy * n22),
        Float32(h20),
        Float32(h21),
        Float32(n22),
    )
    if _all_finite_f32(out):
        return out
    return Mat9f(0)


def homography_jacobian_2x2(h: Mat9f, px: Float32, py: Float32) -> SIMD[DType.float64, 4]:
    """Local 2x2 Jacobian `[j00, j01, j10, j11]` of `h` at device point `p`."""
    if not _all_finite_f32(h) or not isfinite(px) or not isfinite(py):
        return SIMD[DType.float64, 4](0)
    var h00 = Float64(h[0])
    var h01 = Float64(h[1])
    var h02 = Float64(h[2])
    var h10 = Float64(h[3])
    var h11 = Float64(h[4])
    var h12 = Float64(h[5])
    var h20 = Float64(h[6])
    var h21 = Float64(h[7])
    var h22 = Float64(h[8])
    if h20 == 0.0 and h21 == 0.0 and h22 == 1.0:
        return SIMD[DType.float64, 4](h00, h01, h10, h11)
    var x = Float64(px)
    var y = Float64(py)
    var w = h20 * x + h21 * y + h22
    if not isfinite(w) or w <= PERSPECTIVE_W_EPS:
        return SIMD[DType.float64, 4](0)
    var sx = (h00 * x + h01 * y + h02) / w
    var sy = (h10 * x + h11 * y + h12) / w
    var inv_w = 1.0 / w
    var out = SIMD[DType.float64, 4](
        (h00 - sx * h20) * inv_w,
        (h01 - sx * h21) * inv_w,
        (h10 - sy * h20) * inv_w,
        (h11 - sy * h21) * inv_w,
    )
    for k in range(4):
        if not isfinite(out[k]):
            return SIMD[DType.float64, 4](0)
    return out


def perspective_approx_affine(h: Mat9f) -> SIMD[DType.float32, 8]:
    """First-order 2x3 affine approximation `[a, b, c, d, tx, ty]` at the normalized origin."""
    var identity = SIMD[DType.float32, 8](1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0)
    var h22 = Float64(h[8])
    if not isfinite(h22) or abs(h22) <= PERSPECTIVE_W_EPS:
        return identity
    var inv = 1.0 / h22
    var out = SIMD[DType.float32, 8](
        Float32(Float64(h[0]) * inv),
        Float32(Float64(h[1]) * inv),
        Float32(Float64(h[3]) * inv),
        Float32(Float64(h[4]) * inv),
        Float32(Float64(h[2]) * inv),
        Float32(Float64(h[5]) * inv),
        0.0,
        0.0,
    )
    for k in range(6):
        if not isfinite(out[k]):
            return identity
    return out
