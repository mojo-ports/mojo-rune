# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of gradient_tests.rs. Not ported (need Shape/Op/Stops/Arc/from_svg/Hash internals):
the Shape builder test, the SVG-path tests, RadialRadius conversions, inline-vs-heap storage
assertions, Arc sharing, size invariants and hash parity. The behavioural halves are kept.

Run: pixi run mojo run --Werror -I shape_stroke -I alloc -I core shape_stroke/test_shape_gradient.mojo
"""
from std.math import atan, cos, sin, inf, nan
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.color import Color
from rune_shape.stroke_core import fmin32
from rune_shape.shape_gradient import (
    Gradient, InlineArrayF6, F2, F4, rounded_rect_points, KIND_LINEAR, KIND_LINEAR_ANGLE, KIND_RADIAL, PI32, FRAC_PI_2_32, MAX_STOPS,
)

comptime FRAC_PI_4_32: Float32 = 0.78539818525314331


def red() -> Color:
    return Color(1.0, 0.0, 0.0, 1.0)


def green() -> Color:
    return Color(0.0, 1.0, 0.0, 1.0)


def blue() -> Color:
    return Color(0.0, 0.0, 1.0, 1.0)


struct Stops(Copyable):
    var p: List[Float32]
    var c: List[Color]

    def __init__(out self):
        self.p = List[Float32]()
        self.c = List[Color]()

    def add(var self, t: Float32, c: Color) -> Stops:
        self.p.append(t)
        self.c.append(c)
        return self^


def two() -> Stops:
    return Stops().add(0.0, red()).add(1.0, blue())


def lin(s: Stops) -> Gradient:
    return Gradient.linear(F2(0.0, 0.0), F2(100.0, 0.0), s.p, s.c)


def test_gradient_normalizes_stops_and_rejects_invalid_geometry() raises:
    var nan32 = nan[DType.float32]()
    var s = Stops().add(1.5, blue()).add(nan32, green()).add(-0.2, red()).add(0.5, green())
    var g = lin(s)
    assert_false(g.is_empty())
    assert_equal(len(g.positions), 3)
    assert_true(g.positions[0] == 0.0 and g.colors[0] == red())
    assert_true(g.positions[1] == 0.5 and g.colors[1] == green())
    assert_true(g.positions[2] == 1.0 and g.colors[2] == blue())
    var one = Stops().add(0.4, red())
    var single = Gradient.linear_angle(PI32, one.p, one.c)
    assert_equal(len(single.positions), 2)
    assert_true(single.positions[0] == 0.0 and single.positions[1] == 1.0)
    assert_true(single.colors[0] == red() and single.colors[1] == red())
    var t = two()
    assert_true(Gradient.linear(F2(nan32, 0.0), F2(10.0, 0.0), t.p, t.c).is_empty())
    assert_true(Gradient.linear_angle(inf[DType.float32](), t.p, t.c).is_empty())
    assert_true(Gradient.radial(F2(10.0, 10.0), F2(0.0, 0.0), t.p, t.c).is_empty())
    assert_true(Gradient.radial(F2(10.0, 10.0), F2(-5.0, 10.0), t.p, t.c).is_empty())
    var none = Stops()
    assert_true(Gradient.linear(F2(0.0, 0.0), F2(10.0, 0.0), none.p, none.c).is_empty())


def near(a: Float32, b: Float32, tol: Float32) -> Bool:
    return abs(a - b) < tol


def test_gradient_sample_and_alpha_and_rotation() raises:
    var t = two()
    var g = lin(t)
    assert_true(g.sample(-0.5) == red())
    assert_true(g.sample(0.0) == red())
    assert_true(g.sample(1.0) == blue())
    assert_true(g.sample(2.0) == blue())
    var mid = g.sample(0.5)
    assert_true(near(mid.r, 0.5, 1e-5) and near(mid.b, 0.5, 1e-5) and near(mid.a, 1.0, 1e-5))
    var fade = Gradient.vertical(red(), Color.TRANSPARENT())
    var half = fade.sample(0.5)
    assert_true(near(half.r, 1.0, 1e-5) and near(half.a, 0.5, 1e-5))
    var dimmed = g.with_alpha(0.5)
    assert_true(near(dimmed.colors[0].a, 0.5, 1e-5) and near(dimmed.colors[1].a, 0.5, 1e-5))
    var rot = g.rotated(FRAC_PI_2_32, F2(0.0, 0.0))
    assert_equal(rot.kind, KIND_LINEAR)
    assert_true(near(rot.start[0], 0.0, 1e-4) and near(rot.start[1], 0.0, 1e-4))
    assert_true(near(rot.end[0], 0.0, 1e-4) and near(rot.end[1], 100.0, 1e-4))
    var rg = Gradient.radial(F2(20.0, 0.0), F2(10.0, 4.0), t.p, t.c).rotated(FRAC_PI_2_32, F2(0.0, 0.0))
    assert_equal(rg.kind, KIND_RADIAL)
    assert_true(near(rg.center[0], 0.0, 1e-4) and near(rg.center[1], 20.0, 1e-4))
    assert_true(rg.radius == F2(10.0, 4.0))
    assert_true(near(rg.rotation, FRAC_PI_2_32, 1e-5))


def test_rounded_rect_points_clamps_oversized_radii() raises:
    var pill = rounded_rect_points(F4(0.0, 0.0, 20.0, 10.0), F4(20.0, 20.0, 20.0, 20.0))
    assert_true(len(pill) >= 8)
    for i in range(len(pill)):
        assert_true(pill[i][0] >= -1e-4 and pill[i][0] <= 20.0 + 1e-4)
        assert_true(pill[i][1] >= -1e-4 and pill[i][1] <= 10.0 + 1e-4)


def test_gradient_two_stop_storage_behaviour() raises:
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var e = Stops().add(nan32, red()).add(inf32, blue()).add(-inf32, green())
    var g = Gradient.linear_angle(PI32, e.p, e.c)
    assert_true(g.is_empty())
    assert_true(g.with_alpha(0.5).is_empty())
    assert_true(g.rotated(FRAC_PI_2_32, F2(0.0, 0.0)).is_empty())
    var s1 = Stops().add(nan32, blue()).add(0.35, red())
    var single = Gradient.linear_angle(PI32, s1.p, s1.c)
    assert_equal(len(single.positions), 2)
    assert_true(single.colors[0] == red() and single.colors[1] == red())
    var swapped = Stops().add(1.5, blue()).add(-0.25, red())
    var pair = lin(swapped)
    assert_true(pair.positions[0] == 0.0 and pair.colors[0] == red())
    assert_true(pair.positions[1] == 1.0 and pair.colors[1] == blue())
    var cloned = pair.copy()
    assert_true(cloned == pair)
    var tied_s = Stops().add(0.5, red()).add(0.5, blue())
    var tied = Gradient.linear_angle(PI32, tied_s.p, tied_s.c)
    assert_true(tied.colors[0] == red() and tied.colors[1] == blue())
    var sz = Stops().add(0.0, blue()).add(-0.0, red())
    var signed = Gradient.linear_angle(PI32, sz.p, sz.c)
    assert_equal(signed.positions[0].to_bits(), (Float32(-0.0)).to_bits())
    assert_true(signed.colors[0] == red())
    assert_equal(signed.positions[1].to_bits(), (Float32(0.0)).to_bits())
    assert_true(signed.colors[1] == blue())
    var v = Gradient.vertical(red(), blue())
    var la_s = two()
    assert_true(v == Gradient.linear_angle(PI32, la_s.p, la_s.c))


def reference_normalize(raw: Stops, mut outp: List[Float32], mut outc: List[Color]):
    """Straightforward reference (filter, clamp, stable sort by total_cmp, truncate, expand)."""
    var p = List[Float32]()
    var c = List[Color]()
    for i in range(len(raw.p)):
        var t = raw.p[i]
        if t - t != 0.0:
            continue
        p.append(min(max(t, Float32(0.0)), Float32(1.0)))
        c.append(raw.c[i])
    # insertion sort is stable; total_cmp order == (key via bits)
    for i in range(1, len(p)):
        var j = i
        while j > 0 and total_gt(p[j - 1], p[j]):
            var tp = p[j - 1]
            p[j - 1] = p[j]
            p[j] = tp
            var tc = c[j - 1]
            c[j - 1] = c[j]
            c[j] = tc
            j -= 1
    var n = min(len(p), MAX_STOPS)
    if n == 1:
        outp.append(0.0)
        outp.append(1.0)
        outc.append(c[0])
        outc.append(c[0])
        return
    for i in range(n):
        outp.append(p[i])
        outc.append(c[i])


def total_gt(a: Float32, b: Float32) -> Bool:
    if a == 0.0 and b == 0.0:
        return (a.to_bits() >> 31) == 0 and (b.to_bits() >> 31) != 0
    return a > b


def same_as_reference(raw: Stops, g: Gradient) -> Bool:
    var rp = List[Float32]()
    var rc = List[Color]()
    reference_normalize(raw, rp, rc)
    if len(rp) != len(g.positions):
        return False
    for i in range(len(rp)):
        if rp[i].to_bits() != g.positions[i].to_bits() or rc[i] != g.colors[i]:
            return False
    return True


def test_gradient_heap_promotion_and_parity_across_stop_counts() raises:
    var nan32 = nan[DType.float32]()
    var c3 = Stops().add(1.0, blue()).add(0.0, red()).add(0.5, green())
    var c5 = Stops().add(0.9, blue()).add(nan32, red()).add(0.25, Color(1.0, 0.5, 0.0, 0.8)).add(0.0, red()).add(0.6, green()).add(1.2, Color.WHITE())
    var c2 = two()
    var raws = List[Stops]()
    raws.append(c2^)
    raws.append(c3^)
    raws.append(c5^)
    for k in range(3):
        var g = Gradient.linear_angle(PI32, raws[k].p, raws[k].c)
        assert_true(same_as_reference(raws[k], g))
        var dimmed = g.with_alpha(0.5)
        for i in range(len(g.colors)):
            assert_equal(dimmed.colors[i].a, g.colors[i].a * 0.5)
            assert_equal(dimmed.positions[i], g.positions[i])
        var turned = g.rotated(FRAC_PI_2_32, F2(0.0, 0.0))
        assert_true(same_as_reference(raws[k], turned))
    var many = Stops()
    for i in range(1, 71):
        var f = Float32(i) / 70.0
        many = many^.add(f, Color(f, 0.0, 1.0, 1.0))
    many = many^.add(0.0, red())
    var gm = Gradient.linear_angle(PI32, many.p, many.c)
    assert_true(same_as_reference(many, gm))
    assert_equal(len(gm.positions), MAX_STOPS)
    assert_true(gm.positions[0] == 0.0 and gm.colors[0] == red())
    var h = Stops().add(0.0, red()).add(0.5, Color(0.0, 1.0, 0.0, 0.5)).add(1.0, blue())
    var hg = Gradient.linear(F2(0.0, 0.0), F2(100.0, 0.0), h.p, h.c)
    var alphas = List[Float32]()
    alphas.append(1.0)
    alphas.append(2.0)
    alphas.append(nan32)
    for i in range(3):
        assert_true(hg.with_alpha(alphas[i]) == hg)
    var dim = hg.with_alpha(0.5)
    assert_false(dim == hg)
    assert_true(near(dim.colors[1].a, 0.25, 1e-5))
    assert_true(hg.transformed(InlineArrayF6.of(2.0, 0.0, 0.0, 1.5, 10.0, -4.0)).positions[1] == 0.5)


def angle_dir(g: Gradient) raises -> F2:
    assert_equal(g.kind, KIND_LINEAR_ANGLE)
    return F2(sin(g.angle), -cos(g.angle))


def shape_tensor(radius: F2, rotation: Float32) -> SIMD[DType.float64, 4]:
    var r = Float64(rotation)
    var s = sin(r)
    var c = cos(r)
    var ux = Float64(radius[0]) * c
    var uy = Float64(radius[0]) * s
    var vx = -Float64(radius[1]) * s
    var vy = Float64(radius[1]) * c
    return SIMD[DType.float64, 4](ux * ux + vx * vx, ux * uy + vx * vy, uy * uy + vy * vy, 0.0)


def test_gradient_transformed_handles_reflections_rotated_ellipses_shears_and_singular_matrices() raises:
    var st = two()
    var x_mirror = InlineArrayF6.of(-1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
    var y_mirror = InlineArrayF6.of(1.0, 0.0, 0.0, -1.0, 0.0, 0.0)
    var vert = Gradient.vertical(red(), blue())
    var horiz = Gradient.linear_angle(FRAC_PI_2_32, st.p, st.c)
    var d = angle_dir(vert.transformed(x_mirror))
    assert_true(near(d[0], 0.0, 1e-5) and near(d[1], 1.0, 1e-5))
    d = angle_dir(vert.transformed(y_mirror))
    assert_true(near(d[0], 0.0, 1e-5) and near(d[1], -1.0, 1e-5))
    d = angle_dir(horiz.transformed(x_mirror))
    assert_true(near(d[0], -1.0, 1e-5) and near(d[1], 0.0, 1e-5))
    d = angle_dir(horiz.transformed(y_mirror))
    assert_true(near(d[0], 1.0, 1e-5) and near(d[1], 0.0, 1e-5))

    var r90 = Gradient.radial(F2(0.0, 0.0), F2(10.0, 4.0), st.p, st.c).rotated(FRAC_PI_2_32, F2(0.0, 0.0))
    var s1 = r90.transformed(InlineArrayF6.of(2.0, 0.0, 0.0, 1.0, 0.0, 0.0))
    var s2 = Gradient.radial(F2(0.0, 0.0), F2(10.0, 4.0), st.p, st.c).transformed(InlineArrayF6.of(0.0, 1.0, -2.0, 0.0, 0.0, 0.0))
    for k in range(2):
        var sg = s1.copy() if k == 0 else s2.copy()
        assert_equal(sg.kind, KIND_RADIAL)
        assert_true(sg.center == F2(0.0, 0.0))
        assert_true(near(sg.radius[0], 8.0, 1e-4) and near(sg.radius[1], 10.0, 1e-4))
        assert_equal(sg.rotation, 0.0)

    var c0 = F2(3.0, -2.0)
    var r0 = F2(10.0, 4.0)
    var r45 = Gradient.radial(c0, r0, st.p, st.c).rotated(FRAC_PI_4_32, c0)
    var affs = List[InlineArrayF6]()
    affs.append(x_mirror)
    affs.append(InlineArrayF6.of(1.0, 0.5, 0.25, 1.0, 4.0, -6.0))
    affs.append(InlineArrayF6.of(1.5, -0.75, 0.5, 2.0, 10.0, -5.0))
    for k in range(3):
        var af = affs[k]
        var out = r45.transformed(af)
        assert_false(out.is_empty())
        var a = Float64(af.v[0])
        var b = Float64(af.v[1])
        var c = Float64(af.v[2])
        var dd = Float64(af.v[3])
        var tx = Float64(af.v[4])
        var ty = Float64(af.v[5])
        var s = sin(Float64(FRAC_PI_4_32))
        var co = cos(Float64(FRAC_PI_4_32))
        var u0x = Float64(r0[0]) * co
        var u0y = Float64(r0[0]) * s
        var v0x = -Float64(r0[1]) * s
        var v0y = Float64(r0[1]) * co
        var ux = a * u0x + c * u0y
        var uy = b * u0x + dd * u0y
        var vx = a * v0x + c * v0y
        var vy = b * v0x + dd * v0y
        var exp = SIMD[DType.float64, 4](ux * ux + vx * vx, ux * uy + vx * vy, uy * uy + vy * vy, 0.0)
        var ex = Float32(a * Float64(c0[0]) + c * Float64(c0[1]) + tx)
        var ey = Float32(b * Float64(c0[0]) + dd * Float64(c0[1]) + ty)
        assert_true(near(out.center[0], ex, 1e-4) and near(out.center[1], ey, 1e-4))
        var got = shape_tensor(out.radius, out.rotation)
        for i in range(3):
            assert_true(abs(got[i] - exp[i]) < 1e-3)

    var l = Gradient.linear(F2(0.0, 0.0), F2(10.0, 0.0), st.p, st.c)
    assert_true(l.transformed(InlineArrayF6.of(0.0, 0.0, 0.0, 1.0, 5.0, 2.0)).is_empty())
    assert_true(Gradient.linear_angle(0.0, st.p, st.c).transformed(InlineArrayF6.of(1.0, 0.0, 0.0, 0.0, 0.0, 0.0)).is_empty())
    assert_true(vert.transformed(InlineArrayF6.of(1.0, 0.0, 0.0, 0.0, 0.0, 0.0)).is_empty())
    assert_true(vert.transformed(InlineArrayF6.of(0.0, 0.0, 0.0, 0.0, 0.0, 0.0)).is_empty())
    assert_true(Gradient.radial(F2(0.0, 0.0), r0, st.p, st.c).transformed(InlineArrayF6.of(1.0, 2.0, 2.0, 4.0, 0.0, 0.0)).is_empty())
    assert_true(r45.transformed(InlineArrayF6.of(3.0, 5.0, 6.0, 10.0, 0.0, 0.0)).is_empty())

    var needle = Gradient.radial(F2(0.0, 0.0), F2(1.0, 1.0), st.p, st.c).transformed(InlineArrayF6.of(0.5, 1e6, 0.01, 0.0, 0.0, 0.0))
    assert_false(needle.is_empty())
    assert_true(abs(fmin32(needle.radius[0], needle.radius[1]) - 0.01) < 1e-4)
    var skew = Gradient.linear_angle(5e-7, st.p, st.c).transformed(InlineArrayF6.of(1e6, 0.0, 0.0, 1.0, 0.0, 0.0))
    assert_equal(skew.kind, KIND_LINEAR_ANGLE)
    assert_true(abs(skew.angle - Float32(atan(Float64(0.5)))) < 1e-4)
    var huge = angle_dir(Gradient.linear_angle(1e8, st.p, st.c).transformed(x_mirror))
    assert_true(abs(huge[0]) > 0.1 and abs(huge[1]) > 0.1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
