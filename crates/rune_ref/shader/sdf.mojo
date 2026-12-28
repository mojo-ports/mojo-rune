# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/shader/sdf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Signed-distance, shadow, stroke, triangle, ring-arc and dash helpers for the scalar shader.

from std.math import copysign, isfinite
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_libm.libm_invtrig import atan2f
from rune_libm.libm_exp import expf
from rune_libm.libm_roots import sqrtf
from rune_libm.libm_trig import sinf, cosf
from rune_libm.libm_bits import floorf

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]
comptime PI_F32: Float32 = 3.14159265358979323846
comptime TAU_F32: Float32 = 6.28318530717958647692
comptime FRAC_1_SQRT_2_F32: Float32 = 0.70710678118654752440


def clamp01(x: Float32) -> Float32:
    """Rust `x.clamp(0.0, 1.0)`."""
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def clampf(x: Float32, lo: Float32, hi: Float32) -> Float32:
    """Rust `x.clamp(lo, hi)` for `lo <= hi`."""
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def fmin(a: Float32, b: Float32) -> Float32:
    """Rust `f32::min`: returns the non-NaN operand when one is NaN."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a < b else b


def fmax(a: Float32, b: Float32) -> Float32:
    """Rust `f32::max`: returns the non-NaN operand when one is NaN."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a > b else b


def sd(p: F2, h: F2, radii: F4) -> Float32:
    var index: Int
    if p[0] > 0.0:
        index = 2 if p[1] > 0.0 else 1
    elif p[1] > 0.0:
        index = 3
    else:
        index = 0
    if radii[index] < 0.0:
        return sd_continuous(p, h, fmin(-radii[index], fmin(h[0], h[1])))
    var r = fmin(radii[index], fmin(h[0], h[1]))
    var qx = abs(p[0]) - h[0] + r
    var qy = abs(p[1]) - h[1] + r
    var a = fmax(qx, 0.0)
    var b = fmax(qy, 0.0)
    return fmin(fmax(qx, qy), 0.0) + sqrtf(a * a + b * b) - r


def sd_slanted(p: F2, h: F2, radii: F4, slant: Float32) -> Float32:
    if slant == 0.0 or not isfinite(slant) or h[1] <= 0.0:
        return sd(p, h, radii)
    var max_t = h[0] / h[1]
    var t = clampf(slant, -max_t, max_t)
    var hx = fmax(h[0] - abs(t) * h[1], 0.0)
    var c = 1.0 / sqrtf(1.0 + t * t)
    return sd(F2((p[0] + t * p[1]) * c, p[1]), F2(hx * c, h[1]), radii)


def sd_continuous(p: F2, h: F2, r: Float32) -> Float32:
    """Apple's continuous corner: from (K·r, K·r) inside the corner, the curve lies K·r·g(u) away."""
    var e = Float32(1.5286648) * r
    var qx = h[0] - abs(p[0])
    var qy = h[1] - abs(p[1])
    var vx = e - qx
    var vy = e - qy
    if vx <= 0.0 or vy <= 0.0:
        return fmax(-qx, -qy)
    var u = atan2f(vy, vx) * (4.0 / PI_F32) - 1.0
    var u2 = u * u
    var g = Float32(1.1460229) + u2 * (Float32(-0.3757316) + u2 * (Float32(0.3079661) - Float32(0.07724354) * u2))
    return sqrtf(vx * vx + vy * vy) - e * g


def inset_radius(r: Float32, cut: Float32) -> Float32:
    """Matches WGSL `sign(r) * max(abs(r) - cut, 0.0)`: zero stays zero even when `cut < 0.0`."""
    if r == 0.0:
        return 0.0
    return copysign(fmax(abs(r) - cut, 0.0), r)


def ramp(d: Float32, fade: Float32) -> Float32:
    if fade == 0.0:
        return clamp01(d + 0.5)
    var x = clamp01(d / abs(fade))
    if fade < 0.0:
        return x
    return x * x * (3.0 - 2.0 * x)


def erf_approx(x: Float32) -> Float32:
    var s: Float32 = 0.0
    if x > 0.0:
        s = 1.0
    elif x < 0.0:
        s = -1.0
    var a = abs(x)
    var r = 1.0 + (Float32(0.278393) + (Float32(0.230389) + Float32(0.078108) * (a * a)) * a) * a
    r = r * r
    return s - s / (r * r)


def shadow(p: F2, h: F2, sigma: Float32, radii: F4) -> Float32:
    var lo = p[1] - h[1]
    var hi = p[1] + h[1]
    var start = clampf(-3.0 * sigma, lo, hi)
    var end = clampf(3.0 * sigma, lo, hi)
    var step = (end - start) / 4.0
    var y = start + step * 0.5
    var v: Float32 = 0.0
    for _ in range(4):
        var ry = p[1] - y
        var cl: Float32
        var cr: Float32
        if ry > 0.0:
            cl = radii[3]
            cr = radii[2]
        else:
            cl = radii[0]
            cr = radii[1]
        var dl = fmin(h[1] - cl - abs(ry), 0.0)
        var dr = fmin(h[1] - cr - abs(ry), 0.0)
        var left_reach = h[0] - cl + sqrtf(fmax(cl * cl - dl * dl, 0.0))
        var right_reach = h[0] - cr + sqrtf(fmax(cr * cr - dr * dr, 0.0))
        var scale = sqrtf(0.5) / sigma
        var left = 0.5 + 0.5 * erf_approx((p[0] - right_reach) * scale)
        var right = 0.5 + 0.5 * erf_approx((p[0] + left_reach) * scale)
        var gaussian = expf(-(y * y) / (2.0 * sigma * sigma)) / (sqrtf(2.0 * PI_F32) * sigma)
        v += (right - left) * gaussian * step
        y += step
    return v


def segment(p: F2, a: F2, b: F2, hw: Float32, round_caps: Bool) -> Float32:
    """Coverage of a stroke segment from `a` to `b`, round or butt caps (`shader.wgsl` `segment`)."""
    var w = fmax(hw, 0.5)
    var weight = fmin(hw * 2.0, 1.0)
    var abx = b[0] - a[0]
    var aby = b[1] - a[1]
    var len = sqrtf(abx * abx + aby * aby)
    var apx = p[0] - a[0]
    var apy = p[1] - a[1]
    var d: Float32
    if len < 1e-4:
        if not round_caps:
            return 0.0
        d = sqrtf(apx * apx + apy * apy) - w
    else:
        var dx = abx / len
        var dy = aby / len
        var along = apx * dx + apy * dy
        if round_caps:
            var t = clampf(along, 0.0, len)
            var ex = apx - dx * t
            var ey = apy - dy * t
            d = sqrtf(ex * ex + ey * ey) - w
        else:
            var across = abs(dx * apy - dy * apx)
            var q0 = abs(along - len * 0.5) - len * 0.5
            var q1 = across - w
            var mx = fmax(q0, 0.0)
            var my = fmax(q1, 0.0)
            d = fmin(fmax(q0, q1), 0.0) + sqrtf(mx * mx + my * my)
    return clamp01(0.5 - d) * weight


def edge(p: F2, a: F2, b: F2, c: F2) -> Float32:
    """Signed distance from `p` to edge `a -> b`, positive on `c`'s side (`shader.wgsl` `edge`)."""
    var ex = b[0] - a[0]
    var ey = b[1] - a[1]
    var l = fmax(sqrtf(ex * ex + ey * ey), 1e-6)
    var nx = -ey / l
    var ny = ex / l
    var s: Float32 = 1.0 if (c[0] - a[0]) * nx + (c[1] - a[1]) * ny >= 0.0 else -1.0
    return ((p[0] - a[0]) * nx + (p[1] - a[1]) * ny) * s


def owns(p: F2, a: F2, b: F2, c: F2) -> Bool:
    """Tie-breaking shared-edge ownership (`shader.wgsl` `owns`)."""
    var swap = a[0] > b[0] or (a[0] == b[0] and a[1] > b[1])
    var lo = b if swap else a
    var hi = a if swap else b
    var ex = hi[0] - lo[0]
    var ey = hi[1] - lo[1]
    var side = ex * (c[1] - lo[1]) - ey * (c[0] - lo[0])
    var v = ex * (p[1] - lo[1]) - ey * (p[0] - lo[0])
    if side > 0.0:
        return v >= 0.0
    return v < 0.0


def soft(p: F2, a: F2, b: F2, c: F2) -> Float32:
    """Antialiased coverage across a boundary edge `a -> b` (`shader.wgsl` `soft`)."""
    var d = edge(p, a, b, c)
    var ex = b[0] - a[0]
    var ey = b[1] - a[1]
    var t = ((p[0] - a[0]) * ex + (p[1] - a[1]) * ey) / fmax(ex * ex + ey * ey, 1e-6)
    if not (t >= 0.0 and t <= 1.0):
        return 1.0 if d >= 0.0 else 0.0
    return clamp01(d + 0.5)


def triangle(p: F2, a: F2, b: F2, c: F2, aa: UInt32) -> Float32:
    """Filled triangle coverage with per-edge antialiasing bitmask (`shader.wgsl` `triangle`)."""
    var cov: Float32 = 1.0
    if (aa & 1) == 1:
        cov *= soft(p, a, b, c)
    elif not owns(p, a, b, c):
        return 0.0
    if (aa & 2) == 2:
        cov *= soft(p, b, c, a)
    elif not owns(p, b, c, a):
        return 0.0
    if (aa & 4) == 4:
        cov *= soft(p, c, a, b)
    elif not owns(p, c, a, b):
        return 0.0
    return cov


def ring_arc(p: F2, size: F2, radii: F4, bw: Float32) -> Tuple[Float32, Float32]:
    var h = bw * 0.5
    var m = fmin(size[0] * 0.5, size[1] * 0.5)
    var rc = F4(
        fmax(fmin(abs(radii[0]), m) - h, 0.0),
        fmax(fmin(abs(radii[1]), m) - h, 0.0),
        fmax(fmin(abs(radii[2]), m) - h, 0.0),
        fmax(fmin(abs(radii[3]), m) - h, 0.0),
    )
    var e = rc + h
    var arc = rc * 1.5707964
    var s_tr = fmax(size[0] - bw - rc[0] - rc[1], 0.0)
    var s_right = s_tr + arc[1]
    var s_br = s_right + fmax(size[1] - bw - rc[1] - rc[2], 0.0)
    var s_bottom = s_br + arc[2]
    var s_bl = s_bottom + fmax(size[0] - bw - rc[2] - rc[3], 0.0)
    var s_left = s_bl + arc[3]
    var s_tl = s_left + fmax(size[1] - bw - rc[3] - rc[0], 0.0)
    var top = p[0] - e[0]
    var right = s_right + p[1] - e[1]
    var bottom = s_bottom + size[0] - e[2] - p[0]
    var left = s_left + size[1] - e[3] - p[1]
    var s: Float32
    if p[0] > size[0] * 0.5:
        if p[1] > size[1] * 0.5:
            var vx = p[0] - (size[0] - e[2])
            var vy = p[1] - (size[1] - e[2])
            if vx > 0.0 and vy > 0.0:
                s = s_br + atan2f(vy, vx) * rc[2]
            elif size[0] - p[0] < size[1] - p[1]:
                s = right
            else:
                s = bottom
        else:
            var vx = p[0] - (size[0] - e[1])
            var vy = p[1] - e[1]
            if vx > 0.0 and vy < 0.0:
                s = s_tr + atan2f(vx, -vy) * rc[1]
            elif size[0] - p[0] < p[1]:
                s = right
            else:
                s = top
    elif p[1] > size[1] * 0.5:
        var vx = p[0] - e[3]
        var vy = p[1] - (size[1] - e[3])
        if vx < 0.0 and vy > 0.0:
            s = s_bl + atan2f(-vx, vy) * rc[3]
        elif p[0] < size[1] - p[1]:
            s = left
        else:
            s = bottom
    else:
        var vx = p[0] - e[0]
        var vy = p[1] - e[0]
        if vx < 0.0 and vy < 0.0:
            s = s_tl + atan2f(-vy, -vx) * rc[0]
        elif p[0] < p[1]:
            s = left
        else:
            s = top
    return (s, s_tl + arc[0])


def dash_cov(s: Float32, total: Float32, d0: Float32, d1: Float32, d2: Float32) -> Float32:
    if d0 <= 0.0 or d1 <= 0.0:
        return 0.0
    var nominal = d0 + d1
    var k = fmax(total, 0.001) / (fmax(floorf(total / nominal + 0.5), 1.0) * nominal)
    var period = nominal * k
    var dash = d0 * k
    var a = s + d2 * k - dash * 0.5
    var m = a - period * floorf(a / period + 0.5)
    return clamp01(dash * 0.5 - abs(m) + 0.5)


def deco_line_cov(local: F2, size: F2, thickness: Float32, uv: F4) -> Float32:
    """Analytic 1-quad coverage for styled text-decoration lines (`shader.wgsl` `deco_line_cov`)."""
    if thickness <= 0.0 or size[0] <= 0.0 or size[1] <= 0.0:
        return 0.0
    var hx = clamp01(fmin(size[0], local[0] + 0.5) - fmax(0.0, local[0] - 0.5))
    if hx <= 0.0:
        return 0.0
    var period = fmax(uv[0], 1.0)
    var y_mid = local[1] - size[1] * 0.5
    var hw = thickness * 0.5
    var r = fmax(hw, 0.5)
    var weight = fmin(thickness, 1.0)
    if uv[3] < 1.5:
        var u = local[0] + uv[2]
        var dx = u - (floorf(u / period) + 0.5) * period
        var d = sqrtf(dx * dx + y_mid * y_mid) - r
        return clamp01(0.5 - d) * weight * hx
    if uv[3] < 2.5:
        var dash = clampf(uv[1], 0.0, period)
        var hy = clamp01(fmin(hw, y_mid + 0.5) - fmax(-hw, y_mid - 0.5))
        if dash >= period:
            return hx * hy
        var a = local[0] + uv[2] - dash * 0.5
        var m = a - period * floorf(a / period + 0.5)
        var dh = dash * 0.5
        var cx = clamp01(fmin(dh, m + 0.5) - fmax(-dh, m - 0.5))
        return cx * hx * hy
    var amp = fmax(uv[1], 0.0)
    var half_p = period * 0.5
    var quarter_p = period * 0.25
    var k = TAU_F32 / period
    var x = local[0] + uv[2]
    var u = x - period * floorf(x / period)
    var y = y_mid
    if u >= half_p:
        u -= half_p
        y = -y
    if u > quarter_p:
        u = half_p - u
    var hm = quarter_p * 0.5
    var t: Float32 = 0.0
    var best = u * u + y * y
    var d45 = amp * FRAC_1_SQRT_2_F32
    # Candidate seeds: (hm, d45), (quarter_p, amp), (-hm, -d45).
    var dy0 = d45 - y
    var d20 = (hm - u) * (hm - u) + dy0 * dy0
    if d20 < best:
        best = d20
        t = hm
    var dy1 = amp - y
    var d21 = (quarter_p - u) * (quarter_p - u) + dy1 * dy1
    if d21 < best:
        best = d21
        t = quarter_p
    var dy2 = -d45 - y
    var d22 = (-hm - u) * (-hm - u) + dy2 * dy2
    if d22 < best:
        t = -hm
    for _ in range(2):
        var f = amp * sinf(k * t) - y
        var fp = amp * k * cosf(k * t)
        t = clampf(t - ((t - u) + f * fp) / (1.0 + fp * fp), -quarter_p, quarter_p)
    var dy = amp * sinf(k * t) - y
    var dist = sqrtf((t - u) * (t - u) + dy * dy)
    return clamp01(0.5 - (dist - r)) * weight * hx


def test_clamp_and_ramp() raises:
    assert_equal(clamp01(-1.0), 0.0)
    assert_equal(clamp01(2.0), 1.0)
    assert_equal(ramp(0.0, 0.0), 0.5)
    assert_equal(ramp(5.0, -2.0), 1.0)
    assert_equal(inset_radius(0.0, 3.0), 0.0)
    assert_equal(inset_radius(-5.0, 2.0), -3.0)


def test_sd_box_and_corner() raises:
    var h = F2(4.0, 2.0)
    assert_equal(sd(F2(0.0, 0.0), h, F4(0.0, 0.0, 0.0, 0.0)), -2.0)
    assert_equal(sd(F2(6.0, 0.0), h, F4(0.0, 0.0, 0.0, 0.0)), 2.0)
    assert_equal(sd(F2(3.0, 1.0), h, F4(1.0, 1.0, 1.0, 1.0)), -1.0)


def test_segment_butt_and_round_caps() raises:
    var a = F2(0.0, 0.0)
    var b = F2(10.0, 0.0)
    assert_true(segment(F2(5.0, 0.0), a, b, 1.0, False) > 0.9)
    assert_equal(segment(F2(-20.0, 0.0), a, b, 1.0, False), 0.0)
    assert_true(segment(F2(-0.5, 0.0), a, b, 1.0, True) > 0.0)


def test_triangle_interior_is_covered() raises:
    var a = F2(0.0, 0.0)
    var b = F2(10.0, 0.0)
    var c = F2(0.0, 10.0)
    assert_equal(triangle(F2(2.0, 2.0), a, b, c, 7), 1.0)
    assert_equal(triangle(F2(20.0, 20.0), a, b, c, 7), 0.0)


def test_dash_cover_is_one_inside_a_dash() raises:
    assert_equal(dash_cov(0.0, 10.0, 4.0, 2.0, 0.0), 0.5)
    assert_equal(dash_cov(1.0, 10.0, 4.0, 2.0, 0.0), 1.0)
    assert_equal(dash_cov(0.0, 10.0, 0.0, 2.0, 0.0), 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
