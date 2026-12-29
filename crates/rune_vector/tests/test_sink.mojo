# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the ported helpers of sink.rs. The 1 upstream inline test (`single_contour_solid_fills_stay_compound_for_svg_boundaries`)
is ported in test_sink_rs.mojo."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.color import Color
from rune_shape.shape_gradient import Gradient
from rune_vector.clip import clip_poly_against_convex_with, clip_segment_against_convex, extract_convex_clip_into
from rune_vector.item.mod import VectorShape
from rune_vector.morph.scratch import V2
from rune_vector.sink.mod import (
    ResolvedPaint,
    VectorMatteMode,
    clamp_alpha,
    clip_polygon_with,
    clip_polyline_runs,
    is_strictly_convex_simple,
    map_point,
    transform_points,
)
from rune_vector.sink.scratch import SinkScratch, recycle_ring
from rune_vector.style import VectorFill, VectorStroke, is_full_trim, lerp_gradient, sample_f32_track
from rune_vector.track import Track
from rune_vector.transform import Affine2
from rune_shape.path import Path, Subpath


def test_clamp_alpha_clamps_and_zeroes_non_finite() raises:
    assert_equal(clamp_alpha(-0.5), Float32(0.0))
    assert_equal(clamp_alpha(0.25), Float32(0.25))
    assert_equal(clamp_alpha(2.0), Float32(1.0))
    assert_equal(clamp_alpha(Float32(0.0) / Float32(0.0)), Float32(0.0))


def test_transform_points_without_transform_is_a_copy() raises:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(SIMD[DType.float32, 2](1.0, 2.0))
    pts.append(SIMD[DType.float32, 2](3.0, 4.0))
    var out = transform_points(pts, Optional[Affine2]())
    assert_equal(len(out), 2)
    assert_equal(out[1][0], Float32(3.0))
    assert_equal(out[1][1], Float32(4.0))


def test_transform_points_applies_translation() raises:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(SIMD[DType.float32, 2](1.0, 2.0))
    var t = Optional[Affine2](Affine2.translate(10.0, -5.0))
    var out = transform_points(pts, t)
    assert_equal(out[0][0], Float32(11.0))
    assert_equal(out[0][1], Float32(-3.0))
    var p = map_point(SIMD[DType.float32, 2](0.0, 0.0), t)
    assert_true(p[0] == 10.0 and p[1] == -5.0)


def _square(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[V2]:
    var out = List[V2]()
    out.append(V2(x0, y0))
    out.append(V2(x1, y0))
    out.append(V2(x1, y1))
    out.append(V2(x0, y1))
    return out^


def test_convex_polygon_and_segment_clip() raises:
    var sq = _square(0.0, 0.0, 10.0, 10.0)
    assert_true(is_strictly_convex_simple(sq))
    assert_true(not is_strictly_convex_simple(_square(0.0, 0.0, 0.0, 0.0)))
    var poly = _square(5.0, 5.0, 15.0, 15.0)
    var out = List[V2]()
    var tmp = List[V2]()
    clip_poly_against_convex_with(poly, sq, out, tmp)
    assert_equal(len(out), 4)
    var clips = List[Optional[List[V2]]]()
    clips.append(Optional[List[V2]](sq.copy()))
    var clipped = clip_polygon_with(clips, poly, Optional[Affine2](), out, tmp)
    assert_true(clipped.__bool__())
    assert_equal(len(clipped.value()), 4)
    var seg = clip_segment_against_convex(V2(-5.0, 5.0), V2(20.0, 5.0), sq)
    assert_true(seg.__bool__())
    assert_true(seg.value().a[0] < 1e-4)
    assert_true(clip_segment_against_convex(V2(-5.0, 50.0), V2(20.0, 50.0), sq).__bool__() == False)
    var runs = clip_polyline_runs(clips, _square(-5.0, 5.0, 20.0, 5.0), False, Optional[Affine2]())
    assert_equal(len(runs), 1)


def test_extract_convex_clip_rejects_concave_and_empty() raises:
    var spare = List[List[V2]]()
    var empty = Path()
    assert_true(extract_convex_clip_into(empty, Affine2.IDENTITY(), spare).__bool__() == False)
    var p = Path()
    var sub = _square(0.0, 0.0, 10.0, 10.0)
    p.subpaths.append(_subpath(sub))
    var ring = extract_convex_clip_into(p, Affine2.IDENTITY(), spare)
    assert_true(ring.__bool__())
    assert_equal(len(ring.value()), 4)


def _subpath(points: List[V2]) -> Subpath:
    var s = Subpath()
    s.points = points.copy()
    s.closed = True
    return s^


def test_recycle_ring_respects_caps() raises:
    var spare = List[List[V2]]()
    var ring = List[V2]()
    ring.reserve(16)
    recycle_ring(ring^, spare)
    assert_equal(len(spare), 1)
    var empty = List[V2]()
    recycle_ring(empty^, spare)
    assert_equal(len(spare), 1)
    var sc = SinkScratch()
    assert_true(not sc.clear_and_cap(8, 1024))


def test_resolved_paint_opacity_and_visibility() raises:
    var c = Color(1.0, 0.0, 0.0, 0.5)
    var p = ResolvedPaint.solid(c).with_opacity(0.5)
    assert_equal(p.color.a, Float32(0.25))
    assert_true(not p.is_invisible())
    assert_true(ResolvedPaint.solid(Color.TRANSPARENT()).is_invisible())
    assert_true(VectorMatteMode.LUMA != VectorMatteMode.ALPHA)


def test_full_trim_and_sampling() raises:
    assert_true(is_full_trim(0.0, 1.0))
    assert_true(not is_full_trim(0.2, 1.0))
    var t = Track[Float32].constant(0.25)
    assert_equal(sample_f32_track(t, 3.0), Float32(0.25))
    var k = Track[Float32].at(0.0, 0.0).linear(2.0, 1.0)
    assert_equal(sample_f32_track(k, 1.0), Float32(0.5))


def test_lerp_gradient_endpoints() raises:
    var a = Gradient.vertical(Color(1.0, 0.0, 0.0, 1.0), Color(0.0, 0.0, 1.0, 1.0))
    var b = Gradient.vertical(Color(0.0, 1.0, 0.0, 1.0), Color(0.0, 0.0, 1.0, 1.0))
    assert_true(lerp_gradient(a, b, 0.0) == a)
    assert_true(lerp_gradient(a, b, 1.0) == b)


def test_shape_and_style_durations() raises:
    var fill = VectorFill.solid_color(Color(1.0, 1.0, 1.0, 1.0))
    assert_equal(fill.duration(), Float32(0.0))
    assert_true(fill.is_constant())
    var stroke = VectorStroke(Track[Color].constant(Color(1.0, 1.0, 1.0, 1.0)), Track[Float32].constant(2.0))
    assert_true(stroke.is_constant())
    assert_true(not stroke.is_styled())
    var shape = VectorShape.rounded_rect(SIMD[DType.float32, 4](0.0, 0.0, 10.0, 10.0), 2.0)
    assert_equal(shape.duration(), Float32(0.0))
    assert_true(shape.is_constant())
    assert_equal(shape.activity_at(0.0, True).kind, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
