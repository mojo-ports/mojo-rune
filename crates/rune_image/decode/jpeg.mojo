# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/jpeg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JPEG still decode (no-resize path): RGBA8 pixels and EXIF orientation.

Deviation: Rust reads `info.exif` from the decoder; the Mojo `JpegInfo` only records `has_exif`,
so the APP1 `Exif\\0\\0` segment is located here by scanning the marker stream.
"""

from rune_jpeg.decode import DecodeOptions, decode
from rune_jpeg.error import DecodeLimits
from rune_jpeg.color import OutputFormat
from rune_image.decode.orient import Orientation, apply_rgba, orientation_from_exif_chunk
from rune_image.decode.still import StillRaster, over_budget
from rune_image.icc.mod import classify_untagged
from rune_image.lib import ColorGamut
from rune_image.limits import ImageLimits, fits

comptime JPEG_SCRATCH_FLOOR_BYTES: Int = 64 * 1024


def jpeg_exif_chunk(bytes: List[UInt8]) -> Optional[List[UInt8]]:
    """Returns the payload of the first APP1 `Exif\\0\\0` segment before SOS, if any."""
    var pos = 2
    var n = len(bytes)
    while pos + 4 <= n:
        if bytes[pos] != 0xFF:
            return Optional[List[UInt8]]()
        var marker = Int(bytes[pos + 1])
        if marker == 0xFF:
            pos += 1
            continue
        if marker == 0xDA or marker == 0xD9:
            return Optional[List[UInt8]]()
        var seg_len = Int(bytes[pos + 2]) * 256 + Int(bytes[pos + 3])
        var body_start = pos + 4
        var body_end = pos + 2 + seg_len
        if body_end > n:
            return Optional[List[UInt8]]()
        if marker == 0xE1 and body_end - body_start >= 6:
            if bytes[body_start] == 69 and bytes[body_start + 1] == 120 and bytes[body_start + 2] == 105 and bytes[body_start + 3] == 102 and bytes[body_start + 4] == 0 and bytes[body_start + 5] == 0:
                var out = List[UInt8]()
                for i in range(body_start, body_end):
                    out.append(bytes[i])
                return Optional[List[UInt8]](out^)
        pos = body_end
    return Optional[List[UInt8]]()


def decode_jpeg_sensor(bytes: List[UInt8], budget: ImageLimits) raises -> Tuple[Int, Int, List[UInt8], Orientation, ColorGamut]:
    """Decodes RGBA8 in sensor orientation; returns (w, h, rgba, exif orientation, gamut) without rotating."""
    if budget.max_alloc == 0:
        raise over_budget()
    var max_bytes = budget.max_alloc if budget.max_alloc > JPEG_SCRATCH_FLOOR_BYTES else JPEG_SCRATCH_FLOOR_BYTES
    var limits = DecodeLimits.new(budget.max_side, budget.max_side, budget.max_pixels, max_bytes)
    var opts = DecodeOptions.new(limits)
    var decoded = decode(bytes, opts, OutputFormat.Rgba8)
    var info = decoded.info.copy()
    var dw = info.width
    var dh = info.height
    var rgba_len = dw * dh * 4
    if rgba_len > budget.max_alloc:
        raise over_budget()
    if not fits(budget, dw, dh, 4):
        raise over_budget()
    var orientation = Orientation.NoTransforms
    var exif = jpeg_exif_chunk(bytes)
    if exif:
        var o = orientation_from_exif_chunk(exif.value())
        if o:
            orientation = o.value()
    var gamut = classify_untagged(info.has_icc, Optional[ColorGamut]())
    return (dw, dh, decoded.pixels.copy(), orientation, gamut)


def decode_jpeg_still(bytes: List[UInt8], budget: ImageLimits) raises -> StillRaster:
    var d = decode_jpeg_sensor(bytes, budget)
    var dw = d[0]
    var dh = d[1]
    var r = apply_rgba(d[3], dw, dh, d[2].copy())
    var ow = r[0]
    var oh = r[1]
    if not fits(budget, ow, oh, 4):
        raise over_budget()
    return StillRaster(ow, oh, r[2].copy(), d[4], False, Float32(0.0), Float32(0.0))
