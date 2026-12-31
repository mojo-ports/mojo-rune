# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/tests.rs (step 69.7).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (3 of the 12 upstream tests):
#   cubic_eval_curvature_and_single_round_set_point_length
#   (it only uses the geom, bezier and path_data code already ported, plus set_point_length and
#   compute_resolution_scale, and checks the NaN and overflow rejections of PathBuilder and Rect)
#   dash_rejects_negative_non_finite_zero_sum_and_bounds_offsets_and_repeats
#   (dash.mojo: measure_contours, emit_dashed, DashScratch; no stroker)
#   push_path_builder_updates_contour_state_and_ignores_empty
#   (path_data.mojo PathBuilder.push_path_builder only)
#
# Not ported yet, reason: they call PathStroker (stroke, stroke_into) or Stroke, or Segments
# auto-close with the stroker, and path_stroke/stroker/ (stroker.rs, with its curves and reduce
# child modules, steps 69.7 and 69.15) is still missing in Mojo:
#   skia_stroke_edge_cases
#   conic_pow2_zero_and_direct_conic_stroking
#   sub_ulp_gap_does_not_truncate_dash_pattern
#   leading_degenerate_line_to_matches_clean_segment_for_non_butt_caps
#   cubic_cusp_and_folded_linear_cubic_keep_distinct_root_after_leading_duplicates
#   mixed_quad_line_and_multi_subpath_square_caps_track_first_segment_kind
#   segments_iter_auto_close_terminates_on_non_finite_coords
#   stroker_guards_res_scale_width_and_miter_limit
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.geom import Point, Transform
from rune_svg.path_data import (
    PathBuf,
    PathBuilder,
    Segment,
    SegmentsIter,
    SEG_CLOSE,
    SEG_LINE,
    SEG_MOVE,
    VERB_LINE,
    VERB_MOVE,
    rect_from_points,
)
from rune_svg.path_geom import set_point_length
from rune_svg.path_stroke.bezier import (
    eval_cubic_pos_at,
    eval_cubic_tangent_at,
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
from rune_svg.path_stroke.stroker.mod import Stroke, stroke

comptime F32_MAX_TEST: Float32 = 3.4028234663852886e38
comptime USIZE_MAX_TEST: Int = 9223372036854775807


def assert_point(p: Point, x: Float32, y: Float32) raises:
    assert_equal(p.x, x)
    assert_equal(p.y, y)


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
    assert_equal(ts[0].v, 0.0)
    assert_equal(ts[1].v, 0.5)
    assert_equal(ts[2].v, 1.0)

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


def _ivs(a: Float32, b: Float32) -> List[Float32]:
    var out = List[Float32]()
    out.append(a)
    out.append(b)
    return out^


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
