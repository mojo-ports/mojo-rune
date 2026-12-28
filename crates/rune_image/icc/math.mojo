# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/icc/math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Colorimetric linear algebra, Bradford adaptation, CIE Lab/XYZ D50 PCS conversion, canonical
sRGB / Display P3 matrices, colorant-to-XYZ, and CLUT interpolation for the first-party ICC engine
(step 73.7).

Deviations (Mojo 1.3 has no fixed arrays here and no closures):
- Rust `[[f64; 3]; 3]` is `Mat3`: nine lanes of a `SIMD[float64, 16]`, row-major, element (r, c)
  at lane `3*r + c`. `Mat3f` is the `f32` twin.
- Rust `[f64; 3]` is `Vec3` and `[f32; 3]` (or 4 inputs for CMYK) is `Vec4f`: 4 SIMD lanes, lanes
  0..2 carry the values, lane 3 is zero or ignored.
- Rust `Option<T>` is `Optional[T]`; `expect` becomes `.value()`.
- Rust closures (`inv_f`, `f`, `at`, `lerp3`, `interp_y_k`) become module-level helper defs.
- Rust `clamp(0.0, 1.0)` is `min(max(v, 0), 1)`; this differs only for NaN input.
- Float32 constants are formed in Float32 (as Rust does for `f32` consts), not in Float64.
"""

from std.math import cbrt, isfinite


comptime Vec3 = SIMD[DType.float64, 4]
comptime Vec4f = SIMD[DType.float32, 4]


struct Mat3(Copyable, ImplicitlyCopyable):
    """3x3 `f64` matrix, row-major in lanes 0..8 of `e` (lanes 9..15 unused)."""

    var e: SIMD[DType.float64, 16]

    def __init__(out self):
        self.e = SIMD[DType.float64, 16](0.0)

    def at(self, r: Int, c: Int) -> Float64:
        return self.e[3 * r + c]

    def set(mut self, r: Int, c: Int, v: Float64):
        self.e[3 * r + c] = v


struct Mat3f(Copyable, ImplicitlyCopyable):
    """3x3 `f32` matrix for hot per-pixel transforms, same lane layout as `Mat3`."""

    var e: SIMD[DType.float32, 16]

    def __init__(out self):
        self.e = SIMD[DType.float32, 16](0.0)

    def at(self, r: Int, c: Int) -> Float32:
        return self.e[3 * r + c]

    def set(mut self, r: Int, c: Int, v: Float32):
        self.e[3 * r + c] = v


def mat3_rows(r0: Vec3, r1: Vec3, r2: Vec3) -> Mat3:
    """Builds a `Mat3` from its three rows (Rust `[[..], [..], [..]]` literal)."""
    var m = Mat3()
    for c in range(3):
        m.set(0, c, r0[c])
        m.set(1, c, r1[c])
        m.set(2, c, r2[c])
    return m


def d50_xyz() -> Vec3:
    """Standard ICC PCS D50 illuminant (`s15Fixed16`: 0xF6D6, 0x10000, 0xD32D)."""
    return Vec3(Float64(0xF6D6) / 65536.0, 1.0, Float64(0xD32D) / 65536.0, 0.0)


def d65_xy() -> Tuple[Float64, Float64]:
    """CIE D65 chromaticity (x = 0.3127, y = 0.3290)."""
    return (0.3127, 0.3290)


def bradford() -> Mat3:
    """Bradford cone-response transform `M_BFD` (ICC.1-2022 Annex E.3)."""
    return mat3_rows(
        Vec3(0.8951, 0.2664, -0.1614, 0.0),
        Vec3(-0.7502, 1.7135, 0.0367, 0.0),
        Vec3(0.0389, -0.0685, 1.0296, 0.0),
    )


def xy_to_xyz(x: Float64, y: Float64) -> Optional[Vec3]:
    """CIE `(x, y)` chromaticity to `XYZ` normalized to `Y = 1.0`; None when non-finite or y ~ 0."""
    if not isfinite(x) or not isfinite(y) or y <= 1e-9:
        return Optional[Vec3]()
    return Optional[Vec3](Vec3(x / y, 1.0, (1.0 - x - y) / y, 0.0))


def mat3_mul(a: Mat3, b: Mat3) -> Mat3:
    """`a * b` for 3x3 matrices."""
    var out = Mat3()
    for r in range(3):
        for c in range(3):
            out.set(r, c, a.at(r, 0) * b.at(0, c) + a.at(r, 1) * b.at(1, c) + a.at(r, 2) * b.at(2, c))
    return out


def mat3_vec(m: Mat3, v: Vec3) -> Vec3:
    """Matrix times 3-vector."""
    return Vec3(
        m.at(0, 0) * v[0] + m.at(0, 1) * v[1] + m.at(0, 2) * v[2],
        m.at(1, 0) * v[0] + m.at(1, 1) * v[1] + m.at(1, 2) * v[2],
        m.at(2, 0) * v[0] + m.at(2, 1) * v[1] + m.at(2, 2) * v[2],
        0.0,
    )


def mat3f_vec(m: Mat3f, v: Vec4f) -> Vec4f:
    """Matrix times 3-vector, `f32`."""
    return Vec4f(
        m.at(0, 0) * v[0] + m.at(0, 1) * v[1] + m.at(0, 2) * v[2],
        m.at(1, 0) * v[0] + m.at(1, 1) * v[1] + m.at(1, 2) * v[2],
        m.at(2, 0) * v[0] + m.at(2, 1) * v[1] + m.at(2, 2) * v[2],
        0.0,
    )


def mat3_det(m: Mat3) -> Float64:
    """Determinant of a 3x3 matrix."""
    return (
        m.at(0, 0) * (m.at(1, 1) * m.at(2, 2) - m.at(1, 2) * m.at(2, 1))
        - m.at(0, 1) * (m.at(1, 0) * m.at(2, 2) - m.at(1, 2) * m.at(2, 0))
        + m.at(0, 2) * (m.at(1, 0) * m.at(2, 1) - m.at(1, 1) * m.at(2, 0))
    )


def _all_finite(m: Mat3) -> Bool:
    for i in range(9):
        if not isfinite(m.e[i]):
            return False
    return True


def mat3_inv(m: Mat3) -> Optional[Mat3]:
    """Inverse of a 3x3 matrix; None if singular or non-finite."""
    var det = mat3_det(m)
    if not isfinite(det) or abs(det) < 1e-12:
        return Optional[Mat3]()
    var inv_det = 1.0 / det
    var out = mat3_rows(
        Vec3(
            (m.at(1, 1) * m.at(2, 2) - m.at(1, 2) * m.at(2, 1)) * inv_det,
            (m.at(0, 2) * m.at(2, 1) - m.at(0, 1) * m.at(2, 2)) * inv_det,
            (m.at(0, 1) * m.at(1, 2) - m.at(0, 2) * m.at(1, 1)) * inv_det,
            0.0,
        ),
        Vec3(
            (m.at(1, 2) * m.at(2, 0) - m.at(1, 0) * m.at(2, 2)) * inv_det,
            (m.at(0, 0) * m.at(2, 2) - m.at(0, 2) * m.at(2, 0)) * inv_det,
            (m.at(0, 2) * m.at(1, 0) - m.at(0, 0) * m.at(1, 2)) * inv_det,
            0.0,
        ),
        Vec3(
            (m.at(1, 0) * m.at(2, 1) - m.at(1, 1) * m.at(2, 0)) * inv_det,
            (m.at(0, 1) * m.at(2, 0) - m.at(0, 0) * m.at(2, 1)) * inv_det,
            (m.at(0, 0) * m.at(1, 1) - m.at(0, 1) * m.at(1, 0)) * inv_det,
            0.0,
        ),
    )
    if _all_finite(out):
        return Optional[Mat3](out)
    return Optional[Mat3]()


def mat3_to_f32(m: Mat3) -> Mat3f:
    """Casts an `f64` matrix to `f32`."""
    var out = Mat3f()
    for r in range(3):
        for c in range(3):
            out.set(r, c, Float32(m.at(r, c)))
    return out


def bradford_adapt(src_white: Vec3, dst_white: Vec3) -> Optional[Mat3]:
    """Bradford chromatic adaptation matrix mapping `src_white` to `dst_white`."""
    var bfd = bradford()
    var bfd_inv_opt = mat3_inv(bfd)
    if not bfd_inv_opt:
        return Optional[Mat3]()
    var bfd_inv = bfd_inv_opt.value()
    var src_cone = mat3_vec(bfd, src_white)
    var dst_cone = mat3_vec(bfd, dst_white)
    for i in range(3):
        if not isfinite(src_cone[i]) or abs(src_cone[i]) < 1e-12:
            return Optional[Mat3]()
        if not isfinite(dst_cone[i]):
            return Optional[Mat3]()
    var scale = mat3_rows(
        Vec3(dst_cone[0] / src_cone[0], 0.0, 0.0, 0.0),
        Vec3(0.0, dst_cone[1] / src_cone[1], 0.0, 0.0),
        Vec3(0.0, 0.0, dst_cone[2] / src_cone[2], 0.0),
    )
    return Optional[Mat3](mat3_mul(bfd_inv, mat3_mul(scale, bfd)))


def rgb_to_xyz_d50(
    r_xy: Tuple[Float64, Float64],
    g_xy: Tuple[Float64, Float64],
    b_xy: Tuple[Float64, Float64],
    white_xy: Tuple[Float64, Float64],
) -> Optional[Mat3]:
    """D50-adapted RGB-to-XYZ 3x3 matrix for the given RGB chromaticities and white point."""
    var r_opt = xy_to_xyz(r_xy[0], r_xy[1])
    var g_opt = xy_to_xyz(g_xy[0], g_xy[1])
    var b_opt = xy_to_xyz(b_xy[0], b_xy[1])
    var w_opt = xy_to_xyz(white_xy[0], white_xy[1])
    if not r_opt or not g_opt or not b_opt or not w_opt:
        return Optional[Mat3]()
    var r = r_opt.value()
    var g = g_opt.value()
    var b = b_opt.value()
    var w = w_opt.value()
    var primaries = mat3_rows(
        Vec3(r[0], g[0], b[0], 0.0),
        Vec3(r[1], g[1], b[1], 0.0),
        Vec3(r[2], g[2], b[2], 0.0),
    )
    var inv_p_opt = mat3_inv(primaries)
    if not inv_p_opt:
        return Optional[Mat3]()
    var s = mat3_vec(inv_p_opt.value(), w)
    var m_native = mat3_rows(
        Vec3(r[0] * s[0], g[0] * s[1], b[0] * s[2], 0.0),
        Vec3(r[1] * s[0], g[1] * s[1], b[1] * s[2], 0.0),
        Vec3(r[2] * s[0], g[2] * s[1], b[2] * s[2], 0.0),
    )
    var adapt_opt = bradford_adapt(w, d50_xyz())
    if not adapt_opt:
        return Optional[Mat3]()
    return Optional[Mat3](mat3_mul(adapt_opt.value(), m_native))


def srgb_to_xyz_d50() -> Mat3:
    """Canonical sRGB (IEC 61966-2-1 / BT.709) D50-adapted linear RGB to PCS XYZ matrix."""
    return rgb_to_xyz_d50((0.64, 0.33), (0.30, 0.60), (0.15, 0.06), d65_xy()).value()


def xyz_d50_to_srgb() -> Mat3:
    """Canonical sRGB PCS XYZ D50 to linear sRGB matrix."""
    return mat3_inv(srgb_to_xyz_d50()).value()


def display_p3_to_xyz_d50() -> Mat3:
    """Canonical Display P3 (SMPTE EG 432-1, D65) D50-adapted linear RGB to PCS XYZ matrix."""
    return rgb_to_xyz_d50((0.68, 0.32), (0.265, 0.69), (0.15, 0.06), d65_xy()).value()


def xyz_d50_to_display_p3() -> Mat3:
    """Canonical Display P3 PCS XYZ D50 to linear Display P3 matrix."""
    return mat3_inv(display_p3_to_xyz_d50()).value()


def colorants_to_xyz_d50(
    r: Vec3,
    g: Vec3,
    b: Vec3,
    wtpt: Optional[Vec3],
    chad: Optional[Mat3],
) -> Optional[Mat3]:
    """D50-adapted RGB-to-XYZ matrix from ICC colorant tags (`rXYZ`, `gXYZ`, `bXYZ`) plus optional
    `wtpt` and `chad` tags.

    Compliant profiles already store D50-adapted colorants. Legacy v2 profiles that omit `chad` and
    store unadapted colorants summing to `wtpt` are adapted to D50 via Bradford.
    """
    var m_raw = mat3_rows(
        Vec3(r[0], g[0], b[0], 0.0),
        Vec3(r[1], g[1], b[1], 0.0),
        Vec3(r[2], g[2], b[2], 0.0),
    )
    for i in range(9):
        var v = m_raw.e[i]
        if not (isfinite(v) and abs(v) < 100.0):
            return Optional[Mat3]()
    var det = mat3_det(m_raw)
    if not isfinite(det) or abs(det) < 1e-9:
        return Optional[Mat3]()
    var m_d50 = m_raw
    if not chad:
        if wtpt:
            var wp = wtpt.value()
            var sum = Vec3(r[0] + g[0] + b[0], r[1] + g[1] + b[1], r[2] + g[2] + b[2], 0.0)
            var d50 = d50_xyz()
            var dist_d50 = max(max(abs(sum[0] - d50[0]), abs(sum[1] - d50[1])), abs(sum[2] - d50[2]))
            var dist_wp = max(max(abs(sum[0] - wp[0]), abs(sum[1] - wp[1])), abs(sum[2] - wp[2]))
            if dist_d50 > 0.02 and dist_wp < 0.02:
                var adapt = bradford_adapt(wp, d50)
                if adapt:
                    m_d50 = mat3_mul(adapt.value(), m_raw)
    if abs(mat3_det(m_d50)) < 1e-9 or not _all_finite(m_d50):
        return Optional[Mat3]()
    return Optional[Mat3](m_d50)


def _lerp4(a: Vec4f, b: Vec4f, t: Float32) -> Vec4f:
    return a + (b - a) * t


def lab_to_xyz_d50(lab: Vec4f) -> Vec4f:
    """CIE `L*a*b*` (relative to the ICC D50 illuminant) to CIE `XYZ` (D50)."""
    var delta = Float32(6.0) / Float32(29.0)
    var inv_3_delta2 = Float32(108.0) / Float32(841.0)  # 3 * (6/29)^2
    var offset = Float32(4.0) / Float32(29.0)
    var fy = (lab[0] + Float32(16.0)) * (Float32(1.0) / Float32(116.0))
    var fx = lab[1] * (Float32(1.0) / Float32(500.0)) + fy
    var fz = fy - lab[2] * (Float32(1.0) / Float32(200.0))
    var d50 = d50_xyz()
    var d50f = Vec4f(Float32(d50[0]), Float32(d50[1]), Float32(d50[2]), 0.0)
    return Vec4f(
        d50f[0] * _inv_f(fx, delta, inv_3_delta2, offset),
        d50f[1] * _inv_f(fy, delta, inv_3_delta2, offset),
        d50f[2] * _inv_f(fz, delta, inv_3_delta2, offset),
        0.0,
    )


def _inv_f(t: Float32, delta: Float32, inv_3_delta2: Float32, offset: Float32) -> Float32:
    if t > delta:
        return t * t * t
    return inv_3_delta2 * (t - offset)


def _fwd_f(t0: Float32, epsilon: Float32, kappa_div_116: Float32, offset: Float32) -> Float32:
    var t = max(t0, Float32(0.0))
    if t > epsilon:
        return cbrt(t)
    return kappa_div_116 * t + offset


def xyz_d50_to_lab(xyz: Vec4f) -> Vec4f:
    """CIE `XYZ` (D50) to CIE `L*a*b*` (D50)."""
    var epsilon = Float32(216.0) / Float32(24389.0)  # (6/29)^3
    var kappa_div_116 = Float32(841.0) / Float32(108.0)  # 1 / (3 * (6/29)^2)
    var offset = Float32(4.0) / Float32(29.0)
    var d50 = d50_xyz()
    var d50f = Vec4f(Float32(d50[0]), Float32(d50[1]), Float32(d50[2]), 0.0)
    var fx = _fwd_f(xyz[0] / d50f[0], epsilon, kappa_div_116, offset)
    var fy = _fwd_f(xyz[1] / d50f[1], epsilon, kappa_div_116, offset)
    var fz = _fwd_f(xyz[2] / d50f[2], epsilon, kappa_div_116, offset)
    return Vec4f(Float32(116.0) * fy - Float32(16.0), Float32(500.0) * (fx - fy), Float32(200.0) * (fy - fz), 0.0)


def _clamp01(v: Float32) -> Float32:
    return min(max(v, Float32(0.0)), Float32(1.0))


def _clut3_lanes(clut: List[Float32], off: Int) -> Vec4f:
    return Vec4f(clut[off], clut[off + 1], clut[off + 2], 0.0)


def _tet_select(
    clut: List[Float32],
    base: Int,
    stride_x: Int,
    stride_y: Int,
    stride_z: Int,
    rx: Float32,
    ry: Float32,
    rz: Float32,
) -> Tuple[Vec4f, Vec4f, Float32, Float32, Float32]:
    """Sakamoto's 6-tetrahedra choice: the two middle corners and the three ordered weights."""
    if rx >= ry:
        if ry >= rz:
            return (
                _clut3_lanes(clut, base + stride_x),
                _clut3_lanes(clut, base + stride_x + stride_y),
                rx,
                ry,
                rz,
            )
        elif rx >= rz:
            return (
                _clut3_lanes(clut, base + stride_x),
                _clut3_lanes(clut, base + stride_x + stride_z),
                rx,
                rz,
                ry,
            )
        else:
            return (
                _clut3_lanes(clut, base + stride_z),
                _clut3_lanes(clut, base + stride_x + stride_z),
                rz,
                rx,
                ry,
            )
    elif rz >= ry:
        return (
            _clut3_lanes(clut, base + stride_z),
            _clut3_lanes(clut, base + stride_y + stride_z),
            rz,
            ry,
            rx,
        )
    elif rz >= rx:
        return (
            _clut3_lanes(clut, base + stride_y),
            _clut3_lanes(clut, base + stride_y + stride_z),
            ry,
            rz,
            rx,
        )
    else:
        return (
            _clut3_lanes(clut, base + stride_y),
            _clut3_lanes(clut, base + stride_x + stride_y),
            ry,
            rx,
            rz,
        )


def eval_clut_3d(clut: List[Float32], grid: Tuple[Int, Int, Int], input: Vec4f) -> Vec4f:
    """3-input, 3-output tetrahedral interpolation on a CLUT stored `[r][g][b][ch]` (b fastest)."""
    var nr = grid[0]
    var ng = grid[1]
    var nb = grid[2]
    var fx = _clamp01(input[0]) * Float32(nr - 1)
    var fy = _clamp01(input[1]) * Float32(ng - 1)
    var fz = _clamp01(input[2]) * Float32(nb - 1)
    var x0 = min(Int(fx), nr - 2)
    var y0 = min(Int(fy), ng - 2)
    var z0 = min(Int(fz), nb - 2)
    var rx = fx - Float32(x0)
    var ry = fy - Float32(y0)
    var rz = fz - Float32(z0)
    var stride_z = 3
    var stride_y = nb * stride_z
    var stride_x = ng * stride_y
    var base = x0 * stride_x + y0 * stride_y + z0 * stride_z
    var c000 = _clut3_lanes(clut, base)
    var c111 = _clut3_lanes(clut, base + stride_x + stride_y + stride_z)
    var sel = _tet_select(clut, base, stride_x, stride_y, stride_z, rx, ry, rz)
    var ca = sel[0]
    var cb = sel[1]
    var wa = sel[2]
    var wb = sel[3]
    var wc = sel[4]
    return c000 + (ca - c000) * wa + (cb - ca) * wb + (c111 - cb) * wc


def eval_clut_4d(clut: List[Float32], grid: Tuple[Int, Int, Int, Int], input: Vec4f) -> Vec4f:
    """4-input, 3-output quadrilinear interpolation on a CMYK CLUT stored `[c][m][y][k][ch]`."""
    var nc = grid[0]
    var nm = grid[1]
    var ny = grid[2]
    var nk = grid[3]
    var fc = _clamp01(input[0]) * Float32(nc - 1)
    var fm = _clamp01(input[1]) * Float32(nm - 1)
    var fy = _clamp01(input[2]) * Float32(ny - 1)
    var fk = _clamp01(input[3]) * Float32(nk - 1)
    var c0 = min(Int(fc), nc - 2)
    var m0 = min(Int(fm), nm - 2)
    var y0 = min(Int(fy), ny - 2)
    var k0 = min(Int(fk), nk - 2)
    var rc = fc - Float32(c0)
    var rm = fm - Float32(m0)
    var ry = fy - Float32(y0)
    var rk = fk - Float32(k0)
    var sk = 3
    var sy = nk * sk
    var sm = ny * sy
    var sc = nm * sm
    var base = c0 * sc + m0 * sm + y0 * sy + k0 * sk
    var c0_m0 = _interp_y_k(clut, base, 0, sk, sy, sm, rk, ry)
    var c0_m1 = _interp_y_k(clut, base, sm, sk, sy, sm, rk, ry)
    var c1_m0 = _interp_y_k(clut, base, sc, sk, sy, sm, rk, ry)
    var c1_m1 = _interp_y_k(clut, base, sc + sm, sk, sy, sm, rk, ry)
    return _lerp4(_lerp4(c0_m0, c0_m1, rm), _lerp4(c1_m0, c1_m1, rm), rc)


def _interp_y_k(
    clut: List[Float32],
    base: Int,
    off: Int,
    sk: Int,
    sy: Int,
    sm: Int,
    rk: Float32,
    ry: Float32,
) -> Vec4f:
    var at_off = base + off
    var k_y0 = _lerp4(_clut3_lanes(clut, at_off), _clut3_lanes(clut, at_off + sk), rk)
    var k_y1 = _lerp4(_clut3_lanes(clut, at_off + sy), _clut3_lanes(clut, at_off + sy + sk), rk)
    return _lerp4(k_y0, k_y1, ry)


def eval_clut_1d(clut: List[Float32], n: Int, input: Float32) -> Vec4f:
    """1-input, 3-output linear interpolation on a 1D CLUT."""
    var fx = _clamp01(input) * Float32(n - 1)
    var i0 = min(Int(fx), n - 2)
    var frac = fx - Float32(i0)
    var b0 = i0 * 3
    var b1 = (i0 + 1) * 3
    return Vec4f(
        clut[b0] + (clut[b1] - clut[b0]) * frac,
        clut[b0 + 1] + (clut[b1 + 1] - clut[b0 + 1]) * frac,
        clut[b0 + 2] + (clut[b1 + 2] - clut[b0 + 2]) * frac,
        0.0,
    )
