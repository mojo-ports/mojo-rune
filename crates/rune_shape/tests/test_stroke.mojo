# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Basic stroke expansion checks (the exhaustive check is the Rust golden diff).

Run: pixi run mojo run --Werror -I shape_stroke -I alloc shape_stroke/test_stroke.mojo
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_shape.stroke_core import F2, StrokeStyle, LineCap, LineJoin, normalize_dash_array
from rune_shape.stroke_expand import expand_stroke


def _pts2() -> List[F2]:
    var p = List[F2]()
    p.append(F2(0.0, 0.0))
    p.append(F2(10.0, 0.0))
    return p^


def test_invalid_inputs_are_empty() raises:
    var r = expand_stroke(_pts2(), False, 0.0, StrokeStyle())
    assert_equal(len(r[1]), 0)
    var one = List[F2]()
    one.append(F2(0.0, 0.0))
    assert_equal(len(expand_stroke(one, False, 2.0, StrokeStyle())[1]), 0)


def test_butt_segment_is_two_triangles() raises:
    var r = expand_stroke(_pts2(), False, 2.0, StrokeStyle().with_cap(LineCap.Butt))
    assert_equal(len(r[0]), 4)
    assert_equal(len(r[1]), 2)


def test_miter_corner_single_shared_vertices() raises:
    var p = _pts2()
    p.append(F2(10.0, 10.0))
    var r = expand_stroke(p, False, 2.0, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter))
    assert_equal(len(r[1]), 4)


def test_dash_normalization() raises:
    var d: List[Float32] = [3.0]
    assert_equal(len(normalize_dash_array(d)), 2)
    var z: List[Float32] = [0.0, 0.0]
    assert_equal(len(normalize_dash_array(z)), 0)
    var neg: List[Float32] = [1.0, -1.0]
    assert_equal(len(normalize_dash_array(neg)), 0)


def test_dashed_produces_pieces() raises:
    var d: List[Float32] = [2.0, 2.0]
    var r = expand_stroke(_pts2(), False, 1.0, StrokeStyle().with_cap(LineCap.Butt).with_dash_array(d))
    assert_true(len(r[1]) >= 4)


def test_closed_square_ring() raises:
    var p = List[F2]()
    p.append(F2(0.0, 0.0))
    p.append(F2(10.0, 0.0))
    p.append(F2(10.0, 10.0))
    p.append(F2(0.0, 10.0))
    var r = expand_stroke(p, True, 2.0, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter))
    assert_true(len(r[1]) >= 8)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
