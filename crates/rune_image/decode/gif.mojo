# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/gif.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GIF still decode (no-resize path): first frame composited onto a transparent canvas."""

from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_gif_decode import GifDecoder
from rune_image.decode.still import StillRaster, over_budget
from rune_image.icc.mod import classify_untagged
from rune_image.lib import ColorGamut
from rune_image.limits import ImageLimits, fits

comptime GIF_LZW_SCRATCH_BYTES: Int = 32 * 1024


def decode_gif_still(bytes: List[UInt8], budget: ImageLimits) raises -> StillRaster:
    if budget.max_alloc == 0:
        raise over_budget()
    var max_bytes = budget.max_alloc if budget.max_alloc > GIF_LZW_SCRATCH_BYTES else GIF_LZW_SCRATCH_BYTES
    var limits = DecodeLimits(budget.max_side, budget.max_side, budget.max_pixels, max_bytes)
    var dec = GifDecoder(bytes.copy(), limits)
    var dw = dec.width()
    var dh = dec.height()
    if not fits(budget, dw, dh, 4):
        raise over_budget()
    var icc_present = Bool(dec.info.icc_profile)
    var frame_opt = dec.next_frame()
    if not frame_opt:
        raise Error("ImageError(\"GIF contains no frames\")")
    var frame = frame_opt.value().copy()
    var fw = frame.info.width
    var fh = frame.info.height
    var left = frame.info.left
    var top = frame.info.top
    var rgba: List[UInt8]
    if left == 0 and top == 0 and fw == dw and fh == dh:
        rgba = frame.pixels.copy()
    else:
        var out_len = dw * dh * 4
        var canvas = List[UInt8](length=out_len, fill=UInt8(0))
        for y in range(fh):
            var dy = top + y
            if dy >= dh:
                break
            for x in range(fw):
                var dx = left + x
                if dx >= dw:
                    break
                var si = (y * fw + x) * 4
                var di = (dy * dw + dx) * 4
                if si + 4 <= len(frame.pixels):
                    for k in range(4):
                        canvas[di + k] = frame.pixels[si + k]
        rgba = canvas^
    var gamut = classify_untagged(icc_present, Optional[ColorGamut]())
    return StillRaster(dw, dh, rgba^, gamut, False, Float32(0.0), Float32(0.0))
