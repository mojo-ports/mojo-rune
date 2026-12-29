# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/track.rs
# (`impl VectorLerp for ShapeGradient`), Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`VectorLerp` for `rune_shape` `Gradient`, needed by the animated gradient path in compose.mojo.

rune_shape has no lerp of its own; upstream defines it in rune-vector's track.rs. The Mojo port
keeps it here (owned by 78.8) so rune_shape stays untouched.

Rules, as in track.rs:
- `t` not finite or `<= 0`, or equal gradients: return `a`. `t >= 1`: return `b`.
- An empty side fades in or out via `with_alpha`.
- Matching kinds lerp their geometry (radius floored at 1e-4); mismatched kinds switch at `t = 0.5`.
- Equal stop counts lerp stop-by-stop; otherwise the union of stop positions (sorted, deduplicated
  within `STOP_DEDUP_EPS`, capped at `MAX_GRADIENT_STOPS`) is sampled from both sides.
"""

from std.math import isfinite
from rune_core.color import Color
from rune_shape.shape_gradient import (
    F2,
    Gradient as ShapeGradient,
    KIND_LINEAR,
    KIND_LINEAR_ANGLE,
)
from rune_vector.track import lerp_color, lerp_f32

comptime STOP_DEDUP_EPS: Float32 = 1e-4
comptime MAX_GRADIENT_STOPS: Int = 64


def _clamp_unit(x: Float32) -> Float32:
    return min(max(x, Float32(0.0)), Float32(1.0))


def _lerp_f2(a: F2, b: F2, t: Float32) -> F2:
    return F2(lerp_f32(a[0], b[0], t), lerp_f32(a[1], b[1], t))


def _sort_ascending(mut xs: List[Float32]):
    """Insertion sort; stop lists are short (at most 2 * MAX_GRADIENT_STOPS)."""
    for i in range(1, len(xs)):
        var v = xs[i]
        var j = i
        while j > 0 and xs[j - 1] > v:
            xs[j] = xs[j - 1]
            j -= 1
        xs[j] = v


def gradient_lerp(a: ShapeGradient, b: ShapeGradient, t: Float32) -> ShapeGradient:
    """`ShapeGradient::lerp(&self, other, t)` from track.rs."""
    if not isfinite(t) or t <= 0.0 or a == b:
        return a.copy()
    if t >= 1.0:
        return b.copy()
    if a.is_empty():
        return b.with_alpha(t)
    if b.is_empty():
        return a.with_alpha(1.0 - t)

    # Geometry: matching kinds interpolate their fields; mismatched kinds switch at t = 0.5.
    var geom: ShapeGradient
    if a.kind == b.kind:
        geom = a.copy()
        if a.kind == KIND_LINEAR:
            geom.start = _lerp_f2(a.start, b.start, t)
            geom.end = _lerp_f2(a.end, b.end, t)
        elif a.kind == KIND_LINEAR_ANGLE:
            geom.angle = lerp_f32(a.angle, b.angle, t)
        else:
            geom.center = _lerp_f2(a.center, b.center, t)
            var rx = max(lerp_f32(a.radius[0], b.radius[0], t), Float32(1e-4))
            var ry = max(lerp_f32(a.radius[1], b.radius[1], t), Float32(1e-4))
            geom.radius = F2(rx, ry)
            geom.rotation = lerp_f32(a.rotation, b.rotation, t)
    elif t < 0.5:
        geom = a.copy()
    else:
        geom = b.copy()

    # Stops.
    var pos = List[Float32]()
    var col = List[Color]()
    if len(a.positions) == len(b.positions):
        for i in range(len(a.positions)):
            pos.append(_clamp_unit(lerp_f32(a.positions[i], b.positions[i], t)))
            col.append(lerp_color(a.colors[i], b.colors[i], t))
    else:
        var all_pos = List[Float32]()
        for p in a.positions:
            all_pos.append(p)
        for p in b.positions:
            all_pos.append(p)
        _sort_ascending(all_pos)
        var unique = List[Float32]()
        for p in all_pos:
            if len(unique) >= MAX_GRADIENT_STOPS:
                break
            if len(unique) == 0 or abs(p - unique[len(unique) - 1]) > STOP_DEDUP_EPS:
                unique.append(p)
        for p in unique:
            pos.append(p)
            col.append(lerp_color(a.sample(p), b.sample(p), t))
    return ShapeGradient.from_kind_and_stops(geom, pos, col)
