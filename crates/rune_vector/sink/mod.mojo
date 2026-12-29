# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Renderer-agnostic output seam (`VectorSink`, `ResolvedPaint`, `VectorMatteMode`) and the clip and
contour helpers of `sink.rs` (78.3).

Ported: `ALPHA_EPS`, `MAX_SIMPLE_FILL_COORD`, `clamp_alpha`, `map_point`, `transform_points`,
`CollectedContours` (as a plain `List[List[V2]]`), `is_strictly_convex_simple`, `clip_polygon_with`,
`clip_polyline_runs` (emitted runs returned instead of a closure), `VectorMatteMode`, `ResolvedPaint`
(with `with_opacity` and `is_invisible`), and the `VectorSink` trait with its default-free method set.

Deviations: `VectorSink` is a Mojo trait used as a generic bound (no trait objects in Mojo 1.3).
Upstream default method bodies are written out by each implementor. `ResolvedPaint` is a tagged
struct (`is_gradient`), not a sum type. `ShapeSink` (the one implementor) and the sink test that
needs it are 78.12 (sink/shape_sink.mojo).

Deferred (one reason each):
- `mod scratch` thread-local pool, `SinkScratchGuard` and the rest/trim hooks: see sink/scratch.mojo.
- The inline upstream test `single_contour_solid_fills_stay_compound_for_svg_boundaries`: needs
  `ShapeSink` (78.12).
"""

from std.math import isfinite

from rune_core.color import Color
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient
from rune_shape.stroke_core import FillRule, LineCap, StrokeStyle
from rune_shape.path import Path
from rune_vector.morph.scratch import V2
from rune_vector.transform import Affine2
from rune_vector.clip import (
    ClipSegment,
    clip_poly_against_convex_in_place,
    clip_poly_against_convex_with,
    clip_segment_against_convex,
    dist_sq,
)

comptime ALPHA_EPS: Float32 = 1e-4
comptime MAX_SIMPLE_FILL_COORD: Float64 = 1e14


def clamp_alpha(a: Float32) -> Float32:
    """Clamps alpha to `[0, 1]`; non-finite values become `0`."""
    if isfinite(a):
        return min(max(a, Float32(0.0)), Float32(1.0))
    return Float32(0.0)


def map_point(p: V2, transform: Optional[Affine2]) -> V2:
    """Applies `transform` to `p`, or returns `p` unchanged when there is none."""
    if transform:
        return transform.value().transform_point(p)
    return p


def transform_points(points: List[V2], transform: Optional[Affine2]) -> List[V2]:
    """Returns a copy of `points` with `transform` applied (a plain copy when there is none)."""
    var out = List[V2](capacity=len(points))
    for i in range(len(points)):
        out.append(map_point(points[i], transform))
    return out^


comptime CollectedContours = List[List[V2]]


def is_strictly_convex_simple(points: List[V2]) -> Bool:
    """True when `points` is a finite, non-degenerate, winding-1 strictly convex polygon whose edge
    lengths and turn clearances exceed `triangulate_compound`'s sanitization tolerance."""
    var n = len(points)
    if n < 3:
        return False
    var x0: Float64 = 1.7976931348623157e308
    var y0: Float64 = 1.7976931348623157e308
    var x1: Float64 = -1.7976931348623157e308
    var y1: Float64 = -1.7976931348623157e308
    for i in range(n):
        var x = Float64(points[i][0])
        var y = Float64(points[i][1])
        if not isfinite(x) or not isfinite(y) or abs(x) > MAX_SIMPLE_FILL_COORD or abs(y) > MAX_SIMPLE_FILL_COORD:
            return False
        x0 = min(x0, x)
        y0 = min(y0, y)
        x1 = max(x1, x)
        y1 = max(y1, y)
    var eps = max(max(x1 - x0, y1 - y0), 1.0) * 1e-6
    var eps2 = eps * eps
    var sign = 0
    var lex_mins = 0
    var area2: Float64 = 0.0
    for i in range(n):
        var pa = points[n - 1] if i == 0 else points[i - 1]
        var pb = points[i]
        var pc = points[0] if i + 1 == n else points[i + 1]
        var ax = Float64(pa[0])
        var ay = Float64(pa[1])
        var bx = Float64(pb[0])
        var by = Float64(pb[1])
        var cx = Float64(pc[0])
        var cy = Float64(pc[1])
        var abx = bx - ax
        var aby = by - ay
        var bcx = cx - bx
        var bcy = cy - by
        var d_ab = abx * abx + aby * aby
        var d_bc = bcx * bcx + bcy * bcy
        if d_ab <= eps2:
            return False
        var cr = abx * bcy - aby * bcx
        if cr * cr <= 4.0 * eps2 * max(d_ab, d_bc):
            return False
        var s = 1 if cr > 0.0 else -1
        if sign == 0:
            sign = s
        elif sign != s:
            return False
        if (bx < ax or (bx == ax and by < ay)) and (bx < cx or (bx == cx and by < cy)):
            lex_mins += 1
            if lex_mins > 1:
                return False
        area2 += ax * by - bx * ay
    return lex_mins == 1 and isfinite(area2) and abs(area2) > eps2


def clip_polygon_with(
    clips: List[Optional[List[V2]]],
    points: List[V2],
    transform: Optional[Affine2],
    mut clip_a: List[V2],
    mut clip_b: List[V2],
) -> Optional[List[V2]]:
    """Clips `points` (optionally transformed) against every active clip ring, ping-ponging with
    `clip_a` and `clip_b`. Returns `None` when fewer than 3 vertices survive."""
    if len(points) < 3:
        return None
    var active = List[Int]()
    for k in range(len(clips)):
        if clips[k]:
            active.append(k)
    var start = 0
    if transform:
        clip_a.clear()
        for i in range(len(points)):
            clip_a.append(transform.value().transform_point(points[i]))
    else:
        if len(active) == 0:
            return points.copy()
        var first = clips[active[0]].value().copy()
        clip_poly_against_convex_with(points, first, clip_a, clip_b)
        start = 1
    for j in range(start, len(active)):
        if len(clip_a) < 3:
            return None
        var ring = clips[active[j]].value().copy()
        clip_poly_against_convex_in_place(clip_a, ring, clip_b)
    if len(clip_a) >= 3:
        return clip_a.copy()
    return None


def clip_polyline_runs(
    clips: List[Optional[List[V2]]],
    points: List[V2],
    closed: Bool,
    transform: Optional[Affine2],
) -> List[List[V2]]:
    """Clipped contiguous polyline runs, in order. Upstream streams each run through a closure; here
    the finished runs are returned."""
    var emitted = List[List[V2]]()
    var run = List[V2]()
    if len(points) < 2:
        return emitted^
    var seg_count = len(points) if (closed and len(points) >= 3) else len(points) - 1
    var first = map_point(points[0], transform)
    var p0 = first
    for nxt in range(1, seg_count + 1):
        var p1 = map_point(points[nxt], transform) if nxt < len(points) else first
        var seg = ClipSegment(p0, p1)
        p0 = p1
        var alive = True
        for k in range(len(clips)):
            if not clips[k]:
                continue
            var ring = clips[k].value().copy()
            var clipped = clip_segment_against_convex(seg.a, seg.b, ring)
            if clipped:
                seg = clipped.value().copy()
            else:
                alive = False
                break
        if not alive:
            continue
        if len(run) > 0 and dist_sq(run[len(run) - 1], seg.a) <= 1e-6:
            run.append(seg.b)
        else:
            if len(run) > 0:
                emitted.append(run.copy())
                run.clear()
            run.append(seg.a)
            run.append(seg.b)
    if len(run) > 0:
        emitted.append(run.copy())
    return emitted^


@fieldwise_init
struct VectorMatteMode(Copyable, ImplicitlyCopyable, Equatable):
    """Compositing mode for a `VectorMatte` track matte."""

    var kind: Int

    comptime ALPHA = VectorMatteMode(0)
    comptime ALPHA_INVERTED = VectorMatteMode(1)
    comptime LUMA = VectorMatteMode(2)
    comptime LUMA_INVERTED = VectorMatteMode(3)


struct ResolvedPaint(Copyable):
    """Evaluated fill paint delivered to a `VectorSink`: a solid straight-alpha colour, or a gradient
    in local shape coordinates (`is_gradient` selects which field is meaningful)."""

    var is_gradient: Bool
    var color: Color
    var gradient: Gradient

    def __init__(out self, is_gradient: Bool, color: Color, var gradient: Gradient):
        self.is_gradient = is_gradient
        self.color = color
        self.gradient = gradient^

    @staticmethod
    def solid(color: Color) -> ResolvedPaint:
        return ResolvedPaint(False, color, Gradient(0))

    @staticmethod
    def linear_gradient(var gradient: Gradient) -> ResolvedPaint:
        return ResolvedPaint(True, Color.TRANSPARENT(), gradient^)

    def with_opacity(self, opacity: Float32) -> ResolvedPaint:
        """A copy whose alpha is multiplied by `opacity` (clamped to `0.0..=1.0`)."""
        var o = clamp_alpha(opacity)
        if self.is_gradient:
            return ResolvedPaint(True, self.color, self.gradient.with_alpha(o))
        var c = self.color
        c.a = clamp_alpha(c.a) * o
        return ResolvedPaint(False, c, Gradient(0))

    def is_invisible(self) -> Bool:
        """True when the paint contributes zero visible coverage."""
        if not self.is_gradient:
            return not isfinite(self.color.a) or self.color.a <= ALPHA_EPS
        if self.gradient.is_empty():
            return True
        for i in range(len(self.gradient.colors)):
            var a = self.gradient.colors[i].a
            if isfinite(a) and a > ALPHA_EPS:
                return False
        return True


trait VectorSink:
    """Renderer-agnostic visitor receiving evaluated vector primitives in painter order.

    Upstream provides no-op defaults for the scene, group, clip and matte hooks; implementors here
    define every method. `ShapeSink` (78.12) is the built-in implementor.
    """

    def begin_scene(mut self, view_box: V2):
        ...

    def begin_group(mut self, world_transform: Affine2, opacity: Float32):
        ...

    def end_group(mut self):
        ...

    def push_clip(mut self, path: Path, rule: FillRule, world_transform: Affine2):
        ...

    def pop_clip(mut self):
        ...

    def push_matte(mut self, mode: VectorMatteMode, path: Path, rule: FillRule, world_transform: Affine2):
        ...

    def pop_matte(mut self):
        ...

    def fill_path(
        mut self,
        path: Path,
        rule: FillRule,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        ...

    def fill_area(
        mut self,
        area: Area,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        ...

    def fill_rect(
        mut self,
        rect: SIMD[DType.float32, 4],
        radii: SIMD[DType.float32, 4],
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        ...

    def stroke_path(
        mut self,
        path: Path,
        width: Float32,
        cap: LineCap,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        ...

    def stroke_path_styled(
        mut self,
        path: Path,
        width: Float32,
        style: StrokeStyle,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        ...

    def end_scene(mut self):
        ...
