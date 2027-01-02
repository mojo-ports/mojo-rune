# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/bitmap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Embedded colour and alpha bitmaps (sbix, CBDT and EBDT)."""

from std.math import abs, isfinite, floor
from rune_font.bitmap_strike_select import (
    BITMAP_FMT_CBDT,
    BITMAP_FMT_EBDT,
    BITMAP_FMT_SBIX,
    DATA_BGRA,
    DATA_MASK,
    DATA_PNG,
    ORIGIN_BOTTOM_LEFT,
    SelectedBitmap,
    select_bitmap_glyph,
)
from rune_font.sfnt import FontRef
from rune_image.decode.png import decode_png_still
from rune_image.limits import limits_default
from rune_image.mips.area.mod import downsample_rgba
from rune_image.pixels.mod import Pixels, pixels_from_rgba
from rune_svg.geom import Placement

comptime MAX_DIM: Int = 1024


def rasterize_color(
    font: FontRef, glyph: Int, size: Float32
) -> Optional[Tuple[Pixels, Placement]]:
    var result = rasterize_color_rgba(font, glyph, size)
    if not result:
        return None
    var frame = result.take()
    var pixels = pixels_from_rgba(
        Int(frame[1].width), Int(frame[1].height), frame[0].copy()
    )
    return Optional[Tuple[Pixels, Placement]]((pixels^, frame[1]))


def rasterize_color_rgba(
    font: FontRef, glyph: Int, size: Float32
) -> Optional[Tuple[List[UInt8], Placement]]:
    if not isfinite(size) or size <= 0.0 or glyph < 0 or glyph > 65535:
        return None
    var gid = UInt16(glyph)
    var selected = select_bitmap_glyph(font, BITMAP_FMT_SBIX, True, size, gid)
    if not selected:
        selected = select_bitmap_glyph(font, BITMAP_FMT_CBDT, True, size, gid)
    if not selected:
        return None
    var bitmap = selected.value().copy()
    if bitmap.ppem_x <= 0.0 or bitmap.ppem_y <= 0.0:
        return None

    var src_w = Int(bitmap.width)
    var src_h = Int(bitmap.height)
    var rgba: List[UInt8]
    if bitmap.kind == DATA_PNG:
        var decoded = decode_png(bitmap.data)
        if not decoded:
            return None
        var image = decoded.take()
        src_w = image[0]
        src_h = image[1]
        rgba = image[2].copy()
    elif bitmap.kind == DATA_BGRA:
        var decoded = decode_bgra(bitmap.data, src_w, src_h)
        if not decoded:
            return None
        var image = decoded.take()
        src_w = image[0]
        src_h = image[1]
        rgba = image[2].copy()
    else:
        return None

    var scale_x = size / bitmap.ppem_x
    var scale_y = size / bitmap.ppem_y
    var origin = placement_origin(font, bitmap, src_h, scale_x, scale_y)
    var dims = scaled_dims(src_w, src_h, scale_x, scale_y)
    if not dims:
        return None
    var dst_w = dims.value()[0]
    var dst_h = dims.value()[1]
    if dst_w != src_w or dst_h != src_h:
        if dst_w <= src_w and dst_h <= src_h:
            try:
                rgba = downsample_rgba(src_w, src_h, rgba, dst_w, dst_h)
            except:
                return None
        else:
            rgba = bilinear_rgba(src_w, src_h, rgba, dst_w, dst_h)
    return Optional[Tuple[List[UInt8], Placement]](
        (rgba^, Placement(origin[0], origin[1], UInt32(dst_w), UInt32(dst_h)))
    )


def rasterize_alpha(
    font: FontRef, glyph: Int, size: Float32
) -> Optional[Tuple[List[UInt8], Placement]]:
    if not isfinite(size) or size <= 0.0 or glyph < 0 or glyph > 65535:
        return None
    var gid = UInt16(glyph)
    var selected = select_bitmap_glyph(font, BITMAP_FMT_EBDT, True, size, gid)
    if not selected:
        selected = select_bitmap_glyph(font, BITMAP_FMT_CBDT, True, size, gid)
    if not selected:
        return None
    var bitmap = selected.value().copy()
    if (
        bitmap.ppem_x <= 0.0
        or bitmap.ppem_y <= 0.0
        or bitmap.width == 0
        or bitmap.height == 0
    ):
        return None
    if bitmap.kind != DATA_MASK:
        return None
    var src_w = Int(bitmap.width)
    var src_h = Int(bitmap.height)
    var alpha = decode_mask(
        bitmap.data, Int(bitmap.mask_bpp), bitmap.mask_is_packed, src_w, src_h
    )
    if not alpha:
        return None
    var scale_x = size / bitmap.ppem_x
    var scale_y = size / bitmap.ppem_y
    var origin = placement_origin(font, bitmap, src_h, scale_x, scale_y)
    var dims = scaled_dims(src_w, src_h, scale_x, scale_y)
    if not dims:
        return None
    var dst_w = dims.value()[0]
    var dst_h = dims.value()[1]
    var bytes = alpha.take()
    if dst_w != src_w or dst_h != src_h:
        bytes = bilinear_alpha(src_w, src_h, bytes, dst_w, dst_h)
    return Optional[Tuple[List[UInt8], Placement]](
        (bytes^, Placement(origin[0], origin[1], UInt32(dst_w), UInt32(dst_h)))
    )


def decode_png(bytes: List[UInt8]) -> Optional[Tuple[Int, Int, List[UInt8]]]:
    try:
        var decoded = decode_png_still(bytes.copy(), limits_default())
        return Optional[Tuple[Int, Int, List[UInt8]]](
            (decoded.width, decoded.height, decoded.rgba.copy())
        )
    except:
        return None


def decode_bgra(
    bytes: List[UInt8], w: Int, h: Int
) -> Optional[Tuple[Int, Int, List[UInt8]]]:
    if w <= 0 or h <= 0 or w > 0x7FFFFFFF // h:
        return None
    var pixels = w * h
    if pixels > 0x7FFFFFFF // 4 or len(bytes) < pixels * 4:
        return None
    var out = List[UInt8](length=pixels * 4, fill=0)
    for i in range(pixels):
        var at = i * 4
        out[at] = bytes[at + 2]
        out[at + 1] = bytes[at + 1]
        out[at + 2] = bytes[at]
        out[at + 3] = bytes[at + 3]
    return Optional[Tuple[Int, Int, List[UInt8]]]((w, h, out^))


def decode_mask(
    data: List[UInt8], bpp: Int, packed: Bool, w: Int, h: Int
) -> Optional[List[UInt8]]:
    if w < 0 or h < 0 or (h > 0 and w > 0x7FFFFFFF // h):
        return None
    var n = w * h
    var out = List[UInt8](length=n, fill=0)
    if packed:
        if bpp == 1:
            if len(data) < (n + 7) // 8:
                return None
            for i in range(n):
                out[i] = UInt8(((Int(data[i // 8]) >> (7 - (i & 7))) & 1) * 255)
        elif bpp == 2:
            if len(data) < (n + 3) // 4:
                return None
            for i in range(n):
                out[i] = UInt8(
                    ((Int(data[i // 4]) >> (6 - ((i & 3) * 2))) & 3) * 85
                )
        elif bpp == 4:
            if len(data) < (n + 1) // 2:
                return None
            for i in range(n):
                out[i] = UInt8(
                    ((Int(data[i // 2]) >> (4 - ((i & 1) * 4))) & 15) * 17
                )
        elif bpp == 8:
            if len(data) < n:
                return None
            for i in range(n):
                out[i] = data[i]
        else:
            return None
    else:
        if bpp <= 0 or bpp > 8 or w > 0x7FFFFFF7 // bpp:
            return None
        var row_bits = w * bpp
        if row_bits > 0x7FFFFFF7:
            return None
        var row_bytes = (row_bits + 7) // 8
        if h > 0 and row_bytes > 0x7FFFFFFF // h:
            return None
        if len(data) < row_bytes * h:
            return None
        if bpp == 8:
            for y in range(h):
                for x in range(w):
                    out[y * w + x] = data[y * row_bytes + x]
        elif bpp == 1 or bpp == 2 or bpp == 4:
            var per_byte = 8 // bpp
            var max_val = (1 << bpp) - 1
            for y in range(h):
                for x in range(w):
                    var shift = 8 - bpp - ((x % per_byte) * bpp)
                    var value = (
                        Int(data[y * row_bytes + x // per_byte]) >> shift
                    ) & max_val
                    out[y * w + x] = UInt8(value * (255 // max_val))
        else:
            return None
    return Optional[List[UInt8]](out^)


def placement_origin(
    font: FontRef,
    bitmap: SelectedBitmap,
    src_h: Int,
    scale_x: Float32,
    scale_y: Float32,
) -> Tuple[Int32, Int32]:
    if bitmap.placement_origin != ORIGIN_BOTTOM_LEFT:
        return (
            Int32(bitmap.inner_bearing_x * scale_x),
            Int32(bitmap.inner_bearing_y * scale_y),
        )
    var upem = 0
    try:
        upem = Int(font.head().units_per_em)
    except:
        pass
    var outer_x: Float32 = 0.0
    var outer_y: Float32 = 0.0
    if upem > 0:
        outer_x = bitmap.bearing_x * bitmap.ppem_x / Float32(upem)
        outer_y = bitmap.bearing_y * bitmap.ppem_y / Float32(upem)
    var bottom = outer_y + bitmap.inner_bearing_y
    if bottom == 0.0 and upem > 0 and is_apple_color_emoji(font):
        bottom = -floor(abs(100.0 * bitmap.ppem_y / Float32(upem)) + 0.5)
    var left = outer_x + bitmap.inner_bearing_x
    var top = bottom + Float32(src_h)
    return (_saturating_i32(left * scale_x), _saturating_i32(top * scale_y))


def _saturating_i32(value: Float32) -> Int32:
    if not isfinite(value):
        return 0
    if value >= 2147483647.0:
        return 2147483647
    if value <= -2147483648.0:
        return -2147483648
    return Int32(value)


def is_apple_color_emoji(font: FontRef) -> Bool:
    try:
        var name = font.name()
        var family = name.family_name()
        return Bool(family and family.value() == "Apple Color Emoji")
    except:
        return False


def scaled_dims(
    src_w: Int, src_h: Int, scale_x: Float32, scale_y: Float32
) -> Optional[Tuple[Int, Int]]:
    if (
        src_w <= 0
        or src_h <= 0
        or not isfinite(scale_x)
        or not isfinite(scale_y)
        or scale_x <= 0.0
        or scale_y <= 0.0
    ):
        return None
    var fw = Float32(src_w) * scale_x
    var fh = Float32(src_h) * scale_y
    if (
        not isfinite(fw)
        or not isfinite(fh)
        or fw > Float32(MAX_DIM + 1)
        or fh > Float32(MAX_DIM + 1)
    ):
        return None
    var w = src_w if abs(scale_x - 1.0) < 1e-6 else Int(fw)
    var h = src_h if abs(scale_y - 1.0) < 1e-6 else Int(fh)
    if w <= 0 or h <= 0 or w > MAX_DIM or h > MAX_DIM:
        return None
    return Optional[Tuple[Int, Int]]((w, h))


def bilinear_rgba(
    sw: Int, sh: Int, src: List[UInt8], dw: Int, dh: Int
) -> List[UInt8]:
    var out = List[UInt8](length=dw * dh * 4, fill=0)
    for y in range(dh):
        var fy = (Float32(y) + 0.5) * Float32(sh) / Float32(dh) - 0.5
        fy = max(Float32(0.0), min(fy, Float32(sh - 1)))
        var y0 = Int(floor(fy))
        var y1 = min(y0 + 1, sh - 1)
        var wy = fy - Float32(y0)
        for x in range(dw):
            var fx = (Float32(x) + 0.5) * Float32(sw) / Float32(dw) - 0.5
            fx = max(Float32(0.0), min(fx, Float32(sw - 1)))
            var x0 = Int(floor(fx))
            var x1 = min(x0 + 1, sw - 1)
            var wx = fx - Float32(x0)
            var p00 = (y0 * sw + x0) * 4
            var p10 = (y0 * sw + x1) * 4
            var p01 = (y1 * sw + x0) * 4
            var p11 = (y1 * sw + x1) * 4
            var dst = (y * dw + x) * 4
            for c in range(4):
                var top = (
                    Float32(src[p00 + c]) * (1.0 - wx)
                    + Float32(src[p10 + c]) * wx
                )
                var bot = (
                    Float32(src[p01 + c]) * (1.0 - wx)
                    + Float32(src[p11 + c]) * wx
                )
                out[dst + c] = UInt8(
                    Int(
                        (
                            max(
                                Float32(0.0),
                                min(
                                    top * (1.0 - wy) + bot * wy, Float32(255.0)
                                ),
                            )
                            + 0.5
                        )
                    )
                )
    return out^


def bilinear_alpha(
    sw: Int, sh: Int, src: List[UInt8], dw: Int, dh: Int
) -> List[UInt8]:
    var out = List[UInt8](length=dw * dh, fill=0)
    for y in range(dh):
        var fy = (Float32(y) + 0.5) * Float32(sh) / Float32(dh) - 0.5
        fy = max(Float32(0.0), min(fy, Float32(sh - 1)))
        var y0 = Int(floor(fy))
        var y1 = min(y0 + 1, sh - 1)
        var wy = fy - Float32(y0)
        for x in range(dw):
            var fx = (Float32(x) + 0.5) * Float32(sw) / Float32(dw) - 0.5
            fx = max(Float32(0.0), min(fx, Float32(sw - 1)))
            var x0 = Int(floor(fx))
            var x1 = min(x0 + 1, sw - 1)
            var wx = fx - Float32(x0)
            var top = (
                Float32(src[y0 * sw + x0]) * (1.0 - wx)
                + Float32(src[y0 * sw + x1]) * wx
            )
            var bot = (
                Float32(src[y1 * sw + x0]) * (1.0 - wx)
                + Float32(src[y1 * sw + x1]) * wx
            )
            out[y * dw + x] = UInt8(
                Int(
                    max(
                        Float32(0.0),
                        min(top * (1.0 - wy) + bot * wy, Float32(255.0)),
                    )
                    + 0.5
                )
            )
    return out^
