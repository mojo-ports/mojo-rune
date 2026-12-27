# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/svg_path_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the two fill_svg cases in svg_path_tests.rs. The other svg_path_tests.rs cases and the
svg_path_fast_tests.rs cases are in test_svg_path.mojo.

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port crates/rune_shape/tests/test_svg_path_fill.mojo
"""
from std.math import abs, isfinite
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.color import Color
from rune_shape.stroke_core import F2, FillRule, LineCap
from rune_shape.stroke_triangulate import triangulate_compound
from rune_shape.path import Path
from rune_shape.shape import Shape, OP_FILL_COMPOUND, OP_STROKE
from rune_shape.svg_path import path_from_svg


def test_shape_svg_builders_match_path_builders_and_support_fill_rules() raises:
    var ring_d = "M 0 0 H 100 V 100 H 0 Z M 25 25 H 75 V 75 H 25 Z"
    var ring_path = path_from_svg(ring_d)

    var nz = Shape().fill_svg(ring_d, Color.WHITE())
    var nz_via_path = Shape().fill_path(ring_path.copy(), Color.WHITE())
    assert_true(nz == nz_via_path)

    var eo = Shape().fill_svg_with(ring_d, FillRule.EvenOdd, Color.WHITE())
    var eo_via_path = Shape().fill_path_with(ring_path.copy(), FillRule.EvenOdd, Color.WHITE())
    assert_true(eo == eo_via_path)
    assert_equal(eo.ops[0].kind, OP_FILL_COMPOUND)
    assert_true(eo.ops[0].rule == FillRule.EvenOdd)
    var mesh = triangulate_compound(eo.ops[0].contours.copy(), eo.ops[0].rule)
    var area: Float32 = 0.0
    for i in range(len(mesh.tris)):
        var t = mesh.tris[i]
        var a = mesh.verts[t.a]
        var b = mesh.verts[t.b]
        var c = mesh.verts[t.c]
        var v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        area += abs(v) * 0.5
    assert_true(abs(area - 7500.0) < 1e-1, "area=" + String(area))

    # Stroke SVG matches stroke_path and supports drawn() trimming.
    var line_d = "M 0 0 H 60 V 40"
    var stroked = Shape().stroke_svg(line_d, 2.0, LineCap.Butt, Color.WHITE())
    assert_true(stroked == Shape().stroke_path(path_from_svg(line_d), 2.0, LineCap.Butt, Color.WHITE()))
    var half = stroked.drawn(0.5)
    assert_equal(half.ops[0].kind, OP_STROKE)
    assert_false(half.ops[0].closed)
    assert_equal(half.ops[0].width, 2.0)
    assert_true(half.ops[0].cap == LineCap.Butt)
    assert_equal(len(half.ops[0].points), 2)
    assert_equal(half.ops[0].points[0][0], 0.0)
    assert_equal(half.ops[0].points[0][1], 0.0)
    assert_equal(half.ops[0].points[1][0], 50.0)
    assert_equal(half.ops[0].points[1][1], 0.0)

    # Empty or degenerate SVG strings produce empty shapes without panicking.
    var empty = (
        Shape().fill_svg("", Color.WHITE())
        .fill_svg_with("M 0 0 L 10 10", FillRule.EvenOdd, Color.WHITE())
        .stroke_svg("not-a-path", 2.0, LineCap.Round, Color.WHITE())
        .stroke_svg("M 0 0 L 10 0", 0.0, LineCap.Round, Color.WHITE())
    )
    assert_true(empty.is_empty())


def test_real_world_icon_path_parses_completely_through_shared_sink() raises:
    # GitHub mark path combining M, C, c, s, A and tight negative/decimal separators.
    var octocat = (
        "M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8"
    )
    var path = path_from_svg(octocat)
    assert_equal(len(path.subpaths), 1)
    assert_true(len(path.subpaths[0].points) > 20)
    for i in range(len(path.subpaths[0].points)):
        var p = path.subpaths[0].points[i]
        assert_true(isfinite(p[0]) and isfinite(p[1]))
    var shape = Shape().fill_svg(octocat, Color.WHITE())
    assert_false(shape.is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
