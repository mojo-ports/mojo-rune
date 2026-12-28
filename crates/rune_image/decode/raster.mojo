# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/decode/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Still-raster dispatch by sniffed magic bytes.

Deviation (step 71 scope): only the no-resize path is ported. `ResizeTarget` downscaling needs
the mips area resampler (step 72) and `scaled.rs` decoders. ICC profile conversion (step 73)
raises when a profile must be applied. AVIF/HEIF/JXL/EXR/BMP/ICO are not dispatched here.
"""

from rune_image.decode.still import StillRaster, bytes_of, has_prefix
from rune_image.decode.png import decode_png_still
from rune_image.decode.jpeg import decode_jpeg_still
from rune_image.decode.webp import decode_webp_still
from rune_image.decode.gif import decode_gif_still
from rune_image.limits import ImageLimits
from rune_image.decode.orient import Orientation, swaps_axes
from rune_image.mips.resize import ResizeTarget


def is_png(bytes: List[UInt8]) -> Bool:
    return len(bytes) >= 8 and bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47 and bytes[4] == 0x0D and bytes[5] == 0x0A and bytes[6] == 0x1A and bytes[7] == 0x0A


def is_jpeg(bytes: List[UInt8]) -> Bool:
    return len(bytes) >= 2 and bytes[0] == 0xFF and bytes[1] == 0xD8


def is_gif(bytes: List[UInt8]) -> Bool:
    return has_prefix(bytes, bytes_of("GIF87a")) or has_prefix(bytes, bytes_of("GIF89a"))


def is_webp(bytes: List[UInt8]) -> Bool:
    if len(bytes) < 12:
        return False
    return has_prefix(bytes, bytes_of("RIFF")) and bytes[8] == 87 and bytes[9] == 69 and bytes[10] == 66 and bytes[11] == 80


def decode_still_raster(bytes: List[UInt8], budget: ImageLimits) raises -> StillRaster:
    """No-resize still decode for PNG, JPEG, WebP and GIF (first frame)."""
    if is_png(bytes):
        return decode_png_still(bytes, budget)
    if is_jpeg(bytes):
        return decode_jpeg_still(bytes, budget)
    if is_webp(bytes):
        return decode_webp_still(bytes, budget)
    if is_gif(bytes):
        return decode_gif_still(bytes, budget)
    raise Error("ImageError(\"unsupported or unrecognized image format\")")


def oriented_intrinsic(dw: Int, dh: Int, o: Orientation, resize: Optional[ResizeTarget]) -> Optional[Tuple[Float32, Float32]]:
    """Rust `oriented_intrinsic`: upright intrinsic size, only when the resize target preserves it."""
    if resize and resize.value().preserve_intrinsic:
        if swaps_axes(o):
            return Optional[Tuple[Float32, Float32]]((Float32(dh), Float32(dw)))
        return Optional[Tuple[Float32, Float32]]((Float32(dw), Float32(dh)))
    return Optional[Tuple[Float32, Float32]]()
