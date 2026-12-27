# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/area_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of area_tests.rs (Arc identity / Shape-op assertions are not ported: no Arc, no Shape).

Run: pixi run mojo run --Werror -I shape_stroke -I alloc -I core -I shape shape_stroke/test_shape_area.mojo
"""
from std.math import cos, sin, inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.path import Path
from rune_shape.stroke_core import FillRule
from rune_shape.stroke_triangulate import triangulate_compound
from rune_shape.shape_gradient import F2, F4, InlineArrayF6
from rune_shape.shape_area import Area


def square(x: Float32, y: Float32, s: Float32) -> List[F2]:
    var l = List[F2]()
    l.append(F2(x, y))
    l.append(F2(x + s, y))
    l.append(F2(x + s, y + s))
    l.append(F2(x, y + s))
    return l^


def land() -> Path:
    return Path.new().polygon(square(0.0, 0.0, 100.0)).polygon(square(40.0, 40.0, 20.0))


def test_contains_misses_holes_under_even_odd() raises:
    var area = Area.new(land(), FillRule.EvenOdd)
    assert_true(area.contains(F2(10.0, 10.0)))
    assert_false(area.contains(F2(50.0, 50.0)))
    assert_false(area.contains(F2(150.0, 50.0)))
    assert_true(Area.new(land(), FillRule.NonZero).contains(F2(50.0, 50.0)))


def test_contains_misses_opposite_wound_hole_under_nonzero() raises:
    var lake = square(40.0, 40.0, 20.0)
    lake.reverse()
    var area = Area.new(Path.new().polygon(square(0.0, 0.0, 100.0)).polygon(lake^), FillRule.NonZero)
    assert_true(area.contains(F2(10.0, 90.0)))
    assert_false(area.contains(F2(50.0, 50.0)))


def test_contains_follows_the_rule_on_a_crossing_star() raises:
    var star = List[F2]()
    for i in range(5):
        var a = Float32(i * 2) * Float32(6.2831855) / 5.0 - Float32(1.5707964)
        star.append(F2(100.0 + 80.0 * cos(a), 100.0 + 80.0 * sin(a)))
    var path = Path.new().polygon(star^)
    assert_true(Area.new(path, FillRule.NonZero).contains(F2(100.0, 100.0)))
    assert_false(Area.new(path, FillRule.EvenOdd).contains(F2(100.0, 100.0)))


def test_triangles_match_a_path_fill_and_equality_follows_rule() raises:
    var area = Area.new(land(), FillRule.EvenOdd)
    var cs = List[List[F2]]()
    cs.append(square(0.0, 0.0, 100.0))
    cs.append(square(40.0, 40.0, 20.0))
    var m = triangulate_compound(cs, FillRule.EvenOdd)
    assert_equal(len(area.verts), len(m.verts))
    assert_equal(len(area.tris), len(m.tris))
    for i in range(len(m.tris)):
        assert_equal(area.tris[i].a, m.tris[i].a)
        assert_equal(area.tris[i].b, m.tris[i].b)
        assert_equal(area.tris[i].c, m.tris[i].c)
        assert_equal(area.tris[i].mask, m.tris[i].mask)
    assert_true(area == Area.new(land(), FillRule.EvenOdd))
    assert_false(area == Area.new(land(), FillRule.NonZero))


def test_empty_area_for_short_subpath() raises:
    var short = List[F2]()
    short.append(F2(0.0, 0.0))
    short.append(F2(1.0, 1.0))
    var empty = Area.new(Path.new().polygon(short^), FillRule.NonZero)
    assert_true(empty.is_empty())
    assert_false(empty.contains(F2(0.5, 0.5)))


def test_polygon_replaces_a_dangling_move_to_and_ignores_short_input() raises:
    var p = Path.new().move_to(F2(5.0, 5.0)).polygon(square(0.0, 0.0, 10.0))
    var area = Area.new(p, FillRule.NonZero)
    assert_true(area.has_bounds)
    var b = area.bounds_v
    assert_true(b[0] == 0.0 and b[1] == 0.0 and b[2] == 10.0 and b[3] == 10.0)
    assert_equal(len(Path.new().polygon(square(0.0, 0.0, 10.0)).subpaths), len(p.subpaths))


def test_from_rounded_rect_matches_bounds_sanitizes_radii_and_rejects_degenerate() raises:
    var sharp = Area.from_rounded_rect(F4(10.0, 20.0, 30.0, 40.0), F4(0.0, 0.0, 0.0, 0.0), FillRule.NonZero)
    assert_false(sharp.is_empty())
    assert_true(sharp.rule == FillRule.NonZero)
    assert_true(sharp.has_rect)
    assert_true(sharp.rect == F4(10.0, 20.0, 30.0, 40.0) and sharp.radii == F4(0.0, 0.0, 0.0, 0.0))
    assert_equal(sharp.vertex_count(), 4)
    assert_true(sharp.bounds_v == F4(10.0, 20.0, 40.0, 60.0))
    assert_equal(len(sharp.tris), 2)
    assert_true(sharp.contains(F2(25.0, 40.0)))
    assert_false(sharp.contains(F2(5.0, 40.0)))

    var rounded = Area.from_rounded_rect(
        F4(0.0, 0.0, 40.0, 20.0), F4(6.0, -3.0, nan[DType.float32](), inf[DType.float32]()), FillRule.EvenOdd
    )
    assert_true(rounded.rule == FillRule.EvenOdd)
    assert_true(rounded.radii == F4(6.0, 0.0, 0.0, 0.0))
    assert_true(rounded.vertex_count() > 4)
    assert_true(len(rounded.tris) > 0)
    assert_true(rounded.contains(F2(20.0, 10.0)))
    assert_false(rounded.contains(F2(0.1, 0.1)))

    var inf32 = inf[DType.float32]()
    var nan32 = nan[DType.float32]()
    var bads = List[F4]()
    bads.append(F4(0.0, 0.0, 0.0, 10.0))
    bads.append(F4(0.0, 0.0, 10.0, -2.0))
    bads.append(F4(nan32, 0.0, 10.0, 10.0))
    bads.append(F4(0.0, 0.0, inf32, 10.0))
    bads.append(F4(3e38, 0.0, 2e38, 10.0))
    for i in range(len(bads)):
        var e = Area.from_rounded_rect(bads[i], F4(4.0, 4.0, 4.0, 4.0), FillRule.NonZero)
        assert_true(e.is_empty())
        assert_false(e.has_rect)
        assert_equal(e.vertex_count(), 0)


def test_transformed_and_rotated_reuse_triangles_and_flip_reflections() raises:
    var base = Area.from_rounded_rect(F4(0.0, 0.0, 20.0, 10.0), F4(4.0, 4.0, 4.0, 4.0), FillRule.NonZero)
    assert_true(len(base.tris) > 0)
    var ident = base.transformed(InlineArrayF6.of(1.0, 0.0, 0.0, 1.0, 0.0, 0.0))
    assert_true(ident.has_rect)
    var moved = base.transformed(InlineArrayF6.of(0.0, 1.0, -1.0, 0.0, 50.0, 10.0))
    assert_false(moved.has_rect)
    assert_equal(len(moved.tris), len(base.tris))
    for i in range(len(base.tris)):
        assert_equal(moved.tris[i].a, base.tris[i].a)
        assert_equal(moved.tris[i].mask, base.tris[i].mask)
    var rotated = base.rotated(0.7853982, F2(10.0, 5.0))
    assert_false(rotated.has_rect)
    assert_equal(len(rotated.tris), len(base.tris))
    var flipped = base.transformed(InlineArrayF6.of(-1.0, 0.0, 0.0, 1.0, 0.0, 0.0))
    assert_false(flipped.has_rect)
    assert_equal(len(flipped.tris), len(base.tris))
    for i in range(len(base.tris)):
        var t = base.tris[i]
        var f = flipped.tris[i]
        assert_equal(f.a, t.a)
        assert_equal(f.b, t.c)
        assert_equal(f.c, t.b)
        assert_equal(f.mask, (t.mask & 0b010) | ((t.mask & 0b001) << 2) | ((t.mask & 0b100) >> 2))
    var nan32 = nan[DType.float32]()
    assert_true(base.transformed(InlineArrayF6.of(0.0, 0.0, 0.0, 0.0, 0.0, 0.0)).is_empty())
    assert_true(base.transformed(InlineArrayF6.of(nan32, 0.0, 0.0, 1.0, 0.0, 0.0)).is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
