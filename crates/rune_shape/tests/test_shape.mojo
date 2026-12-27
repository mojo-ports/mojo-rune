# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/shape_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the Shape-based cases in shape_tests.rs (the triangulate-only cases are in
test_shape_triangles.mojo). Covered: drawn, trimmed, closed-stroke fade, empty and degenerate
ops, the Shape part of the compound edge case, rect and triangles ops, crisp builders,
with_capacity and clear, retained bytes and transforms, and the gradient side arena with LiveShape.

Not ported: the `size_of::<Op>() == 48` assertion (Mojo `Op` is one inline struct, not a 48-byte
enum with boxed payloads), and the pointer-identity checks (`as_ptr`). Capacity checks are kept.
`Option<f32>` results are checked against -1.0 for None.

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port crates/rune_shape/tests/test_shape.mojo
"""
from std.math import nan, inf, isnan
from std.sys import size_of
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.color import Color
from rune_shape.stroke_core import F2, FillRule, LineCap, LineJoin, StrokeStyle
from rune_shape.shape_gradient import F4
from rune_shape.path import Path
from rune_shape.shape import (
    Shape, Op, OP_STROKE, OP_STROKE_STYLED, OP_FILL, OP_FILL_COMPOUND, OP_FILL_AREA, OP_RECT,
    OP_RECT_CORNERS, OP_TRIS, OP_FILL_GRADIENT, OP_RECT_GRADIENT, OP_SEGMENT,
)
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient
from rune_shape.live import LiveShape
from rune_shape.svg_path import path_from_svg

comptime FRAC_PI_2_F32: Float32 = 1.5707964


def p2(x: Float32, y: Float32) -> F2:
    return F2(x, y)


def assert_pts(a: List[F2], b: List[F2]) raises:
    assert_equal(len(a), len(b))
    for i in range(len(a)):
        assert_equal(a[i][0], b[i][0])
        assert_equal(a[i][1], b[i][1])


def strokes(s: Shape) -> List[List[F2]]:
    var out = List[List[F2]]()
    for i in range(len(s.ops)):
        if s.ops[i].kind == OP_STROKE:
            out.append(s.ops[i].points.copy())
    return out^


def first_fill_alpha(s: Shape) -> Float32:
    """Alpha of the first Fill op, or -1.0 when there is none (upstream None)."""
    for i in range(len(s.ops)):
        if s.ops[i].kind == OP_FILL:
            return s.ops[i].color.a
    return -1.0


def square(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[F2]:
    var out = List[F2]()
    out.append(p2(x0, y0))
    out.append(p2(x1, y0))
    out.append(p2(x1, y1))
    out.append(p2(x0, y1))
    return out^


def connector() -> Shape:
    """Two strokes (an L of 100 points, then 20) and a head fill."""
    var pts1 = List[F2]()
    pts1.append(p2(0.0, 0.0))
    pts1.append(p2(0.0, 60.0))
    pts1.append(p2(40.0, 60.0))
    var pts2 = List[F2]()
    pts2.append(p2(40.0, 70.0))
    pts2.append(p2(40.0, 90.0))
    var head = List[F2]()
    head.append(p2(36.0, 90.0))
    head.append(p2(44.0, 90.0))
    head.append(p2(40.0, 96.0))
    return Shape().stroke(pts1^, 1.0, Color.WHITE()).stroke(pts2^, 1.0, Color.WHITE()).fill(head^, Color.WHITE())


def test_a_drawn_shape_traces_its_strokes_in_order_and_lands_its_head_last() raises:
    var s = connector()
    assert_equal(len(strokes(s.drawn(0.0))), 0)
    assert_equal(first_fill_alpha(s.drawn(0.0)), -1.0)
    # 60 of 120 points: down the first leg, not yet round the corner.
    var half = strokes(s.drawn(0.5))
    assert_equal(len(half), 1)
    var first_leg = List[F2]()
    first_leg.append(p2(0.0, 0.0))
    first_leg.append(p2(0.0, 60.0))
    assert_pts(half[0], first_leg)
    # 80 points: round the corner, halfway along the second leg.
    var corner = strokes(s.drawn(Float32(80.0) / Float32(120.0)))
    assert_equal(len(corner), 1)
    var round_corner = List[F2]()
    round_corner.append(p2(0.0, 0.0))
    round_corner.append(p2(0.0, 60.0))
    round_corner.append(p2(20.0, 60.0))
    assert_pts(corner[0], round_corner)
    # The head fades in over the last 8 points of line.
    assert_equal(first_fill_alpha(s.drawn(Float32(108.0) / Float32(120.0))), -1.0)
    var a = first_fill_alpha(s.drawn(Float32(116.0) / Float32(120.0)))
    assert_true(abs(a - 0.5) < 1e-4)
    assert_true(s.drawn(1.0) == s)
    assert_true(s.drawn(nan[DType.float32]()) == s)


def test_a_closed_stroke_draws_on_round_to_its_start_and_fills_alone_fade() raises:
    var s = Shape().stroke_with(square(0.0, 0.0, 10.0, 10.0), True, 1.0, LineCap.Round, Color.WHITE())
    var got = strokes(s.drawn(0.875))
    assert_equal(len(got), 1)
    var want = square(0.0, 0.0, 10.0, 10.0)
    want.append(p2(0.0, 5.0))
    assert_pts(got[0], want)
    var tri = List[F2]()
    tri.append(p2(0.0, 0.0))
    tri.append(p2(4.0, 0.0))
    tri.append(p2(2.0, 4.0))
    var dot = Shape().fill(tri^, Color.WHITE())
    assert_equal(first_fill_alpha(dot.drawn(0.25)), 0.25)


def test_a_trimmed_shape_keeps_the_stretch_between_start_and_end() raises:
    var pts1 = List[F2]()
    pts1.append(p2(0.0, 0.0))
    pts1.append(p2(0.0, 60.0))
    pts1.append(p2(40.0, 60.0))
    var pts2 = List[F2]()
    pts2.append(p2(40.0, 70.0))
    pts2.append(p2(40.0, 90.0))
    var s = Shape().stroke(pts1.copy(), 1.0, Color.WHITE()).stroke(pts2.copy(), 1.0, Color.WHITE())
    # 30 to 105 of 120 points: round the corner, then 5 points down the second stroke.
    var got = strokes(s.trimmed(0.25, 0.875))
    assert_equal(len(got), 2)
    var w1 = List[F2]()
    w1.append(p2(0.0, 30.0))
    w1.append(p2(0.0, 60.0))
    w1.append(p2(40.0, 60.0))
    assert_pts(got[0], w1)
    var w2 = List[F2]()
    w2.append(p2(40.0, 70.0))
    w2.append(p2(40.0, 75.0))
    assert_pts(got[1], w2)
    # A cut on a vertex keeps no zero-length piece there.
    var got2 = strokes(s.trimmed(0.5, 0.875))
    assert_equal(len(got2), 2)
    var v1 = List[F2]()
    v1.append(p2(0.0, 60.0))
    v1.append(p2(40.0, 60.0))
    assert_pts(got2[0], v1)
    assert_pts(got2[1], w2)
    assert_equal(len(strokes(s.trimmed(0.6, 0.6))), 0)
    assert_equal(len(strokes(s.trimmed(0.7, 0.2))), 0)
    assert_true(s.trimmed(0.0, 1.0) == s)
    assert_true(s.trimmed(nan[DType.float32](), nan[DType.float32]()) == s)
    assert_true(s.trimmed(0.0, 0.5) == s.drawn(0.5))


def test_a_closed_stroke_trims_across_its_closing_edge() raises:
    var s = Shape().stroke_with(square(0.0, 0.0, 10.0, 10.0), True, 1.0, LineCap.Round, Color.WHITE())
    var got = strokes(s.trimmed(0.625, 1.0))
    assert_equal(len(got), 1)
    var want = List[F2]()
    want.append(p2(5.0, 10.0))
    want.append(p2(0.0, 10.0))
    want.append(p2(0.0, 0.0))
    assert_pts(got[0], want)


def test_empty_and_degenerate_ops_are_dropped() raises:
    var one = List[F2]()
    one.append(p2(0.0, 0.0))
    var two = List[F2]()
    two.append(p2(0.0, 0.0))
    two.append(p2(1.0, 1.0))
    var s = Shape().stroke(one^, 1.0, Color.WHITE()).fill(two^, Color.WHITE())
    assert_true(s.is_empty())


def test_compound_edges_shape_part() raises:
    """The Shape part of compound_edges_handle_empty_degenerate_non_finite_and_trimming."""
    var empty = Shape().fill_path_with(Path(), FillRule.EvenOdd, Color.WHITE())
    assert_true(empty.is_empty())

    var path = Path().move_to(p2(0.0, 0.0)).line_to(p2(40.0, 0.0)).line_to(p2(40.0, 40.0)).line_to(p2(0.0, 40.0)).close()
    path = path^.move_to(p2(10.0, 10.0)).line_to(p2(10.0, 30.0)).line_to(p2(30.0, 30.0)).line_to(p2(30.0, 10.0)).close()
    var s = Shape().fill_path(path, Color.WHITE())
    assert_false(s.overlaps())
    var half = s.drawn(0.5)
    assert_equal(half.ops[0].kind, OP_FILL_COMPOUND)
    assert_true(half.ops[0].rule == FillRule.NonZero)
    assert_true(abs(half.ops[0].color.a - 0.5) < 1e-4)


def rect4(x: Float32, y: Float32, w: Float32, h: Float32) -> F4:
    return F4(x, y, w, h)


def test_rect_ops_validate_bounds_sanitize_radii_overlap_and_trim() raises:
    var empty = (
        Shape().rect(rect4(0.0, 0.0, 0.0, 10.0), Color.WHITE())
        .rect(rect4(0.0, 0.0, 10.0, -1.0), Color.WHITE())
        .rect(rect4(nan[DType.float32](), 0.0, 10.0, 10.0), Color.WHITE())
        .rounded_rect(rect4(0.0, inf[DType.float32](), 10.0, 10.0), 2.0, Color.WHITE())
    )
    assert_true(empty.is_empty())

    var one = Shape().rounded_rect_corners(
        rect4(1.0, 2.0, 10.0, 20.0), F4(3.0, -1.0, nan[DType.float32](), 4.0), Color.WHITE()
    )
    assert_false(one.is_empty())
    assert_false(one.overlaps())
    assert_equal(len(one.ops), 1)
    assert_equal(one.ops[0].kind, OP_RECT_CORNERS)
    assert_true(one.ops[0].rect == rect4(1.0, 2.0, 10.0, 20.0))
    assert_true(one.ops[0].radii == F4(3.0, 0.0, 0.0, 4.0))
    assert_true(one.ops[0].color == Color.WHITE())

    # Uniform rect, rounded_rect, and uniform rounded_rect_corners stay inline as Rect.
    var uniform = (
        Shape().rect(rect4(1.0, 2.0, 10.0, 20.0), Color.WHITE())
        .rounded_rect(rect4(1.0, 2.0, 10.0, 20.0), 4.0, Color.WHITE())
        .rounded_rect_corners(rect4(1.0, 2.0, 10.0, 20.0), F4(4.0), Color.WHITE())
    )
    assert_equal(len(uniform.ops), 3)
    for i in range(3):
        assert_equal(uniform.ops[i].kind, OP_RECT)
    assert_equal(uniform.ops[0].radius, 0.0)
    assert_equal(uniform.ops[1].radius, 4.0)
    assert_equal(uniform.ops[2].radius, 4.0)

    var two = one.copy().rect(rect4(4.0, 5.0, 6.0, 7.0), Color.BLACK())
    assert_true(two.overlaps())

    var half = one.drawn(0.5)
    assert_equal(len(half.ops), 1)
    assert_equal(half.ops[0].kind, OP_RECT_CORNERS)
    assert_true(half.ops[0].radii == F4(3.0, 0.0, 0.0, 4.0))
    assert_equal(half.ops[0].color.a, 0.5)
    assert_equal(half.ops[0].color.r, Color.WHITE().r)
    assert_true(one.drawn(0.0).is_empty())


def test_triangles_op_handles_empty_short_truncation_overlap_and_trim() raises:
    var no_colors = List[Color]()
    var empty = (
        Shape().triangles(List[F2](), [Color.WHITE()])
        .triangles([p2(0.0, 0.0), p2(10.0, 0.0)], [Color.WHITE()])
        .triangles([p2(0.0, 0.0), p2(10.0, 0.0), p2(0.0, 10.0)], no_colors^)
    )
    assert_true(empty.is_empty())

    # Trailing incomplete vertices and excess colours beyond the triangle count are trimmed.
    var one = Shape().triangles(
        [p2(0.0, 0.0), p2(10.0, 0.0), p2(0.0, 10.0), p2(5.0, 5.0), p2(6.0, 6.0)],
        [Color.WHITE(), Color.BLACK()],
    )
    assert_false(one.is_empty())
    assert_false(one.overlaps())
    assert_equal(len(one.ops), 1)
    assert_equal(one.ops[0].kind, OP_TRIS)
    assert_pts(one.ops[0].points, [p2(0.0, 0.0), p2(10.0, 0.0), p2(0.0, 10.0)])
    assert_equal(len(one.ops[0].colors), 1)
    assert_true(one.ops[0].colors[0] == Color.WHITE())

    # Combining triangles with another op reports overlap.
    var with_stroke = one.copy().line(p2(0.0, 0.0), p2(10.0, 0.0), 1.0, LineCap.Butt, Color.BLACK())
    assert_true(with_stroke.overlaps())

    # A short colour list is kept and all colours fade proportionally under drawn().
    var two = Shape().triangles(
        [p2(0.0, 0.0), p2(10.0, 0.0), p2(10.0, 10.0), p2(0.0, 0.0), p2(10.0, 10.0), p2(0.0, 10.0)],
        [Color.WHITE()],
    )
    var faded = two.drawn(0.5)
    assert_equal(len(faded.ops), 1)
    assert_equal(faded.ops[0].kind, OP_TRIS)
    assert_pts(
        faded.ops[0].points,
        [p2(0.0, 0.0), p2(10.0, 0.0), p2(10.0, 10.0), p2(0.0, 0.0), p2(10.0, 10.0), p2(0.0, 10.0)],
    )
    assert_equal(len(faded.ops[0].colors), 1)
    assert_equal(faded.ops[0].colors[0].a, 0.5)
    assert_true(two.drawn(0.0).is_empty())


def test_crisp_fill_builders_clear_anti_alias_and_survive_trim_and_rotate() raises:
    var tri = List[F2]()
    tri.append(p2(0.0, 0.0))
    tri.append(p2(10.0, 0.0))
    tri.append(p2(10.0, 10.0))
    var ring_d = "M0 0 H20 V20 H0 Z M5 5 H15 V15 H5 Z"
    var ring_path = path_from_svg(ring_d)
    var area = Area.new(ring_path, FillRule.EvenOdd)

    # Empty and degenerate inputs still add nothing.
    var empty = (
        Shape().fill_crisp([p2(0.0, 0.0), p2(1.0, 1.0)], Color.BLACK())
        .fill_path_crisp(Path(), Color.BLACK())
        .fill_svg_crisp("", Color.BLACK())
        .fill_svg_crisp_with("M0 0 L5 5", FillRule.EvenOdd, Color.BLACK())
        .fill_area_crisp(Area.new(Path(), FillRule.NonZero), Color.BLACK())
    )
    assert_true(empty.is_empty())

    # SVG crisp builders match path crisp builders and differ from antialiased defaults.
    var svg_nz = Shape().fill_svg_crisp(ring_d, Color.BLACK())
    assert_true(svg_nz == Shape().fill_path_crisp(ring_path, Color.BLACK()))
    assert_false(svg_nz == Shape().fill_svg(ring_d, Color.BLACK()))
    assert_false(svg_nz.overlaps())

    var svg_eo = Shape().fill_svg_crisp_with(ring_d, FillRule.EvenOdd, Color.BLACK())
    assert_true(svg_eo == Shape().fill_path_crisp_with(ring_path, FillRule.EvenOdd, Color.BLACK()))
    assert_false(svg_eo == Shape().fill_svg_with(ring_d, FillRule.EvenOdd, Color.BLACK()))

    var combined = (
        Shape().fill_crisp(tri.copy(), Color.BLACK())
        .fill_path_crisp_with(ring_path, FillRule.EvenOdd, Color.BLACK())
        .fill_area_crisp(area.copy(), Color.BLACK())
    )
    check_all_crisp(combined, "original")
    check_all_crisp(combined.drawn(0.5), "drawn(0.5)")
    check_all_crisp(combined.trimmed(0.0, 0.5), "trimmed")
    check_all_crisp(combined.rotated(0.4, p2(10.0, 10.0)), "rotated")

    # Default builders keep anti_alias == true.
    var smooth = (
        Shape().fill(tri.copy(), Color.BLACK())
        .fill_svg(ring_d, Color.BLACK())
        .fill_area(area.copy(), Color.BLACK())
    )
    assert_true(smooth.ops[0].anti_alias)
    assert_true(smooth.ops[1].anti_alias)
    assert_true(smooth.ops[2].anti_alias)


def check_all_crisp(sh: Shape, label: String) raises:
    assert_equal(len(sh.ops), 3, label)
    assert_equal(sh.ops[0].kind, OP_FILL, label + ": Fill")
    assert_false(sh.ops[0].anti_alias, label + ": Fill aa")
    assert_equal(sh.ops[1].kind, OP_FILL_COMPOUND, label + ": FillCompound")
    assert_true(sh.ops[1].rule == FillRule.EvenOdd, label + ": rule")
    assert_false(sh.ops[1].anti_alias, label + ": FillCompound aa")
    assert_equal(sh.ops[2].kind, OP_FILL_AREA, label + ": FillArea")
    assert_false(sh.ops[2].anti_alias, label + ": FillArea aa")


def test_with_capacity_and_clear_preserve_op_buffer_capacity() raises:
    var sh = Shape.with_capacity(64)
    assert_true(sh.is_empty())
    assert_true(sh.ops.capacity() >= 64)
    sh = sh^.view_box(100.0, 50.0).rect(rect4(0.0, 0.0, 10.0, 20.0), Color.WHITE())
    assert_equal(len(sh.ops), 1)
    assert_true(sh.has_view_box)
    assert_equal(sh.view_box_size[0], 100.0)
    assert_equal(sh.view_box_size[1], 50.0)
    var cap = sh.ops.capacity()
    sh.clear()
    assert_true(sh.is_empty())
    assert_false(sh.has_view_box)
    assert_equal(sh.ops.capacity(), cap)


def test_packed_op_size_retained_bytes_and_transforms_cover_all_boxed_variants() raises:
    var op_size = size_of[Op]()
    var pt = size_of[F2]()

    # Uniform Rect owns nothing beyond the op buffer.
    var uniform = Shape().rounded_rect(rect4(0.0, 0.0, 20.0, 10.0), 3.0, Color.WHITE())
    assert_equal(uniform.retained_bytes(), uniform.ops.capacity() * op_size)

    # RectCorners is inline here (no separate box; see module notes).
    var corners = Shape().rounded_rect_corners(rect4(0.0, 0.0, 20.0, 10.0), F4(3.0, 1.0, 0.0, 2.0), Color.WHITE())
    assert_equal(corners.retained_bytes(), corners.ops.capacity() * op_size)

    # StrokeStyled and Tris account for their owned buffers.
    var style = StrokeStyle().with_join(LineJoin.Miter).with_dash_array([4.0, 2.0])
    var pts = List[F2]()
    pts.append(p2(0.0, 0.0))
    pts.append(p2(10.0, 0.0))
    pts.append(p2(10.0, 10.0))
    var styled = Shape().stroke_styled(pts.copy(), False, 2.0, style.copy(), Color.WHITE())
    assert_equal(styled.ops[0].kind, OP_STROKE_STYLED)
    assert_equal(
        styled.retained_bytes(),
        styled.ops.capacity() * op_size + styled.ops[0].points.capacity() * pt + styled.ops[0].style.heap_bytes(),
    )

    var tris = Shape().triangles([p2(0.0, 0.0), p2(10.0, 0.0), p2(0.0, 10.0)], [Color.WHITE()])
    assert_equal(tris.ops[0].kind, OP_TRIS)
    assert_equal(
        tris.retained_bytes(),
        tris.ops.capacity() * op_size + tris.ops[0].points.capacity() * pt
        + tris.ops[0].colors.capacity() * size_of[Color](),
    )

    # Gradient ops account for the side arena and the stop buffers.
    var grad2 = Gradient.vertical(Color.WHITE(), Color.BLACK())
    var grad_rect = Shape().rounded_rect_corners_gradient(rect4(0.0, 0.0, 20.0, 10.0), F4(2.0, 0.0, 2.0, 0.0), grad2.copy())
    assert_equal(
        grad_rect.retained_bytes(),
        grad_rect.ops.capacity() * op_size + grad_rect.gradients.capacity() * size_of[Gradient]()
        + grad_rect.gradients[0].heap_bytes(),
    )

    var grad3 = Gradient.linear(
        p2(0.0, 0.0), p2(20.0, 0.0), [0.0, 0.5, 1.0], [Color.WHITE(), Color.BLACK(), Color.WHITE()]
    )
    var grad_fill = Shape().fill_gradient([p2(0.0, 0.0), p2(20.0, 0.0), p2(20.0, 10.0)], grad3.copy())
    assert_equal(grad_fill.ops[0].kind, OP_FILL_GRADIENT)
    assert_equal(
        grad_fill.retained_bytes(),
        grad_fill.ops.capacity() * op_size + grad_fill.gradients.capacity() * size_of[Gradient]()
        + grad_fill.ops[0].points.capacity() * pt + grad_fill.gradient(grad_fill.ops[0].gradient).heap_bytes(),
    )

    # Rotation keeps every variant's geometry; rects become fills.
    var rot_uniform = uniform.rotated(FRAC_PI_2_F32, p2(10.0, 5.0))
    var rot_corners = corners.rotated(FRAC_PI_2_F32, p2(10.0, 5.0))
    assert_equal(len(rot_uniform.ops), 1)
    assert_equal(rot_uniform.ops[0].kind, OP_FILL)
    assert_true(rot_uniform.ops[0].anti_alias)
    assert_equal(len(rot_corners.ops), 1)
    assert_equal(rot_corners.ops[0].kind, OP_FILL)
    assert_true(rot_corners.ops[0].anti_alias)
    var rot_tris = tris.rotated(FRAC_PI_2_F32, p2(0.0, 0.0))
    assert_equal(len(rot_tris.ops), 1)
    assert_equal(rot_tris.ops[0].kind, OP_TRIS)
    var rot_grad = grad_rect.rotated(FRAC_PI_2_F32, p2(10.0, 5.0))
    assert_equal(len(rot_grad.ops), 1)
    assert_equal(rot_grad.ops[0].kind, OP_FILL_GRADIENT)

    # Trimming fades a rect's colour and keeps its radius.
    var faded_rect = uniform.drawn(0.5)
    assert_equal(len(faded_rect.ops), 1)
    assert_equal(faded_rect.ops[0].kind, OP_RECT)
    assert_equal(faded_rect.ops[0].radius, 3.0)
    assert_true(abs(faded_rect.ops[0].color.a - 0.5) < 1e-5)
    var faded_grad = grad_rect.drawn(0.25)
    assert_equal(len(faded_grad.ops), 1)
    assert_equal(faded_grad.ops[0].kind, OP_RECT_GRADIENT)
    var g = faded_grad.gradient(faded_grad.ops[0].gradient)
    assert_true(abs(g.colors[0].a - 0.25) < 1e-5)
    assert_true(abs(g.colors[1].a - 0.25) < 1e-5)


def make_bar_grad(i: Int) -> Gradient:
    var top = Color(1.0, 1.0, 1.0, Float32(i + 1) * 0.1)
    return Gradient.vertical(top, Color.BLACK())


def fill_bars(var s: Shape, count: Int) -> Shape:
    for i in range(count):
        s = s^.rect_gradient(rect4(Float32(i) * 4.0, 0.0, 3.0, 12.0), make_bar_grad(i))
    return s^


def test_gradient_side_arena_reuses_capacity_and_preserves_equality_and_live_read() raises:
    var op_size = size_of[Op]()

    # Shapes without gradients never allocate the gradient side arena.
    var solid = Shape.with_capacity(16).rect(rect4(0.0, 0.0, 10.0, 10.0), Color.WHITE())
    assert_equal(len(solid.gradients), 0)
    assert_equal(solid.gradients.capacity(), 0)

    # Empty gradients do not occupy side-arena slots.
    var empty_grad = Gradient.linear(p2(0.0, 0.0), p2(10.0, 0.0), List[Float32](), List[Color]())
    var sh = Shape().rect_gradient(rect4(0.0, 0.0, 10.0, 10.0), empty_grad^)
    assert_true(sh.is_empty())
    assert_equal(len(sh.gradients), 0)
    assert_equal(sh.gradients.capacity(), 0)

    # Warm up the arena with 8 gradient bars, including one spilled 3-stop gradient.
    sh = fill_bars(sh^, 7)
    sh = sh^.rect_gradient(
        rect4(28.0, 0.0, 3.0, 12.0),
        Gradient.linear(p2(0.0, 0.0), p2(0.0, 12.0), [0.0, 0.5, 1.0], [Color.WHITE(), Color.TRANSPARENT(), Color.BLACK()]),
    )
    var spilled = sh.gradient(7).heap_bytes()
    assert_true(spilled > 0)
    var grad_cap = sh.gradients.capacity()
    var ops_cap = sh.ops.capacity()
    var all_heap = 0
    for i in range(len(sh.gradients)):
        all_heap += sh.gradients[i].heap_bytes()
    assert_equal(sh.retained_bytes(), ops_cap * op_size + grad_cap * size_of[Gradient]() + all_heap)

    # Clearing drops live gradients (and their stop buffers) while retaining arena capacity.
    for _ in range(3):
        sh.clear()
        assert_true(sh.is_empty())
        assert_equal(len(sh.gradients), 0)
        assert_equal(sh.gradients.capacity(), grad_cap)
        assert_equal(sh.retained_bytes(), sh.ops.capacity() * op_size + grad_cap * size_of[Gradient]())
        sh = fill_bars(sh^, 8)
        assert_equal(sh.gradients.capacity(), grad_cap)
        assert_equal(len(sh.gradients), 8)

    # Equality and transforms stay exact across multiple gradients.
    var g1 = Gradient.vertical(Color.WHITE(), Color.BLACK())
    var g2 = Gradient.vertical(Color.BLACK(), Color.WHITE())
    var a = (
        Shape().view_box(100.0, 50.0)
        .rect_gradient(rect4(0.0, 0.0, 10.0, 10.0), g1.copy())
        .fill_gradient([p2(0.0, 0.0), p2(20.0, 0.0), p2(20.0, 10.0)], g2.copy())
    )
    var b = a.copy()
    var c = (
        Shape().view_box(100.0, 50.0)
        .rect_gradient(rect4(0.0, 0.0, 10.0, 10.0), g1.copy())
        .fill_gradient([p2(0.0, 0.0), p2(20.0, 0.0), p2(20.0, 10.0)], g1.copy())
    )
    assert_true(a == b)
    assert_false(a == c)
    assert_true(b.gradient(0) == g1)
    assert_true(b.gradient(1) == g2)

    var rot = a.rotated(FRAC_PI_2_F32, p2(50.0, 25.0))
    assert_equal(len(rot.gradients), 2)
    assert_true(rot.gradients[0] == g1.rotated(FRAC_PI_2_F32, p2(50.0, 25.0)))
    assert_true(rot.gradients[1] == g2.rotated(FRAC_PI_2_F32, p2(50.0, 25.0)))

    var stroked = (
        Shape().segment(p2(0.0, 0.0), p2(100.0, 0.0), 1.0, LineCap.Butt, Color.WHITE())
        .rect_gradient(rect4(0.0, 0.0, 10.0, 10.0), g1.copy())
        .segment(p2(0.0, 10.0), p2(100.0, 10.0), 1.0, LineCap.Butt, Color.WHITE())
        .rect_gradient(rect4(10.0, 0.0, 10.0, 10.0), g2.copy())
    )
    var half = stroked.drawn(0.5)
    assert_equal(len(half.gradients), 1)
    assert_true(half.gradient(0) == g1.with_alpha(1.0))
    var zero = stroked.drawn(0.0)
    assert_equal(len(zero.gradients), 0)
    assert_equal(zero.gradients.capacity(), 0)

    # LiveShape: read_into copies gradients; update rebuilds into the recycled spare buffer.
    var live = LiveShape(a.copy())
    var sampled = Shape()
    assert_equal(live.read_into(sampled), 0)
    assert_true(sampled == a)
    var buf = live.take_spare()
    assert_true(live.set(buf^.rect_gradient(rect4(0.0, 0.0, 8.0, 8.0), g2.copy())))
    assert_equal(live.read_into(sampled), 1)
    assert_equal(len(sampled.gradients), 1)
    assert_true(sampled.gradients[0] == g2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
