# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/dash.rs.
# Derived from Skia (SkDashPath, SkContourMeasure) and tiny-skia-path (BSD-3-Clause); see
# crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded contour measurement and path dashing into a caller-supplied PathBuf.

Deviations: DashScratch.heap_bytes and shrink_scratch (allocator accounting) are not ported;
the Rust unit tests of dash.rs are none. MIN_RES_SCALE and MAX_RES_SCALE are the constants of
path_stroke/mod.rs, defined here so that dash does not import the surface module.
"""

from rune_svg.geom import Point
from rune_svg.path_data import (
    PathBuf,
    PathBuilder,
    Rect,
    SEG_CLOSE,
    SEG_CONIC,
    SEG_CUBIC,
    SEG_LINE,
    SEG_MOVE,
    SEG_QUAD,
    VERB_MOVE,
    rect_from_points,
)
from rune_svg.path_geom import pt_is_finite
from rune_svg.path_stroke.bezier import chop_cubic_at2, chop_quad_at, eval_cubic_pos_at, eval_quad_at
from rune_svg.path_stroke.geom import NormalizedF32, NormalizedF32Exclusive, pt_distance
from std.ffi import external_call
from std.math import floor, isfinite

comptime MIN_RES_SCALE: Float32 = 1e-4
comptime MAX_RES_SCALE: Float32 = 1e4
comptime MAX_T_VALUE: Int = 0x3FFFFFFF
comptime MAX_DASH_SEGMENTS_CAP: Int = 65536

comptime KIND_LINE: Int = 0
comptime KIND_QUAD: Int = 1
comptime KIND_CUBIC: Int = 2

comptime EMIT_DASHED: Int = 0
comptime EMIT_EMPTY: Int = 1
comptime EMIT_BUDGET_EXCEEDED: Int = 2


@fieldwise_init
struct MeasuredSeg(Copyable, ImplicitlyCopyable, Movable):
    var distance: Float32
    var point_index: Int
    var t_value: Int
    var kind: Int

    def scalar_t(self) -> Float32:
        var recip: Float32 = Float32(1.0) / Float32(MAX_T_VALUE)
        return Float32(self.t_value) * recip


@fieldwise_init
struct ContourSpan(Copyable, ImplicitlyCopyable, Movable):
    var seg_start: Int
    var seg_end: Int
    var pt_start: Int
    var pt_end: Int
    var length: Float32
    var is_closed: Bool


struct DashScratch(Copyable, Movable):
    """Reusable scratch storage for bounded contour measurement and dashing."""

    var segments: List[MeasuredSeg]
    var points: List[Point]
    var contours: List[ContourSpan]
    var builder: PathBuilder

    def __init__(out self):
        self.segments = List[MeasuredSeg]()
        self.points = List[Point]()
        self.contours = List[ContourSpan]()
        self.builder = PathBuilder()

    def clear(mut self):
        self.segments.clear()
        self.points.clear()
        self.contours.clear()
        self.builder.clear()


def _clear_path(mut out: PathBuf):
    out.verbs.clear()
    out.points.clear()
    out.weights.clear()
    out.bounds = Rect.zero()


def _finish_into(mut pb: PathBuilder, mut out: PathBuf) -> Bool:
    """Moves the builder geometry into `out` (Rust PathBuilder::finish_into)."""
    if len(pb.verbs) <= 1:
        pb.clear()
        _clear_path(out)
        return False
    var bounds = rect_from_points(pb.points)
    if not bounds:
        pb.clear()
        _clear_path(out)
        return False
    out.verbs = pb.verbs.copy()
    out.points = pb.points.copy()
    out.weights = pb.weights.copy()
    out.bounds = bounds.value()
    pb.clear()
    return True


def _consume_budget(mut budget: Int) -> Bool:
    if budget == 0:
        return False
    budget -= 1
    return True


def _pts(src: List[Point], off: Int, n: Int) -> List[Point]:
    var out = List[Point]()
    for k in range(n):
        out.append(src[off + k])
    return out^


def _interp(a: Float32, b: Float32, t: NormalizedF32) -> Float32:
    return a + (b - a) * t.get()


def _push_line_seg(
    mut segments: List[MeasuredSeg], p0: Point, p1: Point, distance: Float32, point_index: Int
) -> Optional[Float32]:
    var d = pt_distance(p0, p1)
    if not _finite(d):
        return None
    var nxt = distance + d
    if not _finite(nxt):
        return None
    if nxt > distance:
        segments.append(MeasuredSeg(nxt, point_index, MAX_T_VALUE, KIND_LINE))
    return Optional(max(nxt, distance))


def _finite(v: Float32) -> Bool:
    return v == v and abs(v) < 3.4028234663852886e38


def _quad_too_curvy(p0: Point, p1: Point, p2: Point, tol: Float32) -> Optional[Bool]:
    var dx = (p1.x * 0.5) - ((p0.x + p2.x) * 0.5) * 0.5
    var dy = (p1.y * 0.5) - ((p0.y + p2.y) * 0.5) * 0.5
    if not _finite(dx) or not _finite(dy):
        return None
    return Optional(max(abs(dx), abs(dy)) > tol)


def _cubic_too_curvy(p0: Point, p1: Point, p2: Point, p3: Point, tol: Float32) -> Optional[Bool]:
    var third: Float32 = 1.0 / 3.0
    var two_third: Float32 = 2.0 / 3.0
    var dx0 = (p0.x + (p3.x - p0.x) * third) - p1.x
    var dy0 = (p0.y + (p3.y - p0.y) * third) - p1.y
    var dx1 = (p0.x + (p3.x - p0.x) * two_third) - p2.x
    var dy1 = (p0.y + (p3.y - p0.y) * two_third) - p2.y
    if not (_finite(dx0) and _finite(dy0) and _finite(dx1) and _finite(dy1)):
        return None
    return Optional(max(abs(dx0), abs(dy0)) > tol or max(abs(dx1), abs(dy1)) > tol)


def _push_quad_segs(
    mut segments: List[MeasuredSeg],
    point_index: Int,
    tol: Float32,
    mut budget: Int,
    p0: Point,
    p1: Point,
    p2: Point,
    distance: Float32,
    min_t: Int,
    max_t: Int,
) -> Optional[Float32]:
    var split = False
    if ((max_t - min_t) >> 10) != 0:
        var curvy = _quad_too_curvy(p0, p1, p2, tol)
        if not curvy:
            return None
        split = curvy.value()
    if split:
        if not _consume_budget(budget):
            return None
        var src = List[Point]()
        src.append(p0)
        src.append(p1)
        src.append(p2)
        var tmp = chop_quad_at(src, NormalizedF32Exclusive.half())
        for k in range(5):
            if not pt_is_finite(tmp[k]):
                return None
        var half_t = (min_t + max_t) >> 1
        var d = _push_quad_segs(
            segments, point_index, tol, budget, tmp[0], tmp[1], tmp[2], distance, min_t, half_t
        )
        if not d:
            return None
        return _push_quad_segs(
            segments, point_index, tol, budget, tmp[2], tmp[3], tmp[4], d.value(), half_t, max_t
        )
    var d = pt_distance(p0, p2)
    if not _finite(d):
        return None
    var nxt = distance + d
    if not _finite(nxt):
        return None
    if nxt > distance:
        segments.append(MeasuredSeg(nxt, point_index, max_t, KIND_QUAD))
    return Optional(max(nxt, distance))


def _push_cubic_segs(
    mut segments: List[MeasuredSeg],
    point_index: Int,
    tol: Float32,
    mut budget: Int,
    p0: Point,
    p1: Point,
    p2: Point,
    p3: Point,
    distance: Float32,
    min_t: Int,
    max_t: Int,
) -> Optional[Float32]:
    var split = False
    if ((max_t - min_t) >> 10) != 0:
        var curvy = _cubic_too_curvy(p0, p1, p2, p3, tol)
        if not curvy:
            return None
        split = curvy.value()
    if split:
        if not _consume_budget(budget):
            return None
        var src = List[Point]()
        src.append(p0)
        src.append(p1)
        src.append(p2)
        src.append(p3)
        var tmp = chop_cubic_at2(src, NormalizedF32Exclusive.half())
        for k in range(7):
            if not pt_is_finite(tmp[k]):
                return None
        var half_t = (min_t + max_t) >> 1
        var d = _push_cubic_segs(
            segments, point_index, tol, budget, tmp[0], tmp[1], tmp[2], tmp[3], distance, min_t, half_t
        )
        if not d:
            return None
        return _push_cubic_segs(
            segments, point_index, tol, budget, tmp[3], tmp[4], tmp[5], tmp[6], d.value(), half_t, max_t
        )
    var d = pt_distance(p0, p3)
    if not _finite(d):
        return None
    var nxt = distance + d
    if not _finite(nxt):
        return None
    if nxt > distance:
        segments.append(MeasuredSeg(nxt, point_index, max_t, KIND_CUBIC))
    return Optional(max(nxt, distance))


def _finish_measured_contour(
    mut scratch: DashScratch,
    seg_start: Int,
    pt_start: Int,
    point_index: Int,
    distance_in: Float32,
    is_closed: Bool,
    mut total: Float64,
) -> Bool:
    var distance = distance_in
    if not _finite(distance):
        return False
    if is_closed:
        var prev_d = distance
        var first_pt = scratch.points[pt_start]
        var last_pt = scratch.points[pt_start + point_index]
        var nd = _push_line_seg(scratch.segments, last_pt, first_pt, distance, point_index)
        if not nd:
            return False
        distance = nd.value()
        if distance > prev_d:
            scratch.points.append(first_pt)
    total += Float64(distance)
    if not isfinite(total) or total != total or abs(total) > 1.7976931348623157e308:
        return False
    var pt_end = len(scratch.points)
    var seg_end = len(scratch.segments)
    if pt_end > pt_start:
        scratch.contours.append(
            ContourSpan(seg_start, seg_end, pt_start, pt_end, distance, is_closed)
        )
    return True


def measure_contours(
    path: PathBuf, res_scale_in: Float32, mut budget: Int, mut scratch: DashScratch
) -> Optional[Float64]:
    """Measures all contours of `path` in one bounded pass into `scratch`; returns total length."""
    scratch.clear()
    if not _finite(res_scale_in) or res_scale_in <= 0.0:
        return None
    var res_scale = min(max(res_scale_in, MIN_RES_SCALE), MAX_RES_SCALE)
    var tolerance: Float32 = 0.5 * (1.0 / res_scale)
    if not _finite(tolerance) or tolerance <= 0.0:
        return None

    var total: Float64 = 0.0
    var seg_start = 0
    var pt_start = 0
    var point_index = 0
    var distance: Float32 = 0.0
    var prev_p = Point(0.0, 0.0)
    var has_contour = False
    var have_seen_close = False

    var iter = path.segments()
    while True:
        var nxt = iter.next()
        if not nxt:
            break
        var seg = nxt.value()
        if not _consume_budget(budget):
            return None
        if seg.kind == SEG_MOVE:
            var p0 = seg.p0
            if not pt_is_finite(p0):
                return None
            if has_contour:
                if not _finish_measured_contour(
                    scratch, seg_start, pt_start, point_index, distance, have_seen_close, total
                ):
                    return None
            seg_start = len(scratch.segments)
            pt_start = len(scratch.points)
            scratch.points.append(p0)
            point_index = 0
            distance = 0.0
            prev_p = p0
            has_contour = True
            have_seen_close = False
        elif seg.kind == SEG_LINE:
            var p0 = seg.p0
            if not pt_is_finite(p0) or not has_contour:
                return None
            var prev_d = distance
            var nd = _push_line_seg(scratch.segments, prev_p, p0, distance, point_index)
            if not nd:
                return None
            distance = nd.value()
            if distance > prev_d:
                scratch.points.append(p0)
                point_index += 1
            prev_p = p0
        elif seg.kind == SEG_QUAD or seg.kind == SEG_CONIC:
            var p0 = seg.p0
            var p1 = seg.p1
            if not pt_is_finite(p0) or not pt_is_finite(p1) or not has_contour:
                return None
            var prev_d = distance
            var nd = _push_quad_segs(
                scratch.segments, point_index, tolerance, budget, prev_p, p0, p1, distance, 0, MAX_T_VALUE
            )
            if not nd:
                return None
            distance = nd.value()
            if distance > prev_d:
                scratch.points.append(p0)
                scratch.points.append(p1)
                point_index += 2
            prev_p = p1
        elif seg.kind == SEG_CUBIC:
            var p0 = seg.p0
            var p1 = seg.p1
            var p2 = seg.p2
            if not pt_is_finite(p0) or not pt_is_finite(p1) or not pt_is_finite(p2) or not has_contour:
                return None
            var prev_d = distance
            var nd = _push_cubic_segs(
                scratch.segments, point_index, tolerance, budget, prev_p, p0, p1, p2, distance, 0, MAX_T_VALUE
            )
            if not nd:
                return None
            distance = nd.value()
            if distance > prev_d:
                scratch.points.append(p0)
                scratch.points.append(p1)
                scratch.points.append(p2)
                point_index += 3
            prev_p = p2
        elif seg.kind == SEG_CLOSE:
            if has_contour:
                have_seen_close = True
                var nv = iter.next_verb()
                if (not nv) or nv.value() == VERB_MOVE:
                    if not _finish_measured_contour(
                        scratch, seg_start, pt_start, point_index, distance, True, total
                    ):
                        return None
                    has_contour = False
                    have_seen_close = False

    if has_contour:
        if not _finish_measured_contour(
            scratch, seg_start, pt_start, point_index, distance, have_seen_close, total
        ):
            return None

    if isfinite(total) and total == total and abs(total) <= 1.7976931348623157e308:
        return Optional(total)
    return None


def _adjust_dash_offset(offset: Float32, length: Float32) -> Float32:
    if not _finite(offset) or not _finite(length) or length <= 0.0:
        return 0.0
    # Rust f32::rem_euclid: fmod, then add |length| when negative.
    var r = external_call["fmodf", Float32](offset, length)
    if r < 0.0:
        r = r + abs(length)
    if _finite(r) and r >= 0.0 and r < length:
        return r
    return 0.0


def _find_first_interval(dash_array: List[Float32], dash_offset_in: Float32) -> Tuple[Float32, Int]:
    var dash_offset = dash_offset_in
    for i in range(len(dash_array)):
        var gap = dash_array[i]
        if dash_offset > gap or (dash_offset == gap and gap != 0.0):
            dash_offset -= gap
        else:
            return (max(gap - dash_offset, 0.0), i)
    return (dash_array[0], 0)


def _find_segment(base: List[MeasuredSeg], key: Float32) -> Int:
    var lo = 0
    var hi = len(base) - 1
    while lo < hi:
        var mid = (hi + lo) >> 1
        if base[mid].distance < key:
            lo = mid + 1
        else:
            hi = mid
    if base[hi].distance < key:
        hi += 1
        hi = ~hi
    elif key < base[hi].distance:
        hi = ~hi
    return hi


@fieldwise_init
struct _SegHit(Copyable, ImplicitlyCopyable, Movable):
    var index: Int
    var t: NormalizedF32


def _distance_to_segment(segments: List[MeasuredSeg], distance: Float32) -> Optional[_SegHit]:
    var index = _find_segment(segments, distance)
    if index < 0:
        # Rust: index ^= index >> 31 maps a negative (not found) index to its complement.
        index = ~index
    var seg = segments[index]
    var start_t: Float32 = 0.0
    var start_d: Float32 = 0.0
    if index > 0:
        start_d = segments[index - 1].distance
        if segments[index - 1].point_index == seg.point_index:
            start_t = segments[index - 1].scalar_t()
    var t = start_t + (seg.scalar_t() - start_t) * (distance - start_d) / (seg.distance - start_d)
    var nt = NormalizedF32.new(t)
    if not nt:
        return None
    return Optional(_SegHit(index, nt.value()))


def _eval_segment_pos(points: List[Point], off: Int, kind: Int, t: NormalizedF32) -> Point:
    if kind == KIND_LINE:
        var a = points[off]
        var b = points[off + 1]
        return Point(_interp(a.x, b.x, t), _interp(a.y, b.y, t))
    if kind == KIND_QUAD:
        return eval_quad_at(_pts(points, off, 3), t)
    return eval_cubic_pos_at(_pts(points, off, 4), t)


def _segment_to(
    points: List[Point],
    off: Int,
    kind: Int,
    start_t: NormalizedF32,
    stop_t: NormalizedF32,
    mut pb: PathBuilder,
):
    if start_t == stop_t:
        var lp = pb.last_point()
        if lp:
            pb.line_to(lp.value().x, lp.value().y)
        return

    if kind == KIND_LINE:
        if stop_t == NormalizedF32.one():
            pb.line_to(points[off + 1].x, points[off + 1].y)
        else:
            var a = points[off]
            var b = points[off + 1]
            pb.line_to(_interp(a.x, b.x, stop_t), _interp(a.y, b.y, stop_t))
    elif kind == KIND_QUAD:
        var src = _pts(points, off, 3)
        if start_t == NormalizedF32.zero():
            if stop_t == NormalizedF32.one():
                pb.quad_to(points[off + 1].x, points[off + 1].y, points[off + 2].x, points[off + 2].y)
            else:
                var st = NormalizedF32Exclusive.new_bounded(stop_t.get())
                var tmp0 = chop_quad_at(src, st)
                pb.quad_to(tmp0[1].x, tmp0[1].y, tmp0[2].x, tmp0[2].y)
        else:
            var st = NormalizedF32Exclusive.new_bounded(start_t.get())
            var tmp0 = chop_quad_at(src, st)
            if stop_t == NormalizedF32.one():
                pb.quad_to(tmp0[3].x, tmp0[3].y, tmp0[4].x, tmp0[4].y)
            else:
                var new_t = (stop_t.get() - start_t.get()) / (1.0 - start_t.get())
                var nt = NormalizedF32Exclusive.new_bounded(new_t)
                var tail = List[Point]()
                tail.append(tmp0[2])
                tail.append(tmp0[3])
                tail.append(tmp0[4])
                var tmp1 = chop_quad_at(tail, nt)
                pb.quad_to(tmp1[1].x, tmp1[1].y, tmp1[2].x, tmp1[2].y)
    else:
        var src = _pts(points, off, 4)
        if start_t == NormalizedF32.zero():
            if stop_t == NormalizedF32.one():
                pb.cubic_to(
                    points[off + 1].x, points[off + 1].y,
                    points[off + 2].x, points[off + 2].y,
                    points[off + 3].x, points[off + 3].y,
                )
            else:
                var st = NormalizedF32Exclusive.new_bounded(stop_t.get())
                var tmp0 = chop_cubic_at2(src, st)
                pb.cubic_to(tmp0[1].x, tmp0[1].y, tmp0[2].x, tmp0[2].y, tmp0[3].x, tmp0[3].y)
        else:
            var st = NormalizedF32Exclusive.new_bounded(start_t.get())
            var tmp0 = chop_cubic_at2(src, st)
            if stop_t == NormalizedF32.one():
                pb.cubic_to(tmp0[4].x, tmp0[4].y, tmp0[5].x, tmp0[5].y, tmp0[6].x, tmp0[6].y)
            else:
                var new_t = (stop_t.get() - start_t.get()) / (1.0 - start_t.get())
                var nt = NormalizedF32Exclusive.new_bounded(new_t)
                var tail = List[Point]()
                tail.append(tmp0[3])
                tail.append(tmp0[4])
                tail.append(tmp0[5])
                tail.append(tmp0[6])
                var tmp1 = chop_cubic_at2(tail, nt)
                pb.cubic_to(tmp1[1].x, tmp1[1].y, tmp1[2].x, tmp1[2].y, tmp1[3].x, tmp1[3].y)


def _push_contour_segment(
    segs: List[MeasuredSeg],
    pts: List[Point],
    length: Float32,
    start_d_in: Float32,
    stop_d_in: Float32,
    start_with_move_to: Bool,
    mut pb: PathBuilder,
):
    var start_d = start_d_in
    var stop_d = stop_d_in
    if start_d < 0.0:
        start_d = 0.0
    if stop_d > length:
        stop_d = length
    if start_d > stop_d or start_d != start_d or stop_d != stop_d or len(segs) == 0:
        return

    var sh = _distance_to_segment(segs, start_d)
    if not sh:
        return
    var seg_index = sh.value().index
    var start_t = sh.value().t
    var seg = segs[seg_index]
    var eh = _distance_to_segment(segs, stop_d)
    if not eh:
        return
    var stop_seg_index = eh.value().index
    var stop_t = eh.value().t
    var stop_seg = segs[stop_seg_index]

    if start_with_move_to:
        var p = _eval_segment_pos(pts, seg.point_index, seg.kind, start_t)
        pb.move_to(p.x, p.y)

    if seg.point_index == stop_seg.point_index:
        _segment_to(pts, seg.point_index, seg.kind, start_t, stop_t, pb)
    else:
        var new_seg_index = seg_index
        while True:
            _segment_to(pts, seg.point_index, seg.kind, start_t, NormalizedF32.one(), pb)
            var old_point_index = seg.point_index
            while True:
                new_seg_index += 1
                if segs[new_seg_index].point_index != old_point_index:
                    break
            seg = segs[new_seg_index]
            start_t = NormalizedF32.zero()
            if seg.point_index >= stop_seg.point_index:
                break
        _segment_to(pts, seg.point_index, seg.kind, NormalizedF32.zero(), stop_t, pb)


def emit_dashed(
    mut scratch: DashScratch,
    intervals: List[Float32],
    offset: Float32,
    max_segments_in: Int,
    mut out: PathBuf,
) -> Int:
    """Emits dashed subpaths of the contours in `scratch` into `out`; EMIT_* result code."""
    if len(intervals) < 2 or (len(intervals) & 1) != 0 or not _finite(offset):
        _clear_path(out)
        return EMIT_EMPTY
    for i in range(len(intervals)):
        var v = intervals[i]
        if not _finite(v) or v < 0.0:
            _clear_path(out)
            return EMIT_EMPTY

    var interval_len_f64: Float64 = 0.0
    for i in range(len(intervals)):
        interval_len_f64 += Float64(intervals[i])
    if not isfinite(interval_len_f64) or interval_len_f64 <= 0.0 or interval_len_f64 > 3.4028234663852886e38:
        _clear_path(out)
        return EMIT_EMPTY
    var interval_len = Float32(interval_len_f64)
    var max_segments = min(max_segments_in, MAX_DASH_SEGMENTS_CAP)
    var on_per_cycle = Float64(len(intervals) // 2)
    var min_emitted: Float64 = 0.0
    for ci in range(len(scratch.contours)):
        var c = scratch.contours[ci]
        if _finite(c.length) and c.length > 0.0:
            var cycles = max(floor(Float64(c.length) / interval_len_f64) - 1.0, 0.0)
            min_emitted += cycles * on_per_cycle
            if not isfinite(min_emitted) or min_emitted > Float64(max_segments):
                _clear_path(out)
                return EMIT_BUDGET_EXCEEDED

    var adj_offset = _adjust_dash_offset(offset, interval_len)
    var first = _find_first_interval(intervals, adj_offset)
    var first_len = first[0]
    var first_index = first[1]

    scratch.builder.clear()
    var emitted_segments = 0

    for contour_idx in range(len(scratch.contours)):
        var c = scratch.contours[contour_idx]
        var segs = List[MeasuredSeg]()
        for k in range(c.seg_start, c.seg_end):
            segs.append(scratch.segments[k])
        var pts = List[Point]()
        for k in range(c.pt_start, c.pt_end):
            pts.append(scratch.points[k])

        var skip_first_segment = c.is_closed
        var added_segment = False
        var length = c.length
        var index = first_index
        var distance: Float32 = 0.0
        var d_len = first_len
        var no_progress_steps = 0

        while distance < length:
            added_segment = False
            if (index & 1) == 0 and not skip_first_segment:
                emitted_segments += 1
                if emitted_segments > max_segments:
                    scratch.builder.clear()
                    _clear_path(out)
                    return EMIT_BUDGET_EXCEEDED
                added_segment = True
                _push_contour_segment(segs, pts, c.length, distance, distance + d_len, True, scratch.builder)

            # Advance through sub-ULP entries; stop only after a full cycle without progress.
            var next_dist = distance + d_len
            if next_dist > distance:
                no_progress_steps = 0
            else:
                no_progress_steps += 1
                if no_progress_steps >= len(intervals):
                    break
            distance = next_dist
            skip_first_segment = False

            index += 1
            if index == len(intervals):
                index = 0
            d_len = intervals[index]

        if c.is_closed and (first_index & 1) == 0 and first_len >= 0.0:
            if not added_segment:
                emitted_segments += 1
                if emitted_segments > max_segments:
                    scratch.builder.clear()
                    _clear_path(out)
                    return EMIT_BUDGET_EXCEEDED
            _push_contour_segment(segs, pts, c.length, 0.0, first_len, not added_segment, scratch.builder)

    if _finish_into(scratch.builder, out):
        return EMIT_DASHED
    return EMIT_EMPTY
