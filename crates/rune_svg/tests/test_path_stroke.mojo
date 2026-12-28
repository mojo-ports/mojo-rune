# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/tests.rs (step 69.7).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported (1 of the 12 upstream tests):
#   cubic_eval_curvature_and_single_round_set_point_length
#   (it only uses the geom, bezier and path_data code already ported, plus set_point_length and
#   compute_resolution_scale, and checks the NaN and overflow rejections of PathBuilder and Rect)
#
# Not ported yet, reason: they call PathStroker (stroke, stroke_into), Stroke, the dash code
# (emit_dashed, measure_contours, DashScratch), AutoConicToQuads or Segments auto-close, and those
# are not in Mojo yet (path_stroke/stroker/ and path_stroke/dash.mojo are still missing):
#   auto_close_triangle_stroke_matches_skia
#   skia_stroke_edge_cases
#   conic_pow2_zero_and_direct_conic_stroking
#   sub_ulp_gap_does_not_truncate_dash_pattern
#   leading_degenerate_line_to_matches_clean_segment_for_non_butt_caps
#   cubic_cusp_and_folded_linear_cubic_keep_distinct_root_after_leading_duplicates
#   mixed_quad_line_and_multi_subpath_square_caps_track_first_segment_kind
#   segments_iter_auto_close_terminates_on_non_finite_coords
#   stroker_guards_res_scale_width_and_miter_limit
#   dash_rejects_negative_non_finite_zero_sum_and_bounds_offsets_and_repeats
#   push_path_builder_updates_contour_state_and_ignores_empty
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_svg.geom import Point, Transform
from rune_svg.path_data import PathBuilder, rect_from_points
from rune_svg.path_geom import set_point_length
from rune_svg.path_stroke.bezier import (
    eval_cubic_pos_at,
    eval_cubic_tangent_at,
    find_cubic_max_curvature,
)
from rune_svg.path_stroke.geom import NormalizedF32, compute_resolution_scale

comptime F32_MAX_TEST: Float32 = 3.4028234663852886e38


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
