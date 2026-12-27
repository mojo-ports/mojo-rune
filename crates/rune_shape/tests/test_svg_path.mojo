# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/svg_path_tests.rs
# and crates/rune-shape/src/svg_path_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of svg_path_tests.rs (13 cases; the shape_svg builder case and the two fill_svg cases are in
test_svg_path_fill.mojo) and svg_path_fast_tests.rs (5 cases). The parser is driven through the
`SvgPathSink` trait with a recording sink (`Recorder`) and a counting sink (`CountSink`).

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port crates/rune_shape/tests/test_svg_path.mojo
"""
from std.math import abs, cos, isfinite, sqrt, pi
from std.memory import bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.color import Color
from rune_shape.stroke_core import F2, FillRule, Tri
from rune_shape.stroke_triangulate import triangulate_compound
from rune_shape.path import Path, V2
from rune_shape.shape import Shape
from rune_shape.svg_path import (
    Lexer, SvgPathSink, parse_svg_path, path_from_svg, svg_ws, eq_byte_mask, non_ws_mask,
    skip_ws_len, powi_f64, SWAR_HI,
)


# ----- helpers -------------------------------------------------------------------------------


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _f32_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def P(*v: Float32) -> List[V2]:
    """Flat `x0, y0, x1, y1, ...` into points."""
    var out = List[V2]()
    var i = 0
    while i + 1 < len(v):
        out.append(V2(v[i], v[i + 1]))
        i += 2
    return out^


def pts_eq(a: List[V2], b: List[V2]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def approx_pt(a: V2, b: V2, tol: Float32) raises:
    assert_true(abs(a[0] - b[0]) <= tol and abs(a[1] - b[1]) <= tol, "point mismatch")


def tri_area(verts: List[F2], tris: List[Tri]) -> Float64:
    var total = Float64(0.0)
    for i in range(len(tris)):
        var t = tris[i]
        var a = verts[t.a]
        var b = verts[t.b]
        var c = verts[t.c]
        var v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        total += Float64(abs(v)) * 0.5
    return total


# Cmd mirrors upstream's `Cmd` enum: kind 0 Move, 1 Line, 2 Quad, 3 Cubic, 4 Arc, 5 Close.
# Unused fields are zero, so a derived-style field comparison matches the enum comparison.
struct Cmd(Copyable, Movable):
    var kind: Int
    var p0: V2
    var p1: V2
    var p2: V2
    var rx: Float32
    var ry: Float32
    var ang: Float32
    var large: Bool
    var sweep: Bool

    def __init__(
        out self,
        kind: Int,
        p0: V2,
        p1: V2,
        p2: V2,
        rx: Float32,
        ry: Float32,
        ang: Float32,
        large: Bool,
        sweep: Bool,
    ):
        self.kind = kind
        self.p0 = p0
        self.p1 = p1
        self.p2 = p2
        self.rx = rx
        self.ry = ry
        self.ang = ang
        self.large = large
        self.sweep = sweep

    def __eq__(self, o: Cmd) -> Bool:
        return (
            self.kind == o.kind
            and self.p0[0] == o.p0[0] and self.p0[1] == o.p0[1]
            and self.p1[0] == o.p1[0] and self.p1[1] == o.p1[1]
            and self.p2[0] == o.p2[0] and self.p2[1] == o.p2[1]
            and self.rx == o.rx and self.ry == o.ry and self.ang == o.ang
            and self.large == o.large and self.sweep == o.sweep
        )


def mv(p: V2) -> Cmd:
    return Cmd(0, p, V2(0.0), V2(0.0), 0.0, 0.0, 0.0, False, False)


def ln(p: V2) -> Cmd:
    return Cmd(1, p, V2(0.0), V2(0.0), 0.0, 0.0, 0.0, False, False)


def qd(c: V2, p: V2) -> Cmd:
    return Cmd(2, c, p, V2(0.0), 0.0, 0.0, 0.0, False, False)


def cu(c1: V2, c2: V2, p: V2) -> Cmd:
    return Cmd(3, c1, c2, p, 0.0, 0.0, 0.0, False, False)


def arc(frm: V2, rx: Float32, ry: Float32, ang: Float32, large: Bool, sweep: Bool, to: V2) -> Cmd:
    return Cmd(4, frm, to, V2(0.0), rx, ry, ang, large, sweep)


def cl() -> Cmd:
    return Cmd(5, V2(0.0), V2(0.0), V2(0.0), 0.0, 0.0, 0.0, False, False)


def cmds_eq(a: List[Cmd], b: List[Cmd]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not (a[i] == b[i]):
            return False
    return True


struct Recorder(SvgPathSink, Movable):
    var cmds: List[Cmd]

    def __init__(out self):
        self.cmds = List[Cmd]()

    def is_empty(self) -> Bool:
        return len(self.cmds) == 0

    def move_to(mut self, p: V2):
        self.cmds.append(mv(p))

    def line_to(mut self, p: V2):
        self.cmds.append(ln(p))

    def quad_to(mut self, c: V2, p: V2):
        self.cmds.append(qd(c, p))

    def curve_to(mut self, c1: V2, c2: V2, p: V2):
        self.cmds.append(cu(c1, c2, p))

    def arc_to(mut self, from_pt: V2, rx: Float32, ry: Float32, angle: Float32, large: Bool, sweep: Bool, to: V2):
        self.cmds.append(arc(from_pt, rx, ry, angle, large, sweep, to))

    def close(mut self):
        self.cmds.append(cl())


struct CountSink(SvgPathSink, Movable):
    var moves: Int
    var lines: Int

    def __init__(out self):
        self.moves = 0
        self.lines = 0

    def is_empty(self) -> Bool:
        return self.moves == 0 and self.lines == 0

    def move_to(mut self, _p: V2):
        self.moves += 1

    def line_to(mut self, _p: V2):
        self.lines += 1

    def quad_to(mut self, _c: V2, _p: V2):
        pass

    def curve_to(mut self, _c1: V2, _c2: V2, _p: V2):
        pass

    def arc_to(mut self, _f: V2, _rx: Float32, _ry: Float32, _a: Float32, _l: Bool, _s: Bool, _t: V2):
        pass

    def close(mut self):
        pass


def record(d: String) -> Tuple[Bool, List[Cmd]]:
    var rec = Recorder()
    var ok = parse_svg_path(d, rec)
    return (ok, rec.cmds.copy())


# ----- svg_path_tests.rs -----------------------------------------------------------------------


def test_move_line_hv_and_close_absolute_and_relative() raises:
    var p = path_from_svg("M 10 20 L 30 20 H 50 V 60 l -20 10 h -20 v -50 Z")
    assert_equal(len(p.subpaths), 1)
    assert_true(p.subpaths[0].closed)
    assert_true(pts_eq(p.subpaths[0].points, P(10.0, 20.0, 30.0, 20.0, 50.0, 20.0, 50.0, 60.0, 30.0, 70.0, 10.0, 70.0, 10.0, 20.0)))


def test_implicit_linetos_after_moveto_and_initial_relative_m() raises:
    # SVG 2 9.3.3: initial lowercase m is absolute, subsequent coordinate pairs are relative l.
    var p = path_from_svg("m 10 20 5 -10 15 0")
    assert_equal(len(p.subpaths), 1)
    assert_false(p.subpaths[0].closed)
    assert_true(pts_eq(p.subpaths[0].points, P(10.0, 20.0, 15.0, 10.0, 30.0, 10.0)))

    # Uppercase M makes subsequent pairs absolute L.
    var p2 = path_from_svg("M 10 20 5 -10 15 0")
    assert_true(pts_eq(p2.subpaths[0].points, P(10.0, 20.0, 5.0, -10.0, 15.0, 0.0)))


def test_closepath_resets_current_point_to_subpath_start() raises:
    # A drawing command right after Z starts a new subpath at the closed subpath's initial point.
    var p = path_from_svg("M 10 10 L 40 10 L 40 40 Z l 5 15")
    assert_equal(len(p.subpaths), 2)
    assert_true(p.subpaths[0].closed)
    assert_true(pts_eq(p.subpaths[0].points, P(10.0, 10.0, 40.0, 10.0, 40.0, 40.0)))
    assert_false(p.subpaths[1].closed)
    assert_true(pts_eq(p.subpaths[1].points, P(10.0, 10.0, 15.0, 25.0)))

    # Relative m after Z is also relative to subpath_start.
    var p2 = path_from_svg("M 10 10 L 40 10 L 40 40 Z m 2 3 l 8 0")
    assert_equal(len(p2.subpaths), 2)
    assert_true(pts_eq(p2.subpaths[1].points, P(12.0, 13.0, 20.0, 13.0)))

    # Repeated Z is harmless.
    var p3 = path_from_svg("M 0 0 L 10 0 L 10 10 Z Z")
    assert_equal(len(p3.subpaths), 1)
    assert_true(p3.subpaths[0].closed)


def test_smooth_cubic_and_quadratic_reflection_rules() raises:
    # S after C reflects C's second control point; S after L uses the current point.
    var r1 = record("M 0 0 C 10 20 30 40 50 50 S 80 90 100 100 L 110 110 S 120 130 140 140")
    assert_true(r1[0])
    var want1 = List[Cmd]()
    want1.append(mv(V2(0.0, 0.0)))
    want1.append(cu(V2(10.0, 20.0), V2(30.0, 40.0), V2(50.0, 50.0)))
    # Reflection of (30, 40) about (50, 50) = (70, 60)
    want1.append(cu(V2(70.0, 60.0), V2(80.0, 90.0), V2(100.0, 100.0)))
    want1.append(ln(V2(110.0, 110.0)))
    # After L (non-cubic), the first control point equals the current point (110, 110)
    want1.append(cu(V2(110.0, 110.0), V2(120.0, 130.0), V2(140.0, 140.0)))
    assert_true(cmds_eq(r1[1], want1))

    # T after Q reflects Q's control point; chained T reflects the previous T; T after C uses the current point.
    var r2 = record("M 0 0 Q 10 30 20 0 T 40 0 T 60 0 C 65 5 70 5 75 0 T 90 0")
    assert_true(r2[0])
    var want2 = List[Cmd]()
    want2.append(mv(V2(0.0, 0.0)))
    want2.append(qd(V2(10.0, 30.0), V2(20.0, 0.0)))
    # Reflection of (10, 30) about (20, 0) = (30, -30)
    want2.append(qd(V2(30.0, -30.0), V2(40.0, 0.0)))
    # Reflection of (30, -30) about (40, 0) = (50, 30)
    want2.append(qd(V2(50.0, 30.0), V2(60.0, 0.0)))
    want2.append(cu(V2(65.0, 5.0), V2(70.0, 5.0), V2(75.0, 0.0)))
    # After C (non-quad), the control point equals the current point (75, 0)
    want2.append(qd(V2(75.0, 0.0), V2(90.0, 0.0)))
    assert_true(cmds_eq(r2[1], want2))

    # S after Q does not reflect Q's control point (it must be C or S).
    var r3 = record("M 0 0 Q 10 30 20 0 S 30 10 40 0")
    assert_true(r3[0])
    assert_true(r3[1][2] == cu(V2(20.0, 0.0), V2(30.0, 10.0), V2(40.0, 0.0)))

    # The flattened path matches the manual builder for C/S/Q/T.
    var from_svg = path_from_svg("M 0 0 C 0 50 100 50 100 0 s 100 -50 100 0 q 25 40 50 0 t 50 0")
    var manual = (
        Path()
        .move_to(V2(0.0, 0.0))
        .cubic_to(V2(0.0, 50.0), V2(100.0, 50.0), V2(100.0, 0.0))
        .cubic_to(V2(100.0, -50.0), V2(200.0, -50.0), V2(200.0, 0.0))
        .quad_to(V2(225.0, 40.0), V2(250.0, 0.0))
        .quad_to(V2(275.0, -40.0), V2(300.0, 0.0))
    )
    assert_true(from_svg == manual)


def _on_circle(pts: List[V2], cx: Float32, cy: Float32, r: Float32) raises:
    for i in range(len(pts)):
        var dx = pts[i][0] - cx
        var dy = pts[i][1] - cy
        var d = sqrt(dx * dx + dy * dy)
        assert_true(abs(d - r) < 0.15, "point off circle")


def _midpoint(pts: List[V2]) -> V2:
    var m = len(pts) // 2
    if len(pts) % 2 == 1:
        return pts[m]
    return V2((pts[m - 1][0] + pts[m][0]) * 0.5, (pts[m - 1][1] + pts[m][1]) * 0.5)


def test_elliptical_arcs_cover_all_four_flag_combinations_and_rotation() raises:
    # From (10, 0) to (0, 10) with rx=10, ry=10.
    # (large=0, sweep=1): center (0,0), short 90-deg CW arc, midpoint ~(7.07, 7.07)
    var p01 = path_from_svg("M 10 0 A 10 10 0 0 1 0 10")
    var pts01 = p01.subpaths[0].points.copy()
    assert_true(pts01[0][0] == 10.0 and pts01[0][1] == 0.0)
    assert_true(pts01[len(pts01) - 1][0] == 0.0 and pts01[len(pts01) - 1][1] == 10.0)
    _on_circle(pts01, 0.0, 0.0, 10.0)
    approx_pt(_midpoint(pts01), V2(7.071, 7.071), 0.25)

    # (large=1, sweep=0): center (0,0), long 270-deg CCW arc, midpoint ~(-7.07, -7.07)
    var p10 = path_from_svg("M 10 0 A 10 10 0 1 0 0 10")
    var pts10 = p10.subpaths[0].points.copy()
    assert_true(pts10[len(pts10) - 1][0] == 0.0 and pts10[len(pts10) - 1][1] == 10.0)
    _on_circle(pts10, 0.0, 0.0, 10.0)
    approx_pt(_midpoint(pts10), V2(-7.071, -7.071), 0.25)

    # (large=0, sweep=0): center (10,10), short 90-deg CCW arc, midpoint ~(2.93, 2.93)
    var p00 = path_from_svg("M 10 0 A 10 10 0 0 0 0 10")
    var pts00 = p00.subpaths[0].points.copy()
    _on_circle(pts00, 10.0, 10.0, 10.0)
    approx_pt(_midpoint(pts00), V2(2.929, 2.929), 0.25)

    # (large=1, sweep=1): center (10,10), long 270-deg CW arc, midpoint ~(17.07, 17.07)
    var p11 = path_from_svg("M 10 0 A 10 10 0 1 1 0 10")
    var pts11 = p11.subpaths[0].points.copy()
    _on_circle(pts11, 10.0, 10.0, 10.0)
    approx_pt(_midpoint(pts11), V2(17.071, 17.071), 0.25)

    # Rotated ellipse (rx=40, ry=20, angle=45 deg) centred at (50, 50): half-ellipse from the +x' end to the -x' end.
    var c = Float32(0.7071067811865476)
    var fx = 50.0 + 40.0 * c
    var fy = 50.0 + 40.0 * c
    var tx = 50.0 - 40.0 * c
    var ty = 50.0 - 40.0 * c
    var d = "M " + String(fx) + " " + String(fy) + " A 40 20 45 0 1 " + String(tx) + " " + String(ty)
    var rot = path_from_svg(d)
    assert_true(len(rot.subpaths[0].points) > 8)
    for i in range(len(rot.subpaths[0].points)):
        var x = rot.subpaths[0].points[i][0]
        var y = rot.subpaths[0].points[i][1]
        var dx = x - 50.0
        var dy = y - 50.0
        var xp = c * dx + c * dy
        var yp = -c * dx + c * dy
        var eq = (xp / 40.0) * (xp / 40.0) + (yp / 20.0) * (yp / 20.0)
        assert_true(abs(eq - 1.0) < 0.03, "point off rotated ellipse")


def test_arc_edge_cases_zero_negative_undersized_packed_flags_and_full_circle() raises:
    # Zero radius degenerates to a straight line (W3C SVG 2 B.2.5).
    var zero_rx = path_from_svg("M 0 0 A 0 20 0 0 1 30 40")
    assert_true(pts_eq(zero_rx.subpaths[0].points, P(0.0, 0.0, 30.0, 40.0)))
    var zero_ry = path_from_svg("M 0 0 A 20 0 0 1 0 30 40")
    assert_true(pts_eq(zero_ry.subpaths[0].points, P(0.0, 0.0, 30.0, 40.0)))

    # Negative radii use absolute values.
    var neg = path_from_svg("M 10 0 A -10 -10 0 0 1 0 10")
    var pos = path_from_svg("M 10 0 A 10 10 0 0 1 0 10")
    assert_true(neg == pos)

    # Undersized radii (rx=2, ry=2 for distance 20) scale up to a semicircle of radius 10.
    var small = path_from_svg("M 0 0 A 2 2 0 0 1 20 0")
    var pts = small.subpaths[0].points.copy()
    approx_pt(pts[len(pts) // 2], V2(10.0, -10.0), 0.3)

    # Coincident start and end emit no segments.
    var same = path_from_svg("M 5 5 A 10 10 0 1 1 5 5")
    assert_true(pts_eq(same.subpaths[0].points, P(5.0, 5.0)))

    # Compact packed arc flags without separators: a10 10 0 0110 10.
    var r = record("M0 0a10 10 0 0110 10")
    assert_true(r[0])
    var want = List[Cmd]()
    want.append(mv(V2(0.0, 0.0)))
    want.append(arc(V2(0.0, 0.0), 10.0, 10.0, 0.0, False, True, V2(10.0, 10.0)))
    assert_true(cmds_eq(r[1], want))

    # Full circle from two 180-deg arcs: the triangulated area matches pi * r^2.
    var circle = path_from_svg("M 90 50 A 40 40 0 1 0 10 50 A 40 40 0 1 0 90 50 Z")
    var contours = List[List[F2]]()
    for i in range(len(circle.subpaths)):
        contours.append(circle.subpaths[i].points.copy())
    var mesh = triangulate_compound(contours, FillRule.NonZero)
    var expected = Float64(pi) * 40.0 * 40.0
    assert_true(abs(tri_area(mesh.verts, mesh.tris) - expected) < 30.0, "circle area")

    # Extreme radii never panic or produce NaN or infinite vertices.
    var cases = List[String]()
    cases.append("M 0 0 A 1e30 1e30 0 0 1 10 0")
    cases.append("M 0 0 A 1e-30 1e-30 0 0 1 10 0")
    cases.append("M 0 0 A 1e-20 1e20 45 1 1 10 10")
    for k in range(len(cases)):
        var p = path_from_svg(cases[k])
        for j in range(len(p.subpaths[0].points)):
            assert_true(isfinite(p.subpaths[0].points[j][0]) and isfinite(p.subpaths[0].points[j][1]), cases[k])
        var last = p.subpaths[0].points[len(p.subpaths[0].points) - 1]
        var want_y: Float32 = 10.0 if cases[k].endswith("10 10") else 0.0
        assert_true(last[0] == 10.0 and last[1] == want_y, cases[k])


def test_compact_numbers_exponents_whitespace_and_overflow() raises:
    # Tightly packed signs, decimals, exponents, and ASCII whitespace including form feed.
    var src = String(" \t\n\r") + chr(12) + "M10-20L.5.5,1.2.3L1e2-1.5E+1L+2.5e-1 000000000000000000000000000000000000000005"
    var p = path_from_svg(src)
    var pts = p.subpaths[0].points.copy()
    assert_equal(len(pts), 5)
    approx_pt(pts[0], V2(10.0, -20.0), 1e-5)
    approx_pt(pts[1], V2(0.5, 0.5), 1e-5)
    approx_pt(pts[2], V2(1.2, 0.3), 1e-5)
    approx_pt(pts[3], V2(100.0, -15.0), 1e-4)
    approx_pt(pts[4], V2(0.25, 5.0), 1e-5)

    # Zero with a large exponent stays zero; an extreme negative exponent underflows to zero.
    var p0 = path_from_svg("M 0e500 1e-99999999999 L 5 5")
    assert_true(pts_eq(p0.subpaths[0].points, P(0.0, 0.0, 5.0, 5.0)))

    # An overflowing exponent stops parsing without emitting the bad command.
    var r = record("M 0 0 L 10 10 L 1e500 0 L 20 20")
    assert_false(r[0])
    var want = List[Cmd]()
    want.append(mv(V2(0.0, 0.0)))
    want.append(ln(V2(10.0, 10.0)))
    assert_true(cmds_eq(r[1], want))

    var r2 = record("M 0 0 L 1e99999999999999999 0")
    assert_false(r2[0])
    var want2 = List[Cmd]()
    want2.append(mv(V2(0.0, 0.0)))
    assert_true(cmds_eq(r2[1], want2))


def test_blink_chrome_stop_on_first_syntax_error() raises:
    # Empty and whitespace-only strings produce an empty Path.
    assert_true(path_from_svg("") == Path())
    assert_true(path_from_svg("   \t\n  ") == Path())

    # The first command must be M or m.
    assert_true(path_from_svg("L 10 10") == Path())
    assert_true(path_from_svg("10 10") == Path())
    assert_true(path_from_svg("Z") == Path())

    # An unknown command stops and keeps the prior valid commands.
    var p = path_from_svg("M 0 0 L 10 0 L 10 10 X 50 50 L 0 10")
    assert_true(pts_eq(p.subpaths[0].points, P(0.0, 0.0, 10.0, 0.0, 10.0, 10.0)))

    # A truncated command stops before emitting the incomplete segment.
    var p2 = path_from_svg("M 0 0 L 10 0 C 1 2 3 4 5")
    assert_true(pts_eq(p2.subpaths[0].points, P(0.0, 0.0, 10.0, 0.0)))

    # Bare numbers after Z stop parsing.
    var p3 = path_from_svg("M 0 0 L 10 0 L 10 10 Z 20 20")
    assert_equal(len(p3.subpaths), 1)
    assert_true(p3.subpaths[0].closed)

    # An invalid arc flag ('2') stops before emitting the arc.
    var p4 = path_from_svg("M 0 0 L 5 0 A 5 5 0 2 1 10 0")
    assert_true(pts_eq(p4.subpaths[0].points, P(0.0, 0.0, 5.0, 0.0)))

    # A dangling 'e' without exponent digits stops cleanly after the valid number.
    var r = record("M 0 0 L 10 10e L 20 20")
    assert_false(r[0])
    var want = List[Cmd]()
    want.append(mv(V2(0.0, 0.0)))
    want.append(ln(V2(10.0, 10.0)))
    assert_true(cmds_eq(r[1], want))


def test_real_world_icon_path_parses_completely_through_shared_sink() raises:
    # A GitHub mark path combining M, C, c, s, A and tight negative and decimal separators.
    var octocat = "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8"
    var r = record(octocat)
    assert_true(r[0], "octocat path must parse cleanly to the end")
    var has_arc = False
    var has_cubic = False
    for i in range(len(r[1])):
        if r[1][i].kind == 4:
            has_arc = True
        if r[1][i].kind == 3:
            has_cubic = True
    assert_true(has_arc, "contains arc command")
    assert_true(has_cubic, "contains cubic commands")

    var path = path_from_svg(octocat)
    assert_equal(len(path.subpaths), 1)
    assert_true(len(path.subpaths[0].points) > 20)
    for i in range(len(path.subpaths[0].points)):
        assert_true(isfinite(path.subpaths[0].points[i][0]) and isfinite(path.subpaths[0].points[i][1]))
    var shape = Shape().fill_svg(octocat, Color.WHITE())
    assert_false(shape.is_empty())


def _parse_i32(raw: List[UInt8]) -> Optional[Int]:
    """Rust `str::parse::<i32>`: optional sign, one or more digits, value in i32 range."""
    if len(raw) == 0:
        return None
    var i = 0
    var neg = False
    if raw[0] == 45:
        neg = True
        i = 1
    elif raw[0] == 43:
        i = 1
    if i >= len(raw):
        return None
    var v = 0
    while i < len(raw):
        var c = raw[i]
        if c < 48 or c > 57:
            return None
        v = v * 10 + (Int(c) - 48)
        if v > 2147483648:
            return None
        i += 1
    if neg:
        v = -v
    if v < -2147483648 or v > 2147483647:
        return None
    return v


def _exact_f32(raw: List[UInt8], sign: Float32) -> Float32:
    """Exact decimal parse of `raw` (sign, digits, optional '.', optional exponent) rounded to f32.

    Stands in for Rust's `str::parse::<f32>` in the reference: the mantissa digits and the exponent
    are assembled into one normalised decimal text, which Float64 parsing rounds to f32.
    """
    var digits = String()
    var frac_count = 0
    var seen_dot = False
    var exp = 0
    var k = 0
    while k < len(raw):
        var c = raw[k]
        if c == 43 or c == 45:
            k += 1
            continue
        if c == 101 or c == 69:
            var e = List[UInt8]()
            for j in range(k + 1, len(raw)):
                e.append(raw[j])
            var parsed = _parse_i32(e)
            if not parsed:
                # Out-of-range exponent: exact parsing gives inf for large, zero for very negative.
                if len(e) > 0 and e[0] == 45:
                    return Float32(0.0) * sign
                return sign * inf32()
            exp = parsed.value()
            break
        if c == 46:
            seen_dot = True
        elif c >= 48 and c <= 57:
            digits += chr(Int(c))
            if seen_dot:
                frac_count += 1
        k += 1
    var nonzero = False
    for ch in digits.as_bytes():
        if ch != 48:
            nonzero = True
    if not nonzero:
        return Float32(0.0) * sign
    var effective = exp - frac_count
    if effective > 400:
        return sign * Float32(inf32())
    if effective < -400 - digits.byte_length():
        return Float32(0.0) * sign
    var text = (String("-") if sign < 0.0 else String()) + digits + "e" + String(effective)
    try:
        return Float32(atof(text))
    except:
        return sign * inf32()


def inf32() -> Float32:
    return bitcast[DType.float32](UInt32(0x7F800000))


def _is_normal32(x: Float32) -> Bool:
    return x != 0.0 and isfinite(x) and abs(x) >= 1.1754943508222875e-38


def reference_blink_number(text: String) raises -> Float32:
    """Port of the test's `reference_blink_number`: the same integer/decimal/exponent arithmetic in f32."""
    var raw = _bytes(text)
    var sign: Float32 = 1.0
    var st = 0
    if len(raw) > 0 and raw[0] == 45:
        sign = -1.0
        st = 1
    elif len(raw) > 0 and raw[0] == 43:
        st = 1
    var e = len(raw)
    for k in range(st, len(raw)):
        if raw[k] == 101 or raw[k] == 69:
            e = k
            break
    var dot = e
    for k in range(st, e):
        if raw[k] == 46:
            dot = k
            break
    var first_nonzero = dot
    for k in range(st, dot):
        if raw[k] != 48:
            first_nonzero = k
            break
    var frac_start = dot + 1 if dot < e else e
    var had_nonzero = first_nonzero < dot
    for k in range(frac_start, e):
        if raw[k] != 48:
            had_nonzero = True
    # integer: fold from the right over the non-leading-zero integer digits.
    var isum: Float32 = 0.0
    var imul: Float32 = 1.0
    var k = dot - 1
    while k >= first_nonzero and k >= st:
        if raw[k] != 48:
            isum = isum + imul * Float32(Int(raw[k]) - 48)
        imul = imul * 10.0
        k -= 1
    # decimal: fold from the left, each digit times a running power of 0.1.
    var dsum: Float32 = 0.0
    var frac: Float32 = 1.0
    for j in range(frac_start, e):
        frac = frac * 0.1
        dsum = dsum + Float32(Int(raw[j]) - 48) * frac
    var number = (isum + dsum) * sign
    var exp_part = List[UInt8]()
    for j in range(e, len(raw)):
        exp_part.append(raw[j])
    if len(exp_part) == 0:
        if not isfinite(isum) or (not _is_normal32(number) and had_nonzero):
            return _exact_f32(raw, sign)
        return number
    var exp_bytes = List[UInt8]()
    for j in range(1, len(exp_part)):
        exp_bytes.append(exp_part[j])
    var parsed = _parse_i32(exp_bytes)
    if not parsed:
        if not had_nonzero or (len(exp_bytes) > 0 and exp_bytes[0] == 45):
            return Float32(0.0) * sign
        return inf32() * sign
    if not had_nonzero:
        return Float32(0.0) * sign
    var ex = parsed.value()
    if not isfinite(isum) or not _is_normal32(number) or ex < -37 or ex > 38:
        return _exact_f32(raw, sign)
    if ex == 0:
        return number
    return number * Float32(powi_f64(10.0, ex))


def blink_number(text: String) raises -> Float32:
    """Scans one number from `text`, which must be consumed whole (the test's `blink_number`)."""
    var lex = Lexer(_bytes(text), 0)
    var v = lex.scan_number()
    assert_true(Bool(v), "valid number token")
    assert_equal(lex.i, len(_bytes(text)))
    return v.value()


def test_blink_number_handles_extreme_exponents_overflow_and_tiny_mantissas() raises:
    # Trailing zeros once `mul` overflows to infinity must yield infinity, never `0 * inf = NaN`.
    var huge_int = "1" + "0" * 40
    var neg_huge_int = "-1" + "0" * 40
    assert_true(blink_number(huge_int) == inf32())
    assert_true(blink_number(neg_huge_int) == -inf32())

    # An overflowing integer mantissa with a cancelling negative exponent resolves accurately.
    var canceled = "1" + "0" * 40 + "e-40"
    var neg_canceled = "-1" + "0" * 40 + "e-40"
    assert_true(blink_number(canceled) == 1.0)
    assert_true(blink_number(neg_canceled) == -1.0)

    # An underflowing fractional mantissa with a large positive exponent resolves.
    var tiny_mantissa = "0." + "0" * 50 + "1e51"
    assert_true(blink_number(tiny_mantissa) == 1.0)

    # Exponent boundary cases outside -37..=38 fall back to exact parsing.
    assert_true(blink_number("0.01e39") == Float32(1e37))
    assert_true(blink_number("1000e-38") == Float32(1e-35))
    assert_true(blink_number("1e-45") == Float32(1e-45))
    assert_true(blink_number("1e-45") > 0.0)
    assert_true(blink_number("1e-46") == 0.0)
    assert_true(blink_number("+.5e-40") == Float32(5e-41))
    assert_true(blink_number("-.5e-40") == Float32(-5e-41))
    assert_true(blink_number("+.5e40") == inf32())
    assert_true(blink_number("340282346638528859811704183484516925440") == Float32(3.4028234663852886e38))

    # The i32::MIN exponent must not overflow abs(), and zero mantissas keep their sign.
    assert_true(blink_number("1e-2147483648") == 0.0)
    assert_true(blink_number("1e2147483647") == inf32())
    assert_true(blink_number("0e99999999999999999") == 0.0)
    var neg_zero = blink_number("-0e500")
    assert_equal(_f32_bits(neg_zero), UInt32(0x80000000))

    # Normal in-range values keep the Blink f32 accumulation path.
    var want_12 = (1.0 + 2.0 * Float32(0.1)) * Float32(powi_f64(10.0, -5))
    assert_equal(_f32_bits(blink_number("1.2e-5")), _f32_bits(want_12))
    var want_137 = Float32(1.0) * Float32(powi_f64(10.0, -37))
    assert_equal(_f32_bits(blink_number("1e-37")), _f32_bits(want_137))

    # End-to-end path parsing accepts cancelling finite coordinates.
    var r = record("M 0 0 L " + canceled + " 0.01e39")
    assert_true(r[0])
    var want = List[Cmd]()
    want.append(mv(V2(0.0, 0.0)))
    want.append(ln(V2(1.0, Float32(1e37))))
    assert_true(cmds_eq(r[1], want))

    # A subnormal non-zero mantissa with an in-range exponent falls back to exact parsing.
    var r_sub = record("M 0.000000000000000000000000000000000000000000001e38 0")
    assert_true(r_sub[0])
    assert_equal(len(r_sub[1]), 1)
    assert_true(abs(r_sub[1][0].p0[0] - 1e-7) < 1e-12)
    assert_true(r_sub[1][0].p0[1] == 0.0)


def test_fused_scanner_matches_blink_bits_across_digits_zeros_exponents_and_subnormals() raises:
    var cases = List[String]()
    for s in [
        "0", "+0", "-0", "0.0", "-0.0", "-0e5", "-0e0", "-0e-5", "0.", "-0.", ".5", "+.5", "-.5",
        "1", "12", "123", "1234", "12345", "123456", "1234567", "9999999",
        "10000000", "12345678", "16777216", "16777217", "99999999",
        "123456789", "1234567890", "12345678901", "123456789012", "999999999999",
        "-1234567", "-12345678", "-123456789012",
        "0000000", "-0000000", "+0000000", "00000000001234567", "000000000012345678",
        "000000000000.5", "-0000.0000e+000000099", "1e+0000000000000000000005",
        "11.7778", "0.01e2", "0.0000001", "1234567.89", "12345678.9",
        "1.17549435e-38", "1.1754942e-38", "1e-45", "-1e-45", "1e-46",
        "0.000000000000000000000000000000000000001",
        "1e-37", "1e-38", "1e38", "1e39", "1e40", "-1e40",
        "340282346638528859811704183484516925440", "3.4028236e38",
        "1e2147483647", "1e2147483648", "-1e2147483648",
        "1e-2147483648", "-1e-2147483648", "1e-2147483649", "-1e-2147483649",
        "1e99999999999", "-1e99999999999", "1e-99999999999", "-1e-99999999999",
    ]:
        cases.append(String(s))
    for k in range(len(cases)):
        var got = blink_number(cases[k])
        var want = reference_blink_number(cases[k])
        assert_equal(_f32_bits(got), _f32_bits(want), cases[k])
    # Pin key sign-bit and Blink ULP constants.
    assert_equal(_f32_bits(blink_number("-0")), UInt32(0x80000000))
    assert_equal(_f32_bits(blink_number("-0.0")), UInt32(0x80000000))
    assert_equal(_f32_bits(blink_number("-0e5")), UInt32(0x80000000))
    assert_equal(_f32_bits(blink_number("+0")), UInt32(0))
    assert_equal(_f32_bits(blink_number("11.7778")), UInt32(0x413C71DE))
    assert_equal(_f32_bits(blink_number("0.01e2")), UInt32(0x3F800001))


def test_fused_scanner_handles_adjacent_dots_malformed_exponents_and_compact_arcs() raises:
    var dots = Lexer(_bytes("1.2.3"), 0)
    assert_equal(_f32_bits(dots.number()), _f32_bits(reference_blink_number("1.2")))
    assert_equal(dots.i, 3)
    assert_equal(_f32_bits(dots.number()), _f32_bits(reference_blink_number(".3")))
    assert_equal(dots.i, 5)

    for raw in ["10e", "10E", "10e+", "10e-", "10e+-5", "10ee2", "10e.5"]:
        var lex = Lexer(_bytes(String(raw)), 0)
        var v = lex.scan_number()
        assert_true(Bool(v))
        assert_equal(_f32_bits(v.value()), _f32_bits(Float32(10.0)), String(raw))
        assert_equal(lex.i, 2, "must rewind the exponent prefix")

    for bad in ["", "+", "-", ".", "+.", "-.", "x"]:
        var lex = Lexer(_bytes(String(bad)), 0)
        var raised = False
        try:
            _ = lex.number()
        except:
            raised = True
        assert_true(raised, String(bad))
        assert_equal(lex.i, 0, "must leave the cursor unchanged")

    var over = Lexer(_bytes("1e99999999999 , 5"), 0)
    var over_raised = False
    try:
        _ = over.number()
    except:
        over_raised = True
    assert_true(over_raised)
    assert_equal(over.i, 16)

    var r = record("M0 0a1 1 0 011 1")
    assert_true(r[0])
    var want = List[Cmd]()
    want.append(mv(V2(0.0, 0.0)))
    want.append(arc(V2(0.0, 0.0), 1.0, 1.0, 0.0, False, True, V2(1.0, 1.0)))
    assert_true(cmds_eq(r[1], want))


def test_in_place_path_push_and_post_close_restarts_are_bit_identical() raises:
    var svg = path_from_svg("M 2 3 L 20 3 L 20 20 Z l 5 5 Z q 4 4 8 0 Z c 1 2 3 4 5 0")
    var builder = (
        Path()
        .move_to(V2(2.0, 3.0))
        .line_to(V2(20.0, 3.0))
        .line_to(V2(20.0, 20.0))
        .close()
        .move_to(V2(2.0, 3.0))
        .line_to(V2(7.0, 8.0))
        .close()
        .move_to(V2(2.0, 3.0))
        .quad_to(V2(6.0, 7.0), V2(10.0, 3.0))
        .close()
        .move_to(V2(2.0, 3.0))
        .cubic_to(V2(3.0, 5.0), V2(5.0, 7.0), V2(7.0, 3.0))
    )
    assert_true(svg.eq_bits(builder))
    assert_equal(svg.hash_bits(), builder.hash_bits())

    var arc_implicit = path_from_svg("M 2 3 L 20 3 Z a 10 10 0 0110 10")
    var arc_explicit = path_from_svg("M 2 3 L 20 3 Z M 2 3 a 10 10 0 0110 10")
    assert_true(arc_implicit.eq_bits(arc_explicit))
    assert_equal(arc_implicit.hash_bits(), arc_explicit.hash_bits())

    var pushed = Path()
    pushed._push_move_to(V2(0.0, 0.0))
    pushed._push_quad_to(V2(500.0, 1000.0), V2(1000.0, 0.0))
    pushed._push_cubic_to(V2(1200.0, -800.0), V2(1800.0, 800.0), V2(2000.0, 0.0))
    pushed._push_line_to(V2(2000.0, 50.0))
    pushed._push_close()
    var chained = (
        Path()
        .move_to(V2(0.0, 0.0))
        .quad_to(V2(500.0, 1000.0), V2(1000.0, 0.0))
        .cubic_to(V2(1200.0, -800.0), V2(1800.0, 800.0), V2(2000.0, 0.0))
        .line_to(V2(2000.0, 50.0))
        .close()
    )
    assert_true(pushed.eq_bits(chained))
    assert_equal(pushed.hash_bits(), chained.hash_bits())


# ----- svg_path_fast_tests.rs ----------------------------------------------------------------


def _is_svg2_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 12


def _scalar_non_ws_mask(lanes: List[UInt8]) -> UInt64:
    var mask = UInt64(0)
    for lane in range(8):
        if not _is_svg2_ws(lanes[lane]):
            mask |= UInt64(0x80) << UInt64(lane * 8)
    return mask


def _word(lanes: List[UInt8]) -> UInt64:
    var w = UInt64(0)
    for lane in range(8):
        w |= UInt64(lanes[lane]) << UInt64(lane * 8)
    return w


def test_ws_lut_matches_exact_five_svg2_bytes() raises:
    var count = 0
    for b in range(256):
        var expected = _is_svg2_ws(UInt8(b))
        assert_equal(svg_ws(UInt8(b)), expected, "mismatch for byte")
        if expected:
            count += 1
    assert_equal(count, 5)
    assert_false(svg_ws(0x0B))
    assert_false(svg_ws(0x00))
    assert_false(svg_ws(44))
    assert_false(svg_ws(0x1F))
    assert_false(svg_ws(0x7F))
    assert_false(svg_ws(0x80))
    assert_false(svg_ws(0xA0))
    assert_false(svg_ws(0xFF))


def test_eq_byte_and_non_ws_masks_are_carry_free_across_all_lanes() raises:
    var fills = List[UInt8]()
    for f in [0x00, 0x01, 0x0B, 32, 9, 10, 13, 12, 0x7F, 0x80, 0xFE, 0xFF]:
        fills.append(UInt8(f))
    var needles = List[UInt8]()
    for nd in [32, 9, 10, 13, 12, 0x00, 0x7F, 0x80, 0xFF]:
        needles.append(UInt8(nd))

    for lane in range(8):
        for fi in range(len(fills)):
            var fill = fills[fi]
            for b in range(256):
                var lanes = List[UInt8]()
                for _ in range(8):
                    lanes.append(fill)
                lanes[lane] = UInt8(b)
                var word = _word(lanes)
                assert_equal(non_ws_mask(word), _scalar_non_ws_mask(lanes))
                for ni in range(len(needles)):
                    var needle = needles[ni]
                    var expected: UInt64
                    if fill == needle and UInt8(b) == needle:
                        expected = SWAR_HI
                    elif fill == needle:
                        expected = SWAR_HI ^ (UInt64(0x80) << UInt64(lane * 8))
                    elif UInt8(b) == needle:
                        expected = UInt64(0x80) << UInt64(lane * 8)
                    else:
                        expected = 0
                    assert_equal(eq_byte_mask(word, needle), expected)


def test_skip_ws_len_covers_lengths_0_to_64_mixed_ws_and_all_alignments() raises:
    assert_equal(skip_ws_len(List[UInt8]()), 0)
    var ws = List[UInt8]()
    for w in [32, 9, 10, 13, 12]:
        ws.append(UInt8(w))
    var stoppers = List[UInt8]()
    for s in [77, 44, 0x0B, 0x00, 0x7F, 0x80, 0xA0, 0xFF]:
        stoppers.append(UInt8(s))
    var backing = List[UInt8]()
    for _ in range(96):
        backing.append(0)

    for offset in range(8):
        for ln_ in range(65):
            var sl = List[UInt8]()
            for _ in range(ln_):
                sl.append(UInt8(32))
            assert_equal(skip_ws_len(sl), ln_)

            for i in range(ln_):
                sl[i] = ws[(i + offset) % len(ws)]
            assert_equal(skip_ws_len(sl), ln_)

            for si in range(len(stoppers)):
                var stop = stoppers[si]
                for pos in range(ln_):
                    var prev = sl[pos]
                    sl[pos] = stop
                    assert_equal(skip_ws_len(sl), pos)
                    sl[pos] = prev

    # Trailing non-whitespace after a 16-byte whitespace run, with high-bit bytes right after.
    var buf = List[UInt8]()
    for _ in range(16):
        buf.append(32)
    for b in [0xC2, 0xA0, 32, 32, 77]:
        buf.append(UInt8(b))
    assert_equal(skip_ws_len(buf), 16)


def test_skip_comma_ws_consumes_at_most_one_comma() raises:
    var cases = List[Tuple[String, Int]]()
    cases.append(("", 0))
    cases.append((",", 1))
    cases.append((" , ", 3))
    cases.append((",,", 1))
    cases.append((" , , 1", 3))
    cases.append(("1,2", 0))
    cases.append((String("\t\n") + chr(12) + "\r , " + "\r" + chr(12) + "\n\t 42", 12))
    for k in range(len(cases)):
        var lex = Lexer(_bytes(cases[k][0]), 0)
        lex.skip_comma_ws()
        assert_equal(lex.i, cases[k][1], cases[k][0])

    var sp = String()
    for _ in range(24):
        sp += " "
    var wide_s = sp + "," + sp + ",9"
    var lex = Lexer(_bytes(wide_s), 0)
    lex.skip_comma_ws()
    assert_equal(lex.i, 49)
    assert_equal(lex.peek(), 44)

    var wide_double = String()
    for _ in range(5):
        wide_double += String(" \t\n\r") + chr(12)
    wide_double += ",,"
    var lex2 = Lexer(_bytes(wide_double), 0)
    lex2.skip_comma_ws()
    assert_equal(lex2.i, 26)
    assert_equal(lex2.peek(), 44)


def test_parse_svg_path_preserves_exact_bits_and_error_stops_across_long_ws() raises:
    var compact = "M 1.5 11.7778 L 20.25,3.5 H 40 V 18 C 42 20 44 22 46 20 S 50 18 52 20 Q 54 22 56 20 T 60 20 A 10 8 15 0 1 72 24 Z"
    var pad = String("        \t\n\r") + chr(12) + "        "
    var spaced = (
        pad + "M" + pad + "1.5" + pad + "11.7778" + pad + "L" + pad + "20.25" + pad + "," + pad + "3.5" + pad
        + "H" + pad + "40" + pad + "V" + pad + "18"
        + pad + "C" + pad + "42" + pad + "20" + pad + "44" + pad + "22" + pad + "46" + pad + "20" + pad + "S" + pad + "50" + pad + "18" + pad + "52" + pad + "20"
        + pad + "Q" + pad + "54" + pad + "22" + pad + "56" + pad + "20" + pad + "T" + pad + "60" + pad + "20"
        + pad + "A" + pad + "10" + pad + "8" + pad + "15" + pad + "0" + pad + "1" + pad + "72" + pad + "24" + pad + "Z" + pad
    )
    var a = path_from_svg(compact)
    var b = path_from_svg(spaced)
    assert_true(a.eq_bits(b))
    assert_equal(a.hash_bits(), b.hash_bits())

    var sink = CountSink()
    var double_comma = pad + "M" + pad + "0" + pad + "0" + pad + "L" + pad + "10" + pad + "," + pad + "," + pad + "20"
    assert_false(parse_svg_path(double_comma, sink))
    assert_equal(sink.moves, 1)
    assert_equal(sink.lines, 0)

    var nbsp_sink = CountSink()
    var nbsp = pad + chr(0xA0) + "M0 0"
    assert_false(parse_svg_path(nbsp, nbsp_sink))
    assert_equal(nbsp_sink.moves, 0)
    assert_equal(nbsp_sink.lines, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
