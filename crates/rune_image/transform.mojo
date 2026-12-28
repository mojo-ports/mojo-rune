# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/transform.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crop, decode-and-crop pipeline (`native` half of `transform.rs`).

Deviation (step 71 scope): the async entry points (`decode_rgba_scaled`, `crop_and_encode`,
`to_png`) are synchronous functions here; the worker pool (`transform/pool.rs`) is not ported
(single-threaded). `crop_and_encode` and `to_png` are wired for PNG; JPEG and WebP encode raise
NotPorted (JPEG encoder is step 73, WebP lossless encoder is not ported).
"""

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits
from rune_image.contain import raster_rgba_contain
from rune_image.limits import fits, for_source_decode
from rune_image.mips.dims import scaled_dimensions
from rune_image.mips.area.mod import downsample_rgba
from rune_image.png_encode import encode_png_rgba8
from rune_image.lib import not_ported
from rune_image.probe import probe_raster


@fieldwise_init
struct CropRect(Copyable, ImplicitlyCopyable):
    var x: Int
    var y: Int
    var width: Int
    var height: Int


def validate_crop_syntax(rect: CropRect) raises -> Tuple[Int, Int]:
    if rect.width == 0 or rect.height == 0:
        raise Error("ImageError(\"crop rectangle must have non-zero width and height\")")
    var x_end = rect.x + rect.width
    var y_end = rect.y + rect.height
    return (x_end, y_end)


def validate_crop_bounds(rect: CropRect, img_w: Int, img_h: Int) raises:
    var ends = validate_crop_syntax(rect)
    if ends[0] > img_w or ends[1] > img_h:
        raise Error("ImageError(\"crop rectangle exceeds upright image bounds\")")


def validate_rgba_buffer(width: Int, height: Int, byte_len: Int) raises:
    if width == 0 or height == 0:
        raise Error("ImageError(\"image dimensions must be non-zero\")")
    if width > 2147483647 or height > 2147483647:
        raise Error("ImageError(\"PNG dimensions exceed 2147483647 pixels a side\")")
    if width * height * 4 != byte_len:
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    if width * height * 4 > 268435456:
        raise Error("ImageError(\"PNG image exceeds maximum 256 MiB input allocation budget\")")


def crop_rgba(src_w: Int, src_h: Int, var rgba: List[UInt8], rect: CropRect) raises -> List[UInt8]:
    """Copies the `rect` window out of a `src_w x src_h` RGBA8 buffer."""
    validate_crop_bounds(rect, src_w, src_h)
    var src_row = src_w * 4
    if src_row * src_h != len(rgba):
        raise Error("ImageError(\"RGBA buffer length does not match width * height * 4\")")
    if rect.x == 0 and rect.y == 0 and rect.width == src_w and rect.height == src_h:
        return rgba^
    var x_off = rect.x * 4
    var dst_row = rect.width * 4
    var out = List[UInt8](capacity=dst_row * rect.height)
    for row in range(rect.height):
        var start = (rect.y + row) * src_row + x_off
        for k in range(dst_row):
            out.append(rgba[start + k])
    return out^


def flatten_rgba_to_rgb(width: Int, height: Int, rgba: List[UInt8], matte: SIMD[DType.uint8, 4]) raises -> List[UInt8]:
    """Composites straight RGBA8 over a matte colour, as packed RGB8 (JPEG input)."""
    validate_rgba_buffer(width, height, len(rgba))
    var rgb_len = width * height * 3
    if rgb_len > 268435456 // 4:
        raise Error("ImageError(\"JPEG image exceeds maximum 64 MiB input allocation budget\")")
    var rgb = List[UInt8](capacity=rgb_len)
    var npx = len(rgba) // 4
    for p in range(npx):
        var i = p * 4
        var a = rgba[i + 3]
        if a == 255:
            rgb.append(rgba[i])
            rgb.append(rgba[i + 1])
            rgb.append(rgba[i + 2])
        elif a == 0:
            rgb.append(matte[0])
            rgb.append(matte[1])
            rgb.append(matte[2])
        else:
            var alpha = Int(a)
            var inv = 255 - alpha
            for c in range(3):
                rgb.append(UInt8((Int(rgba[i + c]) * alpha + Int(matte[c]) * inv + 127) // 255))
    return rgb^


def crop_pixels(bytes: List[UInt8], crop_rect: CropRect, max_side: Int, limits: ImageLimits) raises -> Tuple[Int, Int, List[UInt8]]:
    """Decodes `bytes` at source size, crops `crop_rect`, and returns the cropped RGBA8 pixels.

    Same as the Rust `crop_and_encode_sync` path up to (not including) the encode.
    """
    var out = scaled_dimensions(crop_rect.width, crop_rect.height, max_side)
    if not fits(limits, out[0], out[1], 4):
        raise Error("ImageError(\"image exceeds pixel budget\")")
    var full = raster_rgba_contain(bytes, 4294967295, 4294967295, for_source_decode(limits))
    var cropped = crop_rgba(full[0], full[1], full[2].copy(), crop_rect)
    if out[0] != crop_rect.width or out[1] != crop_rect.height:
        var scaled = downsample_rgba(crop_rect.width, crop_rect.height, cropped.copy(), out[0], out[1])
        return (out[0], out[1], scaled^)
    return (crop_rect.width, crop_rect.height, cropped^)




enum EncodeKind(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `EncodeFormat` variants without payload (quality and matte live on `EncodeFormat`)."""

    case Png
    case Jpeg
    case Webp


@fieldwise_init
struct EncodeFormat(Copyable, ImplicitlyCopyable):
    """Rust `EncodeFormat`. `quality` and `matte` apply to `Jpeg` only (Rust enum payload).

    Deviation: a struct with a kind tag instead of a Rust enum with payload, so every field is named.
    """

    var kind: EncodeKind
    var quality: Int
    var matte: SIMD[DType.uint8, 4]


def encode_format_png() -> EncodeFormat:
    return EncodeFormat(EncodeKind.Png, 0, SIMD[DType.uint8, 4](0, 0, 0, 0))


def encode_format_webp() -> EncodeFormat:
    return EncodeFormat(EncodeKind.Webp, 0, SIMD[DType.uint8, 4](0, 0, 0, 0))


def encode_format_jpeg(quality: Int) -> EncodeFormat:
    """Rust `EncodeFormat::jpeg(quality)`: opaque white matte."""
    return EncodeFormat(EncodeKind.Jpeg, quality, SIMD[DType.uint8, 4](255, 255, 255, 0))


def validate_format_args(format: EncodeFormat) raises:
    if format.kind == EncodeKind.Jpeg and (format.quality < 1 or format.quality > 100):
        raise Error("ImageError(\"JPEG quality must be in 1..=100\")")


def validate_common_inputs(bytes: List[UInt8], max_side: Int, limits: ImageLimits) raises:
    """Rust `validate_common_inputs`: rejects zero `max_side`, empty or oversized input, SVG and KTX2."""
    if max_side == 0:
        raise Error("ImageError(\"max_side must be non-zero\")")
    if not fits(limits, 1, 1, 4):
        raise Error("ImageError(\"image exceeds pixel budget\")")
    if len(bytes) == 0:
        raise Error("ImageError(\"empty image input\")")
    if len(bytes) > limits.max_encoded_bytes:
        raise Error("ImageError(\"encoded image exceeds byte limit\")")
    if is_svg_bytes(bytes):
        raise Error("ImageError(\"SVG images are not raster images; use `svg_rgba_with_options`\")")
    if is_ktx2_bytes(bytes):
        raise Error("ImageError(\"KTX2 block-compressed textures are not supported\")")


def is_svg_bytes(bytes: List[UInt8]) -> Bool:
    """Rust `decode::is_svg`: gzip magic, or first non-space byte after an optional UTF-8 BOM is `<`."""
    if len(bytes) >= 2 and bytes[0] == 0x1F and bytes[1] == 0x8B:
        return True
    var start = 0
    if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
        start = 3
    for i in range(start, len(bytes)):
        var b = bytes[i]
        if b == 0x20 or b == 0x09 or b == 0x0A or b == 0x0C or b == 0x0D:
            continue
        return b == 0x3C
    return False


def is_ktx2_bytes(bytes: List[UInt8]) -> Bool:
    """Rust `ktx2::is_ktx2`: the 12-byte KTX 2.0 identifier."""
    var ident: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    if len(bytes) < 12:
        return False
    for i in range(12):
        if bytes[i] != ident[i]:
            return False
    return True


def encode_rgba(width: Int, height: Int, var rgba: List[UInt8], format: EncodeFormat) raises -> List[UInt8]:
    """Rust `encode_rgba`. PNG is lossless; JPEG and WebP encoders are not ported (step 73)."""
    if format.kind == EncodeKind.Png:
        return encode_png_rgba8(width, height, rgba)
    if format.kind == EncodeKind.Jpeg:
        validate_format_args(format)
        var rgb = flatten_rgba_to_rgb(width, height, rgba, format.matte)
        _ = rgb^
        raise not_ported("JPEG encode (rune_image JPEG encoder is step 73)")
    raise not_ported("WebP lossless encode (rune-webp VP8L encoder is not ported)")


def crop_and_encode(bytes: List[UInt8], crop_rect: Optional[CropRect], max_side: Int, format: EncodeFormat, limits: ImageLimits) raises -> List[UInt8]:
    """Rust `crop_and_encode` (sync body of `crop_and_encode_sync`): decode at source size, orient,
    crop `crop_rect` in upright coordinates, scale the longer side down to `max_side`, and encode."""
    validate_common_inputs(bytes, max_side, limits)
    validate_format_args(format)
    if crop_rect:
        _ = validate_crop_syntax(crop_rect.value())
    if not crop_rect:
        var c = raster_rgba_contain(bytes, max_side, max_side, limits)
        return encode_rgba(c[0], c[1], c[2].copy(), format)
    var rect = crop_rect.value()
    var out = scaled_dimensions(rect.width, rect.height, max_side)
    if not fits(limits, out[0], out[1], 4):
        raise Error("ImageError(\"image exceeds pixel budget\")")
    var has_upright = False
    var up_w = 0
    var up_h = 0
    try:
        var info = probe_raster(bytes, limits)
        if info.has_upright:
            has_upright = True
            up_w = info.upright_w
            up_h = info.upright_h
    except:
        pass
    if has_upright:
        validate_crop_bounds(rect, up_w, up_h)
    var full = raster_rgba_contain(bytes, 4294967295, 4294967295, for_source_decode(limits))
    var cropped = crop_rgba(full[0], full[1], full[2].copy(), rect)
    if out[0] != rect.width or out[1] != rect.height:
        var final_rgba = downsample_rgba(rect.width, rect.height, cropped.copy(), out[0], out[1])
        return encode_rgba(out[0], out[1], final_rgba^, format)
    return encode_rgba(out[0], out[1], cropped^, format)


def crop_and_encode_png(bytes: List[UInt8], crop_rect: Optional[CropRect], max_side: Int, limits: ImageLimits) raises -> List[UInt8]:
    """`crop_and_encode` with `EncodeFormat::Png`."""
    return crop_and_encode(bytes, crop_rect, max_side, encode_format_png(), limits)


def to_png(width: Int, height: Int, var rgba: List[UInt8]) raises -> List[UInt8]:
    """Rust `to_png`: lossless straight-alpha sRGB PNG of `width * height * 4` RGBA8 bytes."""
    validate_rgba_buffer(width, height, len(rgba))
    return encode_png_rgba8(width, height, rgba)
