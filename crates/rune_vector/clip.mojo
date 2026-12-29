# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/clip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Analytic 2D convex polygon and polyline clipping helpers for `ShapeSink` (78.3).

Ported: `dist_sq`, `fill_convex_clip`, `extract_convex_clip_into`, `clip_poly_against_convex_with`,
`clip_poly_against_convex_in_place`, `clip_segment_against_convex`. Output buffers are `mut` List
out-parameters, and ring pooling uses `take_points` and `recycle_ring` from the ported morph and sink
scratch helpers.

Deviation: `clip_segment_against_convex` returns `Optional[ClipSegment]` in place of
`Option<([f32; 2], [f32; 2])>`.
"""

from rune_core.color import Color
from rune_shape.path import Path
from rune_vector.morph.scratch import V2, take_points
from rune_vector.sink.scratch import recycle_ring
from rune_vector.transform import Affine2

comptime CLIP_EPS: Float64 = 1e-5
comptime CLIP_CONVEX_EPS: Float64 = 1e-3
comptime CLIP_DEDUP_SQ: Float32 = 1e-10


struct ClipSegment(Copyable):
    """A clipped segment `[a, b]` in world space."""

    var a: V2
    var b: V2

    def __init__(out self, a: V2, b: V2):
        self.a = a
        self.b = b


def _cross2(a: V2, b: V2, c: V2) -> Float64:
    return (Float64(b[0]) - Float64(a[0])) * (Float64(c[1]) - Float64(a[1])) - (
        Float64(b[1]) - Float64(a[1])
    ) * (Float64(c[0]) - Float64(a[0]))


def dist_sq(a: V2, b: V2) -> Float32:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    return dx * dx + dy * dy


def fill_convex_clip(points: List[V2], world_transform: Affine2, mut pts: List[V2]) -> Bool:
    """Maps `points` through `world_transform` into `pts`, drops near-duplicates, and returns `True`
    only for a finite, non-degenerate, convex ring. `pts` is normalised to counter-clockwise."""
    pts.clear()
    for i in range(len(points)):
        var q = world_transform.transform_point(points[i])
        if not (q[0] - q[0] == 0.0 and q[1] - q[1] == 0.0):
            return False
        if len(pts) == 0 or dist_sq(pts[len(pts) - 1], q) > CLIP_DEDUP_SQ:
            pts.append(q)
    while len(pts) > 2 and dist_sq(pts[0], pts[len(pts) - 1]) <= CLIP_DEDUP_SQ:
        _ = pts.pop()
    if len(pts) < 3:
        return False
    var area2: Float64 = 0.0
    var n = len(pts)
    for i in range(n):
        var a = pts[i]
        var b = pts[(i + 1) % n]
        area2 += Float64(a[0]) * Float64(b[1]) - Float64(b[0]) * Float64(a[1])
    if not (area2 - area2 == 0.0) or abs(area2) <= 1e-6:
        return False
    if area2 < 0.0:
        pts.reverse()
    for i in range(n):
        if _cross2(pts[i], pts[(i + 1) % n], pts[(i + 2) % n]) < -CLIP_CONVEX_EPS:
            return False
    return True


def extract_convex_clip_into(
    path: Path, world_transform: Affine2, mut spare_rings: List[List[V2]]
) -> Optional[List[V2]]:
    """A CCW convex ring in world space from the first subpath with at least 3 points, or `None`
    (the buffer goes back to `spare_rings`) when the path is empty, degenerate, non-finite or concave."""
    if not world_transform.is_finite():
        return None
    for s in range(len(path.subpaths)):
        if len(path.subpaths[s].points) >= 3:
            var pts = take_points(spare_rings, len(path.subpaths[s].points))
            if fill_convex_clip(path.subpaths[s].points, world_transform, pts):
                return pts^
            recycle_ring(pts^, spare_rings)
            return None
    return None


def _push_intersection(prev: V2, curr: V2, prev_d: Float64, curr_d: Float64, mut out: List[V2]):
    var denom = prev_d - curr_d
    if abs(denom) > 1e-12:
        var t = Float32(min(max(prev_d / denom, 0.0), 1.0))
        out.append(V2(prev[0] + (curr[0] - prev[0]) * t, prev[1] + (curr[1] - prev[1]) * t))


def _clip_poly_edge(src: List[V2], a: V2, b: V2, mut out: List[V2]):
    out.clear()
    var prev = src[len(src) - 1]
    var prev_d = _cross2(a, b, prev)
    for i in range(len(src)):
        var curr = src[i]
        var curr_d = _cross2(a, b, curr)
        var prev_in = prev_d >= -CLIP_EPS
        var curr_in = curr_d >= -CLIP_EPS
        if curr_in:
            if not prev_in:
                _push_intersection(prev, curr, prev_d, curr_d, out)
            out.append(curr)
        elif prev_in:
            _push_intersection(prev, curr, prev_d, curr_d, out)
        prev = curr
        prev_d = curr_d


def clip_poly_against_convex_with(
    poly: List[V2], clip: List[V2], mut out: List[V2], mut tmp: List[V2]
):
    """Clips `poly` against the CCW convex polygon `clip` into `out`, ping-ponging with `tmp`."""
    out.clear()
    if len(poly) < 3:
        return
    var cn = len(clip)
    if cn == 0:
        for i in range(len(poly)):
            out.append(poly[i])
        return
    _clip_poly_edge(poly, clip[0], clip[1 % cn], out)
    for i in range(1, cn):
        if len(out) < 3:
            out.clear()
            return
        swap(out, tmp)
        _clip_poly_edge(tmp, clip[i], clip[(i + 1) % cn], out)
    if len(out) < 3:
        out.clear()


def clip_poly_against_convex_in_place(mut poly: List[V2], clip: List[V2], mut scratch: List[V2]):
    """Clips `poly` in place against the CCW convex polygon `clip`, ping-ponging with `scratch`."""
    var cn = len(clip)
    for i in range(cn):
        if len(poly) < 3:
            poly.clear()
            return
        _clip_poly_edge(poly, clip[i], clip[(i + 1) % cn], scratch)
        swap(poly, scratch)
    if len(poly) < 3:
        poly.clear()


def clip_segment_against_convex(p0: V2, p1: V2, clip: List[V2]) -> Optional[ClipSegment]:
    """The part of segment `p0 -> p1` inside the CCW convex polygon `clip`, or `None` when nothing
    (or a zero-length piece) survives."""
    var t0: Float64 = 0.0
    var t1: Float64 = 1.0
    var cn = len(clip)
    for i in range(cn):
        var a = clip[i]
        var b = clip[(i + 1) % cn]
        var d0 = _cross2(a, b, p0)
        var d1 = _cross2(a, b, p1)
        var denom = d1 - d0
        if abs(denom) <= 1e-12:
            if d0 < -CLIP_EPS:
                return None
            continue
        var t = -d0 / denom
        if denom > 0.0:
            t0 = max(t0, t)
        else:
            t1 = min(t1, t)
        if t0 > t1 + 1e-9:
            return None
    var f0 = Float32(min(max(t0, 0.0), 1.0))
    var f1 = Float32(min(max(t1, 0.0), 1.0))
    if f1 <= f0 + 1e-6:
        return None
    return ClipSegment(
        V2(p0[0] + (p1[0] - p0[0]) * f0, p0[1] + (p1[1] - p0[1]) * f0),
        V2(p0[0] + (p1[0] - p0[0]) * f1, p0[1] + (p1[1] - p0[1]) * f1),
    )
