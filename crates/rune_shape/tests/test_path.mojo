# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/path_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Focused path builder, arc, bounds, and arc-length sampling checks.

Run from the repository root:
    pixi run mojo run --Werror -I shape shape/test_path.mojo
"""
from std.testing import assert_equal, assert_true, TestSuite
from std.math import inf, nan
from rune_shape.path import Path, V2


def _near(a: Float32, b: Float32, eps: Float32) raises:
    assert_true(abs(a - b) <= eps)


def test_empty_square_and_sample_boundaries() raises:
    var empty = Path.new()
    assert_true(empty.is_empty())
    assert_equal(empty.length(), 0.0)
    assert_true(not empty.bounds())
    assert_true(not empty.sample_at(0.0))

    var square_points: List[V2] = [V2(0.0, 0.0), V2(10.0, 0.0), V2(10.0, 10.0), V2(0.0, 10.0)]
    var square = Path.new().polygon(square_points^)
    _near(square.length(), 40.0, 1e-5)
    var bounds = square.bounds().value()
    assert_equal(bounds[0], 0.0)
    assert_equal(bounds[1], 0.0)
    assert_equal(bounds[2], 10.0)
    assert_equal(bounds[3], 10.0)

    var top = square.sample_at(5.0).value()
    _near(top.point[0], 5.0, 1e-5)
    _near(top.point[1], 0.0, 1e-5)
    _near(top.angle, 0.0, 1e-5)
    var closing = square.sample_at(35.0).value()
    _near(closing.point[0], 0.0, 1e-5)
    _near(closing.point[1], 5.0, 1e-5)
    _near(closing.angle, -1.5707963, 1e-5)
    assert_true(not square.sample_at(-0.001))
    assert_true(not square.sample_at(40.001))
    assert_true(not square.sample_at(nan[DType.float32]()))
    assert_true(not square.sample_at(inf[DType.float32]()))
    assert_true(not square.sample_at(-inf[DType.float32]()))


def test_multiple_subpaths_do_not_count_move_distance() raises:
    var path = (
        Path.new().move_to(V2(0.0, 0.0)).line_to(V2(10.0, 0.0)).move_to(V2(100.0, 50.0)).line_to(V2(100.0, 70.0))
    )
    _near(path.length(), 30.0, 1e-5)
    var sample = path.sample_at(20.0).value()
    _near(sample.point[0], 100.0, 1e-5)
    _near(sample.point[1], 60.0, 1e-5)
    _near(sample.angle, 1.5707963, 1e-5)


def test_circular_arc_direction_and_invalid_inputs() raises:
    var arc = Path.arc(V2(100.0, 100.0), 50.0, -1.5707963, 0.0)
    assert_true(not arc.is_empty())
    _near(arc.length(), 50.0 * 1.5707963, 0.25)
    var start = arc.sample_at(0.0).value()
    _near(start.point[0], 100.0, 1e-4)
    _near(start.point[1], 50.0, 1e-4)
    assert_true(start.tangent[0] > 0.99 and abs(start.tangent[1]) < 0.1)
    var end = arc.sample_at(arc.length()).value()
    _near(end.point[0], 150.0, 1e-4)
    _near(end.point[1], 100.0, 1e-4)
    assert_true(end.tangent[1] > 0.99)

    assert_true(Path.arc(V2(0.0), 0.0, 0.0, 3.1415926).is_empty())
    assert_true(Path.arc(V2(0.0), -1.0, 0.0, 3.1415926).is_empty())
    assert_true(Path.arc(V2(nan[DType.float32](), 0.0), 10.0, 0.0, 1.0).is_empty())


def test_bezier_builders_append_flattened_points() raises:
    var quad = Path.new().move_to(V2(0.0)).quad_to(V2(5.0, 10.0), V2(10.0, 0.0))
    var cubic = Path.new().move_to(V2(0.0)).cubic_to(V2(0.0, 10.0), V2(10.0, 10.0), V2(10.0, 0.0))
    assert_true(len(quad.subpaths[0].points) > 2)
    assert_true(len(cubic.subpaths[0].points) > 2)
    _near(quad.subpaths[0].points[len(quad.subpaths[0].points) - 1][0], 10.0, 1e-5)
    _near(cubic.subpaths[0].points[len(cubic.subpaths[0].points) - 1][1], 0.0, 1e-5)


def test_move_after_close_starts_at_previous_endpoint() raises:
    var path = Path.new().move_to(V2(1.0, 2.0)).line_to(V2(4.0, 2.0)).close().line_to(V2(4.0, 5.0))
    assert_equal(len(path.subpaths), 2)
    assert_equal(path.subpaths[1].points[0], V2(4.0, 2.0))
    assert_equal(path.subpaths[1].points[1], V2(4.0, 5.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
