# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/route/curve.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cubic and monotone Hermite curve sampling, plus point, segment and rect geometry helpers, for
edge routes in layout axes.

Deviations: the Rust `samples_ok(a, b, m0, m1, impl FnMut(point) -> bool) -> bool` takes a
closure. Mojo 1.3 has no closures, so `sample_points` returns every point the closure would have
seen, in order. The caller applies its predicate to that list; the Rust early exit at the first
rejected point gives the same answer, since the predicate is pure.
"""
from std.math import ceil
from rune_mermaid.canvas.cut import Point, Rect, dist, lerp
from rune_mermaid.canvas.geometry import bezier


struct Controls(Copyable, ImplicitlyCopyable):
    """Controls and sample count for one cubic (Rust `controls` result)."""

    var found: Bool
    var c1: Point
    var c2: Point
    var steps: Int

    def __init__(out self, found: Bool, c1: Point, c2: Point, steps: Int):
        self.found = found
        self.c1 = c1
        self.c2 = c2
        self.steps = steps


def _controls(a: Point, b: Point, m0: Float32, m1: Float32) -> Controls:
    """Controls and sample count for the cubic from `a` to `b` with endpoint slopes `m0`, `m1`;
    `found` is False when the segment runs straight along the rank axis."""
    var dy = b[1] - a[1]
    var c1: Point
    var c2: Point
    if m0 == 0.0 and m1 == 0.0:
        var dxa = b[0] - a[0]
        if dxa < 0.0:
            dxa = -dxa
        if dxa < 0.25:
            return Controls(False, Point(0.0, 0.0), Point(0.0, 0.0), 0)
        c1 = Point(a[0], a[1] + dy * 0.5)
        c2 = Point(b[0], b[1] - dy * 0.5)
    else:
        c1 = Point(a[0] + m0 * dy / 3.0, a[1] + dy / 3.0)
        c2 = Point(b[0] - m1 * dy / 3.0, b[1] - dy / 3.0)
    var length = dist(a, c1) + dist(c1, c2) + dist(c2, b)
    var steps_f = ceil(length / 3.0)
    if steps_f < 8.0:
        steps_f = 8.0
    if steps_f > 96.0:
        steps_f = 96.0
    return Controls(True, c1, c2, Int(steps_f))


def _seg_points(w0: Point, w1: Point, mut out: List[Point]):
    """The points a straight segment is tested at: `w0` and every step up to, excluding, `w1`."""
    var steps_f = ceil(dist(w0, w1) / 3.0)
    if steps_f < 1.0:
        steps_f = 1.0
    var steps = Int(steps_f)
    for k in range(steps):
        out.append(lerp(w0, w1, Float32(k) / Float32(steps)))


def sample_points(a: Point, b: Point, m0: Float32, m1: Float32) -> List[Point]:
    """Every point `samples_ok` tests along a cubic/Hermite segment from `a` to `b` (ending at
    `b`), in test order."""
    var out = List[Point]()
    var ctl = _controls(a, b, m0, m1)
    if not ctl.found:
        _seg_points(a, b, out)
        out.append(b)
        return out^
    var prev = a
    for s in range(1, ctl.steps + 1):
        var cur = bezier(a, ctl.c1, ctl.c2, b, Float32(s) / Float32(ctl.steps))
        _seg_points(prev, cur, out)
        prev = cur
    out.append(b)
    return out^


def anchor_slopes(anchors: List[Point]) -> List[Float32]:
    """Monotone cubic Hermite (Fritsch–Carlson) slopes `dx/dy` at each anchor."""
    var n = len(anchors)
    var slopes = List[Float32](length=n, fill=Float32(0.0))
    for k in range(1, n - 1):
        var dy0 = anchors[k][1] - anchors[k - 1][1]
        var dx0 = anchors[k][0] - anchors[k - 1][0]
        var d0 = Float32(0.0)
        if not (_abs(dx0) < 0.25 or _abs(dy0) < 0.0001):
            d0 = dx0 / dy0
        var dy1 = anchors[k + 1][1] - anchors[k][1]
        var dx1 = anchors[k + 1][0] - anchors[k][0]
        var d1 = Float32(0.0)
        if not (_abs(dx1) < 0.25 or _abs(dy1) < 0.0001):
            d1 = dx1 / dy1
        if dy0 * dy1 > 0.0 and d0 * d1 > 0.0:
            var h0 = _abs(dy0)
            var h1 = _abs(dy1)
            var w1 = 2.0 * h1 + h0
            var w2 = h1 + 2.0 * h0
            slopes[k] = (w1 + w2) / (w1 / d0 + w2 / d1)
    return slopes^


def _abs(v: Float32) -> Float32:
    return -v if v < 0.0 else v


def curve_with_slopes(anchors: List[Point], slopes: List[Float32]) -> List[Point]:
    var out = List[Point]()
    out.append(anchors[0])
    for k in range(len(anchors) - 1):
        var a = anchors[k]
        var b = anchors[k + 1]
        var ctl = _controls(a, b, slopes[k], slopes[k + 1])
        if not ctl.found:
            out.append(b)
        else:
            for s in range(1, ctl.steps + 1):
                out.append(bezier(a, ctl.c1, ctl.c2, b, Float32(s) / Float32(ctl.steps)))
    return out^


def along(pts: List[Point], y: Float32) -> Tuple[Bool, Float32]:
    """Where `pts` crosses the rank coordinate `y`: `(found, x)`."""
    for i in range(len(pts) - 1):
        var a = pts[i]
        var b = pts[i + 1]
        if (a[1] - y) * (b[1] - y) > 0.0 or _abs(a[1] - b[1]) < 0.00001:
            continue
        return (True, a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]))
    return (False, Float32(0.0))


def straddles(r: Rect, c: Rect) -> Bool:
    """Whether rect `r` lies partly inside and partly outside rect `c` (both `[x0, y0, x1, y1]`)."""
    var overlaps = r[0] < c[2] and r[2] > c[0] and r[1] < c[3] and r[3] > c[1]
    var within = r[0] >= c[0] and r[2] <= c[2] and r[1] >= c[1] and r[3] <= c[3]
    return overlaps and not within


def seg_dist(p: Point, a: Point, b: Point) -> Float32:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    var l = dx * dx + dy * dy
    var t = Float32(0.0)
    if l >= 0.000001:
        t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l
        if t < 0.0:
            t = 0.0
        if t > 1.0:
            t = 1.0
    return dist(p, Point(a[0] + dx * t, a[1] + dy * t))
