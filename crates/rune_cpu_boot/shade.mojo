# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/shade.rs and shade/shadow.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The shader.wgsl on the CPU, function for function in f32: one pixel's premultiplied colour for the
box kinds (Rect, Shadow, Inset, Gradient, Segment, Triangle, Radial). Names are the shader's.

Not ported: the `ShadowRow` per-row reuse (an
optimisation that upstream keeps bit-identical to `shadow`).
"""
from std.math import sqrt, atan2, exp, floor, copysign
from rune_paint.types import V4
from rune_paint.instance import Instance, Kind
from rune_paint.dither import dither_alpha, dither_gradient
from rune_motion.math import sin_cos
import rune_paint.shader_consts as sc

comptime TAU: Float32 = 6.2831855


@always_inline
def clamp01(x: Float32) -> Float32:
    return min(max(x, Float32(0.0)), Float32(1.0))


@always_inline
def mix4(a: V4, b: V4, t: Float32) -> V4:
    return a * (1.0 - t) + b * t


def sd_continuous(px: Float32, py: Float32, hx: Float32, hy: Float32, r: Float32) -> Float32:
    var e = sc.CONTINUOUS_K * r
    var q0 = hx - abs(px)
    var q1 = hy - abs(py)
    var v0 = e - q0
    var v1 = e - q1
    if v0 <= 0.0 or v1 <= 0.0:
        return max(-q0, -q1)
    var u = atan2(v1, v0) * (4.0 / sc.CONTINUOUS_PI) - 1.0
    var u2 = u * u
    return sqrt(v0 * v0 + v1 * v1) - e * (sc.CONTINUOUS_POLY0 + u2 * (sc.CONTINUOUS_POLY1 + u2 * (sc.CONTINUOUS_POLY2 + sc.CONTINUOUS_POLY3 * u2)))


def sd_rounded(px: Float32, py: Float32, hx: Float32, hy: Float32, radii: V4) -> Float32:
    """Signed distance to a rounded box: radii top-left, top-right, bottom-right, bottom-left
    (y down); a negative radius is a continuous corner."""
    var r: Float32
    if px > 0.0:
        r = radii[2] if py > 0.0 else radii[1]
    else:
        r = radii[3] if py > 0.0 else radii[0]
    var m = min(hx, hy)
    if r < 0.0:
        return sd_continuous(px, py, hx, hy, min(-r, m))
    r = min(r, m)
    var q0 = abs(px) - hx + r
    var q1 = abs(py) - hy + r
    var a = max(q0, Float32(0.0))
    var b = max(q1, Float32(0.0))
    return min(max(q0, q1), Float32(0.0)) + sqrt(a * a + b * b) - r


def sd_slanted(px: Float32, py: Float32, hx: Float32, hy: Float32, radii: V4, slant: Float32) -> Float32:
    if slant == 0.0 or not (abs(slant) <= Float32(3.4e38)) or hy <= 0.0:
        return sd_rounded(px, py, hx, hy, radii)
    var max_t = hx / hy
    var t = min(max(slant, -max_t), max_t)
    var hxx = max(hx - abs(t) * hy, Float32(0.0))
    var c = 1.0 / sqrt(1.0 + t * t)
    return sd_rounded((px + t * py) * c, py, hxx * c, hy, radii)


def segment_cov(px: Float32, py: Float32, ax: Float32, ay: Float32, bx: Float32, by: Float32, hw: Float32, round: Bool) -> Float32:
    var w = max(hw, Float32(0.5))
    var weight = min(hw * 2.0, Float32(1.0))
    var abx = bx - ax
    var aby = by - ay
    var length = sqrt(abx * abx + aby * aby)
    if not (abs(length) <= Float32(3.4e38)):
        return 0.0
    var apx = px - ax
    var apy = py - ay
    var d: Float32
    if length < sc.SEGMENT_MIN_LEN:
        if not round:
            return 0.0
        d = sqrt(apx * apx + apy * apy) - w
    else:
        var dx = abx / length
        var dy = aby / length
        var along = apx * dx + apy * dy
        if round:
            var t = min(max(along, Float32(0.0)), length)
            var ex = apx - dx * t
            var ey = apy - dy * t
            d = sqrt(ex * ex + ey * ey) - w
        else:
            var across = abs(dx * apy - dy * apx)
            var q0 = abs(along - length * 0.5) - length * 0.5
            var q1 = across - w
            var mx = max(q0, Float32(0.0))
            var my = max(q1, Float32(0.0))
            d = min(max(q0, q1), Float32(0.0)) + sqrt(mx * mx + my * my)
    return clamp01(0.5 - d) * weight


def _edge(px: Float32, py: Float32, ax: Float32, ay: Float32, bx: Float32, by: Float32, cx: Float32, cy: Float32) -> Float32:
    var ex = bx - ax
    var ey = by - ay
    var l = max(sqrt(ex * ex + ey * ey), sc.EDGE_EPSILON)
    var nx = -ey / l
    var ny = ex / l
    var s = Float32(1.0) if ((cx - ax) * nx + (cy - ay) * ny >= 0.0) else Float32(-1.0)
    return ((px - ax) * nx + (py - ay) * ny) * s


def _owns(px: Float32, py: Float32, ax: Float32, ay: Float32, bx: Float32, by: Float32, cx: Float32, cy: Float32) -> Bool:
    var swap = ax > bx or (ax == bx and ay > by)
    var lox = bx if swap else ax
    var loy = by if swap else ay
    var hix = ax if swap else bx
    var hiy = ay if swap else by
    var ex = hix - lox
    var ey = hiy - loy
    var side = ex * (cy - loy) - ey * (cx - lox)
    var v = ex * (py - loy) - ey * (px - lox)
    if side > 0.0:
        return v >= 0.0
    return v < 0.0


def _soft(px: Float32, py: Float32, ax: Float32, ay: Float32, bx: Float32, by: Float32, cx: Float32, cy: Float32) -> Float32:
    var d = _edge(px, py, ax, ay, bx, by, cx, cy)
    var ex = bx - ax
    var ey = by - ay
    var t = ((px - ax) * ex + (py - ay) * ey) / max(ex * ex + ey * ey, sc.EDGE_EPSILON)
    if not (t >= 0.0 and t <= 1.0):
        return 1.0 if d >= 0.0 else Float32(0.0)
    return clamp01(d + 0.5)


def triangle_cov(px: Float32, py: Float32, ax: Float32, ay: Float32, bx: Float32, by: Float32, cx: Float32, cy: Float32, aa: UInt32) -> Float32:
    var cov = Float32(1.0)
    # (bit, u, v, w) for edges a->b (c), b->c (a), c->a (b).
    if aa & sc.TRIANGLE_AA_AB != 0:
        cov *= _soft(px, py, ax, ay, bx, by, cx, cy)
    elif not _owns(px, py, ax, ay, bx, by, cx, cy):
        return 0.0
    if aa & sc.TRIANGLE_AA_BC != 0:
        cov *= _soft(px, py, bx, by, cx, cy, ax, ay)
    elif not _owns(px, py, bx, by, cx, cy, ax, ay):
        return 0.0
    if aa & sc.TRIANGLE_AA_CA != 0:
        cov *= _soft(px, py, cx, cy, ax, ay, bx, by)
    elif not _owns(px, py, cx, cy, ax, ay, bx, by):
        return 0.0
    return cov


def ring_arc(px: Float32, py: Float32, width: Float32, height: Float32, radii: V4, bw: Float32) -> Tuple[Float32, Float32]:
    """Arc distance and total rounded-rectangle perimeter for a dashed border ring."""
    var h = bw * 0.5
    var hx = width * 0.5
    var hy = height * 0.5
    var m = min(hx, hy)
    var rc = V4(0.0)
    for k in range(4):
        rc[k] = max(min(abs(radii[k]), m) - h, Float32(0.0))
    var e = rc + V4(h)
    var arc = rc * sc.QUARTER_TURN
    var s_tr = max(width - bw - rc[0] - rc[1], Float32(0.0))
    var s_right = s_tr + arc[1]
    var s_br = s_right + max(height - bw - rc[1] - rc[2], Float32(0.0))
    var s_bottom = s_br + arc[2]
    var s_bl = s_bottom + max(width - bw - rc[2] - rc[3], Float32(0.0))
    var s_left = s_bl + arc[3]
    var s_tl = s_left + max(height - bw - rc[3] - rc[0], Float32(0.0))
    var top = px - e[0]
    var right = s_right + py - e[1]
    var bottom = s_bottom + width - e[2] - px
    var left = s_left + height - e[3] - py
    var s: Float32
    if px > hx:
        if py > hy:
            var vx = px - (width - e[2])
            var vy = py - (height - e[2])
            if vx > 0.0 and vy > 0.0:
                s = s_br + atan2(vy, vx) * rc[2]
            elif width - px < height - py:
                s = right
            else:
                s = bottom
        else:
            var vx = px - (width - e[1])
            var vy = py - e[1]
            if vx > 0.0 and vy < 0.0:
                s = s_tr + atan2(vx, -vy) * rc[1]
            elif width - px < py:
                s = right
            else:
                s = top
    elif py > hy:
        var vx = px - e[3]
        var vy = py - (height - e[3])
        if vx < 0.0 and vy > 0.0:
            s = s_bl + atan2(-vx, vy) * rc[3]
        elif px < height - py:
            s = left
        else:
            s = bottom
    else:
        var vx = px - e[0]
        var vy = py - e[0]
        if vx < 0.0 and vy < 0.0:
            s = s_tl + atan2(-vy, -vx) * rc[0]
        elif px < py:
            s = left
        else:
            s = top
    return (s, s_tl + arc[0])


def dash_cov(s: Float32, total: Float32, d: V4) -> Float32:
    """Coverage of the dash centered at `s`, after fitting an integral count to the perimeter."""
    var nominal = d[0] + d[1]
    var count = max(floor(total / nominal + 0.5), Float32(1.0))
    var k = max(total, sc.DASH_MIN_TOTAL) / (count * nominal)
    var period = nominal * k
    var dash = d[0] * k
    var a = s + d[2] * k - dash * 0.5
    var m = a - period * floor(a / period + 0.5)
    return clamp01(dash * 0.5 - abs(m) + 0.5)


def deco_line_cov(local_x: Float32, local_y: Float32, width: Float32, height: Float32, thickness: Float32, uv: V4) -> Float32:
    """Analytic coverage for dotted, dashed, and wavy text-decorations in one quad."""
    if thickness <= 0.0 or width <= 0.0 or height <= 0.0:
        return 0.0
    var hx = clamp01(min(width, local_x + 0.5) - max(local_x - 0.5, Float32(0.0)))
    if hx <= 0.0:
        return 0.0
    var period = max(uv[0], Float32(1.0))
    var y_mid = local_y - height * 0.5
    var hw = thickness * 0.5
    var r = max(hw, Float32(0.5))
    var weight = min(thickness, Float32(1.0))
    if uv[3] < 1.5:
        var u = local_x + uv[2]
        var dx = u - (floor(u / period) + 0.5) * period
        return clamp01(0.5 - (sqrt(dx * dx + y_mid * y_mid) - r)) * weight * hx
    if uv[3] < 2.5:
        var dash = min(max(uv[1], Float32(0.0)), period)
        var hy = clamp01(min(hw, y_mid + 0.5) - max(-hw, y_mid - 0.5))
        if dash >= period:
            return hx * hy
        var a = local_x + uv[2] - dash * 0.5
        var m = a - period * floor(a / period + 0.5)
        var dh = dash * 0.5
        return clamp01(min(dh, m + 0.5) - max(-dh, m - 0.5)) * hx * hy
    var amp = max(uv[1], Float32(0.0))
    var half_p = period * 0.5
    var quarter_p = period * 0.25
    var k = TAU / period
    var x = local_x + uv[2]
    var u = x - period * floor(x / period)
    var y = y_mid
    if u >= half_p:
        u -= half_p
        y = -y
    if u > quarter_p:
        u = half_p - u
    var hm = quarter_p * 0.5
    var d45 = amp * Float32(0.7071067811865476)
    var candidates = SIMD[DType.float32, 4](hm, quarter_p, -hm, 0.0)
    var heights = SIMD[DType.float32, 4](d45, amp, -d45, 0.0)
    var t = Float32(0.0)
    var best = u * u + y * y
    for idx in range(3):
        var dx = candidates[idx] - u
        var dy = heights[idx] - y
        var d2 = dx * dx + dy * dy
        if d2 < best:
            best = d2
            t = candidates[idx]
    for _ in range(2):
        var sc_pair = sin_cos(k * t)
        var f = amp * sc_pair[0] - y
        var fp = amp * k * sc_pair[1]
        t = min(max(t - ((t - u) + f * fp) / (1.0 + fp * fp), -quarter_p), quarter_p)
    var dy = amp * sin_cos(k * t)[0] - y
    var dist = sqrt((t - u) * (t - u) + dy * dy)
    return clamp01(0.5 - (dist - r)) * weight * hx


def border_over(fill: V4, edge: V4, d: Float32, inner_d: Float32, soft: Float32, bw: Float32, opacity: Float32, shrink: Bool) -> V4:
    var cov = clamp01(0.5 - d / (soft * 2.0))
    var ring = max(cov - clamp01(0.5 - inner_d / (soft * 2.0)), Float32(0.0))
    var hide = clamp01(edge[3] / min(max(opacity, sc.OPACITY_EPSILON), Float32(1.0)))
    var extra = bw * 0.5 if (shrink and hide > sc.OPAQUE_HIDE_THRESHOLD) else Float32(0.0)
    var under = clamp01(0.5 - (d + extra) / (soft * 2.0))
    return edge * ring + fill * (under * (1.0 - hide * ring))


def box_cov(px: Float32, py: Float32, hx: Float32, hy: Float32, radii: V4) -> Float32:
    var r: Float32
    if px > 0.0:
        r = radii[2] if py > 0.0 else radii[1]
    else:
        r = radii[3] if py > 0.0 else radii[0]
    if r == 0.0:
        var ex = clamp01(min(hx, px + 0.5) - max(-hx, px - 0.5))
        var ey = clamp01(min(hy, py + 0.5) - max(-hy, py - 0.5))
        return ex * ey
    return clamp01(0.5 - sd_rounded(px, py, hx, hy, radii))


@fieldwise_init
struct SidesInner(Copyable, ImplicitlyCopyable):
    """The per-side widths' inner box of a `KIND_RECT` border: centre, half size and radii."""
    var c: V4
    var h: V4
    var radii: V4


def sides_inner(i: Instance, cx: Float32, cy: Float32, hx: Float32, hy: Float32) -> SidesInner:
    var w = i.uv
    var ihx = max(hx - (w[1] + w[3]) * 0.5, Float32(0.0))
    var ihy = max(hy - (w[0] + w[2]) * 0.5, Float32(0.0))
    var icx = cx + (w[3] - w[1]) * 0.5
    var icy = cy + (w[0] - w[2]) * 0.5
    var cut = V4(max(w[0], w[3]), max(w[0], w[1]), max(w[2], w[1]), max(w[2], w[3]))
    var r = i.radii
    var ir = V4(
        copysign(max(abs(r[0]) - cut[0], Float32(0.0)), r[0]),
        copysign(max(abs(r[1]) - cut[1], Float32(0.0)), r[1]),
        copysign(max(abs(r[2]) - cut[2], Float32(0.0)), r[2]),
        copysign(max(abs(r[3]) - cut[3], Float32(0.0)), r[3]),
    )
    return SidesInner(V4(icx, icy, 0, 0), V4(ihx, ihy, 0, 0), ir)


def is_slanted(i: Instance) -> Bool:
    return i.uv[2] == 0.0 and i.uv[3] < 0.0


def has_sides(i: Instance) -> Bool:
    var nz = i.uv[0] != 0.0 or i.uv[1] != 0.0 or i.uv[2] != 0.0 or i.uv[3] != 0.0
    return (not is_slanted(i)) and i.uv[2] >= 0.0 and nz


# ---- shadow.rs ------------------------------------------------------------------------------

def gaussian(x: Float32, sigma: Float32) -> Float32:
    return exp(-(x * x) / (2.0 * sigma * sigma)) / (sqrt(2.0 * sc.CONTINUOUS_PI) * sigma)


def erf(x: Float32) -> Float32:
    var s = Float32(0.0)
    if x > 0.0:
        s = 1.0
    elif x < 0.0:
        s = -1.0
    var a = abs(x)
    if a >= 5.5:
        return s
    var r = 1.0 + (sc.ERF_POLY0 + (sc.ERF_POLY1 + sc.ERF_POLY2 * (a * a)) * a) * a
    r = r * r
    return s - s / (r * r)


def shadow_radii(i: Instance, hx: Float32, hy: Float32) -> V4:
    var m = min(hx, hy)
    var raw = V4(i.radii[0]) if i.uv[2] > 0.0 else i.radii
    return V4(min(abs(raw[0]), m), min(abs(raw[1]), m), min(abs(raw[2]), m), min(abs(raw[3]), m))


def _shadow_span(y: Float32, radii: V4, hx: Float32, hy: Float32) -> Tuple[Float32, Float32]:
    var cl: Float32
    var cr: Float32
    if y > 0.0:
        cl = radii[3]
        cr = radii[2]
    else:
        cl = radii[0]
        cr = radii[1]
    var dl = min(hy - cl - abs(y), Float32(0.0))
    var dr = min(hy - cr - abs(y), Float32(0.0))
    var left = hx - cl + sqrt(max(cl * cl - dl * dl, Float32(0.0)))
    var right = hx - cr + sqrt(max(cr * cr - dr * dr, Float32(0.0)))
    return (left, right)


def _shadow_x(x: Float32, y: Float32, sigma: Float32, radii: V4, hx: Float32, hy: Float32) -> Float32:
    var lr = _shadow_span(y, radii, hx, hy)
    var k = sqrt(Float32(0.5)) / sigma
    return (0.5 + 0.5 * erf((x + lr[0]) * k)) - (0.5 + 0.5 * erf((x - lr[1]) * k))


def shadow(px: Float32, py: Float32, hx: Float32, hy: Float32, sigma: Float32, radii: V4) -> Float32:
    """Analytic Gaussian rounded-box shadow coverage at `(px, py)` from the box centre."""
    var corner = max(max(radii[0], radii[1]), max(radii[2], radii[3]))
    if abs(px) <= hx - sc.SHADOW_INSIDE_SIGMA * sigma and abs(py) <= hy - corner - sc.SHADOW_INSIDE_SIGMA * sigma:
        return sc.SHADOW_INSIDE
    var lo = py - hy
    var hi = py + hy
    if lo > hi or not (abs(lo) <= Float32(3.4e38)) or not (abs(hi) <= Float32(3.4e38)):
        return 0.0
    var start = min(max(-sc.SHADOW_WINDOW_SIGMA * sigma, lo), hi)
    var end = min(max(sc.SHADOW_WINDOW_SIGMA * sigma, lo), hi)
    var step = (end - start) / Float32(sc.SHADOW_SAMPLES)
    var y = start + step * 0.5
    var v = Float32(0.0)
    for _ in range(sc.SHADOW_SAMPLES):
        v += _shadow_x(px, py - y, sigma, radii, hx, hy) * gaussian(y, sigma) * step
        y += step
    return v


def shadow_cutout(i: Instance, px: Float32, py: Float32, cov_in: Float32) -> V4:
    var cov = cov_in
    if i.uv[2] > 0.0:
        var hx = i.uv[2] * 0.5
        var hy = i.uv[3] * 0.5
        var ax = px - (i.rect[0] + i.uv[0] + hx)
        var ay = py - (i.rect[1] + i.uv[1] + hy)
        cov *= clamp01(0.5 + sd_rounded(ax, ay, hx, hy, V4(i.radii[3])))
    return i.fill * cov


# ---- boxes ----------------------------------------------------------------------------------

def radial(
    i: Instance, px: Float32, py: Float32, inside: Bool, dither: Bool = False, srgb_blend: Bool = True
) -> V4:
    """`KIND_RADIAL`: a radial, conic or angled linear stop segment."""
    var hx = i.rect[2] * 0.5
    var hy = i.rect[3] * 0.5
    var qx = px - (i.rect[0] + hx)
    var qy = py - (i.rect[1] + hy)
    var soft = max(i.params[2], sc.SOFT_MIN)
    var t0_raw = i.params[0]
    var t1_raw = i.params[3]
    var lower_open = t0_raw >= sc.RADIAL_OPEN_THRESHOLD
    var upper_open = t1_raw >= sc.RADIAL_OPEN_THRESHOLD
    var t0 = t0_raw - sc.RADIAL_OPEN_OFFSET if lower_open else t0_raw
    var t1 = t1_raw - sc.RADIAL_OPEN_OFFSET if upper_open else t1_raw
    var t: Float32
    if i.uv[2] > 0.0:
        var dx = (px - i.rect[0] - i.uv[0]) / i.uv[2]
        var dy = (py - i.rect[1] - i.uv[1]) / i.uv[3]
        t = sqrt(dx * dx + dy * dy)
    elif i.uv[2] < 0.0:
        var dx = px - i.rect[0] - i.uv[0]
        var dy = py - i.rect[1] - i.uv[1]
        var a0 = atan2(dx, -dy) if (dx != 0.0 or dy != 0.0) else Float32(0.0)
        var a = a0 - i.uv[3]
        var turn = a * (1.0 / TAU)
        t = turn - floor(turn)
    else:
        t = 0.5 + (qx * i.uv[0] + qy * i.uv[1])
    if (lower_open and t < t0) or (upper_open and t >= t1):
        return V4(0)
    var cov: Float32
    if inside:
        cov = 1.0
    else:
        var d: Float32
        if i.uv[2] == 0.0 and i.uv[3] != 0.0:
            d = sd_slanted(qx, qy, hx, hy, i.radii, i.uv[3])
        else:
            d = sd_rounded(qx, qy, hx, hy, i.radii)
        cov = clamp01(0.5 - d / (soft * 2.0))
    var u: Float32
    if t1 <= t0 + sc.RADIAL_STOP_EPSILON:
        u = 1.0 if t >= t0 else Float32(0.0)
    else:
        u = clamp01((t - t0) / (t1 - t0))
    var raw = mix4(i.fill, i.border, u)
    if dither:
        raw = dither_gradient(raw, i.fill, i.border, SIMD[DType.float32, 2](px - i.rect[0], py - i.rect[1]), srgb_blend)
    return raw * cov


def boxes(i: Instance, kind: Kind, px: Float32, py: Float32) -> V4:
    """The colour (premultiplied, before the clip) of box kind `kind` at pixel centre `(px, py)`."""
    return boxes_dithered(i, kind, px, py, False, True)


def boxes_dithered(
    i: Instance, kind: Kind, px: Float32, py: Float32, dither: Bool, srgb_blend: Bool
) -> V4:
    """`boxes` with optional element-local dithering in the requested gradient blend space."""
    var hx = i.rect[2] * 0.5
    var hy = i.rect[3] * 0.5
    var cx = i.rect[0] + hx
    var cy = i.rect[1] + hy
    var local_y = py - i.rect[1]
    var qx = px - cx
    var qy = py - cy
    var soft = max(i.params[2], sc.SOFT_MIN)
    match kind:
        case Kind.Rect:
            var slanted = is_slanted(i)
            var d: Float32
            if slanted:
                d = sd_slanted(qx, qy, hx, hy, i.radii, i.uv[0])
            else:
                d = sd_rounded(qx, qy, hx, hy, i.radii)
            var bw = i.params[0]
            if bw <= 0.0:
                return i.fill * clamp01(0.5 - d / (soft * 2.0))
            var sides = has_sides(i)
            var inner_d: Float32
            if sides:
                var si = sides_inner(i, cx, cy, hx, hy)
                var icx = si.c[0]
                var icy = si.c[1]
                var ihx = si.h[0]
                var ihy = si.h[1]
                var ir = si.radii
                inner_d = sd_rounded(px - icx, py - icy, ihx, ihy, ir)
            else:
                inner_d = d + bw
            var any_radius = i.radii[0] != 0.0 or i.radii[1] != 0.0 or i.radii[2] != 0.0 or i.radii[3] != 0.0
            return border_over(i.fill, i.border, d, inner_d, soft, bw, i.params[3], (not sides) and (slanted or any_radius))
        case Kind.Shadow:
            var sigma = max(i.params[2], sc.SHADOW_MIN_SIGMA)
            var cov = shadow(qx, qy, hx, hy, sigma, shadow_radii(i, hx, hy))
            var c = shadow_cutout(i, px, py, cov)
            if dither and i.params[2] > 0.5:
                return dither_alpha(c, SIMD[DType.float32, 2](px - i.rect[0], py - i.rect[1]))
            return c
        case Kind.Inset:
            var spread = i.params[0]
            var ihx = max(hx - spread, Float32(0.0))
            var ihy = max(hy - spread, Float32(0.0))
            var qsx = qx - i.uv[0]
            var qsy = qy - i.uv[1]
            var lit: Float32
            if i.params[2] < sc.INSET_SHARP_SIGMA:
                var rr = V4(
                    copysign(max(abs(i.radii[0]) - spread, Float32(0.0)), i.radii[0]),
                    copysign(max(abs(i.radii[1]) - spread, Float32(0.0)), i.radii[1]),
                    copysign(max(abs(i.radii[2]) - spread, Float32(0.0)), i.radii[2]),
                    copysign(max(abs(i.radii[3]) - spread, Float32(0.0)), i.radii[3]),
                )
                lit = box_cov(qsx, qsy, ihx, ihy, rr)
            else:
                var m = min(ihx, ihy)
                var rr = V4(
                    max(min(abs(i.radii[0]) - spread, m), Float32(0.0)),
                    max(min(abs(i.radii[1]) - spread, m), Float32(0.0)),
                    max(min(abs(i.radii[2]) - spread, m), Float32(0.0)),
                    max(min(abs(i.radii[3]) - spread, m), Float32(0.0)),
                )
                lit = shadow(qsx, qsy, ihx, ihy, i.params[2], rr)
            var c = i.fill * (box_cov(qx, qy, hx, hy, i.radii) * (1.0 - clamp01(lit)))
            if dither and i.params[2] >= sc.INSET_SHARP_SIGMA:
                return dither_alpha(c, SIMD[DType.float32, 2](px - i.rect[0], py - i.rect[1]))
            return c
        case Kind.Gradient:
            var d = sd_rounded(qx, qy, hx, hy, i.radii)
            var t = clamp01(local_y / max(i.rect[3], Float32(1.0)))
            var bw = i.params[0]
            if bw > 0.0:
                var edge = mix4(i.border, i.uv, t)
                if dither:
                    edge = dither_gradient(
                        edge, i.border, i.uv, SIMD[DType.float32, 2](px - i.rect[0], py - i.rect[1]), srgb_blend
                    )
                var any_radius = i.radii[0] != 0.0 or i.radii[1] != 0.0 or i.radii[2] != 0.0 or i.radii[3] != 0.0
                return border_over(i.fill, edge, d, d + bw, soft, bw, i.params[3], any_radius)
            var col = mix4(i.fill, i.uv, t)
            if dither:
                col = dither_gradient(
                    col, i.fill, i.uv, SIMD[DType.float32, 2](px - i.rect[0], py - i.rect[1]), srgb_blend
                )
            return col * clamp01(0.5 - d / (soft * 2.0))
        case Kind.Segment:
            return i.fill * segment_cov(px, py, i.radii[0], i.radii[1], i.radii[2], i.radii[3], i.params[0], i.params[2] > sc.FLAG_ON_THRESHOLD)
        case Kind.Triangle:
            return i.fill * triangle_cov(px, py, i.radii[0], i.radii[1], i.radii[2], i.radii[3], i.uv[0], i.uv[1], UInt32(i.params[0] + 0.5))
        case Kind.Radial:
            return radial(i, px, py, False, dither, srgb_blend)
        case Kind.Dashed:
            if i.uv[3] > 0.5:
                return i.fill * deco_line_cov(px - i.rect[0], local_y, i.rect[2], i.rect[3], i.params[0], i.uv)
            var d = sd_rounded(qx, qy, hx, hy, i.radii)
            var bw = i.params[0]
            var ring = clamp01(0.5 - d / (soft * 2.0)) - clamp01(0.5 - (d + bw) / (soft * 2.0))
            if ring == 0.0:
                return V4(0)
            var lx = px - i.rect[0]
            var arc = ring_arc(lx, local_y, i.rect[2], i.rect[3], i.radii, bw)
            var raw = mix4(i.fill, i.border, clamp01(local_y / max(i.rect[3], Float32(1.0))))
            var col = raw
            if dither:
                col = dither_gradient(raw, i.fill, i.border, SIMD[DType.float32, 2](lx, local_y), srgb_blend)
            return col * (ring * dash_cov(arc[0], arc[1], V4(i.uv[0], i.uv[1], i.uv[2], 0.0)))
        case Kind.Glyph | Kind.Image | Kind.Layer | Kind.LayerEnd | Kind.Effect | Kind.BackdropBlur:
            return V4(0)
