# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/color_matrix_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import nan, inf, isfinite
from std.memory import bitcast
from rune_core.color import Color, V4, hash_bits
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_core.color_matrix import ColorMatrix

comptime PI: Float32 = 3.14159274101257324
comptime FRAC_PI_2: Float32 = 1.57079637050628662
comptime TAU: Float32 = 6.28318548202514648


def approx(a: Float32, b: Float32, eps: Float32) -> Bool:
    return abs(a - b) <= eps


def approx4(a: V4, b: V4, eps: Float32) -> Bool:
    for i in range(4):
        if not approx(a[i], b[i], eps):
            return False
    return True


def approx_mat(a: ColorMatrix, b: ColorMatrix, eps: Float32) -> Bool:
    for i in range(20):
        if not approx(a.m[i], b.m[i], eps):
            return False
    return True


def test_identity_default_and_round_trip_conversions() raises:
    assert_true(ColorMatrix() == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.IDENTITY().is_identity())
    assert_true(ColorMatrix.IDENTITY().is_finite())
    var rows: List[List[Float32]] = [
        [1.0, 2.0, 3.0, 4.0, 5.0],
        [6.0, 7.0, 8.0, 9.0, 10.0],
        [11.0, 12.0, 13.0, 14.0, 15.0],
        [16.0, 17.0, 18.0, 19.0, 20.0],
    ]
    var m = ColorMatrix.from_rows(rows)
    var back = m.to_rows()
    for r in range(4):
        for c in range(5):
            assert_equal(back[r][c], rows[r][c])
    assert_true(ColorMatrix.from_array(m.to_array()) == m)
    assert_true(not m.is_identity())
    var t = m.to_columns_4x4_and_offset()
    var v = V4(0.25, 0.5, 0.75, 0.9)
    var from_cols = t[1]
    for c in range(4):
        for r in range(4):
            from_cols[r] += t[0][c][r] * v[c]
    assert_true(approx4(from_cols, m.apply_srgb_unclamped(v), 1e-5))


def test_hash_bits_matches_eq_for_signed_zero_and_nan() raises:
    var neg = ColorMatrix.IDENTITY().to_array()
    neg[1] = -0.0
    var mn = ColorMatrix.from_array(neg)
    assert_true(mn == ColorMatrix.IDENTITY())
    assert_true(mn.is_identity())
    for i in range(20):
        assert_equal(hash_bits(mn.m[i]), hash_bits(ColorMatrix.IDENTITY().m[i]))
    assert_equal(bitcast[DType.uint32](mn.canonicalize().m[1]), 0)
    var na = ColorMatrix.IDENTITY().to_array()
    var nb = ColorMatrix.IDENTITY().to_array()
    na[0] = nan[DType.float32]()
    nb[0] = -nan[DType.float32]()
    var ma = ColorMatrix.from_array(na)
    assert_true(not ma.is_finite())
    assert_true(not ma.is_identity())
    assert_equal(hash_bits(na[0]), hash_bits(nb[0]))


def test_non_finite_inputs_return_identity() raises:
    var bads: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    var id = ColorMatrix.IDENTITY()
    for i in range(3):
        var bad = bads[i]
        assert_true(ColorMatrix.brightness(bad) == id)
        assert_true(ColorMatrix.contrast(bad) == id)
        assert_true(ColorMatrix.saturate(bad) == id)
        assert_true(ColorMatrix.grayscale(bad) == id)
        assert_true(ColorMatrix.sepia(bad) == id)
        assert_true(ColorMatrix.invert(bad) == id)
        assert_true(ColorMatrix.hue_rotate(bad) == id)
        assert_true(ColorMatrix.hue_rotate_deg(bad) == id)
        assert_true(ColorMatrix.opacity(bad) == id)


def test_brightness_matches_color_brightness() raises:
    var sample = Color(srgb_decode(0.5), srgb_decode(0.4), srgb_decode(0.9), 0.75)
    assert_true(ColorMatrix.brightness(1.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.brightness(-2.0) == ColorMatrix.brightness(0.0))
    var ks: List[Float32] = [0.0, 0.25, 0.5, 1.0, 1.25, 2.5]
    for i in range(len(ks)):
        var a = ColorMatrix.brightness(ks[i]).apply(sample)
        var b = sample.brightness(ks[i])
        assert_true(approx4(V4(a.r, a.g, a.b, a.a), V4(b.r, b.g, b.b, b.a), 1e-6))


def test_contrast() raises:
    assert_true(ColorMatrix.contrast(1.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.contrast(-1.0) == ColorMatrix.contrast(0.0))
    var mid = V4(0.5, 0.5, 0.5, 0.6)
    var cs: List[Float32] = [0.0, 0.4, 1.0, 1.8, 3.0]
    for i in range(len(cs)):
        assert_true(approx4(ColorMatrix.contrast(cs[i]).apply_srgb(mid), mid, 1e-6))
    assert_true(approx4(ColorMatrix.contrast(0.0).apply_srgb(V4(0.1, 0.8, 0.3, 0.9)), V4(0.5, 0.5, 0.5, 0.9), 1e-6))
    assert_true(approx4(ColorMatrix.contrast(2.0).apply_srgb(V4(0.75, 0.25, 0.9, 1.0)), V4(1.0, 0.0, 1.0, 1.0), 1e-6))


def test_saturate_and_grayscale() raises:
    assert_true(ColorMatrix.saturate(1.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.grayscale(0.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.grayscale(-0.5) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.grayscale(2.0) == ColorMatrix.grayscale(1.0))
    assert_true(ColorMatrix.grayscale(1.0) == ColorMatrix.saturate(0.0))
    assert_true(ColorMatrix.grayscale(0.35) == ColorMatrix.saturate(1.0 - 0.35))
    var vs: List[Float32] = [0.0, 0.2, 0.5, 0.85, 1.0]
    var ss: List[Float32] = [0.0, 0.5, 1.0, 1.8, 2.5]
    for i in range(len(vs)):
        var grey = V4(vs[i], vs[i], vs[i], 0.8)
        for j in range(len(ss)):
            assert_true(approx4(ColorMatrix.saturate(ss[j]).apply_srgb(grey), grey, 1e-6))
    var g = ColorMatrix.grayscale(1.0).apply_srgb(V4(0.0, 1.0, 0.0, 0.7))
    assert_true(approx4(g, V4(0.7152, 0.7152, 0.7152, 0.7), 1e-6))


def test_sepia_invert_opacity_luminance_to_alpha() raises:
    assert_true(ColorMatrix.sepia(0.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.sepia(1.5) == ColorMatrix.sepia(1.0))
    assert_true(approx4(ColorMatrix.sepia(1.0).apply_srgb(V4(1.0, 0.0, 0.0, 0.5)), V4(0.393, 0.349, 0.272, 0.5), 1e-6))
    assert_true(ColorMatrix.invert(0.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.invert(2.0) == ColorMatrix.invert(1.0))
    assert_true(approx4(ColorMatrix.invert(1.0).apply_srgb(V4(0.2, 0.6, 0.9, 0.4)), V4(0.8, 0.4, 0.1, 0.4), 1e-6))
    assert_true(approx4(ColorMatrix.invert(0.5).apply_srgb(V4(0.1, 0.9, 0.3, 0.8)), V4(0.5, 0.5, 0.5, 0.8), 1e-6))
    assert_true(ColorMatrix.opacity(1.0) == ColorMatrix.IDENTITY())
    assert_true(ColorMatrix.opacity(2.0) == ColorMatrix.IDENTITY())
    assert_true(approx4(ColorMatrix.opacity(0.4).apply_srgb(V4(0.8, 0.2, 0.5, 0.5)), V4(0.8, 0.2, 0.5, 0.2), 1e-6))
    var l2a = ColorMatrix.luminance_to_alpha().apply_srgb(V4(1.0, 0.5, 0.0, 0.2))
    assert_true(approx4(l2a, V4(0.0, 0.0, 0.0, 0.2126 + 0.7152 * 0.5), 1e-6))


def test_hue_rotate() raises:
    var id = ColorMatrix.IDENTITY()
    assert_true(ColorMatrix.hue_rotate(0.0) == id)
    assert_true(ColorMatrix.hue_rotate_deg(0.0) == id)
    assert_true(approx_mat(ColorMatrix.hue_rotate(TAU), id, 1e-5))
    assert_true(approx_mat(ColorMatrix.hue_rotate_deg(90.0), ColorMatrix.hue_rotate(FRAC_PI_2), 1e-6))
    assert_true(approx_mat(ColorMatrix.hue_rotate_deg(180.0), ColorMatrix.hue_rotate(PI), 1e-6))
    var angles: List[Float32] = [0.3, FRAC_PI_2, PI, -1.1, 4.7]
    var vs: List[Float32] = [0.0, 0.35, 0.7, 1.0]
    for i in range(len(angles)):
        var m = ColorMatrix.hue_rotate(angles[i])
        for j in range(len(vs)):
            var grey = V4(vs[j], vs[j], vs[j], 0.9)
            assert_true(approx4(m.apply_srgb(grey), grey, 1e-5))
    var round = ColorMatrix.hue_rotate(PI).then(ColorMatrix.hue_rotate(PI))
    assert_true(approx_mat(round, id, 1e-5))


def test_then_composes() raises:
    assert_true(ColorMatrix.invert(1.0).then(ColorMatrix.invert(1.0)) == ColorMatrix.IDENTITY())
    var a = ColorMatrix.brightness(2.0)
    var b = ColorMatrix.invert(1.0)
    var x = V4(0.3, 0.2, 0.1, 0.8)
    var ab = a.then(b).apply_srgb_unclamped(x)
    assert_true(approx4(ab, b.apply_srgb_unclamped(a.apply_srgb_unclamped(x)), 1e-6))
    assert_true(approx(ab[0], 0.4, 1e-6))
    var ba = b.then(a).apply_srgb_unclamped(x)
    assert_true(approx4(ba, a.apply_srgb_unclamped(b.apply_srgb_unclamped(x)), 1e-6))
    assert_true(approx(ba[0], 1.4, 1e-6))
    var c = ColorMatrix.sepia(0.6)
    assert_true(approx_mat(a.then(b).then(c), a.then(b.then(c)), 1e-5))
    assert_true(ColorMatrix.IDENTITY().then(c) == c)
    assert_true(c.then(ColorMatrix.IDENTITY()) == c)


def test_mix() raises:
    var a = ColorMatrix.IDENTITY()
    var b = ColorMatrix.sepia(1.0)
    assert_true(a.mix(b, 0.0) == a)
    assert_true(a.mix(b, 1.0) == b)
    assert_true(a.mix(b, nan[DType.float32]()) == a)
    assert_true(a.mix(b, inf[DType.float32]()) == a)
    assert_true(approx_mat(a.mix(b, 0.5), ColorMatrix.sepia(0.5), 1e-6))


def test_apply_identity_nan_p3() raises:
    var p3_red = Color.p3(1.0, 0.0, 0.0)
    assert_true(ColorMatrix.IDENTITY().apply(p3_red) == p3_red)
    var f = ColorMatrix.grayscale(1.0).apply(p3_red)
    assert_true(isfinite(f.r) and isfinite(f.g) and isfinite(f.b))
    assert_true(approx(f.r, f.g, 1e-6) and approx(f.g, f.b, 1e-6))
    assert_true(f.r >= 0.0 and f.r <= 1.0)
    var nm = List[Float32]()
    for _ in range(20):
        nm.append(nan[DType.float32]())
    var o = ColorMatrix.from_array(nm).apply_srgb(V4(0.5, 0.5, 0.5, 1.0))
    assert_true(o[0] == 0.0 and o[1] == 0.0 and o[2] == 0.0 and o[3] == 0.0)


def test_apply_premul() raises:
    var c = Color(srgb_decode(0.8), srgb_decode(0.3), srgb_decode(0.2), 0.5)
    var m = ColorMatrix.saturate(1.4).then(ColorMatrix.invert(0.75)).then(ColorMatrix.opacity(0.6))
    var expected = m.apply(c)
    assert_true(approx4(m.apply_premul(c.premul_srgb(1.0), True), expected.premul_srgb(1.0), 1e-5))
    assert_true(approx4(m.apply_premul(c.premul(1.0), False), expected.premul(1.0), 1e-5))
    assert_true(approx4(ColorMatrix.invert(1.0).apply_premul(V4(0.0), True), V4(0.0), 0.0))
    assert_true(approx4(ColorMatrix.invert(1.0).apply_premul(V4(0.0), False), V4(0.0), 0.0))
    var arr = ColorMatrix.IDENTITY().to_array()
    arr[4] = 1.0
    arr[19] = 0.5
    var om = ColorMatrix.from_array(arr)
    assert_true(approx4(om.apply_premul(V4(0.0), True), V4(0.5, 0.0, 0.0, 0.5), 1e-6))
    assert_true(approx4(om.apply_premul(V4(0.0), False), V4(0.5, 0.0, 0.0, 0.5), 1e-6))


def test_cpu_pixel_buffer_passes() raises:
    var rgba: List[UInt8] = [255, 0, 102, 200, 0, 255, 0, 255, 0xAA, 0xBB]
    var orig = rgba.copy()
    ColorMatrix.IDENTITY().apply_rgba_u8(rgba)
    for i in range(10):
        assert_equal(rgba[i], orig[i])
    ColorMatrix.invert(1.0).apply_rgba_u8(rgba)
    var want: List[UInt8] = [0, 255, 153, 200, 255, 0, 255, 255, 0xAA, 0xBB]
    for i in range(10):
        assert_equal(rgba[i], want[i])
    var bgra: List[UInt8] = [0, 0, 128, 128, 0, 0, 0, 0, 0xCC]
    ColorMatrix.invert(1.0).apply_bgra_premul_u8(bgra)
    var wb: List[UInt8] = [128, 128, 0, 128, 0, 0, 0, 0, 0xCC]
    for i in range(9):
        assert_equal(bgra[i], wb[i])
    var c = Color(srgb_decode(0.6), srgb_decode(0.2), srgb_decode(0.8), 0.5)
    var m = ColorMatrix.grayscale(1.0)
    var fpx: List[V4] = [c.premul(1.0)]
    m.apply_premul_f32(fpx, False)
    assert_true(approx4(fpx[0], m.apply(c).premul(1.0), 1e-5))
    var enc = srgb_encode(m.apply(c).r)
    assert_true(approx(enc, 0.2126 * 0.6 + 0.7152 * 0.2 + 0.0722 * 0.8, 1e-5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
