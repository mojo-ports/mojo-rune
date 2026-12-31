# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/convert.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Straight-alpha readback and wide-gamut to sRGB conversion helpers.

Step 72.8 adds `downsample_premul_to_srgb` (Rust `downsample_premul_to_srgb`), which uses the
area resampler's linear-premultiplied mode (`downsample_rgba_area[True]`, mips/area).
Deviation: the Rust `alive` hook is absent (always alive), as in the rest of the port.
"""

from std.math import floor
from rune_core.color import linear_p3_to_srgb, linear_bt2020_to_srgb
from rune_image.lib import ColorGamut, MAX_SIDE
from rune_image.mips.srgb import Srgb, srgb_table
from rune_image.mips.area.mod import downsample_rgba_area


def _to_srgb_lanes(gamut: ColorGamut, r: Float32, g: Float32, b: Float32) -> SIMD[DType.float32, 4]:
    var v = SIMD[DType.float32, 4](r, g, b, Float32(0.0))
    if gamut == ColorGamut.Bt2020:
        return linear_bt2020_to_srgb(v)
    return linear_p3_to_srgb(v)


def straight_rgba_for_gamut(pixels: List[UInt8], gamut: ColorGamut) -> List[UInt8]:
    """Straight sRGB/P3/BT.2020 RGBA8 bytes converted to straight sRGB RGBA8."""
    var srgb = srgb_table()
    var out = pixels.copy()
    var npx = len(out) // 4
    for px in range(npx):
        var i = px * 4
        var alpha = Int(out[i + 3])
        if gamut == ColorGamut.Srgb:
            if alpha == 255:
                continue
            if alpha == 0:
                out[i] = 0
                out[i + 1] = 0
                out[i + 2] = 0
                out[i + 3] = 0
                continue
            var a = Float32(alpha) / Float32(255.0)
            for c in range(3):
                var dec = srgb.decode[Int(out[i + c])] / a
                out[i + c] = srgb.encode(dec, UInt8(255))
        else:
            if alpha == 0:
                out[i] = 0
                out[i + 1] = 0
                out[i + 2] = 0
                out[i + 3] = 0
                continue
            var lr: Float32
            var lg: Float32
            var lb: Float32
            if alpha == 255:
                lr = srgb.decode[Int(out[i])]
                lg = srgb.decode[Int(out[i + 1])]
                lb = srgb.decode[Int(out[i + 2])]
            else:
                var inv_a = Float32(255.0) / Float32(alpha)
                lr = srgb.decode[Int(out[i])] * inv_a
                lg = srgb.decode[Int(out[i + 1])] * inv_a
                lb = srgb.decode[Int(out[i + 2])] * inv_a
            var s = _to_srgb_lanes(gamut, lr, lg, lb)
            out[i] = srgb.encode(s[0], UInt8(255))
            out[i + 1] = srgb.encode(s[1], UInt8(255))
            out[i + 2] = srgb.encode(s[2], UInt8(255))
    return out^


def convert_rgba_gamut_to_srgb_in_place(mut rgba: List[UInt8], gamut: ColorGamut):
    """Rust `convert_rgba_gamut_to_srgb_in_place`: sRGB is untouched; wide gamuts convert."""
    if gamut == ColorGamut.DisplayP3:
        convert_straight_gamut_to_srgb(rgba, ColorGamut.DisplayP3)
    elif gamut == ColorGamut.Bt2020:
        convert_straight_gamut_to_srgb(rgba, ColorGamut.Bt2020)


def convert_straight_gamut_to_srgb(mut rgba: List[UInt8], gamut: ColorGamut):
    var srgb = srgb_table()
    var npx = len(rgba) // 4
    for px in range(npx):
        var i = px * 4
        var lr = srgb.decode[Int(rgba[i])]
        var lg = srgb.decode[Int(rgba[i + 1])]
        var lb = srgb.decode[Int(rgba[i + 2])]
        var s = _to_srgb_lanes(gamut, lr, lg, lb)
        rgba[i] = srgb.encode(s[0], UInt8(255))
        rgba[i + 1] = srgb.encode(s[1], UInt8(255))
        rgba[i + 2] = srgb.encode(s[2], UInt8(255))


def convert_straight_p3_to_srgb(mut rgba: List[UInt8]):
    convert_straight_gamut_to_srgb(rgba, ColorGamut.DisplayP3)


def convert_straight_bt2020_to_srgb(mut rgba: List[UInt8]):
    convert_straight_gamut_to_srgb(rgba, ColorGamut.Bt2020)


def downsample_premul_to_srgb(
    w: Int, h: Int, pixels: List[UInt8], nw: Int, nh: Int, gamut: ColorGamut
) raises -> Tuple[Int, Int, List[UInt8]]:
    """Rust `downsample_premul_to_srgb`: linear-premultiplied `(w x h)` Mip0 bytes to straight
    sRGB RGBA8 at `(nw x nh)`. The identity size returns the straight conversion of `pixels`."""
    if nw == w and nh == h:
        return (w, h, straight_rgba_for_gamut(pixels, gamut))
    if w == 0 or h == 0 or nw == 0 or nh == 0 or nw > w or nh > h or w > MAX_SIDE or h > MAX_SIDE or len(pixels) != w * h * 4:
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")
    var out = downsample_rgba_area[True](w, h, pixels, nw, nh)
    if gamut == ColorGamut.DisplayP3:
        convert_straight_gamut_to_srgb(out, ColorGamut.DisplayP3)
    elif gamut == ColorGamut.Bt2020:
        convert_straight_gamut_to_srgb(out, ColorGamut.Bt2020)
    return (nw, nh, out^)
