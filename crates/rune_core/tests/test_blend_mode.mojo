# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/blend_mode_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import nan, inf
from rune_core.blend_mode import BlendMode, Blend, V4

comptime U4 = SIMD[DType.uint8, 4]


def approx4(a: V4, b: V4, eps: Float32) -> Bool:
    for i in range(4):
        if abs(a[i] - b[i]) > eps:
            return False
    return True


def test_discriminants_aliases_names_roundtrip() raises:
    assert_true(BlendMode.SRC_OVER() == BlendMode.Normal)
    assert_true(BlendMode.ADD() == BlendMode.PlusLighter)
    assert_true(BlendMode.from_blend(Blend.SourceOver) == BlendMode.Normal)
    assert_true(BlendMode.from_blend(Blend.PlusLighter) == BlendMode.PlusLighter)
    assert_true(not BlendMode.from_u8(UInt8(BlendMode.COUNT)))
    assert_true(not BlendMode.from_u8(255))
    var all = BlendMode.all()
    var names = List[String]()
    for idx in range(len(all)):
        var mode = all[idx]
        assert_equal(Int(mode.as_u8()), idx)
        assert_true(BlendMode.from_u8(UInt8(idx)).value() == mode)
        assert_equal(mode.is_normal(), mode == BlendMode.Normal)
        for j in range(len(names)):
            assert_true(names[j] != mode.name())
        names.append(mode.name())


def test_transparent_source_invariance() raises:
    var dsts: List[V4] = [V4(0.0, 0.0, 0.0, 0.0), V4(0.4, 0.6, 0.8, 1.0), V4(0.2, 0.1, 0.3, 0.5), V4(1.0, 0.0, 0.5, 1.0)]
    var all = BlendMode.all()
    for m in range(len(all)):
        var mode = all[m]
        for k in range(len(dsts)):
            var dst = dsts[k]
            var out = mode.blend_premul_unorm(V4(0.0), dst)
            if mode.preserves_transparent_source():
                assert_true(approx4(out, dst, 1e-6))
            elif mode == BlendMode.Darken:
                assert_true(approx4(out, V4(0.0, 0.0, 0.0, dst[3]), 1e-6))
            else:
                assert_true(approx4(out, V4(0.0), 1e-6))


def test_premul_float_equations() raises:
    var s = V4(0.4, 0.2, 0.1, 0.5)
    var d = V4(0.2, 0.4, 0.6, 0.8)
    assert_true(approx4(BlendMode.Normal.blend_premul_f32(s, d), V4(0.50, 0.40, 0.40, 0.90), 1e-6))
    assert_true(approx4(BlendMode.PlusLighter.blend_premul_f32(s, d), V4(0.60, 0.60, 0.70, 1.30), 1e-6))
    assert_true(approx4(BlendMode.PlusLighter.blend_premul_unorm(s, d), V4(0.60, 0.60, 0.70, 1.00), 1e-6))
    assert_true(approx4(BlendMode.Multiply.blend_premul_f32(s, d), V4(0.18, 0.28, 0.36, 0.90), 1e-6))
    assert_true(approx4(BlendMode.Screen.blend_premul_f32(s, d), V4(0.52, 0.52, 0.64, 0.90), 1e-6))
    assert_true(approx4(BlendMode.Darken.blend_premul_f32(s, d), V4(0.20, 0.20, 0.10, 0.90), 1e-6))
    assert_true(approx4(BlendMode.Lighten.blend_premul_f32(s, d), V4(0.40, 0.40, 0.60, 0.90), 1e-6))
    assert_true(approx4(BlendMode.DstOver.blend_premul_f32(s, d), V4(0.28, 0.44, 0.62, 0.90), 1e-6))
    assert_true(approx4(BlendMode.SrcAtop.blend_premul_f32(s, d), V4(0.42, 0.36, 0.38, 0.80), 1e-6))
    assert_true(approx4(BlendMode.DstOut.blend_premul_f32(s, d), V4(0.10, 0.20, 0.30, 0.40), 1e-6))
    assert_true(approx4(BlendMode.Xor.blend_premul_f32(s, d), V4(0.18, 0.24, 0.32, 0.50), 1e-6))
    assert_true(approx4(BlendMode.SrcIn.blend_premul_f32(s, d), V4(0.32, 0.16, 0.08, 0.40), 1e-6))
    assert_true(approx4(BlendMode.DstIn.blend_premul_f32(s, d), V4(0.10, 0.20, 0.30, 0.40), 1e-6))

    var so = V4(0.6, 0.2, 0.8, 1.0)
    var do = V4(0.5, 0.5, 0.5, 1.0)
    assert_true(approx4(BlendMode.Multiply.blend_premul_unorm(so, do), V4(0.30, 0.10, 0.40, 1.0), 1e-6))
    assert_true(approx4(BlendMode.Screen.blend_premul_unorm(so, do), V4(0.80, 0.60, 0.90, 1.0), 1e-6))
    assert_true(approx4(BlendMode.Darken.blend_premul_unorm(so, do), V4(0.50, 0.20, 0.50, 1.0), 1e-6))
    assert_true(approx4(BlendMode.Lighten.blend_premul_unorm(so, do), V4(0.60, 0.50, 0.80, 1.0), 1e-6))
    assert_true(approx4(BlendMode.DstOver.blend_premul_unorm(so, do), do, 1e-6))
    assert_true(approx4(BlendMode.SrcAtop.blend_premul_unorm(so, do), so, 1e-6))
    assert_true(approx4(BlendMode.DstOut.blend_premul_unorm(so, do), V4(0.0), 1e-6))
    assert_true(approx4(BlendMode.Xor.blend_premul_unorm(so, do), V4(0.0), 1e-6))
    assert_true(approx4(BlendMode.SrcIn.blend_premul_unorm(so, do), so, 1e-6))
    assert_true(approx4(BlendMode.DstIn.blend_premul_unorm(so, do), do, 1e-6))

    var gs = V4(0.5, 0.25, 0.0, 0.5)
    var wg = V4(1.0)
    var aa = V4(0.5)
    assert_true(approx4(BlendMode.SrcIn.blend_premul_unorm(gs, wg), gs, 1e-6))
    assert_true(approx4(BlendMode.SrcIn.blend_premul_unorm(gs, V4(0.0)), V4(0.0), 1e-6))
    assert_true(approx4(BlendMode.SrcIn.blend_premul_unorm(gs, aa), V4(0.25, 0.125, 0.0, 0.25), 1e-6))
    assert_true(approx4(BlendMode.DstIn.blend_premul_unorm(wg, gs), gs, 1e-6))
    assert_true(approx4(BlendMode.DstIn.blend_premul_unorm(aa, gs), V4(0.25, 0.125, 0.0, 0.25), 1e-6))


def _round_u8(v: Float32) -> Int:
    from rune_motion.math import round_away
    return Int(round_away(v * 255.0))


def test_bgra_u8_matches_unorm_math() raises:
    var srcs: List[U4] = [U4(204, 102, 51, 255), U4(102, 51, 26, 128), U4(255, 255, 255, 255), U4(0, 0, 0, 0), U4(90, 140, 210, 220)]
    var dsts: List[U4] = [U4(128, 179, 64, 255), U4(51, 102, 153, 204), U4(255, 255, 255, 255), U4(80, 120, 160, 200), U4(0, 0, 0, 0)]
    var all = BlendMode.all()
    for m in range(len(all)):
        var mode = all[m]
        for p in range(len(srcs)):
            var sf = V4(0.0)
            var df = V4(0.0)
            for i in range(4):
                sf[i] = Float32(srcs[p][i]) / 255.0
                df[i] = Float32(dsts[p][i]) / 255.0
            var expected = mode.blend_premul_unorm(sf, df)
            var px = U4(dsts[p][2], dsts[p][1], dsts[p][0], dsts[p][3])
            mode.blend_bgra_u8(px, sf)
            var actual = U4(px[2], px[1], px[0], px[3])
            for ch in range(4):
                assert_true(abs(Int(actual[ch]) - _round_u8(expected[ch])) <= 1)
        var px = U4(64, 128, 192, 255)
        mode.blend_bgra_u8(px, V4(nan[DType.float32](), inf[DType.float32](), -inf[DType.float32](), nan[DType.float32]()))
        var ez = mode.blend_premul_unorm(V4(0.0), V4(192.0 / 255.0, 128.0 / 255.0, 64.0 / 255.0, 1.0))
        var actual = U4(px[2], px[1], px[0], px[3])
        for ch in range(4):
            assert_true(abs(Int(actual[ch]) - _round_u8(ez[ch])) <= 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
