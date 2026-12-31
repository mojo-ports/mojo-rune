# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/convex/geom.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The float steps Ganesh's convex tessellator takes, as Skia takes them: points
(`SkPoint::setLength` scales in double and rounds once), Wang's formula for how many points a
curve may flatten into, and `GrPathUtils`' recursive flattening.

Deviations (correctness-only rule):
- `quadratic_points` and `cubic_points` append to a caller-owned `List[V]` instead of a `&mut Vec`.
"""
from std.math import sqrt, isfinite
from std.memory import bitcast


@fieldwise_init
struct V(Copyable, ImplicitlyCopyable, Movable):
    var x: Float32
    var y: Float32

    def dot(self, o: V) -> Float32:
        return self.x * o.x + self.y * o.y

    def cross(self, o: V) -> Float32:
        return self.x * o.y - self.y * o.x

    def distance_sqd(self, o: V) -> Float32:
        var d = self - o
        return d.dot(d)

    def orthog(self, side: Int) -> V:
        """`SkPointPriv::MakeOrthog`: `side` 1 (right) turns `(x, y)` to `(-y, x)`, -1 to `(y, -x)`."""
        if side == 1:
            return V(-self.y, self.x)
        return V(self.y, -self.x)

    def set_length(mut self, length: Float32) -> Bool:
        """`SkPoint::setLength`: false (and zero) if it can't be."""
        var xx = Float64(self.x)
        var yy = Float64(self.y)
        var scale = Float64(length) / sqrt(xx * xx + yy * yy)
        var x = Float32(xx * scale)
        var y = Float32(yy * scale)
        if not (isfinite(x) and isfinite(y)) or (x == 0.0 and y == 0.0):
            self = V(0.0, 0.0)
            return False
        self = V(x, y)
        return True

    def normalize(mut self) -> Bool:
        return self.set_length(1.0)

    def __add__(self, o: V) -> V:
        return V(self.x + o.x, self.y + o.y)

    def __sub__(self, o: V) -> V:
        return V(self.x - o.x, self.y - o.y)

    def __mul__(self, s: Float32) -> V:
        return V(self.x * s, self.y * s)

    def __neg__(self) -> V:
        return V(-self.x, -self.y)


def nearly_zero(x: Float32) -> Bool:
    """`SkScalarNearlyZero`: within 1/4096."""
    return abs(x) <= 1.0 / 4096.0


def nearly_equal(a: Float32, b: Float32) -> Bool:
    """`SkScalarNearlyEqual`: within 1/4096."""
    return nearly_zero(a - b)


def _midpoint(a: V, b: V) -> V:
    return V(
        Float32((Float64(a.x) + Float64(b.x)) * 0.5),
        Float32((Float64(a.y) + Float64(b.y)) * 0.5),
    )


def _nextlog2(x: Float32) -> UInt32:
    """Wang's formula's `nextlog2`: ceil(log2(x)) for x > 1, else 0."""
    if not (x > 1.0):
        return 0
    var bits = bitcast[DType.uint32](x) + ((UInt32(1) << 23) - 1)
    var e = Int((bits >> 23) & 0xFF) - 127
    if e < 0:
        return 0
    return UInt32(e)


def _nextlog16(x: Float32) -> UInt32:
    return (_nextlog2(x) + 3) >> 2


def quadratic_log2(precision: Float32, p0: V, p1: V, p2: V) -> UInt32:
    var v = p1 * -2.0 + p0 + p2
    return _nextlog16((v.x * v.x + v.y * v.y) * (0.0625 * (precision * precision)))


def cubic_log2(precision: Float32, p0: V, p1: V, p2: V, p3: V) -> UInt32:
    var a = p1 * -2.0 + p0 + p2
    var b = p2 * -2.0 + p1 + p3
    var aa = a.x * a.x + a.y * a.y
    var bb = b.x * b.x + b.y * b.y
    var m = aa if aa > bb else bb
    return _nextlog16(m * (0.5625 * (precision * precision)))


def max_vertices(log2: UInt32) -> UInt32:
    """`max_bezier_vertices`."""
    var l = log2 if log2 < 10 else 10
    return UInt32(1) << l


def distance_to_segment_sqd(pt: V, a: V, b: V) -> Float32:
    """`SkPointPriv::DistanceToLineSegmentBetweenSqd`."""
    var u = b - a
    var v = pt - a
    var u_len = u.dot(u)
    var u_dot_v = u.dot(v)
    if u_dot_v <= 0.0:
        return v.dot(v)
    if u_dot_v > u_len:
        return b.distance_sqd(pt)
    var det = u.cross(v)
    var t = det / u_len * det
    if isfinite(t):
        return t
    return v.dot(v)


def quadratic_points(p0: V, p1: V, p2: V, tol_sqd: Float32, mut out: List[V], left: UInt32):
    """`GrPathUtils::generateQuadraticPoints`: appends the points after `p0`."""
    if left < 2 or distance_to_segment_sqd(p1, p0, p2) < tol_sqd:
        out.append(p2)
        return
    var q0 = _midpoint(p0, p1)
    var q1 = _midpoint(p1, p2)
    var r = _midpoint(q0, q1)
    quadratic_points(p0, q0, r, tol_sqd, out, left >> 1)
    quadratic_points(r, q1, p2, tol_sqd, out, left >> 1)


def cubic_points(p0: V, p1: V, p2: V, p3: V, tol_sqd: Float32, mut out: List[V], left: UInt32):
    """`GrPathUtils::generateCubicPoints`: appends the points after `p0`."""
    if left < 2 or (
        distance_to_segment_sqd(p1, p0, p3) < tol_sqd and distance_to_segment_sqd(p2, p0, p3) < tol_sqd
    ):
        out.append(p3)
        return
    var q0 = _midpoint(p0, p1)
    var q1 = _midpoint(p1, p2)
    var q2 = _midpoint(p2, p3)
    var r0 = _midpoint(q0, q1)
    var r1 = _midpoint(q1, q2)
    var s = _midpoint(r0, r1)
    cubic_points(p0, q0, r0, s, tol_sqd, out, left >> 1)
    cubic_points(s, r1, q2, p3, tol_sqd, out, left >> 1)
