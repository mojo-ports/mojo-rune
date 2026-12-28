# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/contain.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode-and-fit-inside (`raster_rgba_contain`).

Deviation (step 71 scope): the downscale branch (output smaller than the source) needs the
linear-light area resampler from mips (step 72) and raises `NotPorted`. The AVIF/HEIF/JXL and
ICNS branches belong to steps 73/79 and are not dispatched here.
"""

from std.math import floor
from rune_image.lib import ColorGamut, ImageError, not_ported
from rune_image.mips.area.mod import downsample_rgba_to_with_max_source
from rune_image.limits import ImageLimits, fits, for_source_decode, max_source_side
from rune_image.decode.raster import decode_still_raster
from rune_image.decode.still import over_budget
from rune_image.decode.jpeg import decode_jpeg_sensor
from rune_image.decode.orient import apply_rgba, swaps_axes
from rune_image.mips.convert import convert_rgba_gamut_to_srgb_in_place
from rune_image.mips.srgb import byte_of


def contain_dimensions(w: Int, h: Int, max_w: Int, max_h: Int) -> Tuple[Int, Int]:
    if w == 0 or h == 0 or max_w == 0 or max_h == 0 or (w <= max_w and h <= max_h):
        return (w, h)
    if max_w * h <= max_h * w:
        var v = (Float64(h) * Float64(max_w)) / Float64(w)
        var hi = Float64(max_h if max_h < h else h)
        var out_h = _round_clamp(v, 1.0, hi)
        return (max_w, out_h)
    var v2 = (Float64(w) * Float64(max_h)) / Float64(h)
    var hi2 = Float64(max_w if max_w < w else w)
    var out_w = _round_clamp(v2, 1.0, hi2)
    return (out_w, max_h)


def _round_clamp(v: Float64, lo: Float64, hi: Float64) -> Int:
    var r = v
    var f = floor(r)
    if r - f >= 0.5:
        r = f + 1.0
    else:
        r = f
    if r < lo:
        r = lo
    if r > hi:
        r = hi
    return Int(r)


def raster_rgba_contain(bytes: List[UInt8], max_width: Int, max_height: Int, limits: ImageLimits) raises -> Tuple[Int, Int, List[UInt8]]:
    if max_width == 0 or max_height == 0:
        raise Error("ImageError(\"invalid raster contain size\")")
    if not fits(limits, 1, 1, 4):
        raise over_budget()
    if len(bytes) == 0:
        raise Error("ImageError(\"empty image input\")")
    var lim = limits
    lim.first_frame_only = True
    lim.mips = False
    if len(bytes) >= 2 and bytes[0] == 0xFF and bytes[1] == 0xD8:
        # Rust resizes JPEG in sensor orientation (target axes swapped) and orients afterwards;
        # the per-pass rounding of the separable filter makes the order observable.
        var d = decode_jpeg_sensor(bytes, for_source_decode(lim))
        var sw = d[0]
        var sh = d[1]
        var swap = swaps_axes(d[3])
        var tw = max_height if swap else max_width
        var th = max_width if swap else max_height
        var sdims = contain_dimensions(sw, sh, tw, th)
        var srgba = d[2].copy()
        var rw = sw
        var rh = sh
        if sdims[0] != sw or sdims[1] != sh:
            var ds = downsample_rgba_to_with_max_source(sw, sh, srgba^, sdims[0], sdims[1], max_source_side(lim))
            rw = ds[0]
            rh = ds[1]
            srgba = ds[2].copy()
        var oriented = apply_rgba(d[3], rw, rh, srgba^)
        return finish_contain(oriented[0], oriented[1], oriented[2].copy(), d[4], max_width, max_height, lim)
    var still = decode_still_raster(bytes, for_source_decode(lim))
    return finish_contain(still.width, still.height, still.rgba.copy(), still.gamut, max_width, max_height, lim)


def finish_contain(w: Int, h: Int, var rgba: List[UInt8], gamut: ColorGamut, max_width: Int, max_height: Int, limits: ImageLimits) raises -> Tuple[Int, Int, List[UInt8]]:
    if w == 0 or h == 0 or w * h * 4 != len(rgba):
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")
    var out = contain_dimensions(w, h, max_width, max_height)
    var ow = out[0]
    var oh = out[1]
    if not fits(limits, ow, oh, 4):
        raise over_budget()
    convert_rgba_gamut_to_srgb_in_place(rgba, gamut)
    if ow == w and oh == h:
        return (w, h, rgba^)
    return downsample_rgba_to_with_max_source(w, h, rgba^, ow, oh, max_source_side(limits))
