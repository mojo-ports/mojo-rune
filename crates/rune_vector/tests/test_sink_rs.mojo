# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of sink.rs `single_contour_solid_fills_stay_compound_for_svg_boundaries` (1 test).

Adapted: the upstream `Vec::capacity() == 1` checks are dropped (List capacity is not part of the
output contract; the contour count `len == 1` is kept). The upstream `flat_area` `retained_bytes`
unchanged check is kept.
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.shape import OP_FILL_COMPOUND, OP_FILL_COMPOUND_GRADIENT, OP_FILL_GRADIENT, Shape
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient
from rune_shape.stroke_core import FillRule
from rune_vector.sink.mod import ResolvedPaint
from rune_vector.sink.shape_sink import ShapeSink
from rune_vector.transform import Affine2


def _rect(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> Path:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(SIMD[DType.float32, 2](x0, y0))
    pts.append(SIMD[DType.float32, 2](x1, y0))
    pts.append(SIMD[DType.float32, 2](x1, y1))
    pts.append(SIMD[DType.float32, 2](x0, y1))
    return Path.new().polygon(pts^)


def _rect_pts(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[SIMD[DType.float32, 2]]:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(SIMD[DType.float32, 2](x0, y0))
    pts.append(SIMD[DType.float32, 2](x1, y0))
    pts.append(SIMD[DType.float32, 2](x1, y1))
    pts.append(SIMD[DType.float32, 2](x0, y1))
    return pts^


def test_single_contour_solid_fills_stay_compound_for_svg_boundaries() raises:
    var ccw = _rect(0.0, 0.0, 20.0, 20.0)
    var cw_pts = List[SIMD[DType.float32, 2]]()
    cw_pts.append(SIMD[DType.float32, 2](0.0, 0.0))
    cw_pts.append(SIMD[DType.float32, 2](0.0, 20.0))
    cw_pts.append(SIMD[DType.float32, 2](20.0, 20.0))
    cw_pts.append(SIMD[DType.float32, 2](20.0, 0.0))
    var cw = Path.new().polygon(cw_pts^)
    var clip = _rect(0.0, 0.0, 10.0, 20.0)
    var ring = Path.new().polygon(_rect_pts(0.0, 0.0, 20.0, 20.0)).polygon(_rect_pts(4.0, 4.0, 16.0, 16.0))

    var translucent = Color()
    translucent.r = 1.0
    translucent.g = 0.0
    translucent.b = 0.0
    translucent.a = 0.5
    var grad = Gradient.vertical(Color.WHITE(), Color.BLACK())
    var solid_area = Area.new(ccw.copy(), FillRule.NonZero)
    var flat_area = Area.new(ring.copy(), FillRule.EvenOdd)
    var retained_before = flat_area.retained_bytes()

    var ident = Affine2.IDENTITY()
    var sink = ShapeSink(Shape(), True)
    sink.fill_path(ccw, FillRule.NonZero, True, ResolvedPaint.solid(translucent), ident, 1.0)
    sink.fill_path(cw, FillRule.NonZero, True, ResolvedPaint.solid(translucent), ident, 1.0)
    sink.push_clip(clip, FillRule.NonZero, ident)
    sink.fill_area(solid_area.copy(), True, ResolvedPaint.solid(translucent), ident, 1.0)
    sink.fill_area(solid_area.copy(), True, ResolvedPaint(True, Color(), grad.copy()), ident, 1.0)
    sink.fill_path(ccw.copy(), FillRule.EvenOdd, True, ResolvedPaint(True, Color(), grad.copy()), ident, 1.0)
    sink.fill_area(flat_area.copy(), True, ResolvedPaint.solid(translucent), ident, 1.0)
    sink.pop_clip()

    assert_equal(flat_area.retained_bytes(), retained_before)
    var shape = sink.shape()
    assert_equal(len(shape.ops), 6)
    for i in range(3):
        ref op = shape.ops[i]
        assert_equal(op.kind, OP_FILL_COMPOUND)
        assert_true(op.rule == FillRule.NonZero)
        assert_equal(len(op.contours), 1)
    assert_equal(shape.ops[3].kind, OP_FILL_GRADIENT)
    assert_equal(len(shape.ops[3].points), 4)
    assert_equal(shape.ops[4].kind, OP_FILL_COMPOUND_GRADIENT)
    assert_true(shape.ops[4].rule == FillRule.EvenOdd)
    assert_equal(len(shape.ops[4].contours), 1)
    assert_equal(shape.ops[5].kind, OP_FILL_COMPOUND)
    assert_true(shape.ops[5].rule == FillRule.EvenOdd)
    assert_equal(len(shape.ops[5].contours), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
