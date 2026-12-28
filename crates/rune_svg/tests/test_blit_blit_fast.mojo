# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/blit_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported here: composite_pixmap_matches_reference_for_widths_0_to_37_and_scales and
# blend_mode_pixel_matches_reference_all_modes_and_alphas (2 of 3 upstream tests).
#
# Not ported: radial_fast_paths_match_quadratic_reference_and_regression_cases. It needs
# GradientDef / RadialGradient fixtures, the radial GradientSampler constructor path and the
# quadratic reference (ref_build_lut and the radial reference in the upstream file). Deferred to
# a later pass of step 69.13; the GradientLut and GradientSampler ports exist but this test has
# not been wired to them yet.
from std.math import sqrt
from std.testing import TestSuite, assert_equal

from rune_svg.blit.pixmap import (
    Pixmap,
    Rgba,
    blend_mode_pixel,
    mul255,
    round_half_away,
    src_over_pixel,
)
from rune_svg.blit_stub import (
    BM_NORMAL,
    BM_MULTIPLY,
    BM_SCREEN,
    BM_OVERLAY,
    BM_DARKEN,
    BM_LIGHTEN,
    BM_COLOR_DODGE,
    BM_COLOR_BURN,
    BM_HARD_LIGHT,
    BM_SOFT_LIGHT,
    BM_DIFFERENCE,
    BM_EXCLUSION,
)


def assert_bytes(left: List[UInt8], right: List[UInt8]) raises:
    assert_equal(len(left), len(right))
    for i in range(len(left)):
        assert_equal(left[i], right[i])


def clamp01(x: Float32) -> Float32:
    return min(max(x, Float32(0.0)), Float32(1.0))


def ref_hard_light(cb: Float32, cs: Float32) -> Float32:
    if cs <= 0.5:
        return cb * (2.0 * cs)
    var s = 2.0 * cs - 1.0
    return cb + s - cb * s


def ref_blend_channel(cb: Float32, cs: Float32, mode: Int) -> Float32:
    if mode == BM_NORMAL:
        return cs
    if mode == BM_MULTIPLY:
        return cb * cs
    if mode == BM_SCREEN:
        return cb + cs - cb * cs
    if mode == BM_OVERLAY:
        return ref_hard_light(cs, cb)
    if mode == BM_DARKEN:
        return min(cb, cs)
    if mode == BM_LIGHTEN:
        return max(cb, cs)
    if mode == BM_COLOR_DODGE:
        if cb <= 0.0:
            return 0.0
        if cs >= 1.0:
            return 1.0
        return min(cb / (1.0 - cs), 1.0)
    if mode == BM_COLOR_BURN:
        if cb >= 1.0:
            return 1.0
        if cs <= 0.0:
            return 0.0
        return 1.0 - min((1.0 - cb) / cs, 1.0)
    if mode == BM_HARD_LIGHT:
        return ref_hard_light(cb, cs)
    if mode == BM_SOFT_LIGHT:
        if cs <= 0.5:
            return cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb)
        var d: Float32
        if cb <= 0.25:
            d = ((16.0 * cb - 12.0) * cb + 4.0) * cb
        else:
            d = sqrt(cb)
        return cb + (2.0 * cs - 1.0) * (d - cb)
    if mode == BM_DIFFERENCE:
        var diff = cb - cs
        return diff if diff >= 0.0 else -diff
    # BM_EXCLUSION
    return cb + cs - 2.0 * cb * cs


def ref_blend_mode_pixel(mut dst: List[UInt8], src: Rgba, mode: Int):
    var sa = Float32(Int(src[3])) / 255.0
    var da = Float32(Int(dst[3])) / 255.0
    if sa <= 0.0:
        return
    if da <= 0.0:
        for c in range(4):
            dst[c] = src[c]
        return
    var out_a = sa + da - sa * da
    var inv_sa = 1.0 / sa
    var inv_da = 1.0 / da
    for c in range(3):
        var sp = Float32(Int(src[c])) / 255.0
        var dp = Float32(Int(dst[c])) / 255.0
        var cs = clamp01(sp * inv_sa)
        var cd = clamp01(dp * inv_da)
        var b = ref_blend_channel(cd, cs, mode)
        var out_p = (1.0 - da) * sp + (1.0 - sa) * dp + sa * da * b
        dst[c] = UInt8(Int(round_half_away(min(max(out_p, 0.0), out_a) * 255.0)))
    dst[3] = UInt8(Int(round_half_away(clamp01(out_a) * 255.0)))


def ref_composite_pixmap(
    mut dst: Pixmap, src: Pixmap, offset_x: Int, offset_y: Int, opacity: Float32, mode: Int
):
    var alpha_scale = Int(round_half_away(clamp01(opacity) * 255.0))
    if alpha_scale == 0:
        return
    var dw = Int(dst.width)
    var dh = Int(dst.height)
    var sw = Int(src.width)
    var sh = Int(src.height)
    var x0 = max(offset_x, 0)
    var y0 = max(offset_y, 0)
    var x1 = min(offset_x + sw, dw)
    var y1 = min(offset_y + sh, dh)
    if x0 >= x1 or y0 >= y1:
        return
    for dy in range(y0, y1):
        var sy = dy - offset_y
        for dx in range(x0, x1):
            var sx = dx - offset_x
            var s_idx = (sy * sw + sx) * 4
            var sp = List[Int]()
            for c in range(4):
                sp.append(Int(src.data[s_idx + c]))
            if sp[3] == 0:
                continue
            if alpha_scale < 255:
                for c in range(4):
                    sp[c] = mul255(sp[c], alpha_scale)
                if sp[3] == 0:
                    continue
            var pix = Rgba(UInt8(sp[0]), UInt8(sp[1]), UInt8(sp[2]), UInt8(sp[3]))
            var d_idx = (dy * dw + dx) * 4
            if mode == BM_NORMAL:
                src_over_pixel(dst.data, d_idx, pix)
            else:
                blend_mode_pixel(dst.data, d_idx, pix, mode)


def make_src(w: Int, h: Int) raises -> Pixmap:
    var data = List[UInt8](length=w * h * 4, fill=UInt8(0))
    for y in range(h):
        for x in range(w):
            var m = x % 11
            var r = 0
            var g = 0
            var b = 0
            var a = 0
            if y == 0:
                pass
            elif y == 1 and m <= 3:
                pass
            elif m == 4:
                r = (x * 37) & 255
                g = 200
                b = 90
                a = 255
            elif m == 5:
                r = 40
                g = 20
                b = 10
                a = 1
            elif m == 6:
                r = 120
                g = 80
                b = 40
                a = 0
            else:
                r = (x * 19 + y * 53) & 127
                g = 60
                b = 90
                a = 128 + ((x * 7) & 127)
            var idx = (y * w + x) * 4
            data[idx] = UInt8(r)
            data[idx + 1] = UInt8(g)
            data[idx + 2] = UInt8(b)
            data[idx + 3] = UInt8(a)
    return Pixmap.from_premul_vec(UInt32(w), UInt32(h), data^).value().copy()


def test_composite_pixmap_matches_reference_for_widths_0_to_37_and_scales() raises:
    var modes = List[Int]()
    modes.append(BM_NORMAL)
    modes.append(BM_MULTIPLY)
    modes.append(BM_SCREEN)
    modes.append(BM_DIFFERENCE)
    var scales = List[Int]()
    scales.append(0)
    scales.append(1)
    scales.append(128)
    scales.append(255)
    for overlap in range(38):
        var src_w = max(overlap, 1)
        var dst_w = src_w + 4
        var src = make_src(src_w, 3)
        var base_data = List[UInt8]()
        for i in range(dst_w * 3 * 4):
            base_data.append(UInt8(((i * 29 + 11) & 255)))
        var base = Pixmap.from_premul_vec(UInt32(dst_w), UInt32(3), base_data^).value().copy()
        var offsets = List[Tuple[Int, Int]]()
        if overlap == 0:
            offsets.append((dst_w, 0))
            offsets.append((-1, 0))
        else:
            offsets.append((0, 0))
            offsets.append((2, 0))
            offsets.append((-1, -1))
            offsets.append((3, 1))
        for mode in modes:
            for scale in scales:
                var opacity = Float32(scale) / 255.0
                for off in offsets:
                    var got = base.copy()
                    var want = base.copy()
                    got.composite_pixmap(src, Int32(off[0]), Int32(off[1]), opacity, mode)
                    ref_composite_pixmap(want, src, off[0], off[1], opacity, mode)
                    assert_bytes(got.data, want.data)


def test_blend_mode_pixel_matches_reference_all_modes_and_alphas() raises:
    var alphas = List[Int]()
    for a in [0, 1, 37, 128, 254, 255]:
        alphas.append(a)
    var chans = List[Int]()
    for c in [0, 1, 17, 63, 127, 128, 191, 254, 255]:
        chans.append(c)
    for mode in range(12):
        for sa in alphas:
            for da in alphas:
                for sc in chans:
                    for dc in chans:
                        var src = Rgba(
                            UInt8(sc), UInt8(255 - sc), UInt8(min(sc, sa)), UInt8(sa)
                        )
                        var got = List[UInt8]()
                        got.append(UInt8(dc))
                        got.append(UInt8(255 - dc))
                        got.append(UInt8(min(dc, da)))
                        got.append(UInt8(da))
                        var want = got.copy()
                        blend_mode_pixel(got, 0, src, mode)
                        ref_blend_mode_pixel(want, src, mode)
                        assert_bytes(got, want)
        # Exhaustive sweep of the opaque-over-opaque fast path across all 256 byte values.
        for v in range(256):
            var src = Rgba(UInt8(v), UInt8((v * 3) & 255), UInt8(255 - v), UInt8(255))
            var got = List[UInt8]()
            got.append(UInt8(255 - v))
            got.append(UInt8((v * 5) & 255))
            got.append(UInt8(v))
            got.append(UInt8(255))
            var want = got.copy()
            blend_mode_pixel(got, 0, src, mode)
            ref_blend_mode_pixel(want, src, mode)
            assert_bytes(got, want)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
