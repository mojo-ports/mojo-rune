# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/mod.rs
# (Rect, Verb, Segment, PathBuf, SegmentsIter, PathBuilder). The stroker, dash and
# text-checkpoint parts are step 69 and are not here.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bezier path container and builder used by shape compilation (Skia-matched conics)."""

from rune_svg.geom import Point, Transform
from rune_svg.path_conic import auto_conic_to_quads
from rune_svg.path_geom import (
    SCALAR_ROOT_2_OVER_2,
    pt_is_finite,
    transform_is_identity,
    transform_map_points,
)

# Verb kinds.
comptime VERB_MOVE = 0
comptime VERB_LINE = 1
comptime VERB_QUAD = 2
comptime VERB_CUBIC = 3
comptime VERB_CONIC = 4
comptime VERB_CLOSE = 5

# Segment kinds.
comptime SEG_MOVE = 0
comptime SEG_LINE = 1
comptime SEG_QUAD = 2
comptime SEG_CUBIC = 3
comptime SEG_CONIC = 4
comptime SEG_CLOSE = 5


@fieldwise_init
struct Rect(Copyable, ImplicitlyCopyable, Movable):
    """Finite axis-aligned box (left <= right, top <= bottom)."""

    var left: Float32
    var top: Float32
    var right: Float32
    var bottom: Float32

    @staticmethod
    def zero() -> Rect:
        return Rect(0.0, 0.0, 0.0, 0.0)


def _finite(v: Float32) -> Bool:
    return v == v and abs(v) < Float32(3.4028234663852886e38)


def rect_from_ltrb(left: Float32, top: Float32, right: Float32, bottom: Float32) -> Optional[Rect]:
    if not (_finite(left) and _finite(top) and _finite(right) and _finite(bottom)):
        return None
    if left > right or top > bottom:
        return None
    var dw = right - left
    var dh = bottom - top
    if not (_finite(dw) and _finite(dh)):
        return None
    return Optional(Rect(left, top, right, bottom))


def rect_from_xywh(x: Float32, y: Float32, w: Float32, h: Float32) -> Optional[Rect]:
    return rect_from_ltrb(x, y, w + x, h + y)


def rect_from_points(points: List[Point]) -> Optional[Rect]:
    if len(points) == 0:
        return None
    var min_x = points[0].x
    var min_y = points[0].y
    var max_x = points[0].x
    var max_y = points[0].y
    for p in points:
        if not (_finite(p.x) and _finite(p.y)):
            return None
        if p.x < min_x:
            min_x = p.x
        if p.x > max_x:
            max_x = p.x
        if p.y < min_y:
            min_y = p.y
        if p.y > max_y:
            max_y = p.y
    return rect_from_ltrb(min_x, min_y, max_x, max_y)


@fieldwise_init
struct Segment(Copyable, ImplicitlyCopyable, Movable):
    """Decoded path segment. Points used: p0 (move/line/quad ctrl/cubic ctrl1), p1, p2."""

    var kind: Int
    var p0: Point
    var p1: Point
    var p2: Point
    var weight: Float32


@fieldwise_init
struct PathBuf(Copyable, Movable):
    """Parallel verbs, points and conic weights plus the finite bounds."""

    var verbs: List[Int]
    var points: List[Point]
    var weights: List[Float32]
    var bounds: Rect

    def __init__(out self):
        self.verbs = List[Int]()
        self.points = List[Point]()
        self.weights = List[Float32]()
        self.bounds = Rect.zero()

    def transform_in_place(mut self, ts: Transform) -> Bool:
        """Transforms points and recomputes bounds. False if a point or the bounds are not finite."""
        if transform_is_identity(ts):
            return True
        transform_map_points(ts, self.points)
        var b = rect_from_points(self.points)
        if b:
            self.bounds = b.value()
            return True
        return False

    def copy_from(mut self, other: PathBuf):
        """Overwrites self with other's verbs, points, conic weights and bounds (Rust PathBuf::copy_from)."""
        self.verbs = other.verbs.copy()
        self.points = other.points.copy()
        self.weights = other.weights.copy()
        self.bounds = other.bounds

    def segments(self) -> SegmentsIter:
        return SegmentsIter(self.verbs.copy(), self.points.copy(), self.weights.copy())


struct SegmentsIter(Copyable, Movable):
    """Stateful iterator over a path's segments (Rust SegmentsIter)."""

    var verbs: List[Int]
    var points: List[Point]
    var weights: List[Float32]
    var verb_index: Int
    var points_index: Int
    var weight_index: Int
    var is_auto_close: Bool
    var auto_closed: Bool
    var last_move_to: Point
    var last_point: Point

    def __init__(
        out self,
        var verbs: List[Int],
        var points: List[Point],
        var weights: List[Float32],
    ):
        self.verbs = verbs^
        self.points = points^
        self.weights = weights^
        self.verb_index = 0
        self.points_index = 0
        self.weight_index = 0
        self.is_auto_close = False
        self.auto_closed = False
        self.last_move_to = Point(0.0, 0.0)
        self.last_point = Point(0.0, 0.0)

    def set_auto_close(mut self, flag: Bool):
        self.is_auto_close = flag

    def _auto_close(mut self) -> Segment:
        if (
            self.is_auto_close
            and not self.auto_closed
            and pt_is_finite(self.last_point)
            and pt_is_finite(self.last_move_to)
            and (self.last_point.x != self.last_move_to.x or self.last_point.y != self.last_move_to.y)
        ):
            self.auto_closed = True
            self.verb_index -= 1
            return Segment(SEG_LINE, self.last_move_to, self.last_move_to, self.last_move_to, 0.0)
        self.auto_closed = False
        return Segment(SEG_CLOSE, Point(0.0, 0.0), Point(0.0, 0.0), Point(0.0, 0.0), 0.0)

    def next_verb(self) -> Optional[Int]:
        if self.verb_index < len(self.verbs):
            return Optional(self.verbs[self.verb_index])
        return None

    def has_valid_tangent(self) -> Bool:
        var iter = self.copy()
        while True:
            var prev = iter.last_point
            var seg_opt = iter.next()
            if not seg_opt:
                return False
            var seg = seg_opt.value()
            if seg.kind == SEG_MOVE or seg.kind == SEG_CLOSE:
                return False
            if seg.kind == SEG_LINE:
                if prev.x != seg.p0.x or prev.y != seg.p0.y:
                    return True
            elif seg.kind == SEG_QUAD or seg.kind == SEG_CONIC:
                if (prev.x != seg.p0.x or prev.y != seg.p0.y) or (prev.x != seg.p1.x or prev.y != seg.p1.y):
                    return True
            else:
                if (
                    (prev.x != seg.p0.x or prev.y != seg.p0.y)
                    or (prev.x != seg.p1.x or prev.y != seg.p1.y)
                    or (prev.x != seg.p2.x or prev.y != seg.p2.y)
                ):
                    return True

    def next(mut self) -> Optional[Segment]:
        if self.verb_index >= len(self.verbs):
            return None
        var verb = self.verbs[self.verb_index]
        self.verb_index += 1
        if verb != VERB_CLOSE:
            self.auto_closed = False
        if verb == VERB_MOVE:
            self.points_index += 1
            self.last_move_to = self.points[self.points_index - 1]
            self.last_point = self.last_move_to
            return Optional(Segment(SEG_MOVE, self.last_move_to, self.last_move_to, self.last_move_to, 0.0))
        if verb == VERB_LINE:
            self.points_index += 1
            self.last_point = self.points[self.points_index - 1]
            return Optional(Segment(SEG_LINE, self.last_point, self.last_point, self.last_point, 0.0))
        if verb == VERB_QUAD:
            self.points_index += 2
            self.last_point = self.points[self.points_index - 1]
            return Optional(
                Segment(SEG_QUAD, self.points[self.points_index - 2], self.last_point, self.last_point, 0.0)
            )
        if verb == VERB_CUBIC:
            self.points_index += 3
            self.last_point = self.points[self.points_index - 1]
            return Optional(
                Segment(
                    SEG_CUBIC,
                    self.points[self.points_index - 3],
                    self.points[self.points_index - 2],
                    self.last_point,
                    0.0,
                )
            )
        if verb == VERB_CONIC:
            self.points_index += 2
            self.weight_index += 1
            self.last_point = self.points[self.points_index - 1]
            return Optional(
                Segment(
                    SEG_CONIC,
                    self.points[self.points_index - 2],
                    self.last_point,
                    self.last_point,
                    self.weights[self.weight_index - 1],
                )
            )
        var seg = self._auto_close()
        self.last_point = self.last_move_to
        return Optional(seg)


@fieldwise_init
struct PathBuilderCheckpoint(Copyable, ImplicitlyCopyable, Movable):
    """Snapshot of PathBuilder lengths and contour state (Rust PathBuilderCheckpoint)."""

    var verbs_len: Int
    var points_len: Int
    var weights_len: Int
    var last_move_to_index: Int
    var move_to_required: Bool
    var has_trailing_move: Bool
    var trailing_move: Point


@fieldwise_init
struct PathBuilder(Copyable, Movable):
    """Reusable builder for PathBuf (Skia-matched conic approximation)."""

    var verbs: List[Int]
    var points: List[Point]
    var weights: List[Float32]
    var last_move_to_index: Int
    var move_to_required: Bool
    var conic_tolerance: Float32
    var keep_conics: Bool

    def __init__(out self):
        self.verbs = List[Int]()
        self.points = List[Point]()
        self.weights = List[Float32]()
        self.last_move_to_index = 0
        self.move_to_required = True
        self.conic_tolerance = 0.0
        self.keep_conics = False

    def reserve(mut self, additional_verbs: Int, additional_points: Int):
        pass

    def set_keep_conics(mut self, keep: Bool):
        self.keep_conics = keep

    def set_conic_tolerance(mut self, tolerance: Float32):
        self.conic_tolerance = tolerance

    def is_empty(self) -> Bool:
        return len(self.verbs) == 0

    def clear(mut self):
        self.verbs.clear()
        self.points.clear()
        self.weights.clear()
        self.last_move_to_index = 0
        self.move_to_required = True

    def move_to(mut self, x: Float32, y: Float32):
        if len(self.verbs) > 0 and self.verbs[len(self.verbs) - 1] == VERB_MOVE:
            self.points[len(self.points) - 1] = Point(x, y)
        else:
            self.last_move_to_index = len(self.points)
            self.move_to_required = False
            self.verbs.append(VERB_MOVE)
            self.points.append(Point(x, y))

    def _inject_move_to_if_needed(mut self):
        if self.move_to_required:
            if self.last_move_to_index < len(self.points):
                var p = self.points[self.last_move_to_index]
                self.move_to(p.x, p.y)
            else:
                self.move_to(0.0, 0.0)

    def line_to(mut self, x: Float32, y: Float32):
        self._inject_move_to_if_needed()
        self.verbs.append(VERB_LINE)
        self.points.append(Point(x, y))

    def quad_to(mut self, x1: Float32, y1: Float32, x: Float32, y: Float32):
        self._inject_move_to_if_needed()
        self.verbs.append(VERB_QUAD)
        self.points.append(Point(x1, y1))
        self.points.append(Point(x, y))

    def conic_to(mut self, x1: Float32, y1: Float32, x: Float32, y: Float32, weight: Float32):
        if weight <= 0.0 or weight != weight:
            self.line_to(x, y)
        elif not _finite(weight):
            self.line_to(x1, y1)
            self.line_to(x, y)
        elif weight == 1.0:
            self.quad_to(x1, y1, x, y)
        elif self.keep_conics:
            self._inject_move_to_if_needed()
            self.verbs.append(VERB_CONIC)
            self.points.append(Point(x1, y1))
            self.points.append(Point(x, y))
            self.weights.append(weight)
        else:
            self._inject_move_to_if_needed()
            var last_opt = self.last_point()
            if not last_opt:
                return
            var tol: Float32 = self.conic_tolerance if self.conic_tolerance > 0.0 else 0.25
            var quadder = auto_conic_to_quads(last_opt.value(), Point(x1, y1), Point(x, y), weight, tol)
            if quadder:
                var q = quadder.value().copy()
                var offset = 1
                for _ in range(q.len):
                    var pt1 = q.points[offset]
                    var pt2 = q.points[offset + 1]
                    self.quad_to(pt1.x, pt1.y, pt2.x, pt2.y)
                    offset += 2

    def conic_points_to(mut self, pt1: Point, pt2: Point, weight: Float32):
        self.conic_to(pt1.x, pt1.y, pt2.x, pt2.y, weight)

    def cubic_to(mut self, x1: Float32, y1: Float32, x2: Float32, y2: Float32, x: Float32, y: Float32):
        self._inject_move_to_if_needed()
        self.verbs.append(VERB_CUBIC)
        self.points.append(Point(x1, y1))
        self.points.append(Point(x2, y2))
        self.points.append(Point(x, y))

    def close(mut self):
        if len(self.verbs) > 0 and self.verbs[len(self.verbs) - 1] != VERB_CLOSE:
            self.verbs.append(VERB_CLOSE)
        self.move_to_required = True

    def last_point(self) -> Optional[Point]:
        if len(self.points) == 0:
            return None
        return Optional(self.points[len(self.points) - 1])

    def set_last_point(mut self, pt: Point):
        if len(self.points) == 0:
            self.move_to(pt.x, pt.y)
        else:
            self.points[len(self.points) - 1] = pt

    def is_zero_length_since_point(self, start_pt_index: Int) -> Bool:
        var count = len(self.points) - start_pt_index
        if count < 2:
            return True
        var first = self.points[start_pt_index]
        for k in range(start_pt_index + 1, len(self.points)):
            var p = self.points[k]
            if p.x != first.x or p.y != first.y:
                return False
        return True

    def push_oval(mut self, oval: Rect):
        """Clockwise oval contour matching SkPath::addOval."""
        var cx = oval.left * 0.5 + oval.right * 0.5
        var cy = oval.top * 0.5 + oval.bottom * 0.5
        var oval_points = List[Point]()
        oval_points.append(Point(cx, oval.bottom))
        oval_points.append(Point(oval.left, cy))
        oval_points.append(Point(cx, oval.top))
        oval_points.append(Point(oval.right, cy))
        var rect_points = List[Point]()
        rect_points.append(Point(oval.right, oval.bottom))
        rect_points.append(Point(oval.left, oval.bottom))
        rect_points.append(Point(oval.left, oval.top))
        rect_points.append(Point(oval.right, oval.top))
        self.move_to(oval_points[3].x, oval_points[3].y)
        for i in range(4):
            self.conic_points_to(rect_points[i], oval_points[i], SCALAR_ROOT_2_OVER_2)
        self.close()

    def push_circle(mut self, x: Float32, y: Float32, r: Float32):
        var rect = rect_from_xywh(x - r, y - r, r + r, r + r)
        if rect:
            self.push_oval(rect.value())

    def push_round_rect(mut self, lo: Point, hi: Point, r0: Float32):
        """Clockwise rounded-rect contour matching SkPath::addRRect."""
        var r = min(min(r0, (hi.x - lo.x) * 0.5), (hi.y - lo.y) * 0.5)
        if r <= 0.0:
            self.move_to(lo.x, lo.y)
            self.line_to(hi.x, lo.y)
            self.line_to(hi.x, hi.y)
            self.line_to(lo.x, hi.y)
            self.close()
            return
        var w = SCALAR_ROOT_2_OVER_2
        self.move_to(lo.x + r, lo.y)
        self.line_to(hi.x - r, lo.y)
        self.conic_to(hi.x, lo.y, hi.x, lo.y + r, w)
        self.line_to(hi.x, hi.y - r)
        self.conic_to(hi.x, hi.y, hi.x - r, hi.y, w)
        self.line_to(lo.x + r, hi.y)
        self.conic_to(lo.x, hi.y, lo.x, hi.y - r, w)
        self.line_to(lo.x, lo.y + r)
        self.conic_to(lo.x, lo.y, lo.x + r, lo.y, w)
        self.close()

    def push_path_builder(mut self, other: PathBuilder):
        if other.is_empty():
            return
        self.last_move_to_index = len(self.points) + other.last_move_to_index
        self.move_to_required = other.move_to_required
        for v in other.verbs:
            self.verbs.append(v)
        for p in other.points:
            self.points.append(p)
        for w in other.weights:
            self.weights.append(w)

    def reverse_path_to(mut self, other: PathBuilder):
        """Appends, in reverse order, the first contour of other, ignoring other's last point."""
        if other.is_empty():
            return
        var points_offset = len(other.points) - 1
        var k = len(other.verbs) - 1
        while k >= 0:
            var verb = other.verbs[k]
            if verb == VERB_MOVE:
                break
            elif verb == VERB_LINE:
                var pt = other.points[points_offset - 1]
                points_offset -= 1
                self.line_to(pt.x, pt.y)
            elif verb == VERB_QUAD or verb == VERB_CONIC:
                var pt1 = other.points[points_offset - 1]
                var pt2 = other.points[points_offset - 2]
                points_offset -= 2
                self.quad_to(pt1.x, pt1.y, pt2.x, pt2.y)
            elif verb == VERB_CUBIC:
                var pt1 = other.points[points_offset - 1]
                var pt2 = other.points[points_offset - 2]
                var pt3 = other.points[points_offset - 3]
                points_offset -= 3
                self.cubic_to(pt1.x, pt1.y, pt2.x, pt2.y, pt3.x, pt3.y)
            k -= 1

    def checkpoint(self) -> PathBuilderCheckpoint:
        """Records lengths and contour state, and the trailing Move point if the last verb is a Move."""
        var n = len(self.verbs)
        var trailing = n > 0 and self.verbs[n - 1] == VERB_MOVE and len(self.points) > 0
        var pt = Point(0.0, 0.0)
        if trailing:
            pt = self.points[len(self.points) - 1]
        return PathBuilderCheckpoint(
            n,
            len(self.points),
            len(self.weights),
            self.last_move_to_index,
            self.move_to_required,
            trailing,
            pt,
        )

    def restore(mut self, cp: PathBuilderCheckpoint):
        """Rewinds to cp (capacity kept). Overwrites the trailing Move point recorded by checkpoint."""
        while len(self.verbs) > cp.verbs_len:
            _ = self.verbs.pop()
        while len(self.points) > cp.points_len:
            _ = self.points.pop()
        while len(self.weights) > cp.weights_len:
            _ = self.weights.pop()
        self.last_move_to_index = cp.last_move_to_index
        self.move_to_required = cp.move_to_required
        if cp.has_trailing_move and len(self.points) > 0:
            self.points[len(self.points) - 1] = cp.trailing_move

    def finish(var self) -> Optional[PathBuf]:
        """Consumes the builder. None when it has at most one verb or non-finite bounds."""
        if len(self.verbs) <= 1:
            return None
        var bounds = rect_from_points(self.points)
        if not bounds:
            return None
        return Optional(PathBuf(self.verbs.copy(), self.points.copy(), self.weights.copy(), bounds.value()))

