# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/color_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from std.math import floor, atan2, isfinite, isnan, inf, nan, hypot
from rune_core.color import *
from rune_motion.oklab import *


def near(a: Float32, b: Float32, tol: Float32) -> Bool:
    return abs(a - b) < tol


def hue_deg(a: Float32, b: Float32) -> Float32:
    var d = atan2(b, a) * (Float32(180.0) / Float32(3.14159274101257324))
    d = d - 360.0 * floor(d / 360.0)
    return d


def hue_error_deg(h1: Float32, h2: Float32) -> Float32:
    var x = abs(h1 - h2)
    var d = x - 360.0 * floor(x / 360.0)
    return 360.0 - d if d > 180.0 else d


def in_srgb(c: Color) -> Bool:
    return isfinite(c.r) and isfinite(c.g) and isfinite(c.b) and in_unit_range(v3(c.r, c.g, c.b))


def in_p3(c: Color) -> Bool:
    if not (isfinite(c.r) and isfinite(c.g) and isfinite(c.b)):
        return False
    var p = linear_srgb_to_p3(v3(c.r, c.g, c.b))
    for i in range(3):
        if not (isfinite(p[i]) and p[i] >= -1e-5 and p[i] <= 1.0 + 1e-5):
            return False
    return True


def test_equal_colours_compare_equal() raises:
    var a = oklcha(0.6, 0.1, 250.0, 0.5)
    assert_true(a == oklcha(0.6, 0.1, 250.0, 0.5))
    assert_true(Color(0.0, 0.0, 0.0, 1.0) == Color(-0.0, 0.0, 0.0, 1.0))
    assert_equal(hash_bits(0.0), hash_bits(-0.0))
    assert_true(hash_bits(a.a) != hash_bits(0.6))
    assert_equal(hash_bits(nan[DType.float32]()), hash_bits(-nan[DType.float32]()))


def test_display_p3_primaries() raises:
    var red = Color.p3(1.0, 0.0, 0.0)
    assert_true(near(red.r, 1.2249402, 1e-5) and near(red.g, -0.042056955, 1e-5) and near(red.b, -0.019637555, 1e-5))
    assert_equal(red.a, 1.0)
    var green = Color.p3(0.0, 1.0, 0.0)
    assert_true(near(green.r, -0.22494018, 1e-5) and near(green.g, 1.042057, 1e-5) and near(green.b, -0.07863605, 1e-5))
    var blue = Color.p3(0.0, 0.0, 1.0)
    assert_true(abs(blue.r) < 1e-6 and abs(blue.g) < 1e-6 and near(blue.b, 1.0982736, 1e-5))
    var lin = linear_p3_to_srgb(v3(1.0, 0.0, 0.0))
    assert_true(lin[0] == red.r and lin[1] == red.g and lin[2] == red.b)
    var white = linear_p3_to_srgb(v3(1.0, 1.0, 1.0))
    assert_true(near(white[0], 1.0, 1e-5) and near(white[1], 1.0, 1e-5) and near(white[2], 1.0, 1e-5))


def test_p3_neutrals_and_round_trip() raises:
    var vs: List[Float32] = [0.0, 0.25, 0.5, 0.75, 1.0]
    for i in range(len(vs)):
        var g = Color.p3(vs[i], vs[i], vs[i])
        var lin = srgb_decode(vs[i])
        assert_true(near(g.r, lin, 1e-5) and near(g.g, lin, 1e-5) and near(g.b, lin, 1e-5))
    var cases: List[V4] = [
        V4(1.0, 0.0, 0.0, 1.0),
        V4(0.0, 1.0, 0.0, 0.5),
        V4(0.0, 0.0, 1.0, 0.25),
        V4(0.92, 0.21, 0.48, 0.8),
        V4(0.12, 0.84, 0.31, 1.0),
    ]
    for i in range(len(cases)):
        var w = cases[i]
        var back = Color.p3a(w[0], w[1], w[2], w[3]).to_p3()
        assert_true(near(back[0], w[0], 1e-4) and near(back[1], w[1], 1e-4) and near(back[2], w[2], 1e-4))
        assert_true(near(back[3], w[3], 1e-6))
    assert_equal(Color.p3a(1.0, 0.0, 0.0, 2.0).a, 1.0)
    assert_equal(Color.p3a(1.0, 0.0, 0.0, -0.5).a, 0.0)


def test_oklch_wide_preserves_out_of_gamut() raises:
    var clamped = oklch(0.65, 0.29, 29.0)
    var wide = oklch_wide(0.65, 0.29, 29.0)
    assert_true(in_unit_range(v3(clamped.r, clamped.g, clamped.b)))
    assert_true(wide.r > 1.0 or wide.g < 0.0 or wide.b < 0.0)
    assert_true(clamped != wide)
    var wa = oklcha_wide(0.65, 0.29, 29.0, 0.4)
    assert_true(wa.r == wide.r and wa.g == wide.g and wa.b == wide.b)
    assert_equal(wa.a, 0.4)
    assert_equal(Color.from_oklab_unclamped(V4(0.65, 0.25, 0.12, 1.5)).a, 1.0)
    assert_equal(Color.from_oklab_unclamped(V4(0.65, 0.25, 0.12, -0.5)).a, 0.0)
    assert_true(oklch(0.6, 0.08, 240.0) == oklch_wide(0.6, 0.08, 240.0))


def test_brightness() raises:
    var mid = Color(srgb_decode(0.5), srgb_decode(0.4), srgb_decode(0.9), 0.7)
    var wide = Color.p3a(1.0, 0.0, 0.0, 0.8)
    assert_true(wide.brightness(1.0) == wide)
    assert_true(wide.brightness(nan[DType.float32]()) == wide)
    assert_true(wide.brightness(inf[DType.float32]()) == wide)
    assert_true(mid.brightness(0.0) == Color(0.0, 0.0, 0.0, 0.7))
    assert_true(mid.brightness(-2.0) == Color(0.0, 0.0, 0.0, 0.7))
    var b = mid.brightness(1.25)
    assert_true(near(srgb_encode(b.r), 0.625, 1e-5))
    assert_true(near(srgb_encode(b.g), 0.5, 1e-5))
    assert_true(near(srgb_encode(b.b), 1.0, 1e-5))
    assert_equal(b.a, 0.7)


def test_gamut_map_in_gamut_identity() raises:
    for ri in range(5):
        for gi in range(5):
            for bi in range(5):
                var c = Color(Float32(ri) * 0.25, Float32(gi) * 0.25, Float32(bi) * 0.25, 0.73)
                assert_true(c.map_gamut_srgb() == c)
                assert_true(c.map_gamut_p3() == c)
    var lch: List[V4] = [
        V4(0.0, 0.0, 0.0, 0.0),
        V4(1.0, 0.0, 0.0, 0.0),
        V4(0.5, 0.0, 120.0, 0.0),
        V4(0.6, 0.08, 240.0, 0.0),
        V4(0.86, 0.15, 85.0, 0.0),
        V4(0.42, 0.06, 15.0, 0.0),
        V4(0.72, 0.10, 160.0, 0.0),
    ]
    for i in range(len(lch)):
        var l = lch[i][0]
        var c = lch[i][1]
        var h = lch[i][2]
        assert_true(oklch_mapped(l, c, h) == oklch(l, c, h))
        var rad = to_radians(h)
        var lab = V4(l, c * cos_(rad), c * sin_(rad), 0.65)
        assert_true(Color.from_oklab_mapped(lab) == Color.from_oklab(lab))
    var prim: List[V4] = [
        V4(1.0, 0.0, 0.0, 0.0), V4(0.0, 1.0, 0.0, 0.0), V4(0.0, 0.0, 1.0, 0.0), V4(1.0, 1.0, 0.0, 0.0),
        V4(0.0, 1.0, 1.0, 0.0), V4(1.0, 0.0, 1.0, 0.0), V4(0.92, 0.21, 0.48, 0.0), V4(0.12, 0.84, 0.31, 0.0),
    ]
    for i in range(len(prim)):
        var p = prim[i]
        var c = Color.p3a(p[0], p[1], p[2], 0.55)
        assert_true(c.map_gamut_p3() == c)
        var rt = linear_srgb_to_p3(linear_p3_to_srgb(v3(p[0], p[1], p[2])))
        for ch in range(3):
            assert_true(abs(rt[ch] - p[ch]) < 1e-6)


def sin_(x: Float32) -> Float32:
    from std.math import sin
    return sin(x)


def cos_(x: Float32) -> Float32:
    from std.math import cos
    return cos(x)


def test_gamut_map_beats_naive_clamp() raises:
    var cases: List[V4] = [
        V4(0.60, 0.35, 240.0, 0.0), V4(0.65, 0.40, 45.0, 0.0), V4(0.50, 0.35, 250.0, 0.0),
        V4(0.80, 0.30, 160.0, 0.0), V4(0.88, 0.28, 100.0, 0.0),
    ]
    for i in range(len(cases)):
        var l = cases[i][0]
        var c = cases[i][1]
        var h = cases[i][2]
        var naive = oklch(l, c, h)
        var mapped = oklch_mapped(l, c, h)
        var via_wide = oklch_wide(l, c, h).map_gamut_srgb()
        assert_true(in_srgb(mapped))
        assert_true(in_srgb(via_wide))
        assert_true(naive != mapped)
        var nl = naive.to_oklab()
        var ml = mapped.to_oklab()
        var nerr = hue_error_deg(h, hue_deg(nl[1], nl[2]))
        var merr = hue_error_deg(h, hue_deg(ml[1], ml[2]))
        assert_true(merr < nerr)
        var vl = via_wide.to_oklab()
        assert_true(delta_e_ok(v3(ml[0], ml[1], ml[2]), v3(vl[0], vl[1], vl[2])) < 1e-3)
    var nb = oklch(0.55, 0.35, 260.0).to_oklab()
    var mb = oklch_mapped(0.55, 0.35, 260.0).to_oklab()
    assert_true(abs(mb[0] - 0.55) < abs(nb[0] - 0.55))
    var rad = to_radians(240.0)
    var raw = oklab_to_linear(0.60, 0.35 * cos_(rad), 0.35 * sin_(rad))
    var exp = Color(clamp01(raw[0]), clamp01(raw[1]), clamp01(raw[2]), 1.0)
    assert_true(oklch(0.60, 0.35, 240.0) == exp)


def test_gamut_map_lightness_extremes() raises:
    var inf32 = inf[DType.float32]()
    var hi: List[Float32] = [1.0, 1.001, 2.5, inf32]
    for i in range(len(hi)):
        assert_true(oklcha_mapped(hi[i], 0.3, 120.0, 0.4) == Color(1.0, 1.0, 1.0, 0.4))
        assert_true(Color.from_oklab_mapped(V4(hi[i], 0.25, -0.18, 0.6)) == Color(1.0, 1.0, 1.0, 0.6))
    var lo: List[Float32] = [0.0, -0.001, -2.5, -inf32]
    for i in range(len(lo)):
        assert_true(oklcha_mapped(lo[i], 0.3, 120.0, 0.4) == Color(0.0, 0.0, 0.0, 0.4))
        assert_true(Color.from_oklab_mapped(V4(lo[i], 0.25, -0.18, 0.6)) == Color(0.0, 0.0, 0.0, 0.6))
    var hdr = Color(2.0, 2.0, 2.0, 0.85)
    assert_true(hdr.map_gamut_srgb() == Color(1.0, 1.0, 1.0, 0.85))
    assert_true(hdr.map_gamut_p3() == Color(1.0, 1.0, 1.0, 0.85))
    var sub = Color(-0.5, -0.5, -0.5, 0.25)
    assert_true(sub.map_gamut_srgb() == Color(0.0, 0.0, 0.0, 0.25))
    assert_true(sub.map_gamut_p3() == Color(0.0, 0.0, 0.0, 0.25))


def test_gamut_map_p3_primaries() raises:
    var ins: List[Color] = [Color.p3a(1.0, 0.0, 0.0, 0.9), Color.p3a(0.0, 1.0, 0.0, 0.7)]
    for i in range(2):
        var p = ins[i]
        var ol = p.to_oklab()
        var naive = Color(clamp01(p.r), clamp01(p.g), clamp01(p.b), p.a)
        var mapped = p.map_gamut_srgb()
        assert_true(in_srgb(mapped))
        assert_equal(mapped.a, p.a)
        assert_true(mapped != naive)
        var ml = mapped.to_oklab()
        var nl = naive.to_oklab()
        var oh = hue_deg(ol[1], ol[2])
        assert_true(
            hue_error_deg(oh, hue_deg(ml[1], ml[2])) <= hue_error_deg(oh, hue_deg(nl[1], nl[2]))
        )
        assert_true(abs(ml[0] - ol[0]) < abs(nl[0] - ol[0]))
    assert_true(Color.p3a(0.0, 0.0, 1.0, 0.6).map_gamut_srgb() == Color(0.0, 0.0, 1.0, 0.6))
    var cs: List[V4] = [V4(0.65, 0.40, 29.0, 0.0), V4(0.85, 0.45, 145.0, 0.0), V4(0.50, 0.45, 260.0, 0.0), V4(0.75, 0.42, 195.0, 0.0)]
    for i in range(len(cs)):
        var wide = oklcha_wide(cs[i][0], cs[i][1], cs[i][2], 0.8)
        var to_srgb = wide.map_gamut_srgb()
        var to_p3 = wide.map_gamut_p3()
        assert_true(in_srgb(to_srgb))
        assert_true(in_p3(to_p3))
        assert_equal(to_srgb.a, 0.8)
        assert_equal(to_p3.a, 0.8)
        var sl = to_srgb.to_oklab()
        var pl = to_p3.to_oklab()
        assert_true(hypot(pl[1], pl[2]) > hypot(sl[1], sl[2]))
        assert_false(in_unit_range(v3(to_p3.r, to_p3.g, to_p3.b)))
        assert_true(to_srgb.map_gamut_srgb() == to_srgb)
        assert_true(to_p3.map_gamut_p3() == to_p3)


def test_gamut_map_handles_non_finite() raises:
    var nanv = nan[DType.float32]()
    var infv = inf[DType.float32]()
    var weird: List[V4] = [
        V4(nanv, 0.2, 30.0, 0.5), V4(0.5, nanv, 30.0, 0.5), V4(0.5, 0.2, nanv, 0.5),
        V4(0.5, 0.2, infv, 0.5), V4(0.5, 0.2, -infv, 0.5), V4(0.6, infv, 29.0, 0.5),
        V4(0.6, -infv, 29.0, 0.5), V4(0.6, -0.25, 29.0, 0.5), V4(0.6, 1e20, 29.0, 0.5),
        V4(0.6, 0.1, 29.0, nanv), V4(0.6, 0.1, 29.0, 2.5), V4(0.6, 0.1, 29.0, -1.0),
    ]
    for i in range(len(weird)):
        var w = weird[i]
        var out = oklcha_mapped(w[0], w[1], w[2], w[3])
        assert_true(in_srgb(out))
        assert_true(isfinite(out.a) and out.a >= 0.0 and out.a <= 1.0)
    assert_true(oklch_mapped(0.6, -0.25, 29.0) == oklch_mapped(0.6, 0.0, 29.0))
    var ir = oklch_mapped(0.65, infv, 29.0)
    assert_true(ir.r > 0.9 and ir.g < 0.2 and ir.b < 0.2)
    assert_equal(oklcha_mapped(0.6, 0.1, 29.0, nanv).a, 0.0)
    assert_equal(oklcha_mapped(0.6, 0.1, 29.0, 2.5).a, 1.0)
    assert_equal(oklcha_mapped(0.6, 0.1, 29.0, -1.0).a, 0.0)
    var fmax: Float32 = F32_MAX
    var labs: List[V4] = [
        V4(nanv, 0.1, 0.1, 0.5), V4(0.5, nanv, 0.1, 0.5), V4(0.5, 0.1, infv, 0.5),
        V4(0.5, -infv, infv, 0.5), V4(0.5, fmax, fmax, 0.5), V4(0.5, 0.1, 0.1, nanv),
    ]
    for i in range(len(labs)):
        var out = Color.from_oklab_mapped(labs[i])
        assert_true(in_srgb(out))
        assert_true(isfinite(out.a) and out.a >= 0.0 and out.a <= 1.0)
    var cols: List[Color] = [
        Color(nanv, 0.5, 0.2, 0.3), Color(infv, infv, infv, 0.4), Color(-infv, 0.5, 0.5, 0.5),
        Color(infv, -infv, 0.0, 0.6), Color(fmax, fmax, fmax, 0.7),
    ]
    for i in range(len(cols)):
        var c = cols[i]
        var s = c.map_gamut_srgb()
        var p = c.map_gamut_p3()
        assert_true(in_srgb(s))
        assert_true(in_p3(p))
        assert_equal(s.a, c.a)
        assert_equal(p.a, c.a)


def test_gamut_map_sweep_within_jnd() raises:
    var ls: List[Float32] = [0.001, 0.05, 0.2, 0.35, 0.5, 0.65, 0.8, 0.95, 0.999]
    var cs: List[Float32] = [0.05, 0.15, 0.30, 0.50, 2.0]
    for li in range(len(ls)):
        for ci in range(len(cs)):
            for hi in range(24):
                var l = ls[li]
                var c = cs[ci]
                var h = Float32(hi) * 15.0
                var rad = to_radians(h)
                var s = sin_(rad)
                var co = cos_(rad)
                var mapped = oklch_mapped(l, c, h)
                assert_true(in_srgb(mapped))
                assert_true(mapped.map_gamut_srgb() == mapped)
                var m = mapped.to_oklab()
                var t = max(m[1] * co + m[2] * s, Float32(0.0))
                assert_true(delta_e_ok(v3(m[0], m[1], m[2]), v3(l, t * co, t * s)) <= GAMUT_MAP_JND)
                var mp = oklch_wide(l, c, h).map_gamut_p3()
                assert_true(in_p3(mp))
                assert_true(mp.map_gamut_p3() == mp)
                var p = mp.to_oklab()
                var tp = max(p[1] * co + p[2] * s, Float32(0.0))
                assert_true(delta_e_ok(v3(p[0], p[1], p[2]), v3(l, tp * co, tp * s)) <= GAMUT_MAP_JND + 1e-4)


def test_bt2020() raises:
    var z = linear_bt2020_to_srgb(v3(0.0, 0.0, 0.0))
    assert_true(z[0] == 0.0 and z[1] == 0.0 and z[2] == 0.0)
    var w = linear_bt2020_to_srgb(v3(1.0, 1.0, 1.0))
    assert_true(w[0] == 1.0 and w[1] == 1.0 and w[2] == 1.0)
    var red = linear_bt2020_to_srgb(v3(1.0, 0.0, 0.0))
    assert_true(abs(red[0] - 1.660491) < 1e-6 and red[1] < -0.12 and red[2] < -0.01)
    var green = linear_bt2020_to_srgb(v3(0.0, 1.0, 0.0))
    assert_true(green[0] < -0.58 and abs(green[1] - 1.1328999) < 1e-6 and green[2] < -0.10)
    var blue = linear_bt2020_to_srgb(v3(0.0, 0.0, 1.0))
    assert_true(blue[0] < -0.07 and blue[1] < -0.008 and abs(blue[2] - 1.1187297) < 1e-6)
    var half = linear_bt2020_to_srgb(v3(0.5, 0.0, 0.0))
    for c in range(3):
        assert_true(abs(half[c] - red[c] * 0.5) < 1e-6)


def test_srgb_to_bt2020_inverts() raises:
    var w = linear_srgb_to_bt2020(v3(1.0, 1.0, 1.0))
    assert_true(w[0] == 1.0 and w[1] == 1.0 and w[2] == 1.0)
    var samples: List[V4] = [
        v3(1.0, 0.0, 0.0), v3(0.0, 1.0, 0.0), v3(0.0, 0.0, 1.0), v3(0.5, 0.25, 0.75), v3(4.93, 1.0, 19.7),
        linear_p3_to_srgb(v3(1.0, 0.0, 0.0)), linear_p3_to_srgb(v3(0.0, 1.0, 0.0)), linear_p3_to_srgb(v3(0.0, 0.0, 1.0)),
    ]
    for i in range(len(samples)):
        var s = samples[i]
        var back = linear_bt2020_to_srgb(linear_srgb_to_bt2020(s))
        for c in range(3):
            assert_true(abs(back[c] - s[c]) < max(abs(s[c]) * 1e-5, Float32(1e-5)))
    var prim: List[V4] = [v3(1.0, 0.0, 0.0), v3(0.0, 1.0, 0.0), v3(0.0, 0.0, 1.0)]
    for i in range(3):
        var o = linear_srgb_to_bt2020(prim[i])
        assert_true(o[0] > 0.0 and o[0] < 1.0 and o[1] > 0.0 and o[1] < 1.0 and o[2] > 0.0 and o[2] < 1.0)


def test_extended_srgb() raises:
    var pos: List[Float32] = [0.0, 0.001, 0.0031308, 0.04045, 0.25, 0.5, 1.0, 1.2249402, 2.0]
    for i in range(len(pos)):
        assert_equal(extended_srgb_encode(pos[i]), srgb_encode(pos[i]))
        assert_equal(extended_srgb_decode(pos[i]), srgb_decode(pos[i]))
    var neg: List[Float32] = [-0.001, -0.019637555, -0.042056955, -0.25, -0.5, -1.0]
    for i in range(len(neg)):
        var enc = extended_srgb_encode(neg[i])
        assert_equal(enc, -srgb_encode(-neg[i]))
        assert_true(abs(extended_srgb_decode(enc) - neg[i]) < 1e-6)
    var e = Color.p3(1.0, 0.0, 0.0).premul_srgb(1.0)
    assert_true(e[0] > 1.09 and e[0] < 1.10)
    assert_true(e[1] < -0.22 and e[1] > -0.24)
    assert_true(e[2] < -0.14 and e[2] > -0.16)
    var rt = Color(extended_srgb_decode(e[0]), extended_srgb_decode(e[1]), extended_srgb_decode(e[2]), e[3]).to_p3()
    assert_true(abs(rt[0] - 1.0) < 1e-5 and abs(rt[1]) < 1e-5 and abs(rt[2]) < 1e-5)


def test_achromatic_exact_neutral_channels() raises:
    var nanv = nan[DType.float32]()
    var infv = inf[DType.float32]()
    var hues: List[Float32] = [0.0, -0.0, 30.0, 90.0, 120.0, 180.0, 240.0, 270.0, 360.0, -45.0, 720.0, nanv, infv, -infv]
    var cz: List[Float32] = [0.0, -0.0]
    for hi in range(len(hues)):
        for ci in range(2):
            var h = hues[hi]
            var c = cz[ci]
            assert_true(oklch(1.0, c, h) == Color.WHITE())
            assert_true(oklch_mapped(1.0, c, h) == Color.WHITE())
            assert_true(oklch_wide(1.0, c, h) == Color.WHITE())
            assert_true(oklcha(1.0, c, h, 0.4) == Color(1.0, 1.0, 1.0, 0.4))
            assert_true(oklcha_mapped(1.0, c, h, 0.4) == Color(1.0, 1.0, 1.0, 0.4))
            assert_true(oklcha_wide(1.0, c, h, 0.4) == Color(1.0, 1.0, 1.0, 0.4))
            var lz: List[Float32] = [0.0, -0.0]
            for k in range(2):
                var black = oklch(lz[k], c, h)
                assert_true(black == Color.BLACK())
                assert_equal(bitcast_u32(black.r), 0)
                assert_equal(bitcast_u32(black.g), 0)
                assert_equal(bitcast_u32(black.b), 0)
                assert_true(oklch_mapped(lz[k], c, h) == Color.BLACK())
                assert_true(oklch_wide(lz[k], c, h) == Color.BLACK())
    var ls: List[Float32] = [0.001, 0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9, 0.985, 0.999]
    for li in range(len(ls)):
        var l = ls[li]
        var y = l * l * l
        var expected = Color(y, y, y, 1.0)
        for hi in range(len(hues)):
            var cl = oklch(l, 0.0, hues[hi])
            assert_true(cl == expected)
            assert_true(oklch_mapped(l, 0.0, hues[hi]) == cl)
            assert_true(oklch_wide(l, 0.0, hues[hi]) == cl)
    var zs: List[Float32] = [0.0, -0.0]
    for i in range(2):
        for j in range(2):
            var az = zs[i]
            var bz = zs[j]
            assert_true(Color.from_oklab(V4(1.0, az, bz, 0.65)) == Color(1.0, 1.0, 1.0, 0.65))
            assert_true(Color.from_oklab_mapped(V4(1.0, az, bz, 0.65)) == Color(1.0, 1.0, 1.0, 0.65))
            assert_true(Color.from_oklab_unclamped(V4(1.0, az, bz, 0.65)) == Color(1.0, 1.0, 1.0, 0.65))
            var mid = Color.from_oklab(V4(0.5, az, bz, 1.0))
            assert_true(mid == Color(0.125, 0.125, 0.125, 1.0))
            assert_true(Color.from_oklab_mapped(V4(0.5, az, bz, 1.0)) == mid)
            assert_true(Color.from_oklab_unclamped(V4(0.5, az, bz, 1.0)) == mid)
            var u = Color.from_oklab(V4(-1e-20, az, bz, 1.0))
            assert_equal(bitcast_u32(u.r), 0)
    assert_true(oklch(1.5, 0.0, 90.0) == Color.WHITE())
    assert_true(oklch_wide(1.5, 0.0, 90.0) == Color(3.375, 3.375, 3.375, 1.0))
    assert_true(oklch(-0.5, 0.0, 90.0) == Color.BLACK())
    assert_true(oklch_wide(-0.5, 0.0, 90.0) == Color(-0.125, -0.125, -0.125, 1.0))


def bitcast_u32(x: Float32) -> UInt32:
    from std.memory import bitcast
    return bitcast[DType.uint32](x)


def test_lanes_overshoot_and_equivalence() raises:
    var base = Color(0.4, 0.2, 0.7, 1.0)
    var lab = base.to_oklab()
    var over = color_read_lanes(V4(lab[0] * 1.2, lab[1] * 1.2, lab[2] * 1.2, 1.2))
    assert_equal(over.a, 1.0)
    assert_true(abs(over.r - base.r) < 1e-5 and abs(over.g - base.g) < 1e-5 and abs(over.b - base.b) < 1e-5)
    var raw = Color(0.5, 0.5, 0.5, 1.0)
    assert_true(raw.to_oklab()[0] > 0.79)
    assert_true(color_read_lanes(V4(0.0, 0.0, 0.0, 0.0)) == Color.TRANSPARENT())
    var rt = color_read_lanes(color_write_lanes(base))
    assert_true(abs(rt.r - base.r) < 1e-5)


def test_wide_gamut_round_trip() raises:
    var ws: List[Color] = [
        Color.p3(1.0, 0.0, 0.0), Color.p3(0.0, 1.0, 0.0), Color.p3(0.0, 0.0, 1.0),
        oklch_wide(0.72, 0.31, 145.0), Color(1.8, -0.15, 2.2, 0.75), Color(1.5, 1.5, 1.5, 1.0),
        Color(-0.25, -0.25, -0.25, 0.5), Color(-0.0, -0.0, -0.0, 1.0), Color(0.0, 0.0, 0.0, 1.0),
    ]
    for i in range(len(ws)):
        var c = ws[i]
        var back = Color.from_oklab_unclamped(c.to_oklab())
        assert_true(abs(back.r - c.r) < 1e-4 and abs(back.g - c.g) < 1e-4 and abs(back.b - c.b) < 1e-4)
        assert_equal(back.a, c.a)
        if c.r == 0.0 and c.g == 0.0 and c.b == 0.0:
            assert_equal(bitcast_u32(back.r), 0)


def test_hex_rejects_invalid() raises:
    var bad: List[String] = ["", "#", "ff0000", "#12", "#1234", "#12345", "#1234567", "#123456789", "#ggg", "#+1+2+3",
        "#+1+2+3+4", "#é1", "#1é", "#€", "#é12", "#🦀", "#é1234", "#12é34", "#é123456", "#€€"]
    for i in range(len(bad)):
        assert_false(Bool(parse_hex(bad[i])), bad[i])
    var orange = Color(srgb_decode(1.0), srgb_decode(Float32(136.0) / 255.0), 0.0, 1.0)
    assert_true(parse_hex("#f80").value() == orange)
    assert_true(parse_hex("#F80").value() == orange)
    assert_true(parse_hex("#ff8800").value() == orange)
    assert_true(parse_hex("#FF8800").value() == orange)
    assert_true(parse_hex("#000").value() == Color.BLACK())
    assert_true(parse_hex("#fff").value() == Color.WHITE())
    assert_true(parse_hex("#ff880080").value() == Color(orange.r, orange.g, orange.b, Float32(128.0) / 255.0))
    assert_true(parse_hex("#00000000").value() == Color.TRANSPARENT())


def test_mix_premul() raises:
    var half = Color.WHITE().mix_premul(Color.TRANSPARENT(), 0.5)
    assert_true(half == Color(1.0, 1.0, 1.0, 0.5))
    assert_true(Color.WHITE().mix_premul(Color.TRANSPARENT(), 1.0) == Color.TRANSPARENT())
    assert_true(Color.WHITE().mix_premul(Color.BLACK(), 0.0) == Color.WHITE())
    assert_true(Color.WHITE().mix_premul(Color.BLACK(), 1.0) == Color.BLACK())
    var red = Color(1.0, 0.0, 0.0, 0.5)
    var blue = Color(0.0, 0.0, 1.0, 1.0)
    var h = red.mix_premul(blue, 0.5)
    var a: Float32 = 0.75
    assert_true(abs(h.a - a) < 1e-6)
    assert_true(abs(h.r - 0.5 * 0.5 / a) < 1e-6 and abs(h.b - 1.0 * 0.5 / a) < 1e-6)
    assert_true(red.mix_premul(blue, 0.0) == red)


def test_srgb_constructors() raises:
    assert_true(Color.srgb(0x000000) == Color.BLACK())
    assert_true(Color.srgb(0xFFFFFF) == Color.WHITE())
    assert_true(Color.srgba(0x00000000) == Color.TRANSPARENT())
    assert_true(Color.srgba(0xFFFFFFFF) == Color.WHITE())
    var mid = Color.srgb(0x808080)
    var em = srgb_decode(Float32(128.0) / 255.0)
    assert_true(mid == Color.srgb_u8(0x80, 0x80, 0x80))
    assert_true(parse_hex("#808080").value() == mid)
    assert_true(mid == Color(em, em, em, 1.0))
    assert_true(abs(mid.r - 0.2158605) < 1e-6)
    assert_true(Color.srgb(0xFF123456) == Color.srgb(0x123456))
    assert_true(Color.srgb(0xAAFFFFFF) == Color.WHITE())
    assert_equal(Color.srgba(0x123456CC).hex(), "#123456cc")
    assert_equal(Color.srgba(0x80808080).hex(), "#80808080")
    for v in range(256):
        var u = UInt32(v)
        var packed = (u << 16) | (u << 8) | u
        var c = Color.srgb(packed)
        assert_true(c == Color.srgb_u8(UInt8(v), UInt8(v), UInt8(v)))
        var hx = String("#") + _h2(v) + _h2(v) + _h2(v)
        assert_true(parse_hex(hx).value() == c)
        assert_equal(c.hex(), hx + "ff")


def _h2(v: Int) -> String:
    var d = "0123456789abcdef".as_bytes()
    return chr(Int(d[v >> 4])) + chr(Int(d[v & 15]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
