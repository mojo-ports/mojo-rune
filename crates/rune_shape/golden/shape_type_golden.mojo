# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the Shape type: twin of the scratch Rust golden (step77b/rust_golden/src/main.rs).

Prints ops, gradient arena entries, overlaps/empty/view box, and drawn, trimmed and rotated
results as text, floats as u32 bit patterns. Diff the output against the Rust output.

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port crates/rune_shape/golden/shape_type_golden.mojo > out.txt
"""
from std.memory import bitcast
from rune_core.color import Color
from rune_shape.stroke_core import F2, FillRule, LineCap, LineJoin, StrokeStyle
from rune_shape.shape_gradient import Gradient, F4
from rune_shape.shape_area import Area
from rune_shape.path import Path
from rune_shape.shape import (
    Shape, Op, OP_STROKE, OP_SEGMENT, OP_HIDDEN, OP_STROKE_STYLED, OP_FILL, OP_FILL_COMPOUND,
    OP_FILL_AREA, OP_FILL_DIAGRAM, OP_RECT, OP_RECT_CORNERS, OP_TRIS, OP_FILL_GRADIENT,
    OP_FILL_COMPOUND_GRADIENT, OP_FILL_AREA_GRADIENT, OP_RECT_GRADIENT,
)
from rune_shape.svg_path import path_from_svg
from std.math import nan, inf, sin

comptime FRAC_PI_2_F32: Float32 = 1.5707964


def fb(v: Float32) -> String:
    return String(bitcast[DType.uint32](v))


def ps(p: List[F2]) -> String:
    var s = String("[")
    for i in range(len(p)):
        if i > 0:
            s += ";"
        s += fb(p[i][0]) + ":" + fb(p[i][1])
    return s + "]"


def cs(c: Color) -> String:
    return "(" + fb(c.r) + ":" + fb(c.g) + ":" + fb(c.b) + ":" + fb(c.a) + ")"


def cols(c: List[Color]) -> String:
    var s = String("[")
    for i in range(len(c)):
        if i > 0:
            s += ";"
        s += cs(c[i])
    return s + "]"


def fs(v: List[Float32]) -> String:
    var s = String("[")
    for i in range(len(v)):
        if i > 0:
            s += ";"
        s += fb(v[i])
    return s + "]"


def f4(r: F4) -> String:
    return "(" + fb(r[0]) + ":" + fb(r[1]) + ":" + fb(r[2]) + ":" + fb(r[3]) + ")"


def capn(c: LineCap) -> String:
    if c == LineCap.Butt:
        return "Butt"
    if c == LineCap.Round:
        return "Round"
    return "Square"


def joinn(j: LineJoin) -> String:
    if j == LineJoin.Miter:
        return "Miter"
    if j == LineJoin.Round:
        return "Round"
    return "Bevel"


def rulen(r: FillRule) -> String:
    if r == FillRule.NonZero:
        return "NZ"
    return "EO"


def style(st: StrokeStyle) -> String:
    return (
        "style(" + capn(st.cap) + "," + joinn(st.join) + "," + fb(st.miter_limit) + ","
        + fs(st.dash_array) + "," + fb(st.dash_offset) + ")"
    )


def contours(c: List[List[F2]]) -> String:
    var s = String("{")
    for i in range(len(c)):
        if i > 0:
            s += "|"
        s += ps(c[i])
    return s + "}"


def bit(b: Bool) -> String:
    if b:
        return "1"
    return "0"


def area_contours(a: Area) -> List[List[F2]]:
    var out = List[List[F2]]()
    for i in range(a.contour_count()):
        out.append(a.contour(i))
    return out^


def dump_op(op: Op) -> String:
    var k = op.kind
    if k == OP_STROKE:
        return (
            "STROKE closed=" + bit(op.closed) + " w=" + fb(op.width) + " cap=" + capn(op.cap)
            + " col=" + cs(op.color) + " pts=" + ps(op.points)
        )
    if k == OP_SEGMENT:
        var a = List[F2]()
        a.append(op.a)
        var b = List[F2]()
        b.append(op.b)
        return (
            "SEGMENT a=" + ps(a) + " b=" + ps(b) + " w=" + fb(op.width) + " cap=" + capn(op.cap)
            + " col=" + cs(op.color)
        )
    if k == OP_HIDDEN:
        return "HIDDEN"
    if k == OP_STROKE_STYLED:
        return (
            "STROKE_STYLED closed=" + bit(op.closed) + " w=" + fb(op.width) + " col=" + cs(op.color)
            + " pts=" + ps(op.points) + " " + style(op.style)
        )
    if k == OP_FILL:
        return "FILL aa=" + bit(op.anti_alias) + " col=" + cs(op.color) + " pts=" + ps(op.points)
    if k == OP_FILL_COMPOUND:
        return (
            "FILL_COMPOUND rule=" + rulen(op.rule) + " aa=" + bit(op.anti_alias) + " col=" + cs(op.color)
            + " contours=" + contours(op.contours)
        )
    if k == OP_FILL_AREA:
        return (
            "FILL_AREA rule=" + rulen(op.area.rule) + " aa=" + bit(op.anti_alias) + " col=" + cs(op.color)
            + " contours=" + contours(area_contours(op.area))
        )
    if k == OP_FILL_DIAGRAM:
        return "FILL_DIAGRAM"
    if k == OP_RECT:
        return "RECT rect=" + f4(op.rect) + " radius=" + fb(op.radius) + " col=" + cs(op.color)
    if k == OP_RECT_CORNERS:
        return "RECT_CORNERS rect=" + f4(op.rect) + " radii=" + f4(op.radii) + " col=" + cs(op.color)
    if k == OP_TRIS:
        return "TRIS pts=" + ps(op.points) + " cols=" + cols(op.colors)
    if k == OP_FILL_GRADIENT:
        return "FILL_GRADIENT pts=" + ps(op.points) + " g=" + String(op.gradient)
    if k == OP_FILL_COMPOUND_GRADIENT:
        return (
            "FILL_COMPOUND_GRADIENT rule=" + rulen(op.rule) + " contours=" + contours(op.contours)
            + " g=" + String(op.gradient)
        )
    if k == OP_FILL_AREA_GRADIENT:
        return (
            "FILL_AREA_GRADIENT rule=" + rulen(op.area.rule) + " contours=" + contours(area_contours(op.area))
            + " g=" + String(op.gradient)
        )
    return (
        "RECT_GRADIENT rect=" + f4(op.rect) + " radii=" + f4(op.radii) + " g=" + String(op.gradient)
    )


def dump_gradient(g: Gradient) -> String:
    var s = String("GRAD stops=[")
    for i in range(len(g.positions)):
        if i > 0:
            s += ";"
        s += fb(g.positions[i]) + ":" + cs(g.colors[i])
    s += "] samples=["
    var ts = List[Float32]()
    ts.append(0.0)
    ts.append(0.25)
    ts.append(0.5)
    ts.append(0.75)
    ts.append(1.0)
    for i in range(len(ts)):
        if i > 0:
            s += ";"
        s += cs(g.sample(ts[i]))
    return s + "]"


def emit(name: String, s: Shape):
    var view = String("none")
    if s.has_view_box:
        view = fb(s.view_box_size[0]) + ":" + fb(s.view_box_size[1])
    print(
        "== " + name + " ops=" + String(len(s.ops)) + " overlaps=" + bit(s.overlaps())
        + " empty=" + bit(s.is_empty()) + " view=" + view + " fixed=" + bit(s.fixed_arity)
    )
    for i in range(len(s.ops)):
        print("  op" + String(i) + " " + dump_op(s.ops[i]))
    for i in range(len(s.gradients)):
        print("  gradient" + String(i) + " " + dump_gradient(s.gradients[i]))


def variants(name: String, s: Shape):
    emit(name, s)
    var ts = List[Float32]()
    ts.append(0.0)
    ts.append(0.1)
    ts.append(0.25)
    ts.append(0.5)
    ts.append(0.75)
    ts.append(0.9)
    ts.append(1.0)
    ts.append(nan[DType.float32]())
    for k in range(len(ts)):
        emit(name + "/drawn#" + String(k), s.drawn(ts[k]))
    var ta = List[Float32]()
    var te = List[Float32]()
    var pairs: List[List[Float32]] = [[0.0, 0.5], [0.25, 0.875], [0.5, 0.875], [0.6, 0.6], [0.7, 0.2], [0.1, 0.9], [0.0, 1.0]]
    for k in range(len(pairs)):
        ta.append(pairs[k][0])
        te.append(pairs[k][1])
    ta.append(nan[DType.float32]())
    te.append(nan[DType.float32]())
    for k in range(len(ta)):
        emit(name + "/trim#" + String(k), s.trimmed(ta[k], te[k]))
    var angles = List[Float32]()
    angles.append(0.0)
    angles.append(Float32(1e-7))
    angles.append(0.4)
    angles.append(FRAC_PI_2_F32)
    angles.append(-0.3)
    angles.append(3.0)
    for k in range(len(angles)):
        emit(name + "/rot#" + String(k), s.rotated(angles[k], F2(10.0, 5.0)))


def ring_path() -> Path:
    return (
        Path().move_to(F2(0.0, 0.0)).line_to(F2(40.0, 0.0)).line_to(F2(40.0, 40.0)).line_to(F2(0.0, 40.0)).close()
        .move_to(F2(10.0, 10.0)).line_to(F2(30.0, 10.0)).line_to(F2(30.0, 30.0)).line_to(F2(10.0, 30.0)).close()
    )


def p2(x: Float32, y: Float32) -> F2:
    return F2(x, y)


def main() raises:
    var mid = Color(0.25, 0.5, 0.75, 0.9)
    var white = Color.WHITE()
    var black = Color.BLACK()
    var style_a = StrokeStyle().with_cap(LineCap.Square).with_join(LineJoin.Miter).with_dash_array([6.0, 4.0]).with_dash_offset(1.0)
    var style_b = StrokeStyle().with_join(LineJoin.Bevel).with_dash_array([3.0, 1.0, 2.0])

    # 1. Connector.
    var connector = (
        Shape().stroke([p2(0.0, 0.0), p2(0.0, 60.0), p2(40.0, 60.0)], 1.0, white)
        .stroke([p2(40.0, 70.0), p2(40.0, 90.0)], 1.0, mid)
        .fill([p2(36.0, 90.0), p2(44.0, 90.0), p2(40.0, 96.0)], white)
    )
    variants("connector", connector)

    # 2. Closed round stroke, a translucent fill, then a closed butt stroke.
    var sq = List[F2]()
    sq.append(p2(0.0, 0.0))
    sq.append(p2(10.0, 0.0))
    sq.append(p2(10.0, 10.0))
    sq.append(p2(0.0, 10.0))
    var closed = (
        Shape().stroke_with(sq.copy(), True, 1.0, LineCap.Round, white)
        .fill([p2(0.0, 0.0), p2(4.0, 0.0), p2(2.0, 4.0)], mid)
        .stroke_with(sq.copy(), True, 2.0, LineCap.Butt, mid)
    )
    variants("closed", closed)

    # 3. Styled strokes.
    var styled = (
        Shape().stroke_styled([p2(0.0, 0.0), p2(20.0, 0.0), p2(20.0, 20.0)], False, 2.0, style_a.copy(), white)
        .stroke_styled([p2(5.0, 5.0), p2(5.0, 50.0), p2(30.0, 50.0)], True, 1.5, style_b.copy(), mid)
        .stroke_styled([p2(0.0, 0.0), p2(10.0, 0.0)], False, 0.0, style_a.copy(), white)
    )
    variants("styled", styled)
    var styled_svg = Shape().stroke_svg_styled("M 0 0 L 20 0 L 20 20", 2.0, style_a.copy(), white)
    emit("styled_svg", styled_svg)
    variants("styled_svg", styled_svg)

    # 4. Rect builders.
    var rects = (
        Shape().rect(F4(1.0, 2.0, 10.0, 20.0), white)
        .rounded_rect(F4(1.0, 2.0, 10.0, 20.0), 4.0, mid)
        .rounded_rect_corners(F4(0.0, 0.0, 20.0, 10.0), F4(3.0, -1.0, nan[DType.float32](), 4.0), white)
        .rect(F4(0.0, 0.0, 0.0, 10.0), white)
        .rect(F4(0.0, 0.0, 10.0, -1.0), white)
        .rect(F4(nan[DType.float32](), 0.0, 10.0, 10.0), white)
        .rounded_rect(F4(0.0, inf[DType.float32](), 10.0, 10.0), 2.0, white)
        .rounded_rect_corners(F4(5.0, 5.0, 8.0, 8.0), F4(-2.0, 1.0, inf[DType.float32](), 3.0), mid)
    )
    variants("rects", rects)

    # 5. Triangles.
    var tris = (
        Shape().triangles(
            [p2(0.0, 0.0), p2(10.0, 0.0), p2(0.0, 10.0), p2(5.0, 5.0), p2(6.0, 6.0)], [white, black]
        )
        .triangles(
            [p2(0.0, 0.0), p2(10.0, 0.0), p2(10.0, 10.0), p2(0.0, 0.0), p2(10.0, 10.0), p2(0.0, 10.0)], [mid]
        )
    )
    variants("triangles", tris)
    emit("triangles_empty", Shape().triangles([p2(0.0, 0.0), p2(10.0, 0.0)], [white]))

    # 6. Compound fills.
    var ring = ring_path()
    var area = Area.new(ring, FillRule.EvenOdd)
    var fills = (
        Shape().fill_path(ring, white)
        .fill_path_with(ring, FillRule.EvenOdd, mid)
        .fill_path_crisp(ring, black)
        .fill_path_crisp_with(ring, FillRule.EvenOdd, black)
        .fill_area(area.copy(), mid)
        .fill_area_crisp(area.copy(), black)
        .fill_crisp([p2(0.0, 0.0), p2(10.0, 0.0), p2(10.0, 10.0)], mid)
        .fill([p2(0.0, 0.0), p2(1.0, 1.0)], mid)
    )
    variants("fills", fills)
    var svg_fills = (
        Shape().fill_svg("M 0 0 H 100 V 100 H 0 Z M 25 25 H 75 V 75 H 25 Z", mid)
        .fill_svg_with("M 0 0 H 100 V 100 H 0 Z M 25 25 H 75 V 75 H 25 Z", FillRule.EvenOdd, white)
        .fill_svg_crisp("M1 1H3V5H1Z M4 2H5V4H4Z", black)
        .fill_svg_crisp_with("M0 0 L5 5", FillRule.EvenOdd, black)
    )
    variants("svg_fills", svg_fills)

    # 7. Gradients.
    var g1 = Gradient.vertical(white, black)
    var g2 = Gradient.linear(p2(0.0, 0.0), p2(20.0, 0.0), [0.0, 0.5, 1.0], [white, mid, black])
    var g3 = Gradient.radial(p2(10.0, 5.0), p2(8.0, 5.0), [0.0, 1.0], [black, white])
    var g4 = Gradient.linear_angle(0.7, [0.0, 1.0], [mid, Color.TRANSPARENT()])
    var grads = (
        Shape().rect_gradient(F4(0.0, 0.0, 20.0, 10.0), g1.copy())
        .rounded_rect_gradient(F4(0.0, 0.0, 20.0, 10.0), 3.0, g2.copy())
        .rounded_rect_corners_gradient(F4(0.0, 0.0, 20.0, 10.0), F4(2.0, 0.0, 2.0, 0.0), g3.copy())
        .fill_gradient([p2(0.0, 0.0), p2(20.0, 0.0), p2(20.0, 10.0)], g4.copy())
        .fill_path_gradient(ring, g2.copy())
        .fill_path_gradient_with(ring, FillRule.EvenOdd, g3.copy())
        .fill_area_gradient(area.copy(), g1.copy())
        .fill_svg_gradient("M0 0 L20 0 L10 10 Z", g4.copy())
        .fill_svg_gradient_with("M0 0 L20 0 L10 10 Z", FillRule.EvenOdd, g2.copy())
        .fill_gradient([p2(0.0, 0.0), p2(1.0, 1.0)], g1.copy())
    )
    variants("gradients", grads)

    # 8. Segments, lines, hidden placeholders, view box and fixed arity.
    var segs = (
        Shape().segment(p2(0.0, 0.0), p2(100.0, 0.0), 1.0, LineCap.Butt, white)
        .rect_gradient(F4(0.0, 0.0, 10.0, 10.0), g1.copy())
        .segment(p2(0.0, 10.0), p2(100.0, 10.0), 1.0, LineCap.Round, mid)
        .rect_gradient(F4(10.0, 0.0, 10.0, 10.0), g2.copy())
        .segment(p2(5.0, 5.0), p2(5.0, 5.0), 2.0, LineCap.Square, mid)
        .hidden()
        .line(p2(0.0, 0.0), p2(30.0, 40.0), 3.0, LineCap.Round, white)
        .segment(p2(0.0, 0.0), p2(10.0, 0.0), 0.0, LineCap.Round, white)
        .view_box(100.0, 50.0)
        .with_fixed_arity()
    )
    variants("segments", segs)
    emit("view_zero", Shape().view_box(0.0, 5.0).stroke([p2(0.0, 0.0), p2(1.0, 1.0)], 1.0, white))

    # 9. Waveform.
    var wave = List[F2]()
    for i in range(40):
        var fi = Float32(i)
        wave.append(p2(fi * 4.0, 20.0 + sin(fi * 0.3) * 16.0))
    var wshape = (
        Shape().fill([p2(0.0, 40.0), p2(120.0, 40.0), p2(120.0, 36.0), p2(0.0, 36.0)], white)
        .stroke(wave^, 1.5, white)
    )
    variants("wave", wshape)

    # 10. Path strokes, an empty fill, and a stroke with a styled path.
    var open = Path().move_to(p2(0.0, 0.0)).line_to(p2(60.0, 0.0)).line_to(p2(60.0, 40.0)).close()
    open = open^.move_to(p2(5.0, 5.0)).line_to(p2(9.0, 5.0))
    var pstroke = Shape().stroke_path(open.copy(), 2.0, LineCap.Butt, mid)
    variants("path_stroke", pstroke)
    emit("empty_fill", Shape().fill_path_with(Path(), FillRule.EvenOdd, white))
    emit("stroke_path_styled", Shape().stroke_path_styled(open.copy(), 1.0, style_b.copy(), mid))

    # 11. SVG parser edge cases, one shape each.
    var svgs = List[String]()
    svgs.append("M0 0 H40 V40 H0 Z")
    svgs.append("M 0 0 L 20 0 L 20 20")
    svgs.append("M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38")
    svgs.append("M10 10 A 5 5 0 0 1 20 10 A 5 5 0 1 0 30 10")
    svgs.append("M0 0 A0 5 0 0 1 10 10")
    svgs.append("M0 0 A 1e-40 2 0 0 0 5 5")
    svgs.append("M0 0 C 1e5 2e5 3E-2 4.5e0 5 6")
    svgs.append("M0 0 Q 10 0 10 10 T 20 20 S 30 30 40 40")
    svgs.append("M0 0 L 10 0 X 5 5")
    svgs.append("M 1.5.5 2")
    svgs.append("M0,0,L10,10z m5 5 l10 0")
    svgs.append("M 0 0 L 1e39 0 L 10 10")
    svgs.append("M 0 0 L 123456789 0 l 12345678.9 1")
    svgs.append("M-1-2l3-4")
    svgs.append("M 0 0 a 10 10 0 0 0 0 0 L 4 4")
    svgs.append("M 0 0 L 10 0 L 10 10 L 0 10 Z M 3 3 l 2 0 2 2 -2 0 z")
    svgs.append("M 0 0 L 0.1 0.2 0.30000001 0.4 1e-45 5 0.000000000000000000001 1")
    svgs.append("M 0 0 a 30 20 45 1 0 60 40 a 12 9 -30 0 1 -40 25")
    svgs.append("M 0 0 a 3e38 3e38 0 0 1 1e38 1e38")
    svgs.append("M 0 0 c 1e-38 0 2e-38 1e-37 3e-38 1e-36")
    svgs.append("M 0 0 L 12.5e-1 -3.25E+1 .5 .25")
    svgs.append("")
    svgs.append("not-a-path")
    for k in range(len(svgs)):
        var name = "svg" + String(k)
        emit(name + "/fill", Shape().fill_svg(svgs[k], mid))
        emit(name + "/stroke", Shape().stroke_svg(svgs[k], 1.25, LineCap.Round, white))
        var p = path_from_svg(svgs[k])
        var lens = String("")
        for s in range(len(p.subpaths)):
            lens += String(len(p.subpaths[s].points)) + ":" + bit(p.subpaths[s].closed) + ":" + fb(p.length()) + " "
        print("== " + name + "/path subpaths=" + String(len(p.subpaths)) + " " + lens)
        for s in range(len(p.subpaths)):
            print("  " + ps(p.subpaths[s].points))
