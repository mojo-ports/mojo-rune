# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/png_encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Straight-alpha RGBA8 PNG encoding (`encode_png_rgba8`) with the sRGB perceptual chunk."""

from rune_codecs.codecs_png_encode import EncodeOptions, encode_rgba8_with_options
from rune_codecs.codecs_png_types import SrgbIntent
from rune_image.lib import ImageError, MAX_ALLOC

comptime MAX_PNG_SIDE: Int = 2147483647


def validate_png_rgba8_dims(width: Int, height: Int, byte_len: Int) raises:
    if width == 0 or height == 0:
        raise Error("ImageError(\"PNG image dimensions must be non-zero\")")
    if width > MAX_PNG_SIDE or height > MAX_PNG_SIDE:
        raise Error("ImageError(\"PNG dimensions exceed 2147483647 pixels a side\")")
    # width and height are each below 2^31, so width * height fits Int64; the *4 can overflow,
    # so the length is compared through the pixel count (Rust does this in u64 checked_mul).
    var px = width * height
    if px > (MAX_ALLOC * 4) or px * 4 != byte_len:
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    if px * 4 > MAX_ALLOC:
        raise Error("ImageError(\"PNG image exceeds maximum 256 MiB input allocation budget\")")


def encode_png_rgba8(width: Int, height: Int, rgba: List[UInt8]) raises -> List[UInt8]:
    validate_png_rgba8_dims(width, height, len(rgba))
    var opts = EncodeOptions()
    opts.srgb = Optional[SrgbIntent](SrgbIntent.Perceptual)
    return encode_rgba8_with_options(width, height, rgba, opts)
