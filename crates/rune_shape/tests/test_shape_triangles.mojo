# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/shape_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the Shape-independent cases in shape_tests.rs: triangulate, triangulate_compound and
Path only. The cases that build a Shape (ops, drawn, trimmed, overlaps, rect, triangles, crisp
builders, SVG, gradient arena, packed op size, retained bytes) are not in this file.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_shape/tests/test_shape_triangles.mojo
"""
from std.math import cos, sin, abs
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.stroke_core import F2, Tri, FillRule
from rune_shape.stroke_triangulate import triangulate, triangulate_compound
from rune_shape.path import Path, V2

comptime TAU32: Float32 = 6.2831855
comptime FRAC_PI_2_32: Float32 = 1.5707964


def area(pts: List[F2], tris: List[Tri]) -> Float64:
    var total = Float64(0.0)
    for i in range(len(tris)):
        var t = tris[i]
        var a = pts[t.a]
        var b = pts[t.b]
        var c = pts[t.c]
        var v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        total += Float64(abs(v)) * 0.5
    return total


def popcount3(m: UInt32) -> Int:
    return Int(m & 1) + Int((m >> 1) & 1) + Int((m >> 2) & 1)


def aa_edge_count(tris: List[Tri]) -> Int:
    var n = 0
    for i in range(len(tris)):
        n += popcount3(tris[i].mask)
    return n


def owns(p: F2, u: F2, v: F2, w: F2) -> Bool:
    var swap = u[0] > v[0] or (u[0] == v[0] and u[1] > v[1])
    var lo = v if swap else u
    var hi = u if swap else v
    var ex = hi[0] - lo[0]
    var ey = hi[1] - lo[1]
    var side = ex * (w[1] - lo[1]) - ey * (w[0] - lo[0])
    var val = ex * (p[1] - lo[1]) - ey * (p[0] - lo[0])
    if side > 0.0:
        return val >= 0.0
    return val < 0.0


def point_in_tri(p: F2, a: F2, b: F2, c: F2) -> Bool:
    return owns(a, b, c, p) and owns(b, c, a, p) and owns(c, a, b, p)


def hits_at(verts: List[F2], tris: List[Tri], p: F2) -> Int:
    var n = 0
    for i in range(len(tris)):
        var t = tris[i]
        if point_in_tri(p, verts[t.a], verts[t.b], verts[t.c]):
            n += 1
    return n


def pts(*v: Float32) -> List[F2]:
    var l = List[F2]()
    for i in range(0, len(v), 2):
        l.append(F2(v[i], v[i + 1]))
    return l^


def rect_cw(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[F2]:
    return pts(x0, y0, x1, y0, x1, y1, x0, y1)


def rect_ccw(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[F2]:
    return pts(x0, y0, x0, y1, x1, y1, x1, y0)


def pentagram(cx: Float32, cy: Float32, r: Float32) -> List[F2]:
    var order = List[Int]()
    order.append(0)
    order.append(2)
    order.append(4)
    order.append(1)
    order.append(3)
    var l = List[F2]()
    for j in range(5):
        var k = order[j]
        var a = Float32(k) * TAU32 / 5.0 - FRAC_PI_2_32
        l.append(F2(cx + cos(a) * r, cy + sin(a) * r))
    return l^


def contours2(var a: List[F2], var b: List[F2]) -> List[List[F2]]:
    var cs = List[List[F2]]()
    cs.append(a^)
    cs.append(b^)
    return cs^


def test_concave_polygon_triangulates_to_its_area_with_boundary_edges_marked() raises:
    # An L shape, clockwise in y-down screen space.
    var l = pts(0.0, 0.0, 20.0, 0.0, 20.0, 10.0, 10.0, 10.0, 10.0, 30.0, 0.0, 30.0)
    var tris = triangulate(l)
    assert_equal(len(tris), 4)
    assert_true(abs(area(l, tris) - 400.0) < 1e-3)
    assert_equal(aa_edge_count(tris), 6)


def test_waveform_envelope_triangulates_completely() raises:
    var top = List[F2]()
    for i in range(200):
        var x = Float32(i)
        top.append(F2(x, 20.0 - abs(sin(x * 0.2)) * 18.0 - 1.0))
    var env = List[F2]()
    for i in range(200):
        env.append(top[i])
    for j in range(200):
        var p = top[199 - j]
        env.append(F2(p[0], 40.0 - p[1]))
    var tris = triangulate(env)
    assert_equal(len(tris), len(env) - 2)
    var exact = Float64(0.0)
    var n = len(env)
    for i in range(n):
        var a = env[i]
        var b = env[(i + 1) % n]
        exact += Float64(a[0]) * Float64(b[1]) - Float64(b[0]) * Float64(a[1])
    exact = abs(exact) * 0.5
    assert_true(abs(area(env, tris) - exact) < exact * 1e-3)


def test_curves_flatten_within_tolerance_and_end_on_their_points() raises:
    var p = Path.new().move_to(V2(0.0, 0.0)).cubic_to(V2(0.0, 50.0), V2(100.0, 50.0), V2(100.0, 0.0)).close()
    ref s = p.subpaths[0]
    assert_true(s.closed)
    var last = s.points[len(s.points) - 1]
    assert_true(last[0] == 100.0 and last[1] == 0.0)
    var mid = s.points[len(s.points) // 2]
    assert_true(abs(mid[1] - 37.5) < 1.0)


def test_compound_frame_cuts_transparent_hole_and_leaves_bridges_unmarked() raises:
    var cs = contours2(rect_cw(0.0, 0.0, 200.0, 200.0), rect_ccw(50.0, 50.0, 150.0, 150.0))
    var m = triangulate_compound(cs, FillRule.NonZero)
    assert_true(abs(area(m.verts, m.tris) - 30000.0) < 1e-2)
    assert_equal(hits_at(m.verts, m.tris, F2(100.0, 100.0)), 0)
    assert_equal(hits_at(m.verts, m.tris, F2(25.0, 100.0)), 1)
    assert_equal(hits_at(m.verts, m.tris, F2(175.0, 100.0)), 1)
    assert_equal(hits_at(m.verts, m.tris, F2(100.0, 25.0)), 1)
    assert_equal(hits_at(m.verts, m.tris, F2(100.0, 175.0)), 1)
    assert_equal(aa_edge_count(m.tris), 8)
    for i in range(len(m.tris)):
        var t = m.tris[i]
        var ids = List[Int]()
        ids.append(t.a)
        ids.append(t.b)
        ids.append(t.c)
        var bits = List[UInt32]()
        bits.append(UInt32(1))
        bits.append(UInt32(2))
        bits.append(UInt32(4))
        for e in range(3):
            var u = ids[e]
            var v = ids[(e + 1) % 3]
            var ou = m.verts[u][0] == 0.0 or m.verts[u][0] == 200.0 or m.verts[u][1] == 0.0 or m.verts[u][1] == 200.0
            var ov = m.verts[v][0] == 0.0 or m.verts[v][0] == 200.0 or m.verts[v][1] == 0.0 or m.verts[v][1] == 200.0
            if ou != ov:
                assert_equal(t.mask & bits[e], UInt32(0))


def test_same_winding_inner_ring_fills_under_nonzero_and_cuts_hole_under_evenodd() raises:
    var cs = contours2(rect_cw(0.0, 0.0, 100.0, 100.0), rect_cw(25.0, 25.0, 75.0, 75.0))
    var mn = triangulate_compound(cs, FillRule.NonZero)
    assert_true(abs(area(mn.verts, mn.tris) - 10000.0) < 1e-2)
    assert_equal(hits_at(mn.verts, mn.tris, F2(50.0, 50.0)), 1)
    assert_equal(aa_edge_count(mn.tris), 4)
    var me = triangulate_compound(cs, FillRule.EvenOdd)
    assert_true(abs(area(me.verts, me.tris) - 7500.0) < 1e-2)
    assert_equal(hits_at(me.verts, me.tris, F2(50.0, 50.0)), 0)
    assert_equal(hits_at(me.verts, me.tris, F2(10.0, 50.0)), 1)
    assert_equal(aa_edge_count(me.tris), 8)


def test_multiple_holes_and_concave_outer_visibility_triangulate_cleanly() raises:
    var u_outer = pts(
        0.0, 0.0, 100.0, 0.0, 100.0, 80.0, 120.0, 80.0,
        120.0, 0.0, 220.0, 0.0, 220.0, 160.0, 0.0, 160.0,
    )
    var cs = List[List[F2]]()
    cs.append(u_outer^)
    cs.append(rect_ccw(20.0, 20.0, 70.0, 60.0))
    cs.append(rect_ccw(150.0, 20.0, 200.0, 60.0))
    cs.append(rect_ccw(60.0, 100.0, 160.0, 140.0))
    var expected = (220.0 * 160.0 - 20.0 * 80.0) - (50.0 * 40.0 + 50.0 * 40.0 + 100.0 * 40.0)
    var m = triangulate_compound(cs, FillRule.NonZero)
    assert_true(abs(area(m.verts, m.tris) - expected) < 1e-1)
    assert_equal(hits_at(m.verts, m.tris, F2(45.0, 40.0)), 0)
    assert_equal(hits_at(m.verts, m.tris, F2(175.0, 40.0)), 0)
    assert_equal(hits_at(m.verts, m.tris, F2(110.0, 120.0)), 0)
    assert_equal(hits_at(m.verts, m.tris, F2(110.0, 40.0)), 0)
    assert_equal(hits_at(m.verts, m.tris, F2(10.0, 40.0)), 1)
    assert_equal(hits_at(m.verts, m.tris, F2(110.0, 90.0)), 1)
    assert_equal(aa_edge_count(m.tris), 8 + 4 + 4 + 4)


def test_nested_island_inside_hole_and_four_level_bullseye() raises:
    var expected = (200.0 * 200.0 - 160.0 * 160.0) + (120.0 * 120.0 - 60.0 * 60.0)
    for rule_i in range(2):
        var rule = FillRule.NonZero if rule_i == 0 else FillRule.EvenOdd
        var cs = List[List[F2]]()
        cs.append(rect_cw(0.0, 0.0, 200.0, 200.0))
        cs.append(rect_ccw(20.0, 20.0, 180.0, 180.0))
        cs.append(rect_cw(40.0, 40.0, 160.0, 160.0))
        cs.append(rect_ccw(70.0, 70.0, 130.0, 130.0))
        var m = triangulate_compound(cs, rule)
        assert_true(abs(area(m.verts, m.tris) - expected) < 1e-1)
        assert_equal(hits_at(m.verts, m.tris, F2(10.0, 100.0)), 1)
        assert_equal(hits_at(m.verts, m.tris, F2(30.0, 100.0)), 0)
        assert_equal(hits_at(m.verts, m.tris, F2(55.0, 100.0)), 1)
        assert_equal(hits_at(m.verts, m.tris, F2(100.0, 100.0)), 0)
        assert_equal(aa_edge_count(m.tris), 16)


def test_self_crossing_pentagram_star_respects_nonzero_and_evenodd() raises:
    var star = List[List[F2]]()
    star.append(pentagram(100.0, 100.0, 80.0))
    var mn = triangulate_compound(star, FillRule.NonZero)
    var me = triangulate_compound(star, FillRule.EvenOdd)
    assert_equal(hits_at(mn.verts, mn.tris, F2(100.0, 100.0)), 1)
    assert_equal(hits_at(mn.verts, mn.tris, F2(100.0, 35.0)), 1)
    assert_equal(aa_edge_count(mn.tris), 10)
    assert_equal(hits_at(me.verts, me.tris, F2(100.0, 100.0)), 0)
    assert_equal(hits_at(me.verts, me.tris, F2(100.0, 35.0)), 1)
    assert_equal(aa_edge_count(me.tris), 15)
    assert_true(area(mn.verts, mn.tris) > area(me.verts, me.tris) + 1000.0)


def test_self_intersecting_zero_net_area_bowtie_and_figure_eight_fill_both_lobes() raises:
    var bowtie = List[List[F2]]()
    bowtie.append(pts(0.0, 0.0, 30.0, 30.0, 30.0, 0.0, 0.0, 30.0))
    for rule_i in range(2):
        var rule = FillRule.NonZero if rule_i == 0 else FillRule.EvenOdd
        var m = triangulate_compound(bowtie, rule)
        assert_true(abs(area(m.verts, m.tris) - 450.0) < 1e-2)
        assert_equal(hits_at(m.verts, m.tris, F2(5.0, 15.0)), 1)
        assert_equal(hits_at(m.verts, m.tris, F2(25.0, 15.0)), 1)
        assert_equal(hits_at(m.verts, m.tris, F2(15.0, 5.0)), 0)
        assert_equal(hits_at(m.verts, m.tris, F2(15.0, 25.0)), 0)
        assert_equal(aa_edge_count(m.tris), 6)
    var pinched = List[List[F2]]()
    pinched.append(pts(0.0, 0.0, 15.0, 15.0, 30.0, 0.0, 30.0, 30.0, 15.0, 15.0, 0.0, 30.0))
    for rule_i in range(2):
        var rule = FillRule.NonZero if rule_i == 0 else FillRule.EvenOdd
        var m = triangulate_compound(pinched, rule)
        assert_true(abs(area(m.verts, m.tris) - 450.0) < 1e-2)
        assert_equal(hits_at(m.verts, m.tris, F2(5.0, 15.0)), 1)
        assert_equal(hits_at(m.verts, m.tris, F2(25.0, 15.0)), 1)


def test_overlapping_contours_merge_under_nonzero_and_xor_under_evenodd() raises:
    var cs = contours2(rect_cw(0.0, 0.0, 100.0, 100.0), rect_cw(50.0, 50.0, 150.0, 150.0))
    var mn = triangulate_compound(cs, FillRule.NonZero)
    assert_true(abs(area(mn.verts, mn.tris) - 17500.0) < 1e-1)
    assert_equal(hits_at(mn.verts, mn.tris, F2(75.0, 75.0)), 1)
    assert_equal(aa_edge_count(mn.tris), 8)
    var me = triangulate_compound(cs, FillRule.EvenOdd)
    assert_true(abs(area(me.verts, me.tris) - 15000.0) < 1e-1)
    assert_equal(hits_at(me.verts, me.tris, F2(75.0, 75.0)), 0)
    assert_equal(hits_at(me.verts, me.tris, F2(25.0, 25.0)), 1)
    assert_equal(hits_at(me.verts, me.tris, F2(125.0, 125.0)), 1)


def test_compound_edges_handle_degenerate_non_finite_and_closing_vertex() raises:
    # Empty / degenerate / non-finite contours produce no triangles.
    var nan32 = Float32(0.0) / Float32(0.0)
    var inf32 = Float32(1.0) / Float32(0.0)
    var degenerate = List[List[F2]]()
    degenerate.append(pts(0.0, 0.0, 10.0, 0.0, 20.0, 0.0))
    degenerate.append(pts(0.0, 0.0, 10.0, 10.0, 20.0, 20.0))
    degenerate.append(pts(0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 10.0, 0.0))
    degenerate.append(pts(nan32, 0.0, 10.0, 0.0, 10.0, 10.0))
    degenerate.append(pts(inf32, 0.0, 10.0, 0.0, 10.0, 10.0))
    var md = triangulate_compound(degenerate, FillRule.NonZero)
    assert_equal(len(md.tris), 0)
    # Duplicate closing vertex matches the clean polygon.
    var closed_dup = List[List[F2]]()
    closed_dup.append(pts(0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0, 0.0, 0.0))
    var mc = triangulate_compound(closed_dup, FillRule.NonZero)
    assert_true(abs(area(mc.verts, mc.tris) - 100.0) < 1e-2)


def test_curved_bezier_ring_and_touching_hole_triangulate_without_overlap() raises:
    var k = Float32(40.0) * 0.5522848
    # Outer circle (radius 40, clockwise in y-down), flattened from the same four cubics.
    var ring = Path.new().move_to(V2(90.0, 50.0)).cubic_to(V2(90.0, 50.0 + k), V2(50.0 + k, 90.0), V2(50.0, 90.0)).cubic_to(V2(50.0 - k, 90.0), V2(10.0, 50.0 + k), V2(10.0, 50.0)).cubic_to(V2(10.0, 50.0 - k), V2(50.0 - k, 10.0), V2(50.0, 10.0)).cubic_to(V2(50.0 + k, 10.0), V2(90.0, 50.0 - k), V2(90.0, 50.0)).close()
    var inner_r = Float32(20.0)
    var ki = inner_r * 0.5522848
    ring = ring^.move_to(V2(50.0 + inner_r, 50.0)).cubic_to(V2(50.0 + inner_r, 50.0 - ki), V2(50.0 + ki, 50.0 - inner_r), V2(50.0, 50.0 - inner_r)).cubic_to(V2(50.0 - ki, 50.0 - inner_r), V2(50.0 - inner_r, 50.0 - ki), V2(50.0 - inner_r, 50.0)).cubic_to(V2(50.0 - inner_r, 50.0 + ki), V2(50.0 - ki, 50.0 + inner_r), V2(50.0, 50.0 + inner_r)).cubic_to(V2(50.0 + ki, 50.0 + inner_r), V2(50.0 + inner_r, 50.0 + ki), V2(50.0 + inner_r, 50.0)).close()
    var contours = List[List[F2]]()
    for s in range(len(ring.subpaths)):
        var c = List[F2]()
        for q in range(len(ring.subpaths[s].points)):
            var p = ring.subpaths[s].points[q]
            c.append(F2(Float32(p[0]), Float32(p[1])))
        contours.append(c^)
    var mr = triangulate_compound(contours, FillRule.NonZero)
    var expected = 3.14159265 * (40.0 * 40.0 - 20.0 * 20.0)
    assert_true(abs(area(mr.verts, mr.tris) - expected) < 40.0)
    assert_equal(hits_at(mr.verts, mr.tris, F2(50.0, 50.0)), 0)
    assert_equal(hits_at(mr.verts, mr.tris, F2(80.0, 50.0)), 1)

    var touching = List[List[F2]]()
    touching.append(rect_cw(0.0, 0.0, 100.0, 100.0))
    touching.append(pts(50.0, 0.0, 25.0, 50.0, 50.0, 75.0, 75.0, 50.0))
    var mt = triangulate_compound(touching, FillRule.EvenOdd)
    assert_equal(hits_at(mt.verts, mt.tris, F2(50.0, 40.0)), 0)
    assert_equal(hits_at(mt.verts, mt.tris, F2(10.0, 50.0)), 1)
    assert_equal(hits_at(mt.verts, mt.tris, F2(90.0, 50.0)), 1)
    var hole_area = 0.5 * 50.0 * 75.0
    assert_true(abs(area(mt.verts, mt.tris) - (10000.0 - hole_area)) < 1e-1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
