# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan, sqrt, isnan
from std.memory import bitcast
from rune_motion.value import *


def bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def test_oklab_round_trips() raises:
    var cs = [Color.hex(0xFF3B30), Color.hex(0x34C759), Color.hex(0x007AFF), Color.WHITE()]
    for i in range(len(cs)):
        var c = cs[i]
        var back = Color.read_lanes(lanes(c))
        assert_true(abs(c.r - back.r) < 1e-3 and abs(c.g - back.g) < 1e-3)
        assert_true(abs(c.b - back.b) < 1e-3 and abs(c.a - back.a) < 1e-3)


def test_rect_lanes_are_edges() raises:
    var r = Rect.new(10.0, 20.0, 100.0, 50.0)
    var l = lanes(r)
    assert_true(l[0] == 10.0 and l[1] == 20.0 and l[2] == 110.0 and l[3] == 70.0)
    var l2 = Lanes(0)
    l2[0] = 10.0
    l2[1] = 20.0
    l2[2] = 110.0
    l2[3] = 70.0
    assert_true(Rect.read_lanes(l2) == r)


def test_tuples_and_arrays() raises:
    var v = Pair[F32, Vec2](F32(1.0), Vec2(2.0, 3.0))
    assert_equal(Pair[F32, Vec2].LANES, 3)
    assert_true(add(v, v) == Pair[F32, Vec2](F32(2.0), Vec2(4.0, 6.0)))
    var a = Arr[Vec2, 3].splat(Vec2(1.0, 1.0))
    assert_equal(Arr[Vec2, 3].LANES, 6)
    assert_true(abs(distance(a, Arr[Vec2, 3]()) - sqrt(Float32(6.0))) < 1e-6)


def test_affine_rotates_about_anchor() raises:
    var t = Transform()
    t.rotate = 1.5707964
    var m = t.to_affine(Vec2(10.0, 10.0))
    var x = m[0] * 10.0 + m[2] * 10.0 + m[4]
    var y = m[1] * 10.0 + m[3] * 10.0 + m[5]
    assert_true(abs(x - 10.0) < 1e-4 and abs(y - 10.0) < 1e-4)


def test_oklab_neutral_axis() raises:
    var zeros: List[Float32] = [0.0, -0.0]
    var ls: List[Float32] = [0.0, -0.0, -1e-20, 0.25, 0.5, 0.75, 1.0, 1.5, -0.5]
    for i in range(len(ls)):
        var l = ls[i]
        var raw_y = l * l * l
        var expected = Float32(0.0) if raw_y == 0.0 else raw_y
        for j in range(2):
            for k in range(2):
                var rgb = oklab_to_linear(V3(l, zeros[j], zeros[k], 0.0))
                for c in range(3):
                    assert_equal(bits(rgb[c]), bits(expected))
    var white = Color.from_oklab(V3(1.0, 0.0, 0.0, 0.0), 1.0)
    var e1 = srgb_encode(1.0)
    assert_true(bits(white.r) == bits(e1) and bits(white.g) == bits(e1) and bits(white.b) == bits(e1))
    var black = Color.from_oklab(V3(-0.0, -0.0, -0.0, 0.0), 1.0)
    assert_true(bits(black.r) == 0 and bits(black.g) == 0 and bits(black.b) == 0)


def test_achromatic_and_extended_range() raises:
    var vs: List[Float32] = [0.0, -0.0, 0.125, 0.5, 1.0, 1.5, 3.375, -0.125, -0.5]
    for i in range(len(vs)):
        var v = vs[i]
        var lab = linear_to_oklab(v, v, v)
        if v == 0.0:
            for c in range(3):
                assert_equal(bits(lab[c]), UInt32(0))
        var back = oklab_to_linear(lab)
        for c in range(3):
            assert_true(abs(back[c] - v) < 1e-5)
        var ey = lab[0] * lab[0] * lab[0]
        if ey == 0.0:
            ey = 0.0
        var n = oklab_to_linear(V3(lab[0], 0.0, 0.0, 0.0))
        for c in range(3):
            assert_equal(bits(n[c]), bits(ey))
    var s = V3(0.62, 0.18, -0.11, 0.0)
    var l = s[0] + 0.39633778 * s[1] + 0.21580376 * s[2]
    var m = s[0] - 0.105561346 * s[1] - 0.06385417 * s[2]
    var ss = s[0] - 0.08948418 * s[1] - 1.2914855 * s[2]
    l = l * l * l
    m = m * m * m
    ss = ss * ss * ss
    var got = oklab_to_linear(s)
    var r0 = 4.0767417 * l - 3.3077116 * m + 0.23096994 * ss
    assert_true(abs(got[0] - r0) < 1e-6)


def test_premul_alpha_zero_and_overshoot() raises:
    var mid = Color.rgba(0.5, 0.5, 0.5, 1.0)
    var lin_mid = srgb_decode(0.5)
    assert_true(abs(lin_mid - 0.21404114) < 1e-6)
    var a = mid.to_oklab()
    var b = linear_to_oklab(lin_mid, lin_mid, lin_mid)
    assert_true(bits(a[0]) == bits(b[0]) and bits(a[1]) == bits(b[1]))
    var alphas: List[Float32] = [-0.5, -0.0, 0.0, 1e-7, 1e-6, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for i in range(len(alphas)):
        assert_true(not unpremul_oklab_lanes(V3(0.5, 0.1, -0.1, alphas[i])))
        var l = Lanes(0)
        l[0] = 0.5
        l[1] = 0.1
        l[2] = -0.1
        l[3] = alphas[i]
        assert_true(Color.read_lanes(l) == Color.TRANSPARENT())
    var coral = Color.rgba(0.95, 0.35, 0.25, 0.8)
    var faded = lerp(coral, Color.TRANSPARENT(), 0.5)
    assert_true(abs(faded.a - 0.4) < 1e-6)
    assert_true(abs(faded.r - coral.r) < 1e-4 and abs(faded.g - coral.g) < 1e-4 and abs(faded.b - coral.b) < 1e-4)
    var lab = coral.to_oklab()
    var over = premul_oklab_lanes(lab, 1.25)
    var dec = unpremul_oklab_lanes(over)
    assert_true(Bool(dec))
    var t = dec.value()
    assert_equal(t[1], Float32(1.0))
    for i in range(3):
        assert_true(abs(t[0][i] - lab[i]) < 1e-6)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
