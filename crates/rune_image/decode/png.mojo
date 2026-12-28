# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/png.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG still decode (no-resize path): RGBA8 pixels, cICP gamut tag, EXIF orientation."""

from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_png_decode import decode_rgba8, read_header
from rune_codecs.codecs_png_types import InterlaceMethod, PngInfo
from rune_image.decode.orient import Orientation, apply_rgba, orientation_from_exif_chunk
from rune_image.decode.still import StillRaster, over_budget
from rune_image.lib import ColorGamut, ImageError
from rune_image.limits import ImageLimits, fits
from rune_image.icc.mod import cicp_gamut, classify_untagged


def png_filter_overhead(height: Int, interlace: InterlaceMethod) -> Int:
    if interlace == InterlaceMethod.None_:
        return height
    return height * 2 + 4


def png_decode_limits(max_side: Int, max_pixels: Int, max_alloc: Int, height: Int, interlace: InterlaceMethod) -> DecodeLimits:
    var max_bytes = max_alloc + png_filter_overhead(height, interlace)
    return DecodeLimits(max_side, max_side, max_pixels, max_bytes)


def exif_orientation_of(info: PngInfo) -> Orientation:
    if info.exif:
        var chunk = info.exif.value().copy()
        var o = orientation_from_exif_chunk(chunk)
        if o:
            return o.value()
    return Orientation.NoTransforms


def decode_png_still(bytes: List[UInt8], budget: ImageLimits) raises -> StillRaster:
    var header = read_header(bytes)
    var dw = header.width
    var dh = header.height
    if not fits(budget, dw, dh, 4):
        raise over_budget()
    var rb = header.row_bytes(dw)
    if rb < 0 or rb * dh > budget.max_alloc:
        raise over_budget()
    var limits = png_decode_limits(budget.max_side, budget.max_pixels, budget.max_alloc, dh, header.interlace)
    var decoded = decode_rgba8(bytes, limits)
    var cicp = Optional[ColorGamut]()
    if decoded.info.cicp:
        var c = decoded.info.cicp.value().copy()
        cicp = cicp_gamut(c.color_primaries, c.transfer_characteristics, c.matrix_coefficients, c.video_full_range)
    var orientation = exif_orientation_of(decoded.info)
    var gamut = classify_untagged(Bool(decoded.info.iccp), cicp)
    var rgba = decoded.pixels.copy()
    var r = apply_rgba(orientation, dw, dh, rgba^)
    var ow = r[0]
    var oh = r[1]
    var out = r[2].copy()
    if not fits(budget, ow, oh, 4):
        raise over_budget()
    return StillRaster(ow, oh, out^, gamut, False, Float32(0.0), Float32(0.0))
