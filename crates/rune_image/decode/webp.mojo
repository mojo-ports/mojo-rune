# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/webp.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WebP still decode (no-resize path, first frame for animations): straight RGBA8."""

from rune_webp.webp_error import DecodeLimits
from rune_webp.webp import decode_first_frame_rgba8, decode_info
from rune_image.decode.orient import Orientation, apply_rgba, orientation_from_exif_chunk
from rune_image.decode.still import StillRaster, over_budget
from rune_image.icc.mod import classify_untagged
from rune_image.limits import ImageLimits, fits
from rune_image.lib import ColorGamut

comptime WEBP_DECODE_SCRATCH_BYTES: Int = 64 * 1024


def decode_webp_still(bytes: List[UInt8], budget: ImageLimits) raises -> StillRaster:
    var max_bytes = budget.max_alloc if budget.max_alloc > WEBP_DECODE_SCRATCH_BYTES else WEBP_DECODE_SCRATCH_BYTES
    var limits = DecodeLimits.new(budget.max_side, budget.max_side, budget.max_pixels, max_bytes)
    var info = decode_info(bytes, limits)
    var dw = info.width
    var dh = info.height
    if not fits(budget, dw, dh, 4):
        raise over_budget()
    var background = List[UInt8](length=4, fill=UInt8(0))
    var rgba = decode_first_frame_rgba8(bytes, background, limits)
    var orientation = Orientation.NoTransforms
    if info.has_exif:
        var o = orientation_from_exif_chunk(info.exif)
        if o:
            orientation = o.value()
    var gamut = classify_untagged(info.has_icc, Optional[ColorGamut]())
    var r = apply_rgba(orientation, dw, dh, rgba^)
    var ow = r[0]
    var oh = r[1]
    if not fits(budget, ow, oh, 4):
        raise over_budget()
    return StillRaster(ow, oh, r[2].copy(), gamut, False, Float32(0.0), Float32(0.0))
