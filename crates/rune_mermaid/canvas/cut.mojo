# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/cut.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Curve cutting against an axis-aligned rect (Liang-Barsky), with flat CSR run storage.

Deviations: points are `Point` (SIMD[float32, 2]); a rect is `Rect` (SIMD[float32, 4]) as
`[x0, y0, x1, y1]`; Rust `Range<usize>` is `Run(start, end)`; `&mut Option<usize>` is
`mut split: Optional[Int]`; the Rust wasm32 `cfg_attr` lines have no Mojo equivalent and are dropped.
"""
from std.math import sqrt

comptime Point = SIMD[DType.float32, 2]
comptime Rect = SIMD[DType.float32, 4]


@fieldwise_init
struct Run(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


def dist(a: Point, b: Point) -> Float32:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    return sqrt(dx * dx + dy * dy)


def lerp(a: Point, b: Point, t: Float32) -> Point:
    return Point(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def inside_span(a: Point, b: Point, rect: Rect) -> Tuple[Bool, Float32, Float32]:
    """The part of a->b inside rect as a range of t (Liang-Barsky): (found, t0, t1)."""
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    var t0 = Float32(0.0)
    var t1 = Float32(1.0)
    var ps = SIMD[DType.float32, 4](-dx, dx, -dy, dy)
    var qs = SIMD[DType.float32, 4](a[0] - rect[0], rect[2] - a[0], a[1] - rect[1], rect[3] - a[1])
    for k in range(4):
        var p = ps[k]
        var q = qs[k]
        if abs(p) < 1e-9:
            if q < 0.0:
                return (False, t0, t1)
        else:
            var r = q / p
            if p < 0.0:
                t0 = max(t0, r)
            else:
                t1 = min(t1, r)
    return (t0 < t1, t0, t1)


def outside_into(
    curve: List[Point], rect: Rect, mut out_pts: List[Point], mut out_ranges: List[Run]
):
    """Appends the runs of `curve` outside `rect`, cut where they cross its edge.

    Runs shorter than two points are dropped.
    """
    var run_start = len(out_pts)
    for i in range(len(curve) - 1):
        var a = curve[i]
        var b = curve[i + 1]
        if len(out_pts) == run_start:
            out_pts.append(a)
        var span = inside_span(a, b, rect)
        if not span[0]:
            out_pts.append(b)
        else:
            var t0 = span[1]
            var t1 = span[2]
            if t0 > 0.0:
                out_pts.append(lerp(a, b, t0))
            if len(out_pts) - run_start >= 2:
                out_ranges.append(Run(run_start, len(out_pts)))
            else:
                out_pts.shrink(run_start)
            run_start = len(out_pts)
            if t1 < 1.0:
                out_pts.append(lerp(a, b, t1))
                out_pts.append(b)
    if len(out_pts) - run_start >= 2:
        out_ranges.append(Run(run_start, len(out_pts)))
    else:
        out_pts.shrink(run_start)


def outside(curve: List[Point], rect: Rect) -> List[List[Point]]:
    """The runs of `curve` outside `rect`, each as its own list of points."""
    var pts = List[Point]()
    var ranges = List[Run]()
    outside_into(curve, rect, pts, ranges)
    var out = List[List[Point]]()
    for r in ranges:
        var run = List[Point]()
        for k in range(r.start, r.end):
            run.append(pts[k])
        out.append(run^)
    return out^


struct RunScratch(Movable):
    """Reusable double-buffered flat CSR storage for sequential `outside_into` cuts."""

    var pts_a: List[Point]
    var ranges_a: List[Run]
    var pts_b: List[Point]
    var ranges_b: List[Run]

    def __init__(out self):
        self.pts_a = List[Point]()
        self.ranges_a = List[Run]()
        self.pts_b = List[Point]()
        self.ranges_b = List[Run]()

    def cut_single(mut self, curve: List[Point], rect: Rect):
        """Replaces the active buffer with the runs of `curve` outside `rect`."""
        self.pts_a.clear()
        self.ranges_a.clear()
        outside_into(curve, rect, self.pts_a, self.ranges_a)

    def cut_all(mut self, rect: Rect, mut split: Optional[Int]):
        """Cuts every active run against `rect` into the back buffer, keeps `split` on the
        boundary index in the new run list, then swaps the buffers."""
        self.pts_b.clear()
        self.ranges_b.clear()
        var before = 0
        for j in range(len(self.ranges_a)):
            var r = self.ranges_a[j]
            var sub = List[Point]()
            for k in range(r.start, r.end):
                sub.append(self.pts_a[k])
            outside_into(sub, rect, self.pts_b, self.ranges_b)
            if split and j < split.value():
                before = len(self.ranges_b)
        if split:
            split = Optional[Int](before)
        swap(self.pts_a, self.pts_b)
        swap(self.ranges_a, self.ranges_b)

    def pts(self) -> ref[self.pts_a] List[Point]:
        return self.pts_a

    def ranges(self) -> ref[self.ranges_a] List[Run]:
        return self.ranges_a
