# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/tests.rs (step 69.7).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (all 12 upstream tests):
#   cubic_eval_curvature_and_single_round_set_point_length
#   dash_rejects_negative_non_finite_zero_sum_and_bounds_offsets_and_repeats
#   push_path_builder_updates_contour_state_and_ignores_empty
#   auto_close_triangle_stroke_matches_skia
#   skia_stroke_edge_cases
#   conic_pow2_zero_and_direct_conic_stroking
#   cubic_cusp_and_folded_linear_cubic_keep_distinct_root_after_leading_duplicates
#   leading_degenerate_line_to_matches_clean_segment_for_non_butt_caps
#   mixed_quad_line_and_multi_subpath_square_caps_track_first_segment_kind
#   segments_iter_auto_close_terminates_on_non_finite_coords
#   stroker_guards_res_scale_width_and_miter_limit
#   sub_ulp_gap_does_not_truncate_dash_pattern
#
# The Rust Stroke::default() is Stroke(1.0) here, with Cap::Butt and Join::Miter.
from std.math import inf, nan
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.geom import (
    CAP_BUTT,
    CAP_ROUND,
    CAP_SQUARE,
    JOIN_BEVEL,
    JOIN_MITER,
    JOIN_ROUND,
    Point,
    Transform,
)
from rune_svg.path_conic import auto_conic_to_quads
from rune_svg.path_data import (
    PathBuf,
    PathBuilder,
    Rect,
    Segment,
    SegmentsIter,
    SEG_CLOSE,
    SEG_CUBIC,
    SEG_LINE,
    SEG_MOVE,
    SEG_QUAD,
    VERB_CLOSE,
    VERB_LINE,
    VERB_MOVE,
    VERB_QUAD,
    rect_from_ltrb,
    rect_from_points,
)
from rune_svg.path_geom import SCALAR_ROOT_2_OVER_2, set_point_length
from rune_svg.path_stroke.bezier import (
    eval_cubic_pos_at,
    eval_cubic_tangent_at,
    find_cubic_cusp,
    find_cubic_max_curvature,
)
from rune_svg.path_stroke.dash import (
    DashScratch,
    EMIT_BUDGET_EXCEEDED,
    EMIT_DASHED,
    EMIT_EMPTY,
    emit_dashed,
    measure_contours,
)
from rune_svg.path_stroke.geom import NormalizedF32, compute_resolution_scale
from rune_svg.path_stroke.stroker.core import MAX_STROKE_WIDTH, PathStroker
from rune_svg.path_stroke.stroker.mod import Stroke, stroke, stroke_into

comptime F32_MAX_TEST: Float32 = 3.4028234663852886e38
comptime USIZE_MAX_TEST: Int = 9223372036854775807


def assert_point(p: Point, x: Float32, y: Float32) raises:
    assert_equal(p.x, x)
    assert_equal(p.y, y)


def _f(bits: UInt32) -> Float32:
    return bitcast[DType.float32](bits)


def _segs(path: PathBuf) -> List[Segment]:
    var it = path.segments()
    var out = List[Segment]()
    while True:
        var s = it.next()
        if not s:
            break
        out.append(s.value())
    return out^


def _seg_eq(a: Segment, b: Segment) -> Bool:
    return (
        a.kind == b.kind
        and a.p0.x == b.p0.x
        and a.p0.y == b.p0.y
        and a.p1.x == b.p1.x
        and a.p1.y == b.p1.y
        and a.p2.x == b.p2.x
        and a.p2.y == b.p2.y
        and a.weight == b.weight
    )


def _segs_eq(a: List[Segment], b: List[Segment]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not _seg_eq(a[i], b[i]):
            return False
    return True


def _path_eq(a: PathBuf, b: PathBuf) -> Bool:
    if len(a.verbs) != len(b.verbs) or len(a.points) != len(b.points) or len(a.weights) != len(b.weights):
        return False
    for i in range(len(a.verbs)):
        if a.verbs[i] != b.verbs[i]:
            return False
    for i in range(len(a.points)):
        if a.points[i].x != b.points[i].x or a.points[i].y != b.points[i].y:
            return False
    for i in range(len(a.weights)):
        if a.weights[i] != b.weights[i]:
            return False
    return True


def _count_kind(segs: List[Segment], kind: Int) -> Int:
    var n = 0
    for i in range(len(segs)):
        if segs[i].kind == kind:
            n += 1
    return n


def _last_quad_end(path: PathBuf) raises -> Point:
    var segs = _segs(path)
    var found = Point(0.0, 0.0)
    var seen = False
    for i in range(len(segs)):
        if segs[i].kind == SEG_QUAD:
            found = segs[i].p2
            seen = True
    assert_true(seen)
    return found


def _vs(*vals: Int) -> List[Int]:
    var out = List[Int]()
    for v in vals:
        out.append(v)
    return out^


def _ps(*vals: Point) -> List[Point]:
    var out = List[Point]()
    for v in vals:
        out.append(v)
    return out^


def _ivs(a: Float32, b: Float32) -> List[Float32]:
    var out = List[Float32]()
    out.append(a)
    out.append(b)
    return out^


def test_cubic_eval_curvature_and_single_round_set_point_length() raises:
    var src = List[Point]()
    src.append(Point(30.0, 40.0))
    src.append(Point(30.0, 40.0))
    src.append(Point(171.0, 45.0))
    src.append(Point(180.0, 155.0))
    assert_point(eval_cubic_pos_at(src, NormalizedF32.zero()), 30.0, 40.0)
    assert_point(eval_cubic_tangent_at(src, NormalizedF32.zero()), 141.0, 5.0)

    var src2 = List[Point]()
    src2.append(Point(20.0, 160.0))
    src2.append(Point(20.0001, 160.0))
    src2.append(Point(160.0, 20.0))
    src2.append(Point(160.0001, 20.0))
    var ts = find_cubic_max_curvature(src2)
    assert_equal(len(ts), 3)
    assert_equal(ts[0].get(), 0.0)
    assert_equal(ts[1].get(), 0.5)
    assert_equal(ts[2].get(), 1.0)

    # Double-precision single-round set_point_length.
    var ok, pt = set_point_length(3.0, 4.0, 10.0)
    assert_true(ok)
    assert_point(pt, 6.0, 8.0)
    var ok2, pt2 = set_point_length(0.0, 0.0, 1.0)
    assert_false(ok2)
    assert_point(pt2, 0.0, 0.0)

    assert_equal(compute_resolution_scale(Transform.scale(2.0, 3.0)), 3.0)

    # Non-finite coordinates and overflowing spans ([-f32::MAX, f32::MAX]) are rejected cleanly.
    var nan_pb = PathBuilder()
    nan_pb.move_to(0.0, 0.0)
    nan_pb.line_to(0.0 / 0.0, 1.0)
    assert_false(Bool(nan_pb^.finish()))

    var overflow_pb = PathBuilder()
    overflow_pb.move_to(-F32_MAX_TEST, 0.0)
    overflow_pb.line_to(F32_MAX_TEST, 0.0)
    assert_false(Bool(overflow_pb^.finish()))

    var span = List[Point]()
    span.append(Point(-F32_MAX_TEST, 0.0))
    span.append(Point(F32_MAX_TEST, 0.0))
    assert_false(Bool(rect_from_points(span)))


def test_dash_rejects_negative_non_finite_zero_sum_and_bounds_offsets_and_repeats() raises:
    var pb = PathBuilder()
    pb.move_to(0.0, 0.0)
    pb.line_to(16.0, 0.0)
    var line = pb^.finish().value().copy()

    var scratch = DashScratch()
    var budget = 1024
    assert_true(Bool(measure_contours(line, 1.0, budget, scratch)))

    var out = PathBuf()
    var bad_intervals = List[List[Float32]]()
    bad_intervals.append(_ivs(0.0, 0.0))
    bad_intervals.append(_ivs(-1.0, 4.0))
    bad_intervals.append(_ivs(10.0, -5.0))
    bad_intervals.append(_ivs(nan[DType.float32](), 4.0))
    bad_intervals.append(_ivs(inf[DType.float32](), 4.0))
    bad_intervals.append(_ivs(F32_MAX_TEST, F32_MAX_TEST))
    for i in range(len(bad_intervals)):
        assert_equal(emit_dashed(scratch, bad_intervals[i], 0.0, 64, out), EMIT_EMPTY)
        assert_equal(len(out.verbs), 0)

    var bad_offsets = List[Float32]()
    bad_offsets.append(nan[DType.float32]())
    bad_offsets.append(inf[DType.float32]())
    bad_offsets.append(-inf[DType.float32]())
    for i in range(len(bad_offsets)):
        assert_equal(emit_dashed(scratch, _ivs(4.0, 4.0), bad_offsets[i], 64, out), EMIT_EMPTY)
        assert_equal(len(out.verbs), 0)

    # Huge finite offsets wrap cleanly via rem_euclid (including sub-ULP negative offset).
    var offsets = List[Float32]()
    offsets.append(1e38)
    offsets.append(-1e38)
    offsets.append(-1e-20)
    offsets.append(8.0)
    offsets.append(-8.0)
    for i in range(len(offsets)):
        assert_equal(emit_dashed(scratch, _ivs(4.0, 4.0), offsets[i], 64, out), EMIT_DASHED)
        for p in out.points:
            assert_true(p.x - p.x == 0.0 and p.y - p.y == 0.0)

    # Huge repeat counts hit BudgetExceeded immediately even with usize::MAX caller cap.
    assert_equal(
        emit_dashed(scratch, _ivs(1e-10, 1e-10), 0.0, USIZE_MAX_TEST, out), EMIT_BUDGET_EXCEEDED
    )
    assert_equal(len(out.verbs), 0)

    # Extreme finite res_scale in measure_contours clamps cleanly and rejects non-finite/<=0.
    var cpb = PathBuilder()
    cpb.move_to(0.0, 0.0)
    cpb.cubic_to(10.0, 20.0, 20.0, -20.0, 30.0, 0.0)
    var curve = cpb^.finish().value().copy()
    var bad_scales = List[Float32]()
    bad_scales.append(0.0)
    bad_scales.append(-1.0)
    bad_scales.append(nan[DType.float32]())
    bad_scales.append(inf[DType.float32]())
    for i in range(len(bad_scales)):
        var b = 1024
        assert_false(Bool(measure_contours(curve, bad_scales[i], b, scratch)))

    var b_hi = 16384
    var b_huge = 16384
    var len_hi = measure_contours(curve, 1e4, b_hi, scratch)
    assert_true(Bool(len_hi))
    var len_huge = measure_contours(curve, 1e30, b_huge, scratch)
    assert_equal(len_hi.value(), len_huge.value())


def test_push_path_builder_updates_contour_state_and_ignores_empty() raises:
    var from_empty = PathBuilder()
    var open_src = PathBuilder()
    open_src.move_to(10.0, 20.0)
    open_src.line_to(30.0, 40.0)
    from_empty.push_path_builder(open_src)
    assert_equal(from_empty.last_move_to_index, 0)
    assert_false(from_empty.move_to_required)
    from_empty.line_to(50.0, 60.0)
    assert_equal(len(from_empty.verbs), 3)
    assert_equal(from_empty.verbs[0], VERB_MOVE)
    assert_equal(from_empty.verbs[1], VERB_LINE)
    assert_equal(from_empty.verbs[2], VERB_LINE)

    var dst = PathBuilder()
    dst.move_to(1.0, 2.0)
    dst.line_to(3.0, 4.0)
    var closed_src = PathBuilder()
    closed_src.move_to(10.0, 20.0)
    closed_src.line_to(30.0, 40.0)
    closed_src.move_to(50.0, 60.0)
    closed_src.line_to(70.0, 80.0)
    closed_src.close()
    dst.push_path_builder(closed_src)
    assert_equal(dst.last_move_to_index, 4)
    assert_true(dst.move_to_required)
    dst.line_to(90.0, 100.0)
    var path = dst^.finish().value().copy()
    var it = path.segments()
    var segs = List[Segment]()
    while True:
        var s = it.next()
        if not s:
            break
        segs.append(s.value())
    var n = len(segs)
    assert_equal(segs[n - 2].kind, SEG_MOVE)
    assert_equal(segs[n - 2].p0.x, 50.0)
    assert_equal(segs[n - 2].p0.y, 60.0)
    assert_equal(segs[n - 1].kind, SEG_LINE)
    assert_equal(segs[n - 1].p0.x, 90.0)
    assert_equal(segs[n - 1].p0.y, 100.0)

    var keep = PathBuilder()
    keep.move_to(1.0, 2.0)
    keep.line_to(3.0, 4.0)
    keep.move_to(5.0, 6.0)
    keep.line_to(7.0, 8.0)
    keep.push_path_builder(PathBuilder())
    assert_equal(keep.last_move_to_index, 2)
    assert_false(keep.move_to_required)
    keep.close()
    keep.push_path_builder(PathBuilder())
    assert_equal(keep.last_move_to_index, 2)
    assert_true(keep.move_to_required)


def _expect_seg(mut it: SegmentsIter, kind: Int, x: Float32, y: Float32) raises:
    var seg_opt = it.next()
    assert_true(Bool(seg_opt))
    var seg = seg_opt.value()
    assert_equal(seg.kind, kind)
    if kind != SEG_CLOSE:
        assert_equal(seg.p0.x, x)
        assert_equal(seg.p0.y, y)


def test_auto_close_triangle_stroke_matches_skia() raises:
    var pb = PathBuilder()
    pb.move_to(10.0, 10.0)
    pb.line_to(20.0, 50.0)
    pb.line_to(30.0, 10.0)
    pb.close()
    var path_opt = pb^.finish()
    assert_true(Bool(path_opt))
    var path = path_opt.value().copy()

    var style = Stroke(1.0)
    var stroke_opt = stroke(path, style, 1.0)
    assert_true(Bool(stroke_opt))
    var stroke_path = stroke_opt.value().copy()

    var it = stroke_path.segments()
    it.set_auto_close(True)
    _expect_seg(it, SEG_MOVE, 10.485071, 9.878732)
    _expect_seg(it, SEG_LINE, 20.485071, 49.878731)
    _expect_seg(it, SEG_LINE, 20.0, 50.0)
    _expect_seg(it, SEG_LINE, 19.514929, 49.878731)
    _expect_seg(it, SEG_LINE, 29.514929, 9.878732)
    _expect_seg(it, SEG_LINE, 30.0, 10.0)
    _expect_seg(it, SEG_LINE, 30.0, 10.5)
    _expect_seg(it, SEG_LINE, 10.0, 10.5)
    _expect_seg(it, SEG_LINE, 10.0, 10.0)
    _expect_seg(it, SEG_LINE, 10.485071, 9.878732)
    _expect_seg(it, SEG_CLOSE, 0.0, 0.0)
    _expect_seg(it, SEG_MOVE, 9.3596115, 9.5)
    _expect_seg(it, SEG_LINE, 30.640388, 9.5)
    _expect_seg(it, SEG_LINE, 20.485071, 50.121269)
    _expect_seg(it, SEG_LINE, 19.514929, 50.121269)
    _expect_seg(it, SEG_LINE, 9.514929, 10.121268)
    _expect_seg(it, SEG_LINE, 9.3596115, 9.5)
    _expect_seg(it, SEG_CLOSE, 0.0, 0.0)


def test_skia_stroke_edge_cases() raises:
    # Degenerate point cubic yields empty stroke.
    var pb = PathBuilder()
    pb.move_to(51.016136, 1511.5248)
    pb.cubic_to(51.016136, 1511.5248, 51.016136, 1511.5248, 51.016136, 1511.5248)
    var path = pb^.finish().value().copy()
    var edge = Stroke(0.39453757)
    assert_false(Bool(stroke(path, edge, 1.0)))

    # Near-collinear cubic succeeds.
    var pb2 = PathBuilder()
    pb2.move_to(_f(0x424C1086), _f(0x44BCF0CB))
    pb2.cubic_to(_f(0x424C107C), _f(0x44BCF0CB), _f(0x424C10C2), _f(0x44BCF0CB), _f(0x424C1119), _f(0x44BCF0CA))
    var path2 = pb2^.finish().value().copy()
    assert_true(Bool(stroke(path2, edge, 1.0)))

    # Extreme stroke width does not panic or fail.
    var pb3 = PathBuilder()
    pb3.move_to(_f(0x46380000), _f(0xC6380000))
    pb3.line_to(_f(0x46A00000), _f(0xC6A00000))
    pb3.line_to(_f(0x468C0000), _f(0xC68C0000))
    pb3.line_to(_f(0x46100000), _f(0xC6100000))
    pb3.line_to(_f(0x46380000), _f(0xC6380000))
    pb3.close()
    var path3 = pb3^.finish().value().copy()
    var big_stroke = Stroke(1.4967907e10)
    assert_true(Bool(stroke(path3, big_stroke, 1.0)))

    # Quad and cubic one-offs from Skia StrokerTest.
    var pb4 = PathBuilder()
    pb4.move_to(_f(0x43C99223), _f(0x42B7417E))
    pb4.quad_to(_f(0x4285D839), _f(0x43ED6645), _f(0x43C941C8), _f(0x42B3ACE3))
    var path4 = pb4^.finish().value().copy()
    var q_stroke = Stroke(164.68355)
    assert_true(Bool(stroke(path4, q_stroke, 1.0)))

    var pb5 = PathBuilder()
    pb5.move_to(_f(0x433F5370), _f(0x43D1F4B3))
    pb5.cubic_to(_f(0x4331CB76), _f(0x43EA3340), _f(0x4388F498), _f(0x42F7F08D), _f(0x43F1CD32), _f(0x42802EC1))
    var path5 = pb5^.finish().value().copy()
    var c_stroke = Stroke(42.835968)
    assert_true(Bool(stroke(path5, c_stroke, 1.0)))


def test_conic_pow2_zero_and_direct_conic_stroking() raises:
    # Small quarter-circle arc fits within 0.25 tolerance as a single quad (`pow2 == 0`).
    var q = auto_conic_to_quads(
        Point(1.0, 0.0), Point(1.0, 1.0), Point(0.0, 1.0), SCALAR_ROOT_2_OVER_2, 0.25
    )
    assert_true(Bool(q))
    assert_equal(q.value().len, 1)

    # Direct weighted conic stroking + scratch buffer reuse produce identical outlines.
    var pb = PathBuilder()
    pb.set_keep_conics(True)
    pb.push_oval(rect_from_ltrb(2.0, 2.0, 22.0, 22.0).value())
    var oval = pb^.finish().value().copy()
    assert_equal(len(oval.weights), 4)

    var style = Stroke(2.0)
    style.miter_limit = 4.0
    style.cap = CAP_ROUND
    style.join = JOIN_ROUND
    var st = PathStroker()
    var out1 = PathBuf()
    var out2 = PathBuf()
    assert_true(stroke_into(st, oval, style, 2.0, out1))
    assert_true(stroke_into(st, oval, style, 2.0, out2))
    assert_true(_path_eq(out1, out2))
    assert_true(len(out1.verbs) > 0)


def test_cubic_cusp_and_folded_linear_cubic_keep_distinct_root_after_leading_duplicates() raises:
    # Crossing cusp cubic whose curvature roots clamp to [0.0, 0.0, 0.5]; deduplicating the
    # leading 0.0 pair must preserve the cusp root at t = 0.5.
    var cusp_cubic = List[Point]()
    cusp_cubic.append(Point(0.0, 0.0))
    cusp_cubic.append(Point(20.0, 10.0))
    cusp_cubic.append(Point(30.0, 20.0))
    cusp_cubic.append(Point(-10.0, -10.0))
    var roots = find_cubic_max_curvature(cusp_cubic)
    assert_equal(len(roots), 2)
    assert_equal(roots[0].get(), 0.0)
    assert_true(abs(roots[1].get() - 0.5) < 1e-4)

    var cusp = find_cubic_cusp(cusp_cubic)
    assert_true(Bool(cusp))
    assert_true(abs(cusp.value().get() - 0.5) < 1e-4)

    # Folded linear cubic along the x-axis with curvature roots at -1.0, -0.25, and +0.5
    # (clamped to [0.0, 0.0, 0.5]).
    var folded_linear = List[Point]()
    folded_linear.append(Point(0.0, 0.0))
    folded_linear.append(Point(-20.0, 0.0))
    folded_linear.append(Point(-30.0, 0.0))
    folded_linear.append(Point(10.0, 0.0))
    var linear_roots = find_cubic_max_curvature(folded_linear)
    assert_equal(len(linear_roots), 2)
    assert_equal(linear_roots[0].get(), 0.0)
    assert_true(abs(linear_roots[1].get() - 0.5) < 1e-4)


def test_sub_ulp_gap_does_not_truncate_dash_pattern() raises:
    var pb = PathBuilder()
    pb.move_to(0.0, 0.0)
    pb.line_to(16.0, 0.0)
    var line = pb^.finish().value().copy()

    var scratch = DashScratch()
    var budget = 1024
    var len_opt = measure_contours(line, 1.0, budget, scratch)
    assert_true(Bool(len_opt))
    assert_true(abs(len_opt.value() - 16.0) < 1e-4)

    # `4.0f32 + 1e-8f32 == 4.0f32`, so a single sub-ULP gap must not abort before completing the
    # full 16-unit line with all four 4-unit dashes.
    var dashed = PathBuf()
    var intervals = List[Float32]()
    intervals.append(4.0)
    intervals.append(1e-8)
    assert_equal(emit_dashed(scratch, intervals, 0.0, 64, dashed), EMIT_DASHED)

    var moves = 0
    var max_x: Float32 = 0.0
    var segs = _segs(dashed)
    for i in range(len(segs)):
        if segs[i].kind == SEG_MOVE:
            moves += 1
            max_x = max(max_x, segs[i].p0.x)
        elif segs[i].kind == SEG_LINE:
            max_x = max(max_x, segs[i].p0.x)
    assert_equal(moves, 4)
    assert_true(abs(max_x - 16.0) < 1e-4)


def test_leading_degenerate_line_to_matches_clean_segment_for_non_butt_caps() raises:
    var pb_degen = PathBuilder()
    pb_degen.move_to(10.0, 10.0)
    pb_degen.line_to(10.0, 10.0)
    pb_degen.line_to(50.0, 10.0)
    var degen = pb_degen^.finish().value().copy()

    var pb_clean = PathBuilder()
    pb_clean.move_to(10.0, 10.0)
    pb_clean.line_to(50.0, 10.0)
    var clean = pb_clean^.finish().value().copy()

    # Iterator lookahead must inspect previous point before advancing to the next segment.
    var it = degen.segments()
    _expect_seg(it, SEG_MOVE, 10.0, 10.0)
    assert_true(it.has_valid_tangent())
    _expect_seg(it, SEG_LINE, 10.0, 10.0)
    assert_true(it.has_valid_tangent())
    _expect_seg(it, SEG_LINE, 50.0, 10.0)
    assert_false(it.has_valid_tangent())

    for cap in [CAP_ROUND, CAP_SQUARE]:
        var s = Stroke(8.0)
        s.cap = cap
        var stroked_degen = stroke(degen, s, 1.0).value().copy()
        var stroked_clean = stroke(clean, s, 1.0).value().copy()
        assert_true(_path_eq(stroked_degen, stroked_clean))

    # Leading point-reduced quadratic, cubic, and conic curves before a real segment must also
    # skip via tangent lookahead instead of locking in a bogus horizontal cap normal.
    var pb_quad_degen = PathBuilder()
    pb_quad_degen.move_to(10.0, 10.0)
    pb_quad_degen.quad_to(10.0, 10.0, 10.0, 10.0)
    pb_quad_degen.line_to(50.0, 10.0)
    var quad_degen = pb_quad_degen^.finish().value().copy()

    var pb_cubic_degen = PathBuilder()
    pb_cubic_degen.move_to(10.0, 10.0)
    pb_cubic_degen.cubic_to(10.0, 10.0, 10.0, 10.0, 10.0, 10.0)
    pb_cubic_degen.line_to(50.0, 10.0)
    var cubic_degen = pb_cubic_degen^.finish().value().copy()

    var pb_conic_degen = PathBuilder()
    pb_conic_degen.set_keep_conics(True)
    pb_conic_degen.move_to(10.0, 10.0)
    pb_conic_degen.conic_to(10.0, 10.0, 10.0, 10.0, SCALAR_ROOT_2_OVER_2)
    pb_conic_degen.line_to(50.0, 10.0)
    var conic_degen = pb_conic_degen^.finish().value().copy()

    for cap in [CAP_ROUND, CAP_SQUARE]:
        var s = Stroke(8.0)
        s.cap = cap
        var stroked_clean = stroke(clean, s, 1.0).value().copy()
        assert_true(_path_eq(stroke(quad_degen, s, 1.0).value().copy(), stroked_clean))
        assert_true(_path_eq(stroke(cubic_degen, s, 1.0).value().copy(), stroked_clean))
        assert_true(_path_eq(stroke(conic_degen, s, 1.0).value().copy(), stroked_clean))

    # Standalone zero-length segment still emits a non-Butt cap dot when no valid tangent follows.
    var pb_dot = PathBuilder()
    pb_dot.move_to(10.0, 10.0)
    pb_dot.line_to(10.0, 10.0)
    var dot = pb_dot^.finish().value().copy()
    var round_stroke = Stroke(8.0)
    round_stroke.cap = CAP_ROUND
    assert_true(Bool(stroke(dot, round_stroke, 1.0)))


def test_mixed_quad_line_and_multi_subpath_square_caps_track_first_segment_kind() raises:
    var square_stroke = Stroke(10.0)
    square_stroke.cap = CAP_SQUARE
    square_stroke.join = JOIN_MITER
    square_stroke.miter_limit = 4.0

    # Open contour starting with a quad and ending with a line: the start cap must treat the
    # first segment as a curve (not mutate the reversed quad endpoint via set_last_point).
    var pb_quad = PathBuilder()
    pb_quad.move_to(0.0, 0.0)
    pb_quad.quad_to(20.0, 30.0, 40.0, 0.0)
    var quad_only = pb_quad^.finish().value().copy()

    var pb_mixed = PathBuilder()
    pb_mixed.move_to(0.0, 0.0)
    pb_mixed.quad_to(20.0, 30.0, 40.0, 0.0)
    pb_mixed.line_to(80.0, 0.0)
    var quad_then_line = pb_mixed^.finish().value().copy()

    var stroked_quad = stroke(quad_only, square_stroke, 1.0).value().copy()
    var stroked_mixed = stroke(quad_then_line, square_stroke, 1.0).value().copy()

    var end_mixed = _last_quad_end(stroked_mixed)
    var end_quad = _last_quad_end(stroked_quad)
    assert_equal(end_mixed.x, end_quad.x)
    assert_equal(end_mixed.y, end_quad.y)

    # Closed mixed quad+line contours in both orders must produce two finite closed rings.
    for reversed_order in [False, True]:
        var pb = PathBuilder()
        pb.move_to(0.0, 0.0)
        if reversed_order:
            pb.line_to(40.0, 0.0)
            pb.quad_to(20.0, 30.0, 0.0, 0.0)
        else:
            pb.quad_to(20.0, 30.0, 40.0, 0.0)
            pb.line_to(0.0, 0.0)
        pb.close()
        var closed = pb^.finish().value().copy()
        var stroked = stroke(closed, square_stroke, 1.0).value().copy()
        assert_equal(_count_kind(_segs(stroked), SEG_CLOSE), 2)

    # Multi-subpath Cap::Square: move_to finishing the first subpath must use its real
    # prev_is_line / first_is_line flags rather than hardcoding false.
    var thin_square = Stroke(4.0)
    thin_square.cap = CAP_SQUARE

    var pb_single = PathBuilder()
    pb_single.move_to(0.0, 0.0)
    pb_single.line_to(20.0, 0.0)
    var single = pb_single^.finish().value().copy()

    var pb_multi = PathBuilder()
    pb_multi.move_to(0.0, 0.0)
    pb_multi.line_to(20.0, 0.0)
    pb_multi.move_to(0.0, 20.0)
    pb_multi.line_to(20.0, 20.0)
    var multi = pb_multi^.finish().value().copy()

    var single_segs = _segs(stroke(single, thin_square, 1.0).value().copy())
    var multi_segs = _segs(stroke(multi, thin_square, 1.0).value().copy())

    var contours = List[List[Segment]]()
    var cur = List[Segment]()
    for i in range(len(multi_segs)):
        var is_close = multi_segs[i].kind == SEG_CLOSE
        cur.append(multi_segs[i])
        if is_close:
            contours.append(cur.copy())
            cur = List[Segment]()
    assert_equal(len(contours), 2)
    assert_true(_segs_eq(contours[0], single_segs))

    var shifted_single = List[Segment]()
    for i in range(len(single_segs)):
        var s = single_segs[i]
        if s.kind == SEG_MOVE or s.kind == SEG_LINE:
            s.p0 = Point(s.p0.x, s.p0.y + 20.0)
            s.p1 = Point(s.p1.x, s.p1.y + 20.0)
            s.p2 = Point(s.p2.x, s.p2.y + 20.0)
        shifted_single.append(s)
    assert_true(_segs_eq(contours[1], shifted_single))


def test_segments_iter_auto_close_terminates_on_non_finite_coords() raises:
    var raw_verbs = List[List[Int]]()
    var raw_points = List[List[Point]]()
    raw_verbs.append(_vs(VERB_MOVE, VERB_CLOSE))
    raw_points.append(_ps(Point(nan[DType.float32](), 0.0)))
    raw_verbs.append(_vs(VERB_MOVE, VERB_LINE, VERB_CLOSE))
    raw_points.append(_ps(Point(0.0, 0.0), Point(nan[DType.float32](), 1.0)))
    raw_verbs.append(_vs(VERB_MOVE, VERB_LINE, VERB_CLOSE))
    raw_points.append(_ps(Point(nan[DType.float32](), 0.0), Point(1.0, 2.0)))
    raw_verbs.append(_vs(VERB_MOVE, VERB_LINE, VERB_CLOSE))
    raw_points.append(_ps(Point(inf[DType.float32](), 0.0), Point(-inf[DType.float32](), 0.0)))

    for k in range(len(raw_verbs)):
        # Bypasses PathBuilder::finish validation, as the Rust from_raw_for_test helper does.
        var raw = PathBuf(raw_verbs[k].copy(), raw_points[k].copy(), List[Float32](), Rect.zero())
        var it = raw.segments()
        it.set_auto_close(True)
        var segs = List[Segment]()
        while len(segs) < 16:
            var s = it.next()
            if not s:
                break
            segs.append(s.value())
        assert_equal(len(segs), len(raw.verbs))
        assert_equal(segs[len(segs) - 1].kind, SEG_CLOSE)

        # Stroker also rejects paths containing non-finite points without looping.
        assert_false(Bool(stroke(raw, Stroke(1.0), 1.0)))


def test_stroker_guards_res_scale_width_and_miter_limit() raises:
    var pb = PathBuilder()
    pb.move_to(0.0, 0.0)
    pb.cubic_to(10.0, 20.0, 20.0, -20.0, 30.0, 0.0)
    var curve = pb^.finish().value().copy()
    var style = Stroke(2.0)
    var st = PathStroker()
    var out = PathBuf()

    var bad_scales = List[Float32]()
    bad_scales.append(0.0)
    bad_scales.append(-0.0)
    bad_scales.append(-1.0)
    bad_scales.append(nan[DType.float32]())
    bad_scales.append(inf[DType.float32]())
    bad_scales.append(-inf[DType.float32]())
    for i in range(len(bad_scales)):
        assert_false(stroke_into(st, curve, style, bad_scales[i], out))
        assert_equal(len(out.verbs), 0)

    var bad_widths = List[Float32]()
    bad_widths.append(0.0)
    bad_widths.append(-2.0)
    bad_widths.append(nan[DType.float32]())
    bad_widths.append(inf[DType.float32]())
    bad_widths.append(-inf[DType.float32]())
    bad_widths.append(_f(1))
    bad_widths.append(_f(bitcast[DType.uint32](MAX_STROKE_WIDTH) + 1))
    bad_widths.append(1e30)
    bad_widths.append(F32_MAX_TEST)
    for i in range(len(bad_widths)):
        var s = Stroke(bad_widths[i])
        assert_false(stroke_into(st, curve, s, 1.0, out))
        assert_equal(len(out.verbs), 0)

    var lpb = PathBuilder()
    lpb.move_to(0.0, 0.0)
    lpb.line_to(10.0, 0.0)
    var line = lpb^.finish().value().copy()
    assert_true(stroke_into(st, line, Stroke(MAX_STROKE_WIDTH), 1.0, out))
    for i in range(len(out.points)):
        assert_true(out.points[i].x - out.points[i].x == 0.0 and out.points[i].y - out.points[i].y == 0.0)
    assert_false(stroke_into(st, line, Stroke(1e30), 1.0, out))
    assert_equal(len(out.verbs), 0)

    # Extreme finite res_scale clamps to 1e-4..=1e4 without flatness explosion or panic.
    var clamped_hi = stroke(curve, style, 1e4).value().copy()
    assert_true(_path_eq(stroke(curve, style, 1e30).value().copy(), clamped_hi))
    var clamped_lo = stroke(curve, style, 1e-4).value().copy()
    assert_true(_path_eq(stroke(curve, style, 1e-30).value().copy(), clamped_lo))

    # Non-finite or <= 1.0 miter_limit falls back to bevel join cleanly.
    var vpb = PathBuilder()
    vpb.move_to(0.0, 0.0)
    vpb.line_to(20.0, 1.0)
    vpb.line_to(0.0, 2.0)
    var vee = vpb^.finish().value().copy()
    var bevel = Stroke(4.0)
    bevel.join = JOIN_BEVEL
    var expected = stroke(vee, bevel, 1.0).value().copy()
    var bad_limits = List[Float32]()
    bad_limits.append(nan[DType.float32]())
    bad_limits.append(-1.0)
    bad_limits.append(0.0)
    bad_limits.append(0.5)
    bad_limits.append(1.0)
    bad_limits.append(inf[DType.float32]())
    bad_limits.append(-inf[DType.float32]())
    for i in range(len(bad_limits)):
        var s = Stroke(4.0)
        s.join = JOIN_MITER
        s.miter_limit = bad_limits[i]
        assert_true(_path_eq(stroke(vee, s, 1.0).value().copy(), expected))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
