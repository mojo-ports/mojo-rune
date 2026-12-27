# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/simple_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of stroke/simple_fast_tests.rs.

Differences: the Rust tests inspect pooled scratch (capacity and pointer identity of the five trace
Vecs, `heap_bytes`, `trim_retained`, `clear_all`), a thread-local scratch with re-entrancy
fallback, and unwind recovery via catch_unwind. This port has no scratch pools and no unwinding, so
those assertions have no counterpart. The remaining behaviour is ported: results on reused calls,
the 2D grid path, multi-loop and rejection cases, and the hybrid end-to-end result.

Deviations recorded for step 77 (scratch and pool tests, not ported: the port has no pools or
thread-locals, scratch is per call, and stroke output is unaffected): this file's 2 heap_bytes and
unwind tests; contour pool (2) in stroke/contours.rs; hybrid scratch (2) in stroke/hybrid.rs;
ribbon scratch (1) in stroke/ribbon.rs; the stroke_fast TLS trim test.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_shape/tests/test_stroke_simple_fast.mojo
"""
from std.math import cos, sin, inf
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.stroke_core import F2, Tri, LineCap, LineJoin, StrokeStyle
from rune_shape.stroke_simple import traced_aa_boundary_is_simple, boundary_is_simple
from rune_shape.stroke_expand import expand_stroke, expand_stroke_with_stats, MODE_HYBRID

comptime TAU32: Float32 = 6.2831855


def make_annulus(n: Int, r_outer: Float32, r_inner: Float32) -> Tuple[List[F2], List[Tri]]:
    var verts = List[F2]()
    for i in range(n):
        var a = TAU32 * Float32(i) / Float32(n)
        verts.append(F2(r_outer * cos(a), r_outer * sin(a)))
    for i in range(n):
        var a = TAU32 * Float32(i) / Float32(n)
        verts.append(F2(r_inner * cos(a), r_inner * sin(a)))
    var tris = List[Tri]()
    for k in range(n):
        var kn = (k + 1) % n
        var o0 = k
        var o1 = kn
        var i0 = n + k
        var i1 = n + kn
        tris.append(Tri(o0, o1, i1, UInt32(0b001)))
        tris.append(Tri(o0, i1, i0, UInt32(0b010)))
    return (verts^, tris^)


def f2s(*v: Float32) -> List[F2]:
    var l = List[F2]()
    for i in range(0, len(v), 2):
        l.append(F2(v[i], v[i + 1]))
    return l^


def tris1(a: Int, b: Int, c: Int, mask: UInt32) -> List[Tri]:
    var l = List[Tri]()
    l.append(Tri(a, b, c, mask))
    return l^


def test_traced_aa_boundary_reuses_state_across_calls() raises:
    # Upstream: repeated identical and smaller meshes reuse the same scratch with no stale state.
    var ann = make_annulus(8, 20.0, 10.0)
    assert_true(traced_aa_boundary_is_simple(ann[0], ann[1]))
    assert_true(traced_aa_boundary_is_simple(ann[0], ann[1]))
    var tv = f2s(0.0, 0.0, 10.0, 0.0, 0.0, 10.0)
    assert_true(traced_aa_boundary_is_simple(tv, tris1(0, 1, 2, UInt32(0b111))))


def test_traced_aa_boundary_handles_grid_path_multi_loop_and_rejections() raises:
    # Above DIRECT_PAIR_MAX_V (24) so the 2D spatial hash grid executes too.
    var ann = make_annulus(32, 40.0, 20.0)
    var outer = List[Int]()
    var inner = List[Int]()
    for k in range(32):
        outer.append(k)
    for k in range(32):
        inner.append(32 + (32 - k) % 32)
    assert_true(traced_aa_boundary_is_simple(ann[0], ann[1]))
    assert_true(boundary_is_simple(ann[0], outer, inner))

    # Mixed interior (unflagged) and AA edges forming a quad.
    var quad_v = f2s(0.0, 0.0, 8.0, 0.0, 8.0, 8.0, 0.0, 8.0)
    var quad_t = List[Tri]()
    quad_t.append(Tri(0, 1, 2, UInt32(0b011)))
    quad_t.append(Tri(0, 2, 3, UInt32(0b110)))
    quad_t.append(Tri(0, 1, 2, UInt32(0b000)))
    assert_true(traced_aa_boundary_is_simple(quad_v, quad_t))

    # Rejections across the early-exit paths; none may leak state into the next call.
    assert_false(traced_aa_boundary_is_simple(List[F2](), List[Tri]()))
    assert_false(traced_aa_boundary_is_simple(quad_v, tris1(0, 1, 2, UInt32(0b001))))
    assert_false(traced_aa_boundary_is_simple(quad_v, tris1(0, 0, 1, UInt32(0b001))))
    var two_same = List[Tri]()
    two_same.append(Tri(0, 1, 2, UInt32(0b001)))
    two_same.append(Tri(0, 2, 3, UInt32(0b001)))
    assert_false(traced_aa_boundary_is_simple(quad_v, two_same))
    var two_rev = List[Tri]()
    two_rev.append(Tri(0, 2, 1, UInt32(0b001)))
    two_rev.append(Tri(1, 2, 3, UInt32(0b001)))
    assert_false(traced_aa_boundary_is_simple(quad_v, two_rev))
    var mixed = List[Tri]()
    mixed.append(Tri(0, 1, 2, UInt32(0b011)))
    mixed.append(Tri(2, 3, 0, UInt32(0b001)))
    assert_false(traced_aa_boundary_is_simple(quad_v, mixed))
    var three = List[Tri]()
    three.append(Tri(0, 1, 2, UInt32(0b001)))
    three.append(Tri(1, 0, 2, UInt32(0b001)))
    three.append(Tri(2, 3, 0, UInt32(0b001)))
    assert_false(traced_aa_boundary_is_simple(quad_v, three))

    # CW-only triangle, collinear zero-area triangle, and two disjoint CCW outer triangles.
    var cw_v = f2s(0.0, 0.0, 0.0, 10.0, 10.0, 0.0)
    assert_false(traced_aa_boundary_is_simple(cw_v, tris1(0, 1, 2, UInt32(0b111))))
    var flat_v = f2s(0.0, 0.0, 5.0, 0.0, 10.0, 0.0)
    assert_false(traced_aa_boundary_is_simple(flat_v, tris1(0, 1, 2, UInt32(0b111))))
    var two_ccw_v = f2s(0.0, 0.0, 4.0, 0.0, 0.0, 4.0, 10.0, 0.0, 14.0, 0.0, 10.0, 4.0)
    var two_ccw_t = List[Tri]()
    two_ccw_t.append(Tri(0, 1, 2, UInt32(0b111)))
    two_ccw_t.append(Tri(3, 4, 5, UInt32(0b111)))
    assert_false(traced_aa_boundary_is_simple(two_ccw_v, two_ccw_t))

    # Valid follow-up after every rejection succeeds cleanly.
    var ok_v = f2s(0.0, 0.0, 10.0, 0.0, 0.0, 10.0)
    assert_true(traced_aa_boundary_is_simple(ok_v, tris1(0, 1, 2, UInt32(0b111))))


def ring1024(cx: Float32, cy: Float32, r: Float32) -> List[F2]:
    var l = List[F2]()
    for i in range(1024):
        var ang = TAU32 * Float32(i) / 1024.0
        l.append(F2(cx + r * cos(ang), cy + r * sin(ang)))
    return l^


def _has_output(pts: List[F2], closed: Bool, cap: LineCap, join: LineJoin) -> Bool:
    var style = StrokeStyle().with_cap(cap).with_join(join)
    var r = expand_stroke(pts, closed, 4.0, style)
    return len(r[0]) > 0 and len(r[1]) > 0


def test_stroke_end_to_end_hybrid_and_degenerate_inputs_are_repeatable() raises:
    # Simple triangle inputs for each cap/join combination produce output.
    var pts = f2s(0.0, 0.0, 40.0, 0.0, 40.0, 30.0, 0.0, 30.0)
    assert_true(_has_output(pts, False, LineCap.Butt, LineJoin.Miter))
    assert_true(_has_output(pts, False, LineCap.Round, LineJoin.Round))
    assert_true(_has_output(pts, True, LineCap.Square, LineJoin.Bevel))

    # Hybrid path (>= MIN_HYBRID_SEGS = 16) with a localized radial spike on a closed 1024-gon;
    # a repeated call returns an identical mesh.
    var hp = ring1024(326.0, 344.0, 200.0)
    hp[0] = F2(hp[0][0] + 20.0, hp[0][1])
    var miter = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter)
    var a = expand_stroke_with_stats(hp, True, 2.66, miter)
    assert_equal(a[2].mode, MODE_HYBRID)
    assert_true(len(a[0]) > 0 and len(a[1]) > 0)
    var b = expand_stroke_with_stats(hp, True, 2.66, miter)
    assert_equal(b[2].mode, MODE_HYBRID)
    assert_equal(len(a[0]), len(b[0]))
    assert_equal(len(a[1]), len(b[1]))
    for i in range(len(a[0])):
        assert_true(a[0][i][0] == b[0][i][0] and a[0][i][1] == b[0][i][1])
    for i in range(len(a[1])):
        assert_equal(a[1][i].a, b[1][i].a)
        assert_equal(a[1][i].b, b[1][i].b)
        assert_equal(a[1][i].c, b[1][i].c)

    # Degenerate zero-length and empty polylines stay safe.
    var empty = List[F2]()
    var e = expand_stroke(empty, False, 4.0, StrokeStyle())
    assert_equal(len(e[0]), 0)
    assert_equal(len(e[1]), 0)
    var zl = f2s(5.0, 5.0, 5.0, 5.0)
    var z = expand_stroke(zl, False, 4.0, StrokeStyle())
    assert_equal(len(z[0]) == 0, len(z[1]) == 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
