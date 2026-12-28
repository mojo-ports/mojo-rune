# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/shader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deliberately scalar transcription of shader.wgsl. No shared shader generator: keeping the
# implementations independent catches changes to either lane.

from std.math import isnan
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_true
from rune_libm.libm_trig import sinf, cosf
from rune_libm.libm_bits import floorf, roundf
from rune_libm.libm_pow import powf
from rune_libm.libm_roots import sqrtf
from rune_libm.libm_exp import expf
from rune_paint.f16 import f32_to_f16_bits, f16_bits_to_f32
from rune_ref.lib import Atlas, Primitive
from rune_ref.shader.sdf import (
    F2,
    F4,
    PI_F32,
    clamp01,
    clampf,
    fmin,
    fmax,
    sd,
    sd_slanted,
    inset_radius,
    ramp,
    ring_arc,
    dash_cov,
    deco_line_cov,
    shadow,
    segment,
    triangle,
)


def _mix(a: Float32, b: Float32, t: Float32) -> Float32:
    return a * (1.0 - t) + b * t


def _is_zero4(v: F4) -> Bool:
    return v == F4(0.0)


def _sat_i32(x: Float32) -> Int:
    """Rust `x as i32` for an in-range value, truncating toward zero."""
    return Int(x)


def _border_over(fill: F4, edge: F4, d: Float32, inner_d: Float32, soft: Float32, bw: Float32, opacity: Float32, shrink: Bool) -> F4:
    """A border over its own background, as CSS paints one (shader.wgsl `border_over`)."""
    var cov = clamp01(0.5 - d / (soft * 2.0))
    var ring = fmax(cov - clamp01(0.5 - inner_d / (soft * 2.0)), 0.0)
    var hide = clamp01(edge[3] / clampf(opacity, 1e-6, 1.0))
    var pull: Float32 = bw * 0.5 if (shrink and hide > 0.999) else 0.0
    var under = clamp01(0.5 - (d + pull) / (soft * 2.0))
    var out = F4(0.0)
    for c in range(4):
        out[c] = edge[c] * ring + fill[c] * (under * (1.0 - hide * ring))
    return out


def _axis_cov(p: F2, h: F2, a: Int) -> Float32:
    return clamp01(fmin(h[a], p[a] + 0.5) - fmax(-h[a], p[a] - 0.5))


def _box_cov(p: F2, h: F2, radii: F4) -> Float32:
    """How much of the pixel at `p` the box covers: the exact area at a square corner, the distance
    estimate at a rounded one (shader.wgsl `box_cov`)."""
    var r: Float32
    if p[0] > 0.0:
        if p[1] > 0.0:
            r = radii[2]
        else:
            r = radii[1]
    elif p[1] > 0.0:
        r = radii[3]
    else:
        r = radii[0]
    if r == 0.0:
        return _axis_cov(p, h, 0) * _axis_cov(p, h, 1)
    return clamp01(0.5 - sd(p, h, radii))


def fragment(i: Primitive, atlas: Atlas, screen: F2) -> F4:
    """Premultiplied linear RGBA of primitive `i` at device pixel centre `screen`."""
    var kind = Int(i.params[1])
    # An effect slot (kind 12) holds a compositor's place in the stream and covers no pixels.
    if kind == 12:
        return F4(0.0)
    # A glyph's params[0] turns its quad clockwise about the rect centre. Undo the turn so bounds
    # and sampling run in the glyph's own frame; the clip stays on screen.
    var rotated = kind == 2 and i.params[0] != 0.0
    var p = screen
    if rotated:
        var s = sinf(i.params[0])
        var c = cosf(i.params[0])
        var cx = i.rect[0] + i.rect[2] * 0.5
        var cy = i.rect[1] + i.rect[3] * 0.5
        var dx = screen[0] - cx
        var dy = screen[1] - cy
        p = F2(cx + (c * dx + s * dy), cy + (c * dy - s * dx))
    var grow: Float32
    if kind == 1:
        grow = i.params[2] * 3.0 + 1.0
    elif kind == 2:
        grow = 0.0
    elif kind == 3 or kind == 5 or kind == 6:
        grow = 1.0
    else:
        grow = 1.0 + i.params[2] * 2.0
    var lo = F2(i.rect[0] - grow, i.rect[1] - grow)
    var hi = F2(lo[0] + (i.rect[2] + 2.0 * grow), lo[1] + (i.rect[3] + 2.0 * grow))
    # One band of a big shadow or border ring rasterizes only its window (`shader.wgsl` `base_vs`).
    if kind <= 1 and i.uv[2] < 0.0:
        lo = F2(fmax(lo[0], i.rect[0] + i.uv[0]), fmax(lo[1], i.rect[1] + i.uv[1]))
        hi = F2(
            fmax(fmin(hi[0], i.rect[0] - i.uv[2]), lo[0]),
            fmax(fmin(hi[1], i.rect[1] + i.uv[3]), lo[1]),
        )
    # Rasterization bounds matter for glyphs, bands and very soft shadows. Pixel centres,
    # half-open right/bottom edges, matching the two axis-aligned GPU triangles.
    if p[0] < lo[0] or p[1] < lo[1] or p[0] >= hi[0] or p[1] >= hi[1]:
        return F4(0.0)
    var h = F2(i.rect[2] * 0.5, i.rect[3] * 0.5)
    var q = F2(p[0] - (i.rect[0] + h[0]), p[1] - (i.rect[1] + h[1]))
    var col = F4(0.0)
    if kind == 0:
        var slanted = i.uv[2] == 0.0 and i.uv[3] < 0.0
        var d = sd_slanted(q, h, i.radii, i.uv[0]) if slanted else sd(q, h, i.radii)
        var soft = fmax(i.params[2], 0.5)
        var bw = i.params[0]
        if bw > 0.0:
            # Per-side widths (top, right, bottom, left) in `uv`; a band window has uv[2] < 0;
            # a slanted rect carries `[tan, 0, 0, -1]`.
            var w = i.uv
            var sides = not slanted and w[2] >= 0.0 and not _is_zero4(w)
            var inner_d: Float32
            if sides:
                var ih = F2(fmax(h[0] - (w[1] + w[3]) * 0.5, 0.0), fmax(h[1] - (w[0] + w[2]) * 0.5, 0.0))
                var at = F2(q[0] - (w[3] - w[1]) * 0.5, q[1] - (w[0] - w[2]) * 0.5)
                var cut = F4(fmax(w[0], w[3]), fmax(w[0], w[1]), fmax(w[2], w[1]), fmax(w[2], w[3]))
                var ri = F4(
                    inset_radius(i.radii[0], cut[0]),
                    inset_radius(i.radii[1], cut[1]),
                    inset_radius(i.radii[2], cut[2]),
                    inset_radius(i.radii[3], cut[3]),
                )
                inner_d = sd(at, ih, ri)
            else:
                inner_d = d + bw
            col = _border_over(i.fill, i.border, d, inner_d, soft, bw, i.params[3], not sides and (slanted or not _is_zero4(i.radii)))
        else:
            col = i.fill * F4(clamp01(0.5 - d / (soft * 2.0)))
    elif kind == 1:
        var m = fmin(h[0], h[1])
        var has_hole = i.uv[2] > 0.0 and i.uv[3] > 0.0
        var raw = F4(i.radii[0]) if has_hole else i.radii
        var clipped = F4(
            fmin(abs(raw[0]), m),
            fmin(abs(raw[1]), m),
            fmin(abs(raw[2]), m),
            fmin(abs(raw[3]), m),
        )
        var cov = shadow(q, h, fmax(i.params[2], 0.01), clipped)
        if has_hole:
            var hole = F2(i.uv[2] * 0.5, i.uv[3] * 0.5)
            var at = F2(p[0] - (i.rect[0] + i.uv[0] + hole[0]), p[1] - (i.rect[1] + i.uv[1] + hole[1]))
            cov *= clamp01(0.5 + sd(at, hole, F4(i.radii[3])))
        col = i.fill * F4(cov)
    elif kind == 2:
        var max_w = Float32(atlas.width)
        var max_h = Float32(atlas.height)
        var cov: Float32
        if i.uv[2] > 0.0 or rotated:
            var span_x = i.uv[2] if i.uv[2] > 0.0 else i.rect[2]
            var span_y = i.uv[3] if i.uv[2] > 0.0 else i.rect[3]
            var px = (p[0] - i.rect[0]) * span_x / i.rect[2] - 0.5
            var py = (p[1] - i.rect[1]) * span_y / i.rect[3] - 0.5
            var bx = floorf(px)
            var by = floorf(py)
            var gx = i.uv[0] + bx
            var gy = i.uv[1] + by
            if gx >= -1.0 and gy >= -1.0 and gx < max_w and gy < max_h:
                var x = Int32(_sat_i32(gx))
                var y = Int32(_sat_i32(gy))
                var fx = px - bx
                var fy = py - by
                cov = _mix(
                    _mix(atlas.load(x, y), atlas.load(x + 1, y), fx),
                    _mix(atlas.load(x, y + 1), atlas.load(x + 1, y + 1), fx),
                    fy,
                )
            else:
                cov = 0.0
        else:
            var gx = i.uv[0] + floorf(p[0] - i.rect[0])
            var gy = i.uv[1] + floorf(p[1] - i.rect[1])
            if gx >= 0.0 and gy >= 0.0 and gx < max_w and gy < max_h:
                cov = atlas.load(Int32(_sat_i32(gx)), Int32(_sat_i32(gy)))
            else:
                cov = 0.0
        col = i.fill * F4(powf(cov, i.params[3]))
    elif kind == 3:
        var cov = _box_cov(q, h, i.radii)
        var spread = i.params[0]
        var ih = F2(fmax(h[0] - spread, 0.0), fmax(h[1] - spread, 0.0))
        var q2 = F2(q[0] - i.uv[0], q[1] - i.uv[1])
        var lit: Float32
        if i.params[2] < 0.3:
            var ri = F4(
                inset_radius(i.radii[0], spread),
                inset_radius(i.radii[1], spread),
                inset_radius(i.radii[2], spread),
                inset_radius(i.radii[3], spread),
            )
            lit = _box_cov(q2, ih, ri)
        else:
            var m = fmin(ih[0], ih[1])
            var rr = F4(
                fmax(fmin(abs(i.radii[0]) - spread, m), 0.0),
                fmax(fmin(abs(i.radii[1]) - spread, m), 0.0),
                fmax(fmin(abs(i.radii[2]) - spread, m), 0.0),
                fmax(fmin(abs(i.radii[3]) - spread, m), 0.0),
            )
            lit = shadow(q2, ih, i.params[2], rr)
        col = i.fill * F4(cov * (1.0 - clamp01(lit)))
    elif kind == 4:
        var d = sd(q, h, i.radii)
        var soft = fmax(i.params[2], 0.5)
        var bw = i.params[0]
        var t = clamp01((p[1] - i.rect[1]) / fmax(i.rect[3], 1.0))
        if bw > 0.0:
            var edge = F4(
                _mix(i.border[0], i.uv[0], t),
                _mix(i.border[1], i.uv[1], t),
                _mix(i.border[2], i.uv[2], t),
                _mix(i.border[3], i.uv[3], t),
            )
            col = _border_over(i.fill, edge, d, d + bw, soft, bw, i.params[3], not _is_zero4(i.radii))
        else:
            var cov = clamp01(0.5 - d / (soft * 2.0))
            for c in range(4):
                col[c] = _mix(i.fill[c], i.uv[c], t) * cov
    elif kind == 5:
        var cov = segment(
            screen,
            F2(i.radii[0], i.radii[1]),
            F2(i.radii[2], i.radii[3]),
            i.params[0],
            i.params[2] > 0.5,
        )
        col = i.fill * F4(cov)
    elif kind == 6:
        var cov = triangle(
            screen,
            F2(i.radii[0], i.radii[1]),
            F2(i.radii[2], i.radii[3]),
            F2(i.uv[0], i.uv[1]),
            UInt32(Int(i.params[0] + 0.5)),
        )
        col = i.fill * F4(cov)
    elif kind == 10:
        var local = F2(p[0] - i.rect[0], p[1] - i.rect[1])
        if i.uv[3] > 0.5:
            var cov = deco_line_cov(local, F2(i.rect[2], i.rect[3]), i.params[0], i.uv)
            col = i.fill * F4(cov)
        else:
            var d = sd(q, h, i.radii)
            var soft = fmax(i.params[2], 0.5)
            var ring = clamp01(0.5 - d / (soft * 2.0)) - clamp01(0.5 - (d + i.params[0]) / (soft * 2.0))
            var t = clamp01((p[1] - i.rect[1]) / fmax(i.rect[3], 1.0))
            var arc = ring_arc(local, F2(i.rect[2], i.rect[3]), i.radii, i.params[0])
            var cov = ring * dash_cov(arc[0], arc[1], i.uv[0], i.uv[1], i.uv[2])
            for c in range(4):
                col[c] = _mix(i.fill[c], i.border[c], t) * cov
    elif kind == 11:
        var d: Float32
        if i.uv[2] == 0.0 and i.uv[3] != 0.0:
            d = sd_slanted(q, h, i.radii, i.uv[3])
        else:
            d = sd(q, h, i.radii)
        var soft = fmax(i.params[2], 0.5)
        var cov = clamp01(0.5 - d / (soft * 2.0))
        var t0_raw = i.params[0]
        var t1_raw = i.params[3]
        var lower_open = t0_raw >= 1.5
        var upper_open = t1_raw >= 1.5
        var t0 = t0_raw - 2.0 if lower_open else t0_raw
        var t1 = t1_raw - 2.0 if upper_open else t1_raw
        var t: Float32
        if i.uv[2] > 0.0:
            if i.uv[3] <= 0.0:
                return F4(0.0)
            var dx = (p[0] - i.rect[0] - i.uv[0]) / i.uv[2]
            var dy = (p[1] - i.rect[1] - i.uv[1]) / i.uv[3]
            t = sqrtf(dx * dx + dy * dy)
        else:
            t = 0.5 + (q[0] * i.uv[0] + q[1] * i.uv[1])
        if not ((lower_open and t < t0) or (upper_open and t >= t1)):
            var u: Float32
            if t1 <= t0 + 1e-6:
                u = 1.0 if t >= t0 else 0.0
            else:
                u = clamp01((t - t0) / (t1 - t0))
            for c in range(4):
                col[c] = _mix(i.fill[c], i.border[c], u) * cov
    else:
        # Unsupported kinds panic in the Rust reference; callers filter them out before here.
        return F4(0.0)
    var clip = _clip_coverage(i, screen)
    return col * F4(clip)


def layer_clip_coverage(i: Primitive, screen: F2) -> Float32:
    var hole: Float32 = 1.0
    if i.params[3] != 1.0:
        hole = _hole_alpha(screen, i.radii)
    return _clip_coverage(i, screen) * hole


def _hole_alpha(p: F2, h: F4) -> Float32:
    """A layer's round hole (`El::cutout_circle`): centre `h[0..2]`, clear within `h[2]`, whole from
    `h[3]`, linear between and at least a pixel wide; none when `h[3]` is zero."""
    if h[3] <= 0.0:
        return 1.0
    var dx = p[0] - h[0]
    var dy = p[1] - h[1]
    return clamp01((sqrtf(dx * dx + dy * dy) - (h[2] + h[3]) * 0.5) / fmax(h[3] - h[2], 1.0) + 0.5)


def _bits_u32(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _bits_f32(x: UInt32) -> Float32:
    return bitcast[DType.float32](x)


def pack_clip_radii(clip: F4, radii: F4) -> UInt32:
    """Matches `instance.rs::pack_clip_radii` so CPU clipping sees the same packed quantization
    (`0.5` px / `2.0` px mixed steps, clamped to half the shorter clip side) as `clip.wgsl`.
    `NaN` corner radii and clips with non-positive or `NaN` extents clamp to `0.0`."""
    var uniform_max = _bits_f32(UInt32(0x5FFF_FFFF))
    var w = fmax(clip[2] - clip[0], 0.0)
    var h = fmax(clip[3] - clip[1], 0.0)
    var half = fmin(fmin(w, h) * 0.5, uniform_max)
    var clamped = F4(0.0)
    for k in range(4):
        var radius = radii[k]
        # Guard NaN before `min(half)`: IEEE 754 `f32::min` returns the non-NaN operand (`half`).
        var r: Float32 = 0.0 if isnan(radius) else fmin(abs(radius), half)
        if r == 0.0:
            clamped[k] = 0.0
        elif radius < 0.0:
            clamped[k] = -r
        else:
            clamped[k] = r
    if clamped[0] == clamped[1] and clamped[1] == clamped[2] and clamped[2] == clamped[3]:
        return UInt32(0) if clamped[0] == 0.0 else _bits_u32(clamped[0])
    var continuous = False
    var max_r: Float32 = 0.0
    for k in range(4):
        if clamped[k] < 0.0:
            continuous = True
        max_r = fmax(max_r, abs(clamped[k]))
    var coarse = max_r > 63.5
    var inv_step: Float32 = 0.5 if coarse else 2.0
    var bits = UInt32(0x6000_0000)
    if continuous:
        bits |= UInt32(0x8000_0000)
    if coarse:
        bits |= UInt32(0x1000_0000)
    for idx in range(4):
        var qf = clampf(roundf(abs(clamped[idx]) * inv_step), 0.0, 127.0)
        var q = UInt32(Int(qf))
        bits |= q << UInt32(idx * 7)
    return bits


def unpack_clip_radii(w: UInt32) -> F4:
    if w == 0:
        return F4(0.0)
    if (w & UInt32(0x6000_0000)) != UInt32(0x6000_0000):
        return F4(_bits_f32(w))
    var step: Float32 = 2.0 if (w & UInt32(0x1000_0000)) != 0 else 0.5
    var sign: Float32 = -1.0 if (w & UInt32(0x8000_0000)) != 0 else 1.0
    var out = F4(0.0)
    for idx in range(4):
        var q = (w >> UInt32(idx * 7)) & UInt32(0x7F)
        if q != 0:
            out[idx] = Float32(Int(q)) * step * sign
    return out


def _clip_coverage(i: Primitive, screen: F2) -> Float32:
    var origin = i.fade_origin.value() if i.fade_origin else i.clip
    var p = screen
    var hard = F4(p[0] - i.clip[0], p[1] - i.clip[1], i.clip[2] - p[0], i.clip[3] - p[1])
    var alpha: Float32 = 1.0
    for edge in range(4):
        var width = f16_bits_to_f32(f32_to_f16_bits(clampf(i.fade[edge], -65504.0, 65504.0)))
        var distance = i.clip[edge] - origin[edge] if edge < 2 else origin[edge] - i.clip[edge]
        var w = abs(i.fade[edge])
        var offset: Float32 = clampf(distance / w, 0.0, 1.0) if w > 0.0 else 0.0
        offset = floorf(offset * 255.0 + 0.5) / 255.0
        var factor: Float32
        if offset >= 1.0:
            factor = ramp(hard[edge], 0.0)
        elif offset > 0.0:
            factor = fmin(ramp(hard[edge], 0.0), ramp(hard[edge] + offset * abs(width), width))
        else:
            factor = ramp(hard[edge], width)
        alpha *= factor
    var radii: F4
    if i.params[1] == 8.0 and not (i.params[3] == 3.0 or i.params[3] == 5.0):
        radii = i.clip_radii.value() if i.clip_radii else i.border
    else:
        radii = i.clip_radii.value() if i.clip_radii else F4(0.0)
    var packed = pack_clip_radii(i.clip, radii)
    if packed != 0:
        var half = F2((i.clip[2] - i.clip[0]) * 0.5, (i.clip[3] - i.clip[1]) * 0.5)
        var q = F2(p[0] - i.clip[0] - half[0], p[1] - i.clip[1] - half[1])
        alpha *= clamp01(0.5 - sd(q, half, unpack_clip_radii(packed)))
    return alpha


# ---- tests (port of shader/tests.rs) -----------------------------------------------------------


def test_negative_fade_ramps_linearly_and_positive_eases() raises:
    var samples: List[Float32] = [0.0, 4.0, 8.0, 12.0, 16.0, 20.0]
    var linear: List[Float32] = [0.0, 0.25, 0.5, 0.75, 1.0, 1.0]
    for n in range(len(samples)):
        assert_true(abs(ramp(samples[n], -16.0) - linear[n]) < 1e-6)
    assert_true(abs(ramp(4.0, 16.0) - 0.15625) < 1e-6)
    assert_equal(ramp(8.0, 16.0), ramp(8.0, -16.0))


def test_ring_arc_walks_the_centre_line() raises:
    var sizes: List[F2] = [F2(40.0, 20.0), F2(30.0, 30.0), F2(50.0, 12.0), F2(24.0, 18.0)]
    var radii_list: List[F4] = [F4(10.0), F4(0.0, 6.0, 15.0, 3.0), F4(6.0), F4(0.0)]
    var bws: List[Float32] = [2.0, 1.0, 0.5, 1.5]
    for ci in range(4):
        var size = sizes[ci]
        var radii = radii_list[ci]
        var bw = bws[ci]
        var h = bw * 0.5
        var m = fmin(size[0], size[1]) * 0.5
        var rc_sum: Float32 = 0.0
        for k in range(4):
            rc_sum += fmax(fmin(radii[k], m) - h, 0.0)
        var arc0 = ring_arc(F2(size[0] * 0.5, h), size, radii, bw)
        var total = arc0[1]
        var expected = 2.0 * (size[0] + size[1] - 2.0 * bw) - (2.0 - 1.5707963267948966) * rc_sum
        assert_true(abs(total - expected) < 1e-3)
        var steps = 400
        var points: List[F2] = []
        for n in range(steps):
            var angle = Float32(n) / Float32(steps) * 6.2831855
            var dir = F2(sinf(angle), -cosf(angle))
            var lo: Float32 = 0.0
            var hi: Float32 = size[0] + size[1]
            for _ in range(60):
                var mid = (lo + hi) * 0.5
                var qq = F2(dir[0] * mid, dir[1] * mid)
                if sd(qq, F2(size[0] * 0.5, size[1] * 0.5), radii) + h < 0.0:
                    lo = mid
                else:
                    hi = mid
            points.append(F2(size[0] * 0.5 + dir[0] * lo, size[1] * 0.5 + dir[1] * lo))
        var trip: Float32 = 0.0
        for n in range(1, steps + 1):
            var a = points[n - 1]
            var b = points[n % steps]
            var dx = b[0] - a[0]
            var dy = b[1] - a[1]
            var chord = sqrtf(dx * dx + dy * dy)
            var sb = ring_arc(b, size, radii, bw)[0]
            var sa = ring_arc(a, size, radii, bw)[0]
            var diff = sb - sa
            var ds = diff - total * floorf(diff / total)
            assert_true(ds > chord - 1e-3 and ds < chord * 1.5 + 1e-3)
            trip += ds
        assert_true(abs(trip - total) < 1e-2)


def test_dash_pattern_closes_at_the_seam() raises:
    var totals: List[Float32] = [37.3, 100.0, 251.9, 3.0]
    var dashes: List[F4] = [F4(4.0, 3.0, 0.0, 0.0), F4(6.0, 2.5, 1.7, 0.0), F4(10.0, 10.0, -4.0, 0.0)]
    for t in range(len(totals)):
        var total = totals[t]
        for dd in range(len(dashes)):
            var d = dashes[dd]
            for n in range(50):
                var s = Float32(n) * 0.37
                assert_true(abs(dash_cov(s, total, d[0], d[1], d[2]) - dash_cov(s + total, total, d[0], d[1], d[2])) < 1e-3)
                assert_true(abs(dash_cov(s, total, d[0], d[1], d[2]) - dash_cov(s - total, total, d[0], d[1], d[2])) < 1e-3)
    assert_true(abs(dash_cov(0.0, 100.0, 4.0, 3.0, 0.0) - 0.5) < 1e-4)
    assert_equal(dash_cov(1.0, 100.0, 4.0, 3.0, 0.0), 1.0)
    for n in range(50):
        var s = Float32(n) * 1.3
        assert_true(abs(dash_cov(s, 100.0, 4.0, 3.0, 7.0) - dash_cov(s, 100.0, 4.0, 3.0, 0.0)) < 1e-3)


def test_pack_clip_radii_uniform_fine_coarse_and_continuous() raises:
    var clip = F4(0.0, 0.0, 600.0, 600.0)
    assert_equal(pack_clip_radii(clip, F4(0.0)), UInt32(0))
    var uniform = pack_clip_radii(clip, F4(-12.25))
    assert_true(unpack_clip_radii(uniform) == F4(-12.25))
    var fine = unpack_clip_radii(pack_clip_radii(clip, F4(10.2, 4.8, 0.0, 63.4)))
    assert_true(fine == F4(10.0, 5.0, 0.0, 63.5))
    var coarse = unpack_clip_radii(pack_clip_radii(clip, F4(-71.3, -280.0, 0.0, -13.1)))
    assert_true(coarse == F4(-72.0, -254.0, 0.0, -14.0))
    var small = unpack_clip_radii(pack_clip_radii(F4(0.0, 0.0, 20.0, 40.0), F4(50.0, 12.0, 15.0, 10.0)))
    assert_true(small == F4(10.0))


def test_pack_clip_radii_clamps_nan_neg_zero_infinities_and_degenerate_clips() raises:
    var clip = F4(0.0, 0.0, 40.0, 40.0)
    var nan = Float32(0.0) / Float32(0.0)
    assert_equal(pack_clip_radii(clip, F4(nan)), UInt32(0))
    assert_equal(pack_clip_radii(clip, F4(nan, 0.0, 0.0, 0.0)), UInt32(0))
    var mixed = unpack_clip_radii(pack_clip_radii(clip, F4(nan, 8.0, 0.0, 4.5)))
    assert_true(mixed == F4(0.0, 8.0, 0.0, 4.5))
    var neg = unpack_clip_radii(pack_clip_radii(clip, F4(nan, -8.0, 0.0, -4.5)))
    assert_true(neg == F4(0.0, -8.0, 0.0, -4.5))
    assert_equal(pack_clip_radii(clip, F4(-0.0)), UInt32(0))
    var inf = Float32(1.0) / Float32(0.0)
    assert_equal(pack_clip_radii(clip, F4(inf)), _bits_u32(20.0))
    assert_equal(pack_clip_radii(clip, F4(-inf)), _bits_u32(-20.0))
    var uniform_max = _bits_f32(UInt32(0x5FFF_FFFF))
    assert_equal(pack_clip_radii(F4(0.0, 0.0, 1e35, 1e35), F4(inf)), _bits_u32(uniform_max))
    assert_equal(pack_clip_radii(F4(0.0, 0.0, 1e35, 1e35), F4(-inf)), _bits_u32(-uniform_max))
    var bad_clips: List[F4] = [F4(nan, 0.0, 40.0, 40.0), F4(0.0, 0.0, 40.0, nan), F4(inf, 0.0, inf, 40.0), F4(40.0, 0.0, 10.0, 40.0), F4(0.0, 0.0, -0.0, 40.0)]
    for b in range(len(bad_clips)):
        assert_equal(pack_clip_radii(bad_clips[b], F4(10.0)), UInt32(0))
        assert_equal(pack_clip_radii(bad_clips[b], F4(-10.0)), UInt32(0))
    assert_equal(pack_clip_radii(F4(0.0, 0.0, inf, 40.0), F4(30.0)), _bits_u32(20.0))
    assert_equal(pack_clip_radii(F4(0.0, 0.0, inf, inf), F4(inf)), _bits_u32(uniform_max))


def test_inset_radius_keeps_zero_corners_square_under_negative_spread() raises:
    assert_equal(inset_radius(0.0, -4.0), 0.0)
    assert_equal(inset_radius(6.0, -4.0), 10.0)
    assert_equal(inset_radius(-6.0, -4.0), -10.0)
    assert_equal(inset_radius(-6.0, 8.0), 0.0)


def test_deco_line_cov_renders_dotted_dashed_and_wavy_in_one_quad() raises:
    var dotted = F4(2.0, 0.0, 0.5, 1.0)
    assert_equal(deco_line_cov(F2(0.5, 0.5), F2(10.0, 1.0), 1.0, dotted), 1.0)
    assert_equal(deco_line_cov(F2(1.5, 0.5), F2(10.0, 1.0), 1.0, dotted), 0.0)
    assert_equal(deco_line_cov(F2(2.5, 0.5), F2(10.0, 1.0), 1.0, dotted), 1.0)
    assert_equal(deco_line_cov(F2(10.5, 0.5), F2(10.0, 1.0), 1.0, dotted), 0.0)
    var dashed = F4(5.0, 3.0, 0.0, 2.0)
    var expected: List[Float32] = [1.0, 1.0, 1.0, 0.0, 0.0, 1.0]
    for x in range(6):
        assert_equal(deco_line_cov(F2(Float32(x) + 0.5, 0.5), F2(12.0, 1.0), 1.0, dashed), expected[x])
    var wave = F4(12.0, 2.0, 0.0, 3.0)
    assert_true(deco_line_cov(F2(3.0, 5.0), F2(24.0, 6.0), 2.0, wave) > 0.9)
    assert_true(deco_line_cov(F2(3.0, 1.0), F2(24.0, 6.0), 2.0, wave) < 0.05)
    assert_true(deco_line_cov(F2(9.0, 1.0), F2(24.0, 6.0), 2.0, wave) > 0.9)
    assert_true(deco_line_cov(F2(9.0, 5.0), F2(24.0, 6.0), 2.0, wave) < 0.05)
    assert_equal(deco_line_cov(F2(3.0, 3.0), F2(24.0, 6.0), 0.0, wave), 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
