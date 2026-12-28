# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/geom.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scalar helpers, normalized float wrappers, and Point/Transform math matching Skia.

The helpers shared with the path data model (finite checks, scaling, transforms, set_point_length)
live in rune_svg.path_geom and are re-used here, not copied.
"""

from rune_svg.geom import Point, Transform
from rune_svg.path_geom import SCALAR_NEARLY_ZERO, pt_length, set_point_length

comptime FLOAT_PI: Float32 = 3.1415927
comptime F32_EPSILON: Float32 = 1.1920928955078125e-07
comptime F32_MAX: Float32 = 3.4028234663852886e38


def _finite(v: Float32) -> Bool:
    return v == v and abs(v) < F32_MAX


@fieldwise_init
struct NormalizedF32(Copyable, ImplicitlyCopyable, Movable):
    """A finite Float32 in 0.0 through 1.0 inclusive."""

    var v: Float32

    @staticmethod
    def zero() -> NormalizedF32:
        return NormalizedF32(0.0)

    @staticmethod
    def half() -> NormalizedF32:
        return NormalizedF32(0.5)

    @staticmethod
    def one() -> NormalizedF32:
        return NormalizedF32(1.0)

    @staticmethod
    def new(n: Float32) -> Optional[NormalizedF32]:
        if _finite(n) and n >= 0.0 and n <= 1.0:
            return Optional(NormalizedF32(n))
        return None

    @staticmethod
    def new_clamped(n: Float32) -> NormalizedF32:
        if not _finite(n):
            return NormalizedF32.zero()
        return NormalizedF32(bound(n, 0.0, 1.0))

    def get(self) -> Float32:
        return self.v

    def __eq__(self, other: NormalizedF32) -> Bool:
        return self.v == other.v

    def __lt__(self, other: NormalizedF32) -> Bool:
        return self.v < other.v

    def __gt__(self, other: NormalizedF32) -> Bool:
        return self.v > other.v


@fieldwise_init
struct NormalizedF32Exclusive(Copyable, ImplicitlyCopyable, Movable):
    """A finite Float32 strictly between 0.0 and 1.0."""

    var v: Float32

    @staticmethod
    def half() -> NormalizedF32Exclusive:
        return NormalizedF32Exclusive(0.5)

    @staticmethod
    def new(n: Float32) -> Optional[NormalizedF32Exclusive]:
        if n > 0.0 and n < 1.0 and _finite(n):
            return Optional(NormalizedF32Exclusive(n))
        return None

    @staticmethod
    def new_bounded(n: Float32) -> NormalizedF32Exclusive:
        return NormalizedF32Exclusive(bound(n, F32_EPSILON, 1.0 - F32_EPSILON))

    def get(self) -> Float32:
        return self.v

    def to_normalized(self) -> NormalizedF32:
        return NormalizedF32(self.v)

    def __eq__(self, other: NormalizedF32Exclusive) -> Bool:
        return self.v == other.v

    def __lt__(self, other: NormalizedF32Exclusive) -> Bool:
        return self.v < other.v

    def __gt__(self, other: NormalizedF32Exclusive) -> Bool:
        return self.v > other.v


def bound(v: Float32, lo: Float32, hi: Float32) -> Float32:
    """Non-panicking clamp matching SkTPin: returns hi for NaN and for values at or above hi."""
    if v < lo:
        return lo
    if v < hi:
        return v
    return hi


def is_nearly_zero(v: Float32) -> Bool:
    return abs(v) <= SCALAR_NEARLY_ZERO


def is_nearly_zero_within(v: Float32, tolerance: Float32) -> Bool:
    return abs(v) <= tolerance


def pt_is_zero(p: Point) -> Bool:
    return p.x == 0.0 and p.y == 0.0


def pt_equals_within_tolerance(a: Point, b: Point, tolerance: Float32) -> Bool:
    return is_nearly_zero_within(a.x - b.x, tolerance) and is_nearly_zero_within(a.y - b.y, tolerance)


def pt_rotate_cw(p: Point) -> Point:
    return Point(-p.y, p.x)


def pt_rotate_ccw(p: Point) -> Point:
    return Point(p.y, -p.x)


def pt_distance_sqd(a: Point, b: Point) -> Float32:
    var dx = a.x - b.x
    var dy = a.y - b.y
    return dx * dx + dy * dy


def pt_length_sqd(p: Point) -> Float32:
    return p.x * p.x + p.y * p.y


def pt_distance(a: Point, b: Point) -> Float32:
    return pt_length(Point(a.x - b.x, a.y - b.y))


def pt_set_normalize(x: Float32, y: Float32) -> Tuple[Bool, Point]:
    """Normalizes (x, y) to unit length (Skia pt_set_normalize), returning (ok, point)."""
    return set_point_length(x, y, 1.0)


def interp_pt(p0: Point, p1: Point, t: Float32) -> Point:
    return Point(p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t)


def compute_resolution_scale(ts: Transform) -> Float32:
    """Stroke resolution scale for ts, matching SkStroke::computeResolutionScale."""
    var sx = pt_length(Point(ts.xx, ts.yx))
    var sy = pt_length(Point(ts.xy, ts.yy))
    if _finite(sx) and _finite(sy):
        var scale = sx if sx > sy else sy
        if scale > 0.0:
            return scale
    return 1.0
