# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/shape_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Geometry half of the shape tests: outlines, sizes and boundary points. The drawing tests
(`every_shape_stays_in_its_box_and_holds_its_label` and the cylinder test) wait for `draw`."""
from std.testing import TestSuite, assert_true
from rune_mermaid.canvas.cut import Point
from rune_mermaid.canvas.shape import (
    NODE_SHAPE_COUNT, S_TRIANGLE, boundary, node_size, outline,
)


def _inside(p: Point, c: Point, s: Point, slack: Float32) -> Bool:
    return abs(p[0] - c[0]) <= s[0] / 2.0 + slack and abs(p[1] - c[1]) <= s[1] / 2.0 + slack


def test_every_outline_stays_in_its_box() raises:
    var c = Point(100.0, 80.0)
    for shape in range(NODE_SHAPE_COUNT):
        var size = node_size(shape, Point(80.0, 18.0))
        var poly = outline(shape, c, size)
        assert_true(len(poly) >= 3)
        for p in poly:
            assert_true(_inside(p, c, size, 0.5))


def test_boundary_points_stay_on_or_in_the_box() raises:
    var c = Point(0.0, 0.0)
    var towards = List[Point]()
    towards.append(Point(0.0, 200.0))
    towards.append(Point(0.0, -200.0))
    towards.append(Point(200.0, 0.0))
    towards.append(Point(-150.0, 90.0))
    for shape in range(NODE_SHAPE_COUNT):
        var size = node_size(shape, Point(80.0, 18.0))
        for toward in towards:
            var b = boundary(shape, c, size, toward)
            assert_true(_inside(b, c, size, 0.5))
            assert_true(abs(b[0]) + abs(b[1]) > 3.0)


def test_a_ray_leaves_a_triangle_on_its_slanted_side() raises:
    var size = Point(100.0, 60.0)
    var b = boundary(S_TRIANGLE, Point(0.0, 0.0), size, Point(0.0, -100.0))
    assert_true(abs(b[1] + 30.0) < 1e-3)
    b = boundary(S_TRIANGLE, Point(0.0, 0.0), size, Point(100.0, -60.0))
    assert_true(b[0] < 50.0 and b[0] > 0.0 and b[1] > -30.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
