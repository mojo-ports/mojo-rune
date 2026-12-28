# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/geometry_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_mermaid.canvas.cut import Point
from rune_mermaid.canvas.geometry import bezier, contains_polygon


def test_an_empty_polygon_contains_nothing() raises:
    var empty = List[Point]()
    assert_false(contains_polygon(empty, Point(0.0, 0.0)))
    var single = List[Point]()
    single.append(Point(0.0, 0.0))
    assert_false(contains_polygon(single, Point(0.0, 0.0)))


def test_polygon_membership_follows_the_even_odd_rule() raises:
    var square: List[Point] = [Point(0.0, 0.0), Point(10.0, 0.0), Point(10.0, 10.0), Point(0.0, 10.0)]
    assert_true(contains_polygon(square, Point(5.0, 5.0)))
    assert_false(contains_polygon(square, Point(15.0, 5.0)))
    assert_false(contains_polygon(square, Point(-1.0, 5.0)))
    var ell: List[Point] = [Point(0.0, 0.0), Point(6.0, 0.0), Point(6.0, 2.0), Point(2.0, 2.0), Point(2.0, 6.0), Point(0.0, 6.0)]
    assert_true(contains_polygon(ell, Point(1.0, 1.0)))
    assert_false(contains_polygon(ell, Point(4.0, 4.0)))


def test_a_cubic_hits_its_ends_and_midpoint() raises:
    var a = Point(0.0, 0.0)
    var c1 = Point(0.0, 4.0)
    var c2 = Point(10.0, 6.0)
    var b = Point(10.0, 10.0)
    assert_equal(bezier(a, c1, c2, b, 0.0), a)
    assert_equal(bezier(a, c1, c2, b, 1.0), b)
    assert_equal(bezier(a, c1, c2, b, 0.5), Point(5.0, 5.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
