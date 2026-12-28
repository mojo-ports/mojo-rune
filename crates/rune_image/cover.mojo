# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/cover.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Square cover raster: center-crop to a square, then area downscale or bilinear upscale.

Deviation: Rust streams huge PNG shrinks through `scaled::RowDownsampler` (decode_png_for_cover,
taken only when the source side is >= 2048 and shrinks 4x or more, or when the source exceeds
the alloc budget). That streamed path is not ported; this port always uses the full decode
(`decode_still_raster`) followed by `finish_cover`, which is Rust's fallback path.
"""

from rune_image.lib import ColorGamut, ImageError
from rune_image.limits import ImageLimits, fits, for_source_decode, max_source_side
from rune_image.decode.raster import decode_still_raster
from rune_image.decode.still import over_budget
from rune_image.mips.area.mod import downsample_rgba_to_with_max_source
from rune_image.mips.convert import convert_rgba_gamut_to_srgb_in_place
from rune_image.mips.srgb import Srgb, srgb_table, byte_of


def raster_rgba_cover(bytes: List[UInt8], px: Int, limits: ImageLimits) raises -> List[UInt8]:
    if px == 0:
        raise Error("ImageError(\"invalid raster cover size\")")
    if not fits(limits, px, px, 4):
        raise over_budget()
    if len(bytes) == 0:
        raise Error("ImageError(\"empty image input\")")
    var lim = limits
    lim.first_frame_only = True
    lim.mips = False
    var still = decode_still_raster(bytes, for_source_decode(lim))
    return finish_cover(still.width, still.height, still.rgba.copy(), still.gamut, px, lim)


def finish_cover(w: Int, h: Int, var rgba: List[UInt8], gamut: ColorGamut, px: Int, limits: ImageLimits) raises -> List[UInt8]:
    var sc = center_crop_square(w, h, rgba^)
    var s = sc[0]
    var crop = sc[1].copy()
    convert_rgba_gamut_to_srgb_in_place(crop, gamut)
    if s == px:
        return crop^
    if s > px:
        var ds = downsample_rgba_to_with_max_source(s, s, crop^, px, px, max_source_side(limits))
        return ds[2].copy()
    return upsample_rgba_bilinear(s, crop, px)


def center_crop_square(w: Int, h: Int, var rgba: List[UInt8]) raises -> Tuple[Int, List[UInt8]]:
    if w == 0 or h == 0 or w * h * 4 != len(rgba):
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")
    if w == h:
        return (w, rgba^)
    var s = w if w < h else h
    var x0 = (w - s) // 2
    var y0 = (h - s) // 2
    var row_bytes = s * 4
    var src_stride = w * 4
    var out = List[UInt8](capacity=row_bytes * s)
    for y in range(s):
        var start = (y0 + y) * src_stride + x0 * 4
        for i in range(row_bytes):
            out.append(rgba[start + i])
    return (s, out^)


def upsample_rgba_bilinear(src_side: Int, src: List[UInt8], dst_side: Int) raises -> List[UInt8]:
    var s = src_side
    var sf = Float64(src_side)
    var df = Float64(dst_side)
    var max_c = Float64(src_side - 1)
    var xs0 = List[Int]()
    var xs1 = List[Int]()
    var xfr = List[Float64]()
    for x in range(dst_side):
        var gx = (Float64(x) + 0.5) * sf / df - 0.5
        if gx < 0.0:
            gx = 0.0
        if gx > max_c:
            gx = max_c
        var x0 = Int(gx)
        var x1 = x0 + 1
        if x1 > s - 1:
            x1 = s - 1
        xs0.append(x0)
        xs1.append(x1)
        xfr.append(gx - Float64(x0))
    var srgb = srgb_table()
    var dec = srgb.decode.copy()
    var out = List[UInt8](capacity=dst_side * dst_side * 4)
    for y in range(dst_side):
        var gy = (Float64(y) + 0.5) * sf / df - 0.5
        if gy < 0.0:
            gy = 0.0
        if gy > max_c:
            gy = max_c
        var y0 = Int(gy)
        var y1 = y0 + 1
        if y1 > s - 1:
            y1 = s - 1
        var fy = gy - Float64(y0)
        for x in range(dst_side):
            var x0 = xs0[x]
            var x1 = xs1[x]
            var fx = xfr[x]
            var p00 = (y0 * s + x0) * 4
            var p10 = (y0 * s + x1) * 4
            var p01 = (y1 * s + x0) * 4
            var p11 = (y1 * s + x1) * 4
            var w00 = (1.0 - fx) * (1.0 - fy)
            var w10 = fx * (1.0 - fy)
            var w01 = (1.0 - fx) * fy
            var w11 = fx * fy
            if src[p00 + 3] == 255 and src[p10 + 3] == 255 and src[p01 + 3] == 255 and src[p11 + 3] == 255:
                var r = _dec(dec, src, p00, 0) * w00 + _dec(dec, src, p10, 0) * w10 + _dec(dec, src, p01, 0) * w01 + _dec(dec, src, p11, 0) * w11
                var g = _dec(dec, src, p00, 1) * w00 + _dec(dec, src, p10, 1) * w10 + _dec(dec, src, p01, 1) * w01 + _dec(dec, src, p11, 1) * w11
                var b = _dec(dec, src, p00, 2) * w00 + _dec(dec, src, p10, 2) * w10 + _dec(dec, src, p01, 2) * w01 + _dec(dec, src, p11, 2) * w11
                out.append(_enc(srgb, r))
                out.append(_enc(srgb, g))
                out.append(_enc(srgb, b))
                out.append(255)
            else:
                var a00 = (Float64(src[p00 + 3]) / 255.0) * w00
                var a10 = (Float64(src[p10 + 3]) / 255.0) * w10
                var a01 = (Float64(src[p01 + 3]) / 255.0) * w01
                var a11 = (Float64(src[p11 + 3]) / 255.0) * w11
                var a_sum = a00 + a10 + a01 + a11
                var a_byte = byte_of(Float32(a_sum))
                if a_byte == 0 or a_sum <= 0.0:
                    out.append(0)
                    out.append(0)
                    out.append(0)
                    out.append(0)
                else:
                    var inv_a = 1.0 / a_sum
                    var r = (_dec(dec, src, p00, 0) * a00 + _dec(dec, src, p10, 0) * a10 + _dec(dec, src, p01, 0) * a01 + _dec(dec, src, p11, 0) * a11) * inv_a
                    var g = (_dec(dec, src, p00, 1) * a00 + _dec(dec, src, p10, 1) * a10 + _dec(dec, src, p01, 1) * a01 + _dec(dec, src, p11, 1) * a11) * inv_a
                    var b = (_dec(dec, src, p00, 2) * a00 + _dec(dec, src, p10, 2) * a10 + _dec(dec, src, p01, 2) * a01 + _dec(dec, src, p11, 2) * a11) * inv_a
                    out.append(_enc(srgb, r))
                    out.append(_enc(srgb, g))
                    out.append(_enc(srgb, b))
                    out.append(a_byte)
    return out^


def _dec(dec: List[Float32], src: List[UInt8], p: Int, c: Int) -> Float64:
    return Float64(dec[Int(src[p + c])])


def _enc(srgb: Srgb, v: Float64) -> UInt8:
    """Rust `srgb_encode_straight(v as f32)`: sRGB transfer with alpha 255."""
    return srgb.encode(Float32(v), 255)
