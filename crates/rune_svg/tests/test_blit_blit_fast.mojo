# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/blit_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported here (3 of 3 upstream tests, no threads or unwinding):
#   composite_pixmap_matches_reference_for_widths_0_to_37_and_scales
#   blend_mode_pixel_matches_reference_all_modes_and_alphas
#   radial_fast_paths_match_quadratic_reference_and_regression_cases (the cfg(feature = "svg")
#     block; the Rust Arc fixtures are plain List values here, and the "exact apex" and
#     "hard stop" regressions are kept as value checks)
from std.math import sqrt
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.blit.gradient import GradientLut, GradientSampler
from rune_svg.blit.pixmap import (
    Pixmap,
    Rgba,
    blend_mode_pixel,
    mul255,
    premul_rgba,
    round_half_away,
    scale_premul,
    src_over_pixel,
)
from rune_svg.compile_defs import (
    GRAD_RADIAL,
    SPREAD_PAD,
    SPREAD_REFLECT,
    SPREAD_REPEAT,
    UNITS_USER_SPACE,
    GradientDef,
    GradientStop,
)
from rune_svg.compile_shapes import invert_tf, map_pt
from rune_svg.geom import Transform
from rune_svg.xml_mod import LEN_NUMBER, Length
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


def st(offset: Float32, color: Rgba) -> GradientStop:
    return GradientStop(offset, color, False, Float32(1.0))


def num(v: Float32) -> Length:
    return Length(LEN_NUMBER, v)


def mk_rad(
    stops: List[GradientStop],
    cx: Float32,
    cy: Float32,
    r: Float32,
    fx: Optional[Float32],
    fy: Optional[Float32],
    fr: Float32,
    tf: Transform,
    spread: Int,
) -> GradientDef:
    var zero = num(0.0)
    return GradientDef(
        GRAD_RADIAL,
        zero,
        zero,
        zero,
        zero,
        num(cx),
        num(cy),
        num(r),
        num(fx.value() if fx else 0.0),
        num(fy.value() if fy else 0.0),
        Bool(fx),
        Bool(fy),
        num(fr),
        UNITS_USER_SPACE,
        tf,
        spread,
        stops.copy(),
    )


def ref_resolve(s: GradientStop, opacity_u8: Int) -> Rgba:
    var c = s.color
    if opacity_u8 < 255:
        c[3] = UInt8(mul255(Int(c[3]), opacity_u8))
    return c


def ref_build_lut(stops: List[GradientStop], opacity: Float32) -> Tuple[List[Rgba], Rgba]:
    """Independent reference for the 1024-entry premultiplied LUT (upstream ref_build_lut)."""
    var opacity_u8 = Int(round_half_away(min(max(opacity, 0.0), 1.0) * 255.0))
    var last_c = ref_resolve(stops[len(stops) - 1], opacity_u8)
    var table = List[Rgba]()
    for i in range(1024):
        var t = Float32(i) / 1023.0
        var c: Rgba
        if t <= stops[0].offset or len(stops) == 1:
            c = ref_resolve(stops[0], opacity_u8)
        else:
            var seg = 0
            while seg + 1 < len(stops) and t > stops[seg + 1].offset:
                seg += 1
            if seg + 1 >= len(stops):
                c = last_c
            else:
                var c0 = ref_resolve(stops[seg], opacity_u8)
                var c1 = ref_resolve(stops[seg + 1], opacity_u8)
                var span = stops[seg + 1].offset - stops[seg].offset
                if span <= 1e-6:
                    c = c1
                else:
                    var f = min(max((t - stops[seg].offset) / span, Float32(0.0)), Float32(1.0))
                    var out = Rgba(0, 0, 0, 0)
                    for k in range(4):
                        var a = Float32(c0[k])
                        var b = Float32(c1[k])
                        out[k] = UInt8(Int(min(max(round_half_away(a + (b - a) * f), 0.0), 255.0)))
                    c = out
        table.append(premul_rgba(Int(c[0]), Int(c[1]), Int(c[2]), Int(c[3])))
    return (table^, premul_rgba(Int(last_c[0]), Int(last_c[1]), Int(last_c[2]), Int(last_c[3])))


def ref_sample_radial_orig(
    g: GradientDef,
    lut: List[Rgba],
    fallback_last: Rgba,
    px: UInt32,
    py: UInt32,
) -> Rgba:
    """Independent copy of the original two-division quadratic radial evaluator."""
    var cx = g.cx.resolve(24.0, 12.0)
    var cy = g.cy.resolve(24.0, 12.0)
    var r = g.r.resolve(24.0, 12.0)
    var fx = g.fx.resolve(24.0, 12.0) if g.has_fx else cx
    var fy = g.fy.resolve(24.0, 12.0) if g.has_fy else cy
    var fr_raw = g.fr.resolve(24.0, 12.0)
    var inv_opt = invert_tf(g.transform)
    if not inv_opt:
        return fallback_last
    var inv_tf = inv_opt.value()
    if not (
        isfinite32(cx) and isfinite32(cy) and isfinite32(fx) and isfinite32(fy)
        and isfinite32(r) and isfinite32(fr_raw) and r > 0.0
    ):
        return fallback_last
    var cx64 = Float64(cx)
    var cy64 = Float64(cy)
    var r64 = Float64(r)
    var fx64 = Float64(fx)
    var fy64 = Float64(fy)
    var fr64 = Float64(max(fr_raw, Float32(0.0)))
    if fr64 <= 0.0:
        var fdx = fx64 - cx64
        var fdy = fy64 - cy64
        var dist = sqrt(fdx * fdx + fdy * fdy)
        if dist > r64:
            var scale = (r64 * 0.99999) / dist
            fx64 = cx64 + fdx * scale
            fy64 = cy64 + fdy * scale
    var dx = cx64 - fx64
    var dy = cy64 - fy64
    var dr = r64 - fr64
    var a = dx * dx + dy * dy - dr * dr
    if not (a == a and abs(a) < 1.0e300):
        return fallback_last
    var gp = map_pt(inv_tf, Float32(px) + 0.5, Float32(py) + 0.5)
    var px0 = Float64(gp[0]) - fx64
    var py0 = Float64(gp[1]) - fy64
    var b = -(px0 * dx + py0 * dy + fr64 * dr)
    var c = px0 * px0 + py0 * py0 - fr64 * fr64
    var t64: Float64
    if abs(a) < 1e-12:
        if abs(b) < 1e-12:
            return fallback_last
        t64 = -c / (2.0 * b)
    else:
        var disc = b * b - a * c
        if disc < 0.0:
            return Rgba(0, 0, 0, 0)
        var sq = sqrt(disc)
        var t1 = (-b - sq) / a
        var t2 = (-b + sq) / a
        var r1 = fr64 + t1 * dr
        var r2 = fr64 + t2 * dr
        if r1 >= 0.0 and r2 >= 0.0:
            t64 = max(t1, t2)
        elif r1 >= 0.0:
            t64 = t1
        elif r2 >= 0.0:
            t64 = t2
        else:
            return Rgba(0, 0, 0, 0)
    var t = Float32(t64)
    if not isfinite32(t):
        return Rgba(0, 0, 0, 0)
    var u: Float32
    if g.spread == SPREAD_PAD:
        u = min(max(t, Float32(0.0)), Float32(1.0))
    elif g.spread == SPREAD_REPEAT:
        u = t % 1.0
    else:
        var m = t % 2.0
        u = (2.0 - m) if m > 1.0 else m
    var idx = min(Int(round_half_away(u * 1023.0)), 1023)
    return lut[idx]


def isfinite32(v: Float32) -> Bool:
    return v == v and abs(v) < 3.4028234663852886e38


def same_px(a: Rgba, b: Rgba) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def test_radial_fast_paths_match_quadratic_reference_and_regression_cases() raises:
    var opaque = List[GradientStop]()
    opaque.append(st(0.0, Rgba(20, 40, 220, 255)))
    opaque.append(st(1.0, Rgba(240, 80, 10, 255)))
    var translucent = List[GradientStop]()
    translucent.append(st(0.0, Rgba(20, 40, 220, 140)))
    translucent.append(st(1.0, Rgba(240, 80, 10, 255)))
    var id = Transform.identity()
    var sk = Transform(0.8, 0.35, -0.45, 1.15, -3.25, 2.75)
    var bbox = SIMD[DType.float32, 4](0.0, 0.0, 24.0, 24.0)
    var mask = List[UInt8]()
    for v in [0, 255, 1, 127, 255, 128, 254, 255, 0, 63, 255, 255]:
        mask.append(UInt8(v))
    var seed = List[UInt8]()
    for v in [50, 100, 150, 200, 0, 0, 0, 0, 180, 20, 90, 255, 12, 34, 56, 78]:
        seed.append(UInt8(v))
    var slot = GradientLut()

    var spreads = List[Int]()
    spreads.append(SPREAD_PAD)
    spreads.append(SPREAD_REPEAT)
    spreads.append(SPREAD_REFLECT)
    var tfs = List[Transform]()
    tfs.append(id)
    tfs.append(sk)
    var variants = List[Tuple[List[GradientStop], Float32]]()
    variants.append((opaque.copy(), Float32(1.0)))
    variants.append((opaque.copy(), Float32(0.5)))
    variants.append((translucent.copy(), Float32(1.0)))

    for spread in spreads:
        for tf in tfs:
            for var_ in variants:
                var stops = var_[0].copy()
                var opacity = var_[1]
                var ref_pair = ref_build_lut(stops, opacity)
                var ref_lut = ref_pair[0].copy()
                var ref_last = ref_pair[1]
                var cases = List[GradientDef]()
                cases.append(mk_rad(stops, 8.5, 6.5, 10.0, None, None, 0.0, tf, spread))
                cases.append(mk_rad(stops, 8.5, 6.5, 10.0, Optional(Float32(8.5)), Optional(Float32(6.5)), 0.0, tf, spread))
                cases.append(mk_rad(stops, 8.0, 6.0, 10.0, Optional(Float32(5.0)), Optional(Float32(4.0)), 1.5, tf, spread))
                cases.append(mk_rad(stops, 8.0, 6.0, 10.0, Optional(Float32(22.0)), Optional(Float32(6.0)), 2.0, tf, spread))
                cases.append(mk_rad(stops, 8.0, 6.0, 10.0, Optional(Float32(8.0)), Optional(Float32(4.0)), 8.0, tf, spread))
                cases.append(mk_rad(stops, 8.0, 6.0, 0.0, None, None, 0.0, tf, spread))
                cases.append(mk_rad(stops, 0.0, 0.0, -2.0, None, None, 0.0, tf, spread))
                cases.append(mk_rad(stops, 0.0, 0.0, 1e-7, None, None, 0.0, tf, spread))
                for ci in range(len(cases)):
                    var rg = cases[ci].copy()
                    var s = GradientSampler.new(rg, bbox, id, opacity, Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](24.0, 24.0), slot).value().copy()
                    for y in [UInt32(0), UInt32(6), UInt32(15)]:
                        var got = List[UInt8]()
                        for i in range(len(mask) * 4):
                            got.append(seed[i % len(seed)])
                        var want = got.copy()
                        s.composite_row(y, UInt32(2), mask, got, 0)
                        for i in range(len(mask)):
                            var cov = Int(mask[i])
                            var ref_col = ref_sample_radial_orig(rg, ref_lut, ref_last, UInt32(2 + i), y)
                            assert_true(same_px(s.sample(UInt32(2 + i), y), ref_col), "sample ci=" + String(ci) + " i=" + String(i))
                            if cov != 0:
                                src_over_pixel(want, i * 4, scale_premul(ref_col, cov))
                        assert_true(got == want, "row ci=" + String(ci) + " y=" + String(y))

    # Regression: exact cone apex (t = -3.0, radius 0) must be accepted, not rejected by reciprocal multiplication.
    var ref_apex = ref_build_lut(opaque, Float32(1.0))
    var apex = mk_rad(opaque, 40.5, 0.5, 4.0, Optional(Float32(30.5)), Optional(Float32(0.5)), 3.0, id, SPREAD_PAD)
    var sapex = GradientSampler.new(apex, bbox, id, Float32(1.0), Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](64.0, 64.0), slot).value().copy()
    var apex_want = ref_sample_radial_orig(apex, ref_apex[0], ref_apex[1], 0, 0)
    assert_true(same_px(apex_want, Rgba(20, 40, 220, 255)))
    assert_true(same_px(sapex.sample(0, 0), apex_want))
    var dst_apex = List[UInt8]()
    for v in [99, 88, 77, 255]:
        dst_apex.append(UInt8(v))
    sapex.composite_row(0, 0, List[UInt8](length=1, fill=UInt8(255)), dst_apex, 0)
    assert_true(same_px(Rgba(dst_apex[0], dst_apex[1], dst_apex[2], dst_apex[3]), apex_want))

    # Regression: centered radial LUT boundary (index 804 vs 803). The hard stop at 0.7854 splits
    # bucket 803 (0.78495) from bucket 804 (0.78592).
    var hard_stop = Float32(7854.0) / Float32(10000.0)
    var hard = List[GradientStop]()
    hard.append(st(0.0, Rgba(10, 20, 30, 255)))
    hard.append(st(hard_stop, Rgba(10, 20, 30, 255)))
    hard.append(st(hard_stop, Rgba(240, 200, 10, 255)))
    hard.append(st(1.0, Rgba(240, 200, 10, 255)))
    var ref_hard = ref_build_lut(hard, Float32(1.0))
    assert_true(same_px(ref_hard[0][803], Rgba(10, 20, 30, 255)))
    assert_true(same_px(ref_hard[0][804], Rgba(240, 200, 10, 255)))
    for spread in spreads:
        var edge = mk_rad(hard, Float32(-0.1397849), 0.5, 11.0, None, None, 0.0, id, spread)
        var sedge = GradientSampler.new(edge, bbox, id, Float32(1.0), Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](24.0, 24.0), slot).value().copy()
        var edge_want = ref_sample_radial_orig(edge, ref_hard[0], ref_hard[1], 8, 0)
        assert_true(same_px(edge_want, Rgba(240, 200, 10, 255)), "ref spread=" + String(spread))
        assert_true(same_px(sedge.sample(8, 0), edge_want), "sample spread=" + String(spread))
        var dst_edge = List[UInt8]()
        for v in [0, 0, 0, 255]:
            dst_edge.append(UInt8(v))
        sedge.composite_row(0, 8, List[UInt8](length=1, fill=UInt8(255)), dst_edge, 0)
        assert_true(same_px(Rgba(dst_edge[0], dst_edge[1], dst_edge[2], dst_edge[3]), edge_want), "row spread=" + String(spread))

    # Two-circle cone with opaque stops leaves destination pixels intact outside the cone.
    var cone = mk_rad(opaque, 8.0, 6.0, 10.0, Optional(Float32(30.0)), Optional(Float32(6.0)), 2.0, id, SPREAD_PAD)
    var scone = GradientSampler.new(cone, bbox, id, Float32(1.0), Rgba(0, 0, 0, 0), SIMD[DType.float32, 2](64.0, 64.0), slot).value().copy()
    assert_true(same_px(scone.sample(50, 6), Rgba(0, 0, 0, 0)))
    assert_true(same_px(scone.sample(30, 50), Rgba(0, 0, 0, 0)))
    var dst_cone = List[UInt8]()
    for v in [11, 22, 33, 255, 44, 55, 66, 128]:
        dst_cone.append(UInt8(v))
    var before_cone = dst_cone.copy()
    scone.composite_row(6, 50, List[UInt8](length=2, fill=UInt8(255)), dst_cone, 0)
    assert_true(dst_cone == before_cone)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
