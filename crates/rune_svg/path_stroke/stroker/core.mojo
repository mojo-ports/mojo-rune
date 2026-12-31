# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PathStroker state, line segments, caps and joins (Skia SkStroke.cpp), step 69.7.

Split from the upstream stroker.rs so that the curve code (curves.mojo) can import the state
without a cycle: Mojo has no split impl blocks, so the curve methods are free functions over
PathStroker, and the driver that dispatches every segment kind is in mod.mojo.

Deviations: Cap and Join are the CAP_* and JOIN_* Int constants of rune_svg.geom. StrokeType is
STROKE_OUTER / STROKE_INNER (1 and -1, the axis flip). Functions that return several values
return a Tuple instead of writing through &mut arguments. A segment's iterator is passed with a
use_iter flag, since Rust's Option<&SegmentsIter> is None for the calls made with no iterator.
"""

from std.math import sqrt

from rune_svg.geom import CAP_BUTT, CAP_ROUND, CAP_SQUARE, JOIN_BEVEL, JOIN_MITER, JOIN_ROUND, Point, Transform
from rune_svg.path_conic import build_unit_arc
from rune_svg.path_data import PathBuilder, SegmentsIter
from rune_svg.path_geom import DIR_CCW, DIR_CW, SCALAR_NEARLY_ZERO, SCALAR_ROOT_2_OVER_2, pt_neg, pt_scale, pt_set_length
from rune_svg.path_stroke.geom import is_nearly_zero, pt_equals_within_tolerance, pt_rotate_ccw, pt_rotate_cw, pt_set_normalize

comptime MAX_STROKE_WIDTH: Float32 = 1e12
comptime STROKE_OUTER: Int = 1
comptime STROKE_INNER: Int = -1

comptime ANGLE_NEAR_180: Int = 0
comptime ANGLE_SHARP: Int = 1
comptime ANGLE_SHALLOW: Int = 2
comptime ANGLE_NEARLY_LINE: Int = 3


def no_iter() -> SegmentsIter:
    """Placeholder iterator for the calls that pass None in Rust (use_iter is False)."""
    return SegmentsIter(List[Int](), List[Point](), List[Float32]())


def _last_or_zero(b: PathBuilder) -> Point:
    var last = b.last_point()
    if last:
        return last.value()
    return Point.zero()


def set_normal_unit_normal(before: Point, after: Point, scale: Float32, radius: Float32) -> Tuple[Bool, Point, Point]:
    """Returns (ok, normal, unit_normal) for the segment before -> after."""
    var r = pt_set_normalize((after.x - before.x) * scale, (after.y - before.y) * scale)
    if not r[0]:
        return (False, Point.zero(), Point.zero())
    var unit = pt_rotate_ccw(r[1])
    return (True, pt_scale(unit, radius), unit)


def set_normal_unit_normal2(vec: Point, radius: Float32) -> Tuple[Bool, Point, Point]:
    var r = pt_set_normalize(vec.x, vec.y)
    if not r[0]:
        return (False, Point.zero(), Point.zero())
    var unit = pt_rotate_ccw(r[1])
    return (True, pt_scale(unit, radius), unit)


def is_clockwise(before: Point, after: Point) -> Bool:
    return before.x * after.y > before.y * after.x


def dot_to_angle_type(dot: Float32) -> Int:
    if dot >= 0.0:
        if is_nearly_zero(1.0 - dot):
            return ANGLE_NEARLY_LINE
        return ANGLE_SHALLOW
    if is_nearly_zero(1.0 + dot):
        return ANGLE_NEAR_180
    return ANGLE_SHARP


struct PathStroker(Copyable, Movable):
    """Reusable Skia-matched path stroker holding its inner, outer and cusp builders."""

    var radius: Float32
    var inv_miter_limit: Float32
    var res_scale: Float32
    var inv_res_scale: Float32
    var inv_res_scale_squared: Float32

    var first_normal: Point
    var prev_normal: Point
    var first_unit_normal: Point
    var prev_unit_normal: Point

    var first_pt: Point
    var prev_pt: Point

    var first_outer_pt: Point
    var first_outer_pt_index_in_contour: Int
    var segment_count: Int
    var first_is_line: Bool
    var prev_is_line: Bool

    var cap: Int
    var join: Int

    var inner: PathBuilder
    var outer: PathBuilder
    var cusper: PathBuilder

    var stroke_type: Int
    var recursion_depth: Int
    var found_tangents: Bool
    var join_completed: Bool

    def __init__(out self):
        self.radius = 0.0
        self.inv_miter_limit = 0.0
        self.res_scale = 1.0
        self.inv_res_scale = 1.0
        self.inv_res_scale_squared = 1.0
        self.first_normal = Point.zero()
        self.prev_normal = Point.zero()
        self.first_unit_normal = Point.zero()
        self.prev_unit_normal = Point.zero()
        self.first_pt = Point.zero()
        self.prev_pt = Point.zero()
        self.first_outer_pt = Point.zero()
        self.first_outer_pt_index_in_contour = 0
        self.segment_count = -1
        self.first_is_line = False
        self.prev_is_line = False
        self.cap = CAP_BUTT
        self.join = JOIN_MITER
        self.inner = PathBuilder()
        self.outer = PathBuilder()
        self.cusper = PathBuilder()
        self.stroke_type = STROKE_OUTER
        self.recursion_depth = 0
        self.found_tangents = False
        self.join_completed = False

    # Builder writes that follow the joiner's swap: "outer" means the inner builder when swapped.

    def _outer_line(mut self, swapped: Bool, x: Float32, y: Float32):
        if swapped:
            self.inner.line_to(x, y)
        else:
            self.outer.line_to(x, y)

    def _inner_line(mut self, swapped: Bool, x: Float32, y: Float32):
        if swapped:
            self.outer.line_to(x, y)
        else:
            self.inner.line_to(x, y)

    def _outer_set_last(mut self, swapped: Bool, p: Point):
        if swapped:
            self.inner.set_last_point(p)
        else:
            self.outer.set_last_point(p)

    def _outer_conic(mut self, swapped: Bool, p1: Point, p2: Point, weight: Float32):
        if swapped:
            self.inner.conic_points_to(p1, p2, weight)
        else:
            self.outer.conic_points_to(p1, p2, weight)

    def _handle_inner_join(mut self, swapped: Bool, pivot: Point, after: Point):
        self._inner_line(swapped, pivot.x, pivot.y)
        self._inner_line(swapped, pivot.x - after.x, pivot.y - after.y)

    def _bevel_joiner(mut self, before_u: Point, pivot: Point, after_u: Point):
        var after = pt_scale(after_u, self.radius)
        var swapped = False
        if not is_clockwise(before_u, after_u):
            swapped = True
            after = pt_neg(after)
        self._outer_line(swapped, pivot.x + after.x, pivot.y + after.y)
        self._handle_inner_join(swapped, pivot, after)

    def _round_joiner(mut self, before_u: Point, pivot: Point, after_u: Point):
        var dot = before_u.dot(after_u)
        if dot_to_angle_type(dot) == ANGLE_NEARLY_LINE:
            return
        var before = before_u
        var after = after_u
        var swapped = False
        var dir = DIR_CW
        if not is_clockwise(before, after):
            swapped = True
            before = pt_neg(before)
            after = pt_neg(after)
            dir = DIR_CCW
        var ts = Transform(self.radius, 0.0, 0.0, self.radius, pivot.x, pivot.y)
        var arc = build_unit_arc(before, after, dir, ts)
        if arc:
            var conics = arc.value().copy()
            for i in range(len(conics)):
                var c = conics[i]
                self._outer_conic(swapped, c.p1, c.p2, c.weight)
            after = pt_scale(after, self.radius)
            self._handle_inner_join(swapped, pivot, after)

    def _do_blunt(mut self, swapped: Bool, pivot: Point, after_in: Point):
        var after = pt_scale(after_in, self.radius)
        self._outer_line(swapped, pivot.x + after.x, pivot.y + after.y)
        self._handle_inner_join(swapped, pivot, after)

    def _do_miter(
        mut self,
        swapped: Bool,
        pivot: Point,
        prev_is_line: Bool,
        curr_is_line: Bool,
        mid: Point,
        after_in: Point,
    ):
        var after = pt_scale(after_in, self.radius)
        if prev_is_line:
            self._outer_set_last(swapped, Point(pivot.x + mid.x, pivot.y + mid.y))
        else:
            self._outer_line(swapped, pivot.x + mid.x, pivot.y + mid.y)
        if not curr_is_line:
            self._outer_line(swapped, pivot.x + after.x, pivot.y + after.y)
        self._handle_inner_join(swapped, pivot, after)

    def _miter_joiner(mut self, before_u: Point, pivot: Point, after_u: Point, prev_is_line: Bool, curr_is_line: Bool):
        var dot = before_u.dot(after_u)
        var angle = dot_to_angle_type(dot)
        if angle == ANGLE_NEARLY_LINE:
            return
        var before = before_u
        var after = after_u
        if angle == ANGLE_NEAR_180:
            self._do_blunt(False, pivot, after)
            return
        var ccw = not is_clockwise(before, after)
        if ccw:
            before = pt_neg(before)
            after = pt_neg(after)
        if dot == 0.0 and self.inv_miter_limit <= SCALAR_ROOT_2_OVER_2:
            var mid = pt_scale(before + after, self.radius)
            self._do_miter(ccw, pivot, prev_is_line, curr_is_line, mid, after)
            return

        var mid: Point
        if angle == ANGLE_SHARP:
            var m = Point(after.y - before.y, before.x - after.x)
            mid = pt_neg(m) if ccw else m
        else:
            mid = Point(before.x + after.x, before.y + after.y)

        var sin_half_angle = sqrt((1.0 + dot) * 0.5)
        if sin_half_angle < self.inv_miter_limit:
            self._do_blunt(ccw, pivot, after)
            return

        var len_r = pt_set_length(mid, self.radius / sin_half_angle)
        if len_r[0]:
            mid = len_r[1]
        self._do_miter(ccw, pivot, prev_is_line, curr_is_line, mid, after)

    def apply_join(mut self, join: Int, before_u: Point, pivot: Point, after_u: Point, prev_is_line: Bool, curr_is_line: Bool):
        if join == JOIN_BEVEL:
            self._bevel_joiner(before_u, pivot, after_u)
        elif join == JOIN_ROUND:
            self._round_joiner(before_u, pivot, after_u)
        else:
            self._miter_joiner(before_u, pivot, after_u, prev_is_line, curr_is_line)

    def apply_cap(mut self, pivot: Point, normal: Point, stop: Point, has_other: Bool):
        """Caps the outer builder at pivot with the given normal, ending at stop."""
        if self.cap == CAP_BUTT:
            self.outer.line_to(stop.x, stop.y)
        elif self.cap == CAP_ROUND:
            var parallel = pt_rotate_cw(normal)
            var projected_center = pivot + parallel
            self.outer.conic_points_to(projected_center + normal, projected_center, SCALAR_ROOT_2_OVER_2)
            self.outer.conic_points_to(projected_center - normal, stop, SCALAR_ROOT_2_OVER_2)
        elif self.cap == CAP_SQUARE:
            var parallel = pt_rotate_cw(normal)
            if has_other:
                self.outer.set_last_point(Point(pivot.x + normal.x + parallel.x, pivot.y + normal.y + parallel.y))
                self.outer.line_to(pivot.x - normal.x + parallel.x, pivot.y - normal.y + parallel.y)
            else:
                self.outer.line_to(pivot.x + normal.x + parallel.x, pivot.y + normal.y + parallel.y)
                self.outer.line_to(pivot.x - normal.x + parallel.x, pivot.y - normal.y + parallel.y)
                self.outer.line_to(stop.x, stop.y)

    def clear_scratch(mut self):
        self.inner.clear()
        self.outer.clear()
        self.cusper.clear()

    def move_to(mut self, p: Point):
        if self.segment_count > 0:
            self.finish_contour(False)
        self.segment_count = 0
        self.first_pt = p
        self.prev_pt = p
        self.first_is_line = False
        self.prev_is_line = False
        self.join_completed = False

    def line_to(mut self, p: Point, use_iter: Bool, mut iter: SegmentsIter):
        var teeny_line = pt_equals_within_tolerance(self.prev_pt, p, SCALAR_NEARLY_ZERO * self.inv_res_scale)
        if self.cap == CAP_BUTT and teeny_line:
            return
        if teeny_line and (self.join_completed or (use_iter and iter.has_valid_tangent())):
            return
        var r = self.pre_join_to(p, True)
        if not r[0]:
            return
        var normal = r[1]
        var unit = r[2]
        self.outer.line_to(p.x + normal.x, p.y + normal.y)
        self.inner.line_to(p.x - normal.x, p.y - normal.y)
        self.post_join_to(p, normal, unit)

    def line_to_none(mut self, p: Point):
        """line_to with no iterator (Rust's None)."""
        var it = no_iter()
        self.line_to(p, False, it)

    def finish_contour(mut self, close: Bool):
        if self.segment_count > 0:
            if close:
                var join = self.join
                var pu = self.prev_unit_normal
                var pp = self.prev_pt
                var fu = self.first_unit_normal
                var pl = self.prev_is_line
                var fl = self.first_is_line
                self.apply_join(join, pu, pp, fu, pl, fl)
                self.outer.close()
                var pt = _last_or_zero(self.inner)
                self.outer.move_to(pt.x, pt.y)
                self.outer.reverse_path_to(self.inner)
                self.outer.close()
            else:
                var pt = _last_or_zero(self.inner)
                var pp = self.prev_pt
                var pn = self.prev_normal
                var pl = self.prev_is_line
                self.apply_cap(pp, pn, pt, pl)
                self.outer.reverse_path_to(self.inner)
                var fp = self.first_pt
                var fnorm = pt_neg(self.first_normal)
                var fo = self.first_outer_pt
                var fl = self.first_is_line
                self.apply_cap(fp, fnorm, fo, fl)
                self.outer.close()

            if not self.cusper.is_empty():
                self.outer.push_path_builder(self.cusper)
                self.cusper.clear()

        self.inner.clear()
        self.segment_count = -1
        self.first_outer_pt_index_in_contour = len(self.outer.points)

    def pre_join_to(mut self, p: Point, curr_is_line: Bool) -> Tuple[Bool, Point, Point]:
        """Sets the normal of prev -> p and joins it to the previous segment.

        Returns (proceed, normal, unit_normal). False when the segment has no normal and the cap
        is butt, in which case the caller drops the segment."""
        var prev_x = self.prev_pt.x
        var prev_y = self.prev_pt.y
        var r = set_normal_unit_normal(self.prev_pt, p, self.res_scale, self.radius)
        var normal = r[1]
        var unit = r[2]
        if not r[0]:
            if self.cap == CAP_BUTT:
                return (False, Point.zero(), Point.zero())
            normal = Point(self.radius, 0.0)
            unit = Point(1.0, 0.0)

        if self.segment_count == 0:
            self.first_normal = normal
            self.first_unit_normal = unit
            self.first_outer_pt = Point(prev_x + normal.x, prev_y + normal.y)
            self.first_is_line = curr_is_line
            self.outer.move_to(self.first_outer_pt.x, self.first_outer_pt.y)
            self.inner.move_to(prev_x - normal.x, prev_y - normal.y)
        else:
            var join = self.join
            var pu = self.prev_unit_normal
            var pp = self.prev_pt
            var pl = self.prev_is_line
            self.apply_join(join, pu, pp, unit, pl, curr_is_line)
        self.prev_is_line = curr_is_line
        return (True, normal, unit)

    def post_join_to(mut self, p: Point, normal: Point, unit: Point):
        self.join_completed = True
        self.prev_pt = p
        self.prev_unit_normal = unit
        self.prev_normal = normal
        self.segment_count += 1

    def has_only_move_to(self) -> Bool:
        return self.segment_count == 0

    def is_current_contour_empty(self) -> Bool:
        return self.inner.is_zero_length_since_point(0) and self.outer.is_zero_length_since_point(self.first_outer_pt_index_in_contour)
