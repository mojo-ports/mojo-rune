# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/cover.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""outline.wgsl's coverage on the CPU, line for line in f32 (`coverage`): masks placed before any
renderer can fill them come out as the GPU fills them.

Deviation: `Lanes` generic arithmetic is instantiated at one f32 lane (see lanes.mojo)."""
from std.math import floor
from std.memory import bitcast
from rune_text_raster.outline.mod import V2, V4, HINT_REACH, Outline
from rune_text_raster.outline.build.mod import SORT_MIN, CONNECTOR
from rune_text_raster.outline.lanes import lclamp, lmax, y_lanes, integrate_x
from rune_text_raster.outline.store.mod import OutlineStore


@fieldwise_init
struct HintXf(Copyable, ImplicitlyCopyable):
    """A hint transform's three texels as f32 lanes (`[[f32; 4]; 3]`)."""
    var a: V4
    var b: V4
    var c: V4


def moved(code: UInt32, r: Float32) -> V2:
    """A piece's dilation move for a 4-bit code (x step in bits 0-1, y step in bits 2-3)."""
    var x = (Float32(Int(code & 3)) - 1.0) * r
    var y = Float32(Int((code >> 2) & 3)) * r
    return V2(x, y)


def hint_y(y: Float32, a: V4, b: V4, c: V4) -> Float32:
    """The CoreGraphics hint transform's y mapping, piecewise over `a`, `b` and `c`."""
    if y < a[1]:
        return y
    if y <= a[2]:
        return (y - a[1]) * c[0] + a[1]
    if y <= b[0]:
        return (y - a[2]) * c[1] + a[3]
    if y <= b[2]:
        return y + (b[1] - b[0])
    return (y - b[2]) * c[2] + b[3]


def _band_index(u: Float32, scale: Float32, y0: Float32, inv_h: Float32, last: Float32) -> Int:
    """`((u / scale - y0) * inv_h).floor().clamp(0, last) as u32`, with NaN as 0."""
    var v = floor((u / scale - y0) * inv_h)
    if not (v > 0.0):
        return 0
    if v >= last:
        return Int(last)
    return Int(v)


def _f(bits: UInt32) -> Float32:
    return bitcast[DType.float32](bits)


def coverage(
    store: OutlineStore,
    rec: UInt32,
    hint: UInt32,
    local: V2,
    scale: Float32,
    r: Float32,
    hw: Float32,
) -> Float32:
    """How much of a pixel `2 * hw` rest px square at `local` the glyph of record `rec` covers.
    `scale` is rest px per font unit, `r` the dilation radius, `hint` the hint record (0: none)."""
    var head = store.texel(Int(rec))
    var count = head[1]
    var y0 = _f(head[2])
    var inv_h = _f(head[3])
    var has_hint = hint != 0
    var h = HintXf(V4(0.0), V4(0.0), V4(0.0))
    if has_hint:
        var t0 = store.texel(Int(hint))
        var t1 = store.texel(Int(hint) + 1)
        var t2 = store.texel(Int(hint) + 2)
        h = HintXf(
            V4(_f(t0[0]), _f(t0[1]), _f(t0[2]), _f(t0[3])),
            V4(_f(t1[0]), _f(t1[1]), _f(t1[2]), _f(t1[3])),
            V4(_f(t2[0]), _f(t2[1]), _f(t2[2]), _f(t2[3])),
        )
    var reach: Float32 = HINT_REACH if has_hint else 0.0
    var b0 = 0
    var b1 = 0
    if count > 1:
        var last = Float32(count - 1)
        b0 = _band_index(local[1] - hw - 2.0 * r - reach, scale, y0, inv_h, last)
        b1 = _band_index(local[1] + hw + reach, scale, y0, inv_h, last)
    var acc: Float32 = 0.0
    for band in range(b0, b1 + 1):
        var e0: Float32 = -3.0e38
        var e1: Float32 = 3.0e38
        if count > 1:
            e0 = (y0 + Float32(band) / inv_h) * scale
            e1 = (y0 + Float32(band + 1) / inv_h) * scale
        var entry = store.texel(Int(head[0]) + band)
        var sorted = entry[1] > UInt32(SORT_MIN)
        for k in range(Int(entry[1])):
            var t0 = store.texel(Int(entry[0]) + 2 * k)
            var t1 = store.texel(Int(entry[0]) + 2 * k + 1)
            if _f(t1[3]) * scale + r - local[0] <= -hw:
                if sorted:
                    break
                continue
            var code = t1[2]
            var oa = moved(code & 15, r)
            var ob = moved((code >> 4) & 15, r)
            var p0 = V2(_f(t0[0]) * scale + oa[0], _f(t0[1]) * scale + oa[1])
            var p1 = V2(_f(t0[2]) * scale + oa[0], _f(t0[3]) * scale + oa[1])
            var p2 = V2(_f(t1[0]) * scale + ob[0], _f(t1[1]) * scale + ob[1])
            var wlo = -hw
            var whi = hw
            var be0: Float32
            var be1: Float32
            var hb0 = e0 + oa[1]
            var hb1 = e1 + oa[1]
            var p0y = p0[1]
            var p1y = p1[1]
            var p2y = p2[1]
            if has_hint:
                be0 = hint_y(hb0, h.a, h.b, h.c)
                be1 = hint_y(hb1, h.a, h.b, h.c)
                p0y = hint_y(p0y, h.a, h.b, h.c)
                p1y = hint_y(p1y, h.a, h.b, h.c)
                p2y = hint_y(p2y, h.a, h.b, h.c)
            else:
                be0 = hb0
                be1 = hb1
            p0 = V2(p0[0], p0y)
            p1 = V2(p1[0], p1y)
            p2 = V2(p2[0], p2y)
            if (code & CONNECTOR) != 0:
                p1 = V2((p0[0] + p2[0]) * 0.5, (p0[1] + p2[1]) * 0.5)
            else:
                wlo = lmax(wlo, be0 - local[1])
                whi = min(whi, be1 - local[1])
            var q1 = V2(p0[0] - local[0], p0[1] - local[1])
            var q2 = V2(p1[0] - local[0], p1[1] - local[1])
            var q3 = V2(p2[0] - local[0], p2[1] - local[1])
            var lo = lmax(wlo, min(q1[1], q3[1]))
            var hi = min(whi, max(q1[1], q3[1]))
            if hi <= lo or max(q1[0], q3[0]) <= -hw:
                continue
            if min(q1[0], q3[0]) >= hw:
                acc += 2.0 * hw * (lclamp(q3[1], wlo, whi) - lclamp(q1[1], wlo, whi))
                continue
            var ty = y_lanes(q1[1], q2[1], q3[1], lo, hi)
            acc += integrate_x(q1, q2, q3, ty, hw)
    var v = abs(acc) / (4.0 * hw * hw)
    return min(v, 1.0)
