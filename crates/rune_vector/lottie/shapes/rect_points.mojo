# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# (`rounded_rect_points`). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rounded-rectangle outline points with the C library trig and hypot that Rust calls.

`rune_shape.rounded_rect_points` uses the `std.math` sin, cos and hypot, which differ from the
C library `sinf`, `cosf` and `hypotf` (what Rust `f32::sin_cos` and `f32::hypot` call) by 1 ulp on
a few percent of arguments. Those 1-ulp vertex differences break bit-exact Lottie goldens, so the
Lottie rect path uses this copy. The vertex order and the stop rules are unchanged.
"""
from std.ffi import external_call
from std.math import ceil, isfinite, sqrt
from rune_shape.shape_gradient import F4, F2
from rune_vector.transform import libm_sin_cos

comptime _PI32: Float32 = 3.14159274101257324
comptime _TAU32: Float32 = 6.28318548202514648
comptime _FRAC_PI_2_32: Float32 = 1.57079637050628662
comptime _TOLERANCE: Float32 = 0.1


def _hypot(a: Float32, b: Float32) -> Float32:
    return external_call["hypotf", Float32](a, b)


def rounded_rect_points_libm(rect: F4, radii: F4) -> List[F2]:
    var x = rect[0]
    var y = rect[1]
    var w = rect[2]
    var h = rect[3]
    var out = List[F2]()
    if not (w > 0.0 and h > 0.0 and isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)):
        return out^
    var r = F4(0.0, 0.0, 0.0, 0.0)
    for i in range(4):
        r[i] = max(radii[i], 0.0) if isfinite(radii[i]) else Float32(0.0)
    var f = Float32(1.0)
    if r[0] + r[1] > w:
        f = min(f, w / (r[0] + r[1]))
    if r[2] + r[3] > w:
        f = min(f, w / (r[2] + r[3]))
    if r[0] + r[3] > h:
        f = min(f, h / (r[0] + r[3]))
    if r[1] + r[2] > h:
        f = min(f, h / (r[1] + r[2]))
    for i in range(4):
        r[i] = r[i] * f
    if r[0] == 0.0 and r[1] == 0.0 and r[2] == 0.0 and r[3] == 0.0:
        out.append(F2(x, y))
        out.append(F2(x + w, y))
        out.append(F2(x + w, y + h))
        out.append(F2(x, y + h))
        return out^
    var cx = F4(x + r[0], x + w - r[1], x + w - r[2], x + r[3])
    var cy = F4(y + r[0], y + r[1], y + h - r[2], y + h - r[3])
    var a0 = F4(_PI32, Float32(1.5) * _PI32, 0.0, _FRAC_PI_2_32)
    var a1 = F4(Float32(1.5) * _PI32, _TAU32, _FRAC_PI_2_32, _PI32)
    for k in range(4):
        var rad = r[k]
        if rad <= 1e-4:
            out.append(F2(cx[k], cy[k]))
        else:
            var arc_len = rad * _FRAC_PI_2_32
            var sf = ceil(sqrt(arc_len / _TOLERANCE) * 0.5)
            sf = min(max(sf, 2.0), 64.0)
            var steps = Int(sf)
            for step in range(steps + 1):
                var a = a0[k] + (a1[k] - a0[k]) * (Float32(step) / Float32(steps))
                var sc = libm_sin_cos(a)
                var p = F2(cx[k] + rad * sc[1], cy[k] + rad * sc[0])
                var push = len(out) == 0
                if not push:
                    var prev = out[len(out) - 1]
                    push = _hypot(prev[0] - p[0], prev[1] - p[1]) > 1e-4
                if push:
                    out.append(p)
    if len(out) > 2:
        var f0 = out[0]
        var l0 = out[len(out) - 1]
        if _hypot(f0[0] - l0[0], f0[1] - l0[1]) <= 1e-4:
            _ = out.pop()
    return out^
