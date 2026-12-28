# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/lanes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The coverage integral on one f32 lane: `lane` (where a quadratic reaches a value), `y_lanes`
and `integrate_x`, with the `Lanes` trait's select-based `max` and `clamp`.

Deviation (speed-only, correctness-only rule): upstream's F4 (SSE2/simd128), F8 and Portable
vector lane types are not ported. Upstream states every lane runs the same IEEE single-precision
arithmetic as one lane alone, so the scalar form gives the same bits; the golden
(golden/outline/fill_golden.mojo, Rust side uses F8) checks this."""
from std.math import sqrt
from rune_text_raster.outline.mod import V2


def sqrt_nonneg(x: Float32) -> Float32:
    return sqrt(x)


def lmax(a: Float32, b: Float32) -> Float32:
    """`Lanes::max`: `a` where `a > b`, else `b` (so a NaN `a` gives `b`)."""
    return a if a > b else b


def lclamp(x: Float32, lo: Float32, hi: Float32) -> Float32:
    """`Lanes::clamp`: below `lo` is `lo`, then above `hi` is `hi`."""
    var v = lo if x < lo else x
    return hi if v > hi else v


def lane(a2: Float32, a1: Float32, q1: Float32, q3: Float32, v: Float32, rising: Bool) -> Float32:
    """One lane of `outline_integrate`: where the quadratic `a2 t^2 + a1 t + q1` reaches `v`."""
    var sg: Float32 = 1.0 if rising else -1.0
    var c = q1 - v
    var sat0 = (c * sg) >= 0.0
    var sat1 = ((q3 - v) * sg) <= 0.0
    var sq = sqrt_nonneg(lmax(a1 * a1 - 4.0 * a2 * c, 0.0))
    var qq = -0.5 * (a1 + (sq if a1 >= 0.0 else -sq))
    var use_r1 = (a1 < 0.0) == rising
    var num = qq if use_r1 else c
    var den = a2 if use_r1 else qq
    var valid = den != 0.0
    var t_raw: Float32 = 0.0
    if valid:
        t_raw = lclamp(num / den, 0.0, 1.0)
    if sat0:
        return 0.0
    if sat1:
        return 1.0
    return t_raw


def y_lanes(q1: Float32, q2: Float32, q3: Float32, lo: Float32, hi: Float32) -> V2:
    """Where a piece's y crosses `lo` and `hi`, from 0 to 1 (`y_lanes_on`, one lane)."""
    var a2 = q1 - 2.0 * q2 + q3
    var a1 = 2.0 * (q2 - q1)
    var rising = q3 >= q1
    var v0 = lo if rising else hi
    var v1 = hi if rising else lo
    return V2(lane(a2, a1, q1, q3, v0, rising), lane(a2, a1, q1, q3, v1, rising))


def integrate_x(q1: V2, q2: V2, q3: V2, t: V2, hx: Float32) -> Float32:
    """The box-filtered winding of a piece `q1 q2 q3` within the rows its y lanes `t` bound,
    `2 * hx` wide (`integrate_x`, one lane)."""
    var a2x = q1[0] - 2.0 * q2[0] + q3[0]
    var a2y = q1[1] - 2.0 * q2[1] + q3[1]
    var a1x = 2.0 * (q2[0] - q1[0])
    var a1y = 2.0 * (q2[1] - q1[1])
    var x_rising = q3[0] >= q1[0]
    var tx0 = lane(a2x, a1x, q1[0], q3[0], -hx, x_rising)
    var tx1 = lane(a2x, a1x, q1[0], q3[0], hx, x_rising)
    var tc0 = lclamp(tx0, t[0], t[1])
    var tc1 = lclamp(tx1, t[0], t[1])
    var t1 = tc0 if x_rising else tc1
    var t2 = lmax(tc1 if x_rising else tc0, t1)
    var inside: Float32 = 0.0
    if not (t2 <= t1):
        var half: Float32 = 0.5
        var tm = half * (t1 + t2)
        var d = half * (t2 - t1)
        var x_mid = (a2x * tm + a1x) * tm + q1[0] + hx
        var dmid0 = 2.0 * a2x * tm + a1x
        var dmid1 = 2.0 * a2y * tm + a1y
        var v = 2.0 * d * x_mid * dmid1 + (2.0 * d * d * d / 3.0) * (a2x * dmid1 + 2.0 * a2y * dmid0)
        inside = v
    var rab0 = t2 if x_rising else t[0]
    var rab1 = t[1] if x_rising else t1
    var d2 = lmax(rab1 - rab0, 0.0)
    var tm2 = 0.5 * (rab0 + rab1)
    var acc = inside + d2 * (2.0 * a2y * tm2 + a1y) * (2.0 * hx)
    if t[1] <= t[0]:
        return 0.0
    return acc
