# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/place_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports all ten `place_tests.rs` tests. Rust `SurfaceFit::placement*` and `source_point*` methods map to
`placement_px`, `placement_scaled` and `source_point_for_fit` in `rune_image.place`, with the same
arguments (`scale`, `snap_weight` 1.0, `clamp`). Rust `assert_eq!` on f32 is kept as exact comparison.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from std.math import floor, inf, nan, isnan
from std.memory import bitcast
from rune_motion.math import round_away
from rune_image.place import (
    Align,
    SurfaceFit,
    SurfacePlace,
    anchored,
    centred,
    with_unscaled,
    placement_px,
    placement_scaled,
    source_point_for_fit,
    fit_in,
    fit_in_exact,
    image_rect,
)

comptime F4 = SIMD[DType.float32, 4]
comptime P2 = Tuple[Float32, Float32]
comptime PL = Tuple[F4, F4]


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("place check failed: " + msg)


def whole() -> F4:
    return F4(0.0, 0.0, 1.0, 1.0)


def v4eq(a: F4, b: F4) -> Bool:
    return a == b


def p2(x: Float32, y: Float32) -> P2:
    return (x, y)


def opt_fit(m: SurfaceFit) -> Optional[SurfaceFit]:
    return Optional[SurfaceFit](m)


def pl(m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int) -> Optional[PL]:
    """Rust `SurfaceFit::placement`."""
    return placement_px(opt_fit(m), p, w, h, (iw, ih), Float32(1.0), Float32(1.0))


def pls(m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int, s: Float32) -> Optional[PL]:
    """Rust `SurfaceFit::placement_scaled`."""
    return placement_scaled(m, p, w, h, (iw, ih), s)


def sp(m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int, x: Float32, y: Float32) -> Optional[P2]:
    """Rust `SurfaceFit::source_point`."""
    return source_point_for_fit(opt_fit(m), p, w, h, (iw, ih), (x, y), Float32(1.0), Float32(1.0), False)


def spc(m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int, x: Float32, y: Float32) -> Optional[P2]:
    """Rust `SurfaceFit::source_point_clamped`."""
    return source_point_for_fit(opt_fit(m), p, w, h, (iw, ih), (x, y), Float32(1.0), Float32(1.0), True)


def sps(
    m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int, x: Float32, y: Float32, s: Float32
) -> Optional[P2]:
    """Rust `SurfaceFit::source_point_scaled`."""
    return source_point_for_fit(opt_fit(m), p, w, h, (iw, ih), (x, y), s, Float32(1.0), False)


def spcs(
    m: SurfaceFit, p: SurfacePlace, w: Float32, h: Float32, iw: Int, ih: Int, x: Float32, y: Float32, s: Float32
) -> Optional[P2]:
    """Rust `SurfaceFit::source_point_clamped_scaled`."""
    return source_point_for_fit(opt_fit(m), p, w, h, (iw, ih), (x, y), s, Float32(1.0), True)


def is_none_pl(got: Optional[PL]) -> Bool:
    return not got


def is_none_p(got: Optional[P2]) -> Bool:
    return not got


def same_pl(got: Optional[PL], rect: F4, crop: F4) -> Bool:
    if not got:
        return False
    var v = got.value()
    return v4eq(v[0], rect) and v4eq(v[1], crop)


def same_p(got: Optional[P2], x: Float32, y: Float32) -> Bool:
    if not got:
        return False
    var v = got.value()
    return v[0] == x and v[1] == y


def same_opt_p(a: Optional[P2], b: Optional[P2]) -> Bool:
    if not a and not b:
        return True
    if not a or not b:
        return False
    var x = a.value()
    var y = b.value()
    return x[0] == y[0] and x[1] == y[1]


def same_opt_pl(a: Optional[PL], b: Optional[PL]) -> Bool:
    if not a and not b:
        return True
    if not a or not b:
        return False
    var x = a.value()
    var y = b.value()
    return v4eq(x[0], y[0]) and v4eq(x[1], y[1])


def near_p(got: Optional[P2], wx: Float32, wy: Float32, tol: Float32, label: String) raises:
    if not got:
        raise Error("place check failed: expected value, got None: " + label)
    var v = got.value()
    check(
        abs(v[0] - wx) <= tol and abs(v[1] - wy) <= tol,
        label + ": got (" + String(v[0]) + ", " + String(v[1]) + ")",
    )


def same_crop_pl(got: Optional[PL], rect: F4, crop: F4, label: String) raises:
    check(same_pl(got, rect, crop), label)


def nan32() -> Float32:
    return nan[DType.float32]()


def inf32() -> Float32:
    return inf[DType.float32]()


def ninf32() -> Float32:
    return -inf[DType.float32]()


def bits0(x: Float32) -> Bool:
    return bitcast[DType.uint32](x) == UInt32(0)


def all_fits() -> List[SurfaceFit]:
    var out = List[SurfaceFit]()
    out.append(SurfaceFit.Fit)
    out.append(SurfaceFit.Fill)
    out.append(SurfaceFit.Stretch)
    return out^


def test_fit_snapped_letterbox_and_pillarbox_match_renderer_not_naive_math() raises:
    var c = centred()
    # 300x100 in 100x100: naive unsnapped y is 33.333..66.667, but fit_in snaps to 34..67.
    same_crop_pl(pl(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100), F4(0.0, 34.0, 100.0, 33.0), whole(), "fit letterbox placement")
    check(is_none_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 33.5)), "fit letterbox top bar")
    check(is_none_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 67.5)), "fit letterbox bottom bar")
    check(same_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 0.0, 34.0), 0.0, 0.0), "fit tl")
    check(same_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 50.5), 150.0, 50.0), "fit mid")
    check(same_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 100.0, 67.0), 300.0, 100.0), "fit br")

    # Clamped form holds onto the nearest visible edge across letterbox bars and outside bounds.
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 33.5), 150.0, 0.0), "clamp top bar")
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 67.5), 150.0, 100.0), "clamp bottom bar")
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, -20.0, -10.0), 0.0, 0.0), "clamp outside tl")
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 140.0, 130.0), 300.0, 100.0), "clamp outside br")

    # Pillarbox symmetric case: 100x300 in 100x100 snaps to x = 34..67.
    same_crop_pl(pl(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300), F4(34.0, 0.0, 33.0, 100.0), whole(), "fit pillar placement")
    check(is_none_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 33.5, 50.0)), "pillar left bar")
    check(is_none_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 67.5, 50.0)), "pillar right bar")
    check(same_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 34.0, 0.0), 0.0, 0.0), "pillar tl")
    check(same_p(sp(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 67.0, 100.0), 100.0, 300.0), "pillar br")
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 0.0, 50.0), 0.0, 150.0), "pillar clamp left")
    check(same_p(spc(SurfaceFit.Fit, c, 100.0, 100.0, 100, 300, 99.0, 50.0), 100.0, 150.0), "pillar clamp right")


def test_fill_crops_and_clamps_to_visible_source_window() raises:
    var c = centred()
    # 80x20 in 40x40 -> visible horizontal fraction [0.375, 0.625] -> x in [30, 50].
    same_crop_pl(pl(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20), F4(0.0, 0.0, 40.0, 40.0), F4(0.375, 0.0, 0.625, 1.0), "fill crop")
    check(same_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, 0.0, 0.0), 30.0, 0.0), "fill tl")
    check(same_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, 20.0, 20.0), 40.0, 10.0), "fill mid")
    check(same_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, 40.0, 40.0), 50.0, 20.0), "fill br")
    check(is_none_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, -0.5, 20.0)), "fill left out")
    check(is_none_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, 40.5, 20.0)), "fill right out")
    # Clamped drags stop on the visible edge of the cropped window, never jumping offscreen.
    check(same_p(spc(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, -25.0, 20.0), 30.0, 10.0), "fill clamp left")
    check(same_p(spc(SurfaceFit.Fill, c, 40.0, 40.0, 80, 20, 99.0, 20.0), 50.0, 10.0), "fill clamp right")

    # Anchored Start / End shift the cropped window to the left / right edge.
    var left = anchored(Align.Start, Align.Center)
    check(same_p(sp(SurfaceFit.Fill, left, 40.0, 40.0, 80, 20, 0.0, 20.0), 0.0, 10.0), "fill start tl")
    check(same_p(sp(SurfaceFit.Fill, left, 40.0, 40.0, 80, 20, 40.0, 20.0), 20.0, 10.0), "fill start br")
    var right = anchored(Align.End, Align.Center)
    check(same_p(sp(SurfaceFit.Fill, right, 40.0, 40.0, 80, 20, 0.0, 20.0), 60.0, 10.0), "fill end tl")
    check(same_p(sp(SurfaceFit.Fill, right, 40.0, 40.0, 80, 20, 40.0, 20.0), 80.0, 10.0), "fill end br")

    # Tall image cropped vertically: 20x80 in 40x40 -> y in [30, 50].
    check(same_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 20, 80, 20.0, 0.0), 10.0, 30.0), "fill tall top")
    check(same_p(sp(SurfaceFit.Fill, c, 40.0, 40.0, 20, 80, 20.0, 40.0), 10.0, 50.0), "fill tall bottom")


def test_unscaled_handles_smaller_larger_and_mixed_axes_and_ignores_fit_variant() raises:
    var smaller_place = with_unscaled(centred(), True)
    var modes = all_fits()
    for mode in modes:
        # 51x31 in 100x100: (100 - 51)/2 = 24.5 -> snapped 25, (100 - 31)/2 = 34.5 -> snapped 35.
        same_crop_pl(pl(mode, smaller_place, 100.0, 100.0, 51, 31), F4(25.0, 35.0, 51.0, 31.0), whole(), "unscaled smaller placement")
        check(is_none_p(sp(mode, smaller_place, 100.0, 100.0, 51, 31, 24.5, 40.0)), "unscaled smaller left out")
        check(same_p(sp(mode, smaller_place, 100.0, 100.0, 51, 31, 25.0, 35.0), 0.0, 0.0), "unscaled smaller tl")
        check(same_p(sp(mode, smaller_place, 100.0, 100.0, 51, 31, 76.0, 66.0), 51.0, 31.0), "unscaled smaller br")
        check(same_p(spc(mode, smaller_place, 100.0, 100.0, 51, 31, 0.0, 100.0), 0.0, 31.0), "unscaled smaller clamp")

        # Larger image than box: 100x80 in 40x30 -> centred crop [30..70, 25..55].
        near_p(sp(mode, smaller_place, 40.0, 30.0, 100, 80, 0.0, 0.0), 30.0, 25.0, 1e-4, "unscaled crop tl")
        near_p(sp(mode, smaller_place, 40.0, 30.0, 100, 80, 20.0, 15.0), 50.0, 40.0, 1e-4, "unscaled crop mid")
        near_p(sp(mode, smaller_place, 40.0, 30.0, 100, 80, 40.0, 30.0), 70.0, 55.0, 1e-4, "unscaled crop br")

        # Mixed axes: wider than box (100 > 40) and shorter than box (30 < 80).
        var mixed = with_unscaled(anchored(Align.End, Align.Start), True)
        near_p(sp(mode, mixed, 40.0, 80.0, 100, 30, 0.0, 0.0), 60.0, 0.0, 1e-4, "mixed tl")
        near_p(sp(mode, mixed, 40.0, 80.0, 100, 30, 40.0, 30.0), 100.0, 30.0, 1e-4, "mixed br")
        check(is_none_p(sp(mode, mixed, 40.0, 80.0, 100, 30, 20.0, 30.5)), "mixed out")
        near_p(spc(mode, mixed, 40.0, 80.0, 100, 30, 20.0, 75.0), 80.0, 30.0, 1e-4, "mixed clamp")


def test_stretched_none_fit_ignores_anchor_and_unscaled() raises:
    var weird = with_unscaled(anchored(Align.End, Align.Start), True)
    var none_fit = Optional[SurfaceFit]()
    near_p(source_point_for_fit(none_fit, weird, 50.0, 100.0, (200, 50), p2(0.0, 0.0), 1.0, 1.0, False), 0.0, 0.0, 1e-5, "stretch tl")
    near_p(source_point_for_fit(none_fit, weird, 50.0, 100.0, (200, 50), p2(25.0, 50.0), 1.0, 1.0, False), 100.0, 25.0, 1e-5, "stretch mid")
    near_p(source_point_for_fit(none_fit, weird, 50.0, 100.0, (200, 50), p2(50.0, 100.0), 1.0, 1.0, False), 200.0, 50.0, 1e-5, "stretch br")
    check(is_none_p(source_point_for_fit(none_fit, weird, 50.0, 100.0, (200, 50), p2(51.0, 50.0), 1.0, 1.0, False)), "stretch out")
    near_p(source_point_for_fit(none_fit, weird, 50.0, 100.0, (200, 50), p2(51.0, -4.0), 1.0, 1.0, True), 200.0, 0.0, 1e-5, "stretch clamp")


def test_stretch_fills_the_rect_on_both_axes_and_maps_the_whole_source() raises:
    var c = centred()
    # 300x100 in 100x100: no letterboxing, the picture covers the full 100x100.
    same_crop_pl(pl(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100), F4(0.0, 0.0, 100.0, 100.0), whole(), "stretch wide")
    same_crop_pl(pl(SurfaceFit.Stretch, c, 100.0, 100.0, 100, 300), F4(0.0, 0.0, 100.0, 100.0), whole(), "stretch tall")
    # Every point, including the letterbox bands Fit would leave empty, maps into the source.
    check(same_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, 0.0, 0.0), 0.0, 0.0), "stretch p tl")
    check(same_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, 50.0, 50.0), 150.0, 50.0), "stretch p mid")
    check(same_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, 100.0, 100.0), 300.0, 100.0), "stretch p br")
    check(same_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, 50.0, 33.5), 150.0, 33.5), "stretch p band")
    check(is_none_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, -0.5, 50.0)), "stretch p out")
    check(same_p(spc(SurfaceFit.Stretch, c, 100.0, 100.0, 300, 100, -20.0, 130.0), 0.0, 100.0), "stretch p clamp")

    # Anchor and snapping never move or shrink the rect.
    var anchors: List[SurfacePlace] = [
        anchored(Align.Start, Align.Start),
        anchored(Align.End, Align.Center),
        c,
    ]
    for place in anchors:
        same_crop_pl(pl(SurfaceFit.Stretch, place, 100.0, 77.0, 41, 29), F4(0.0, 0.0, 100.0, 77.0), whole(), "stretch anchor")

    # HiDPI keeps the same fractions: 60x40 in 50x50 pt at 2x fills the 100x100 px area.
    same_crop_pl(pls(SurfaceFit.Stretch, c, 50.0, 50.0, 60, 40, 2.0), F4(0.0, 0.0, 50.0, 50.0), whole(), "stretch hidpi")
    check(same_p(sps(SurfaceFit.Stretch, c, 50.0, 50.0, 60, 40, 25.0, 25.0, 2.0), 30.0, 20.0), "stretch hidpi mid")
    check(same_p(sps(SurfaceFit.Stretch, c, 50.0, 50.0, 60, 40, 50.0, 50.0, 2.0), 60.0, 40.0), "stretch hidpi br")

    # A 1:1 image stretches exactly like Fit, and degenerate inputs still return None.
    same_crop_pl(pl(SurfaceFit.Stretch, c, 100.0, 100.0, 100, 100), F4(0.0, 0.0, 100.0, 100.0), whole(), "stretch 1:1")
    check(is_none_pl(pl(SurfaceFit.Stretch, c, 100.0, 100.0, 0, 10)), "stretch zero img")
    check(is_none_pl(pl(SurfaceFit.Stretch, c, 0.0, 100.0, 10, 10)), "stretch zero box")
    check(is_none_pl(pls(SurfaceFit.Stretch, c, 100.0, 100.0, 10, 10, 0.0)), "stretch zero scale")
    check(is_none_p(sp(SurfaceFit.Stretch, c, 100.0, 100.0, 10, 10, nan32(), 0.0)), "stretch nan point")


def test_stretch_ignores_unscaled_place_like_the_plain_fill_rect() raises:
    # An unscaled place still means one texel per device pixel; Stretch only applies when scaled.
    var unscaled = with_unscaled(centred(), True)
    same_crop_pl(pl(SurfaceFit.Stretch, unscaled, 100.0, 100.0, 51, 31), F4(25.0, 35.0, 51.0, 31.0), whole(), "stretch unscaled")
    check(same_p(sp(SurfaceFit.Stretch, unscaled, 100.0, 100.0, 51, 31, 25.0, 35.0), 0.0, 0.0), "stretch unscaled tl")

    # image_rect with Stretch is the node itself.
    check(
        v4eq(image_rect(F4(7.0, 9.0, 120.0, 50.0), 300, 100, SurfaceFit.Stretch, centred()), F4(7.0, 9.0, 120.0, 50.0)),
        "image_rect stretch wide",
    )
    check(
        v4eq(image_rect(F4(0.0, 0.0, 80.0, 60.0), 100, 300, SurfaceFit.Stretch, centred()), F4(0.0, 0.0, 80.0, 60.0)),
        "image_rect stretch tall",
    )


def test_hidpi_scales_snap_on_device_grid_and_match_manual_device_pixel_scaling() raises:
    var c = centred()
    # At 2x, 100x100 pt = 200x200 device px; 300x100 snaps to y = 67..134 px (33.5..67.0 pt).
    same_crop_pl(pls(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 2.0), F4(0.0, 33.5, 100.0, 33.5), whole(), "hidpi fit 2x")
    check(same_p(sps(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 33.5, 2.0), 150.0, 0.0), "hidpi fit 2x top")
    check(is_none_p(sps(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 33.25, 2.0)), "hidpi fit 2x above")
    check(same_p(spcs(SurfaceFit.Fit, c, 100.0, 100.0, 300, 100, 50.0, 33.25, 2.0), 150.0, 0.0), "hidpi fit 2x clamp")

    # Unscaled draws 1 texel per device pixel: 60x40 image inside 50x50 pt at 2x (= 100x100 px)
    # occupies [20, 30, 60, 40] px = [10, 15, 30, 20] pt.
    var unscaled = with_unscaled(centred(), True)
    same_crop_pl(pls(SurfaceFit.Fit, unscaled, 50.0, 50.0, 60, 40, 2.0), F4(10.0, 15.0, 30.0, 20.0), whole(), "hidpi unscaled")
    check(same_p(sps(SurfaceFit.Fit, unscaled, 50.0, 50.0, 60, 40, 10.0, 15.0, 2.0), 0.0, 0.0), "hidpi unscaled tl")
    check(same_p(sps(SurfaceFit.Fit, unscaled, 50.0, 50.0, 60, 40, 25.0, 25.0, 2.0), 30.0, 20.0), "hidpi unscaled mid")
    check(same_p(sps(SurfaceFit.Fit, unscaled, 50.0, 50.0, 60, 40, 40.0, 35.0, 2.0), 60.0, 40.0), "hidpi unscaled br")
    check(is_none_p(sps(SurfaceFit.Fit, unscaled, 50.0, 50.0, 60, 40, 9.5, 25.0, 2.0)), "hidpi unscaled out")

    # Fractional device-pixel element size at 1.25x: 480x322 pt = 600x402.5 px snaps to
    # 600x403 px, so a centred 1920x1080 Fit image snaps to y = 33..371 px (26.4..296.8 pt,
    # height 270.4 pt = 338 device rows).
    same_crop_pl(pls(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 1.25), F4(0.0, 26.4, 480.0, 270.4), whole(), "hidpi 1.25 fit")
    check(is_none_p(sps(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 26.35, 1.25)), "hidpi 1.25 above")
    check(is_none_p(sps(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 296.85, 1.25)), "hidpi 1.25 below")
    check(same_p(spcs(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 26.35, 1.25), 960.0, 0.0), "hidpi 1.25 clamp top")
    check(same_p(spcs(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 296.85, 1.25), 960.0, 1080.0), "hidpi 1.25 clamp bottom")
    # First and last device-row centres: 33.5 / 1.25 = 26.8 pt and 370.5 / 1.25 = 296.4 pt.
    near_p(sps(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 26.8, 1.25), 960.0, 1080.0 * 0.5 / 338.0, 1e-4, "1.25x first row")
    near_p(sps(SurfaceFit.Fit, c, 480.0, 322.0, 1920, 1080, 240.0, 296.4, 1.25), 960.0, 1080.0 * 337.5 / 338.0, 1e-4, "1.25x last row")

    # `grid(v, s) * s` round-trip parity with `paint/build.rs`: `[17.71, 40.0]` at 1.75x with a
    # centred 180x90 Fit image lands on `[0, 28, 31, 15]` device px (not `[0, 27, 31, 16]`).
    same_crop_pl(pls(SurfaceFit.Fit, c, 17.71, 40.0, 180, 90, 1.75), F4(0.0, 28.0 / 1.75, 31.0 / 1.75, 15.0 / 1.75), whole(), "grid parity")

    # Fractional logical sizes across fractional DPI scales snap onto whole device pixels,
    # match manual device-pixel scaling, and round-trip exact top-left and bottom-right corners
    # (including 1.5x and 1.75x where `(rect[1] + rect[3]) * scale` rounds 1 ULP past the edge).
    var scales: List[Float32] = [1.0, 1.1, 1.25, 1.3333334, 1.5, 1.75, 2.0]
    var places: List[SurfacePlace] = [c, unscaled, anchored(Align.Start, Align.End)]
    var modes = all_fits()
    for scale in scales:
        for mode in modes:
            for place in places:
                var elem_w: Float32 = 101.3
                var elem_h: Float32 = 77.7
                var iw = 317
                var ih = 113
                var placed_pt = pls(mode, place, elem_w, elem_h, iw, ih, scale)
                var placed_px = pl(mode, place, elem_w * scale, elem_h * scale, iw, ih)
                check(Bool(placed_pt) and Bool(placed_px), "hidpi placement exists")
                var pt_v = placed_pt.value()
                var px_v = placed_px.value()
                var rect_pt = pt_v[0]
                var rect_px = px_v[0]
                var crop_scaled = pt_v[1]
                check(v4eq(crop_scaled, px_v[1]), "hidpi crop matches device form")
                for i in range(4):
                    check(rect_px[i] == round_away(rect_px[i]), "device rect must snap")
                    check(rect_pt[i] == rect_px[i] / scale, "rect_pt equals rect_px / scale")
                var fw = Float32(iw)
                var fh = Float32(ih)
                var tl = (rect_pt[0], rect_pt[1])
                var br = (rect_pt[0] + rect_pt[2], rect_pt[1] + rect_pt[3])
                near_p(sps(mode, place, elem_w, elem_h, iw, ih, tl[0], tl[1], scale), crop_scaled[0] * fw, crop_scaled[1] * fh, 1e-3, "placement_scaled top-left round-trip")
                near_p(sps(mode, place, elem_w, elem_h, iw, ih, br[0], br[1], scale), crop_scaled[2] * fw, crop_scaled[3] * fh, 1e-3, "placement_scaled bottom-right round-trip")
                check(is_none_p(sps(mode, place, elem_w, elem_h, iw, ih, br[0] + 1e-3, tl[1] + rect_pt[3] * 0.5, scale)), "just right of rect")
                check(is_none_p(sps(mode, place, elem_w, elem_h, iw, ih, tl[0] + rect_pt[2] * 0.5, br[1] + 1e-3, scale)), "just below rect")
                var pts: List[P2] = [p2(0.0, 0.0), p2(17.25, 41.5), p2(50.0, 40.0), p2(101.3, 77.7), p2(-3.0, 95.0)]
                for pt in pts:
                    check(
                        same_opt_p(
                            sps(mode, place, elem_w, elem_h, iw, ih, pt[0], pt[1], scale),
                            sp(mode, place, elem_w * scale, elem_h * scale, iw, ih, pt[0] * scale, pt[1] * scale),
                        ),
                        "fractional scaled equals device form",
                    )
                    check(
                        same_opt_p(
                            spcs(mode, place, elem_w, elem_h, iw, ih, pt[0], pt[1], scale),
                            spc(mode, place, elem_w * scale, elem_h * scale, iw, ih, pt[0] * scale, pt[1] * scale),
                        ),
                        "fractional clamped scaled equals device form",
                    )

    # Explicit 1-ULP bottom-edge boundary check on `[101.3, 77.7]` centred Fit with (180, 120) at 1.5x and 1.75x.
    var bscales: List[Float32] = [1.5, 1.75]
    for scale in bscales:
        var rect_pt = pls(SurfaceFit.Fit, c, 101.3, 77.7, 180, 120, scale).value()[0]
        var tl = (rect_pt[0], rect_pt[1])
        var br = (rect_pt[0] + rect_pt[2], rect_pt[1] + rect_pt[3])
        near_p(sps(SurfaceFit.Fit, c, 101.3, 77.7, 180, 120, tl[0], tl[1], scale), 0.0, 0.0, 1e-3, "1-ULP tl")
        near_p(sps(SurfaceFit.Fit, c, 101.3, 77.7, 180, 120, br[0], br[1], scale), 180.0, 120.0, 1e-3, "1-ULP br")
        check(
            is_none_p(sps(SurfaceFit.Fit, c, 101.3, 77.7, 180, 120, br[0] * 0.5, _next_up(br[1]), scale)),
            "1-ULP bottom outside",
        )

    # Strict 1-ULP logical rejection: on `[101.3, 77.7]` centred Fit (317, 113) at 1.25x,
    # `(rect[1] + rect[3]).next_up() * 1.25` rounds back to `71.0 px`, yet `source_point_scaled`
    # must reject `next_up(bottom)` as strictly outside `placement_scaled`'s logical rectangle.
    var r125 = pls(SurfaceFit.Fit, c, 101.3, 77.7, 317, 113, 1.25).value()[0]
    var mid_x = r125[0] + r125[2] * 0.5
    var bot = r125[1] + r125[3]
    check(Bool(sps(SurfaceFit.Fit, c, 101.3, 77.7, 317, 113, mid_x, bot, 1.25)), "1.25 bottom inside")
    check(is_none_p(sps(SurfaceFit.Fit, c, 101.3, 77.7, 317, 113, mid_x, _next_up(bot), 1.25)), "1.25 next_up outside")

    # Across arbitrary HiDPI scales, `*_scaled` equals calling device-pixel form on scaled inputs.
    var hscales: List[Float32] = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
    var hmodes: List[SurfaceFit] = [SurfaceFit.Fit, SurfaceFit.Fill]
    for scale in hscales:
        for mode in hmodes:
            for place in places:
                var pts2: List[P2] = [p2(0.0, 0.0), p2(17.25, 41.5), p2(50.0, 40.0), p2(100.0, 80.0), p2(-3.0, 95.0)]
                for pt in pts2:
                    check(
                        same_opt_p(
                            sps(mode, place, 100.0, 80.0, 317, 113, pt[0], pt[1], scale),
                            sp(mode, place, 100.0 * scale, 80.0 * scale, 317, 113, pt[0] * scale, pt[1] * scale),
                        ),
                        "across scales scaled equals device form",
                    )
                    check(
                        same_opt_p(
                            spcs(mode, place, 100.0, 80.0, 317, 113, pt[0], pt[1], scale),
                            spc(mode, place, 100.0 * scale, 80.0 * scale, 317, 113, pt[0] * scale, pt[1] * scale),
                        ),
                        "across scales clamped equals device form",
                    )


def _next_up(x: Float32) -> Float32:
    """Rust `f32::next_up` for finite non-negative values (only used on positive edges here)."""
    return bitcast[DType.float32](bitcast[DType.uint32](x) + UInt32(1))


def test_round_trip_matches_fit_in_across_all_nine_anchors_and_snap_weights() raises:
    var aligns: List[Align] = [Align.Start, Align.Center, Align.End]
    var fit_modes: List[Optional[SurfaceFit]] = [
        Optional[SurfaceFit](),
        Optional[SurfaceFit](SurfaceFit.Fit),
        Optional[SurfaceFit](SurfaceFit.Fill),
        Optional[SurfaceFit](SurfaceFit.Stretch),
    ]
    for ax in aligns:
        for ay in aligns:
            for unscaled in [False, True]:
                var place = with_unscaled(anchored(ax, ay), unscaled)
                for fit_mode in fit_modes:
                    var elems: List[P2] = [p2(100.0, 77.0), p2(77.3, 100.0), p2(0.5, 40.0), p2(40.0, 0.5)]
                    for elem in elems:
                        var imgs: List[Tuple[Int, Int]] = [(300, 100), (100, 300), (41, 29), (200, 200)]
                        for img in imgs:
                            var snaps: List[Float32] = [0.0, 0.5, 1.0, nan32()]
                            for snap in snaps:
                                var placed = placement_px(fit_mode, place, elem[0], elem[1], img, Float32(1.0), snap)
                                check(Bool(placed), "round trip placement exists")
                                var rc = placed.value()
                                var rect = rc[0]
                                var crop = rc[1]
                                var iw = Float32(img[0])
                                var ih = Float32(img[1])
                                var fracs: List[P2] = [p2(0.0, 0.0), p2(0.25, 0.75), p2(0.5, 0.5), p2(1.0, 1.0)]
                                for f in fracs:
                                    var fx = f[0]
                                    var fy = f[1]
                                    var px = rect[0] + rect[2] * fx
                                    var py = rect[1] + rect[3] * fy
                                    var wx = (crop[0] + (crop[2] - crop[0]) * fx) * iw
                                    var wy = (crop[1] + (crop[3] - crop[1]) * fy) * ih
                                    var got = source_point_for_fit(fit_mode, place, elem[0], elem[1], img, (px, py), Float32(1.0), snap, False)
                                    near_p(got, wx, wy, 1e-3, "round-trip unclamped")
                                    var got_c = source_point_for_fit(fit_mode, place, elem[0], elem[1], img, (px, py), Float32(1.0), snap, True)
                                    near_p(got_c, wx, wy, 1e-3, "round-trip clamped")
                                    var s = got.value()
                                    check(s[0] >= 0.0 and s[0] <= iw and s[1] >= 0.0 and s[1] <= ih, "round trip in bounds")


def test_degenerate_zero_negative_and_non_finite_inputs_return_none_without_panicking() raises:
    var c = centred()
    for mode in all_fits():
        # Zero image dimensions.
        var imgs: List[Tuple[Int, Int]] = [(0, 0), (0, 10), (10, 0)]
        for img in imgs:
            check(is_none_pl(pl(mode, c, 100.0, 100.0, img[0], img[1])), "zero image placement")
            check(is_none_p(sp(mode, c, 100.0, 100.0, img[0], img[1], 50.0, 50.0)), "zero image source")
            check(is_none_p(spc(mode, c, 100.0, 100.0, img[0], img[1], 50.0, 50.0)), "zero image clamped")

        # Zero, negative, NaN, and infinite element sizes.
        var elems: List[P2] = [
            p2(0.0, 50.0),
            p2(50.0, 0.0),
            p2(-10.0, 50.0),
            p2(50.0, -10.0),
            p2(nan32(), 50.0),
            p2(50.0, nan32()),
            p2(inf32(), 50.0),
            p2(50.0, ninf32()),
        ]
        for e in elems:
            check(is_none_pl(pl(mode, c, e[0], e[1], 10, 10)), "bad element placement")
            check(is_none_p(sp(mode, c, e[0], e[1], 10, 10, 1.0, 1.0)), "bad element source")
            check(is_none_p(spc(mode, c, e[0], e[1], 10, 10, 1.0, 1.0)), "bad element clamped")

        # Non-finite pointer coordinates.
        var pts: List[P2] = [p2(nan32(), 10.0), p2(10.0, nan32()), p2(inf32(), 10.0), p2(10.0, ninf32())]
        for pt in pts:
            check(is_none_p(sp(mode, c, 100.0, 100.0, 10, 10, pt[0], pt[1])), "non-finite pointer source")
            check(is_none_p(spc(mode, c, 100.0, 100.0, 10, 10, pt[0], pt[1])), "non-finite pointer clamped")

        # Invalid HiDPI scale factors and overflow on multiplication.
        var scales: List[Float32] = [0.0, -1.0, nan32(), inf32(), ninf32()]
        for scale in scales:
            check(is_none_pl(pls(mode, c, 100.0, 100.0, 10, 10, scale)), "invalid scale placement")
            check(is_none_p(sps(mode, c, 100.0, 100.0, 10, 10, 10.0, 10.0, scale)), "invalid scale source")
            check(is_none_p(spcs(mode, c, 100.0, 100.0, 10, 10, 10.0, 10.0, scale)), "invalid scale clamped")
        check(is_none_pl(pls(mode, c, Float32.max_finite, 10.0, 10, 10, 2.0)), "overflow placement")
        check(is_none_p(sps(mode, c, Float32.max_finite, 10.0, 10, 10, 1.0, 1.0, 2.0)), "overflow source")

        # Extreme finite drag under scale > 1 overflows point * scale to +inf/-inf but clamps cleanly.
        check(is_none_p(sps(mode, c, 100.0, 100.0, 10, 10, Float32.max_finite, 50.0, 2.0)), "extreme drag unclamped")
        check(same_p(spcs(mode, c, 100.0, 100.0, 10, 10, Float32.max_finite, 50.0, 2.0), 10.0, 5.0), "extreme drag clamped max")
        check(same_p(spcs(mode, c, 100.0, 100.0, 10, 10, Float32.min_finite, 50.0, 2.0), 0.0, 5.0), "extreme drag clamped min")

    # Extreme aspect ratio where Fill's crop span collapses to 0.0 in f32 draws nothing -> None.
    check(is_none_pl(pl(SurfaceFit.Fill, c, 1.0, 1e38, 100, 100)), "fill collapsed crop")
    check(is_none_p(sp(SurfaceFit.Fill, c, 1.0, 1e38, 100, 100, 0.5, 0.5)), "fill collapsed source")

    # Negative zero at origin normalizes to +0.0.
    var origin = sp(SurfaceFit.Fit, c, 10.0, 10.0, 10, 10, -0.0, -0.0).value()
    check(bits0(origin[0]), "origin x +0.0")
    check(bits0(origin[1]), "origin y +0.0")


def test_fit_in_exact_eliminates_snap_slivers_and_jitter() raises:
    var whole_f = whole()
    var aligns: List[Align] = [Align.Start, Align.Center, Align.End]

    # Exact #4420 repro: 1920x1080 in 590 x 331.875 snapped to 590 x 331 or 590 x 332.
    var snappeds: List[F4] = [F4(8.0, 118.0, 590.0, 331.0), F4(8.0, 117.0, 590.0, 332.0)]
    for snapped in snappeds:
        for ax in aligns:
            for ay in aligns:
                var place = anchored(ax, ay)
                var got = fit_in_exact(opt_fit(SurfaceFit.Fit), place, snapped, p2(590.0, 331.875), (1920, 1080), 1.0)
                check(v4eq(got[0], snapped) and v4eq(got[1], whole_f), "exact 16:9 must cover snapped box")

    # Snapped width wider than exact_size.round() (e.g. x = 8.4..597.7333 -> 8..598 = 590 vs 589.3333).
    var g2 = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(8.0, 117.0, 590.0, 332.0), p2(589.3333, 331.5), (1920, 1080), 1.0)
    check(v4eq(g2[0], F4(8.0, 117.0, 590.0, 332.0)) and v4eq(g2[1], whole_f), "snapped wider than exact")

    # Sub-pixel spare (< 1 px) covers the snapped box; exact >= 1 px spare still letterboxes.
    var g3 = fit_in(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 100.0, 57.0), (1920, 1080), 1.0)
    check(v4eq(g3[0], F4(0.0, 0.0, 100.0, 57.0)) and v4eq(g3[1], whole_f), "sub-pixel spare")
    var g4 = fit_in(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 200.0, 112.0), (1920, 1080), 1.0)
    check(v4eq(g4[0], F4(0.0, 0.0, 200.0, 112.0)) and v4eq(g4[1], whole_f), "exact covers 1px spare")
    var g5 = fit_in(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 100.0, 100.0), (100, 99), 1.0)
    check(v4eq(g5[0], F4(0.0, 1.0, 100.0, 99.0)) and v4eq(g5[1], whole_f), "1px bar letterbox")
    # f64 cross-product avoids f32 rounding drift turning an exact 1 px bar (28x21 in 4x4) into < 1 px.
    var g6 = fit_in(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 4.0, 4.0), (28, 21), 1.0)
    check(v4eq(g6[0], F4(0.0, 1.0, 4.0, 3.0)) and v4eq(g6[1], whole_f), "f64 cross product bar")
    var g7 = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 591.0, 331.0), p2(591.0, 331.875), (1920, 1080), 1.0)
    check(v4eq(g7[0], F4(1.0, 0.0, 590.0, 331.0)) and v4eq(g7[1], whole_f), "591 exact width")

    # Sweep aspect ratios (incl. ultrawide/tall/odd primes), fractional DPI scales, odd logical widths,
    # and fractional positions using the runtime's 1/64 px quantized exact edges and half-up snapping.
    var sizes: List[Tuple[Int, Int]] = [(1920, 1080), (1080, 1920), (2560, 1080), (2000, 200), (200, 2000), (317, 113), (1919, 1079)]
    var sweep_scales: List[Float32] = [1.0, 1.25, 1.3333334, 1.5, 1.75, 2.0, 2.25, 3.0]
    var wls: List[Float32] = [17.0, 33.0, 55.5, 99.0, 101.3, 333.33, 590.0, 591.0, 777.125]
    for sz in sizes:
        var iw = sz[0]
        var ih = sz[1]
        for scale in sweep_scales:
            for wl in wls:
                var hl = wl * Float32(ih) / Float32(iw)
                for step in range(10):
                    var ox = Float32(step) * 0.11
                    var oy = Float32((step * 3 + 2) % 10) * 0.11
                    var ex0 = _q64(ox * scale)
                    var ey0 = _q64(oy * scale)
                    var ex1 = _q64((ox + wl) * scale)
                    var ey1 = _q64((oy + hl) * scale)
                    var sx0 = _snap_edge(ex0)
                    var sy0 = _snap_edge(ey0)
                    var sx1 = _snap_edge(ex1)
                    var sy1 = _snap_edge(ey1)
                    var sw = sx1 - sx0
                    var sh = sy1 - sy0
                    if sw <= 0.0 or sh <= 0.0:
                        continue
                    var snapped = F4(sx0, sy0, sw, sh)
                    var got = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), snapped, (ex1 - ex0, ey1 - ey0), (iw, ih), 1.0)
                    check(
                        v4eq(got[0], snapped) and v4eq(got[1], whole_f),
                        "sliver for " + String(iw) + "x" + String(ih) + " scale=" + String(scale) + " wl=" + String(wl) + " step=" + String(step),
                    )

    # Genuinely letterboxed 16:9 image in a 4:3 box panning horizontally: snapped w alternates
    # between 589 and 590, yet the constraining width stays covered and letterboxed height stays locked.
    var exact_4_3: P2 = p2(589.4, 442.05)
    var r_narrow = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(10.0, 20.0, 589.0, 442.0), exact_4_3, (1920, 1080), 1.0)[0]
    var r_wide = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(10.0, 20.0, 590.0, 442.0), exact_4_3, (1920, 1080), 1.0)[0]
    check(r_narrow[2] == 589.0, "narrow width")
    check(r_wide[2] == 590.0, "wide width")
    check(r_narrow[3] == 332.0, "narrow height")
    check(r_wide[3] == 332.0, "wide height")
    check(r_narrow[1] == r_wide[1], "same top")

    # Gliding resize (fractional h -> u == 0) keeps exact-aspect image filling the gliding box,
    # while unsnapped snap_weight == 0 preserves continuous sub-pixel letterboxing.
    var gliding = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(8.0, 117.8, 590.0, 331.4), p2(590.0, 331.875), (1920, 1080), 1.0)[0]
    check(v4eq(gliding, F4(8.0, 117.8, 590.0, 331.4)), "gliding box kept")
    var unsnapped = fit_in(opt_fit(SurfaceFit.Fit), centred(), F4(0.0, 0.0, 50.0, 50.0), (100, 99), 0.0)[0]
    check(abs(unsnapped[3] - 49.5) < 1e-5, "snap_weight 0 stays continuous")

    # Degenerate exact_size safely falls back to rect's dimensions.
    var bads: List[P2] = [p2(0.0, 40.0), p2(40.0, 0.0), p2(-5.0, 40.0), p2(nan32(), 40.0), p2(inf32(), 40.0)]
    for bad in bads:
        var got = fit_in_exact(opt_fit(SurfaceFit.Fit), centred(), F4(10.0, 20.0, 40.0, 40.0), bad, (80, 20), 1.0)
        check(v4eq(got[0], F4(10.0, 35.0, 40.0, 10.0)) and v4eq(got[1], whole_f), "degenerate exact_size fallback")


def _q64(v: Float32) -> Float32:
    return round_away(v * 64.0) / 64.0


def _snap_edge(v: Float32) -> Float32:
    return floor(_q64(v) + 0.5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
