# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker/reduce.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Curve linearity reduction, conic evaluation and stroke-quad geometric tests (step 69.15).

The PathStroker methods that use these (curves.rs, also step 69.15) need the stroker state of
step 69.7 and are not in this module. Reduction types are Int constants (RED_*), not an enum.
"""

from rune_svg.geom import Point
from rune_svg.path_geom import pt_can_normalize, pt_set_length
from rune_svg.path_stroke.bezier import (
    eval_cubic_pos_at,
    eval_quad_at,
    find_cubic_max_curvature,
    find_quad_max_curvature,
    find_unit_quad_roots,
)
from rune_svg.path_stroke.geom import (
    NormalizedF32,
    NormalizedF32Exclusive,
    pt_distance_sqd,
    pt_length_sqd,
)

comptime RED_POINT: Int = 0
comptime RED_LINE: Int = 1
comptime RED_QUAD: Int = 2
comptime RED_DEGENERATE: Int = 3
comptime RED_DEGENERATE2: Int = 4
comptime RED_DEGENERATE3: Int = 5


def reduction_name(kind: Int) -> String:
    """Upstream variant name of a RED_* constant (the Debug text of ReductionType)."""
    if kind == RED_POINT:
        return "Point"
    if kind == RED_LINE:
        return "Line"
    if kind == RED_QUAD:
        return "Quad"
    if kind == RED_DEGENERATE:
        return "Degenerate"
    if kind == RED_DEGENERATE2:
        return "Degenerate2"
    return "Degenerate3"


def _fmax(a: Float32, b: Float32) -> Float32:
    """f32::max: a NaN operand yields the other operand."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a > b else b


def _fmin(a: Float32, b: Float32) -> Float32:
    """f32::min: a NaN operand yields the other operand."""
    if a != a:
        return b
    if b != b:
        return a
    return a if a < b else b


def _pt_eq(a: Point, b: Point) -> Bool:
    return a.x == b.x and a.y == b.y


def _pt3(a: Point, b: Point, c: Point) -> List[Point]:
    var out = List[Point]()
    out.append(a)
    out.append(b)
    out.append(c)
    return out^


struct QuadConstruct(Copyable, Movable):
    """Working state of one stroke-quad subdivision (upstream QuadConstruct)."""

    var quad: List[Point]
    var tangent_start: Point
    var tangent_end: Point
    var start_t: NormalizedF32
    var mid_t: NormalizedF32
    var end_t: NormalizedF32
    var start_set: Bool
    var end_set: Bool
    var opposite_tangents: Bool

    def __init__(out self):
        """Default state: all points zero, all flags false (upstream Default)."""
        self.quad = _pt3(Point.zero(), Point.zero(), Point.zero())
        self.tangent_start = Point.zero()
        self.tangent_end = Point.zero()
        self.start_t = NormalizedF32.zero()
        self.mid_t = NormalizedF32.zero()
        self.end_t = NormalizedF32.zero()
        self.start_set = False
        self.end_set = False
        self.opposite_tangents = False

    def init(mut self, start: NormalizedF32, end: NormalizedF32) -> Bool:
        self.start_t = start
        self.mid_t = NormalizedF32.new_clamped((start.get() + end.get()) * 0.5)
        self.end_t = end
        self.start_set = False
        self.end_set = False
        return self.start_t < self.mid_t and self.mid_t < self.end_t

    def init_with_start(mut self, parent: QuadConstruct) -> Bool:
        if not self.init(parent.start_t, parent.mid_t):
            return False
        self.quad[0] = parent.quad[0]
        self.tangent_start = parent.tangent_start
        self.start_set = True
        return True

    def init_with_end(mut self, parent: QuadConstruct) -> Bool:
        if not self.init(parent.mid_t, parent.end_t):
            return False
        self.quad[2] = parent.quad[2]
        self.tangent_end = parent.tangent_end
        self.end_set = True
        return True


def degenerate_vector(v: Point) -> Bool:
    return not pt_can_normalize(v)


def quad_in_line(quad: List[Point]) -> Bool:
    var pt_max: Float32 = -1.0
    var outer1 = 0
    var outer2 = 0
    for index in range(2):
        for inner in range(index + 1, 3):
            var diff = quad[inner] - quad[index]
            var test_max = _fmax(abs(diff.x), abs(diff.y))
            if pt_max < test_max:
                outer1 = index
                outer2 = inner
                pt_max = test_max
    var mid = outer1 ^ outer2 ^ 3
    var line_slop = pt_max * pt_max * 0.000005
    return pt_to_line(quad[mid], quad[outer1], quad[outer2]) <= line_slop


def check_quad_linear(quad: List[Point]) -> Tuple[Point, Int]:
    var degenerate_ab = degenerate_vector(quad[1] - quad[0])
    var degenerate_bc = degenerate_vector(quad[2] - quad[1])
    if degenerate_ab and degenerate_bc:
        return (Point.zero(), RED_POINT)
    if degenerate_ab or degenerate_bc:
        return (Point.zero(), RED_LINE)
    if not quad_in_line(quad):
        return (Point.zero(), RED_QUAD)
    var t = find_quad_max_curvature(quad)
    if t == NormalizedF32.zero() or t == NormalizedF32.one():
        return (Point.zero(), RED_LINE)
    return (eval_quad_at(quad, t), RED_DEGENERATE)


def check_conic_linear(conic: List[Point], weight: Float32) -> Tuple[Point, Int]:
    var degenerate_ab = degenerate_vector(conic[1] - conic[0])
    var degenerate_bc = degenerate_vector(conic[2] - conic[1])
    if degenerate_ab and degenerate_bc:
        return (Point.zero(), RED_POINT)
    if degenerate_ab or degenerate_bc:
        return (Point.zero(), RED_LINE)
    if not quad_in_line(conic):
        return (Point.zero(), RED_QUAD)
    var t = find_quad_max_curvature(conic).get()
    if t == 0.0 or t != t:
        return (Point.zero(), RED_LINE)
    return (conic_eval(conic, weight, t), RED_DEGENERATE)


def conic_eval(conic: List[Point], weight: Float32, t: Float32) -> Point:
    """SkConic::evalAt (SkConicCoeff): the point at t."""
    var p0 = conic[0]
    var p1 = conic[1]
    var p2 = conic[2]
    var p1w = Point(p1.x * weight, p1.y * weight)
    var a = Point(p2.x - (p1w.x + p1w.x) + p0.x, p2.y - (p1w.y + p1w.y) + p0.y)
    var b = Point((p1w.x - p0.x) + (p1w.x - p0.x), (p1w.y - p0.y) + (p1w.y - p0.y))
    var db = (weight - 1.0) + (weight - 1.0)
    var da = 0.0 - db
    var numer = Point((a.x * t + b.x) * t + p0.x, (a.y * t + b.y) * t + p0.y)
    var denom = (da * t + db) * t + 1.0
    return Point(numer.x / denom, numer.y / denom)


def conic_eval_tangent(conic: List[Point], weight: Float32, t: Float32) -> Point:
    """SkConic::evalTangentAt."""
    var p0 = conic[0]
    var p1 = conic[1]
    var p2 = conic[2]
    if (t == 0.0 and _pt_eq(p0, p1)) or (t == 1.0 and _pt_eq(p1, p2)):
        return p2 - p0
    var p20 = p2 - p0
    var p10 = p1 - p0
    var c = Point(weight * p10.x, weight * p10.y)
    var a = Point(weight * p20.x - p20.x, weight * p20.y - p20.y)
    var b = Point(p20.x - c.x - c.x, p20.y - c.y - c.y)
    return Point((a.x * t + b.x) * t + c.x, (a.y * t + b.y) * t + c.y)


def pt_to_tangent_line(pt: Point, line_start: Point, tangent: Point) -> Float32:
    """Squared distance from pt to the segment starting at line_start along tangent."""
    var ab0 = pt - line_start
    var numer = tangent.dot(ab0)
    var denom = tangent.dot(tangent)
    var t = numer / denom
    if t >= 0.0 and t <= 1.0:
        var hit = Point(line_start.x + tangent.x * t, line_start.y + tangent.y * t)
        return pt_distance_sqd(hit, pt)
    return pt_distance_sqd(pt, line_start)


def pt_to_line(pt: Point, line_start: Point, line_end: Point) -> Float32:
    var dxy = line_end - line_start
    var ab0 = pt - line_start
    var numer = dxy.dot(ab0)
    var denom = dxy.dot(dxy)
    var t = numer / denom
    if t >= 0.0 and t <= 1.0:
        var hit = Point(
            line_start.x * (1.0 - t) + line_end.x * t,
            line_start.y * (1.0 - t) + line_end.y * t,
        )
        return pt_distance_sqd(hit, pt)
    return pt_distance_sqd(pt, line_start)


def intersect_quad_ray(line: List[Point], quad: List[Point]) -> List[NormalizedF32Exclusive]:
    """Roots in (0, 1) of the quad against the ray line (upstream roots buffer is the result)."""
    var vec = line[1] - line[0]
    var r0 = (quad[0].y - line[0].y) * vec.x - (quad[0].x - line[0].x) * vec.y
    var r1 = (quad[1].y - line[0].y) * vec.x - (quad[1].x - line[0].x) * vec.y
    var r2 = (quad[2].y - line[0].y) * vec.x - (quad[2].x - line[0].x) * vec.y
    var a = r2 + (r0 - 2.0 * r1)
    var b = r1 - r0
    return find_unit_quad_roots(a, 2.0 * b, r0)


def points_within_dist(near_pt: Point, far_pt: Point, limit: Float32) -> Bool:
    return pt_distance_sqd(near_pt, far_pt) <= limit * limit


def sharp_angle(quad: List[Point]) -> Bool:
    var smaller = quad[1] - quad[0]
    var larger = quad[1] - quad[2]
    var smaller_len = pt_length_sqd(smaller)
    var larger_len = pt_length_sqd(larger)
    if smaller_len > larger_len:
        var tmp = smaller
        smaller = larger
        larger = tmp
        larger_len = smaller_len
    var scaled = pt_set_length(smaller, larger_len)
    if not scaled[0]:
        return False
    smaller = scaled[1]
    return smaller.dot(larger) > 0.0


def pt_in_quad_bounds(quad: List[Point], pt: Point, inv_res_scale: Float32) -> Bool:
    var x_min = _fmin(_fmin(quad[0].x, quad[1].x), quad[2].x)
    if pt.x + inv_res_scale < x_min:
        return False
    var x_max = _fmax(_fmax(quad[0].x, quad[1].x), quad[2].x)
    if pt.x - inv_res_scale > x_max:
        return False
    var y_min = _fmin(_fmin(quad[0].y, quad[1].y), quad[2].y)
    if pt.y + inv_res_scale < y_min:
        return False
    var y_max = _fmax(_fmax(quad[0].y, quad[1].y), quad[2].y)
    return pt.y - inv_res_scale <= y_max


def cubic_in_line(cubic: List[Point]) -> Bool:
    var pt_max: Float32 = -1.0
    var outer1 = 0
    var outer2 = 0
    for index in range(3):
        for inner in range(index + 1, 4):
            var diff = cubic[inner] - cubic[index]
            var test_max = _fmax(abs(diff.x), abs(diff.y))
            if pt_max < test_max:
                outer1 = index
                outer2 = inner
                pt_max = test_max
    var mid1 = (1 + (2 >> outer2)) >> outer1
    var mid2 = outer1 ^ outer2 ^ mid1
    var line_slop = pt_max * pt_max * 0.00001
    return (
        pt_to_line(cubic[mid1], cubic[outer1], cubic[outer2]) <= line_slop
        and pt_to_line(cubic[mid2], cubic[outer1], cubic[outer2]) <= line_slop
    )


def check_cubic_linear(
    cubic: List[Point], mut reduction: List[Point]
) -> Tuple[Int, Point]:
    """Reduces a cubic. Returns (kind, tangent_pt); tangent_pt is set only for RED_QUAD.

    reduction[0..3] receives the split points for the Degenerate kinds; it must hold 3 points.
    """
    var degenerate_ab = degenerate_vector(cubic[1] - cubic[0])
    var degenerate_bc = degenerate_vector(cubic[2] - cubic[1])
    var degenerate_cd = degenerate_vector(cubic[3] - cubic[2])
    if degenerate_ab and degenerate_bc and degenerate_cd:
        return (RED_POINT, Point.zero())
    var degenerate_count = (
        (1 if degenerate_ab else 0) + (1 if degenerate_bc else 0) + (1 if degenerate_cd else 0)
    )
    if degenerate_count == 2:
        return (RED_LINE, Point.zero())
    if not cubic_in_line(cubic):
        var tangent_pt = cubic[2] if degenerate_ab else cubic[1]
        return (RED_QUAD, tangent_pt)

    var t_values = find_cubic_max_curvature(cubic)
    var r_count = 0
    for t in t_values:
        if 0.0 >= t.get() or t.get() >= 1.0:
            continue
        reduction[r_count] = eval_cubic_pos_at(cubic, t)
        if not _pt_eq(reduction[r_count], cubic[0]) and not _pt_eq(reduction[r_count], cubic[3]):
            r_count += 1
    if r_count == 0:
        return (RED_LINE, Point.zero())
    if r_count == 1:
        return (RED_DEGENERATE, Point.zero())
    if r_count == 2:
        return (RED_DEGENERATE2, Point.zero())
    return (RED_DEGENERATE3, Point.zero())
