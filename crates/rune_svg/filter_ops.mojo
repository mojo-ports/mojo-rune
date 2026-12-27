# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/filter/ops.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Basic SVG filter operations on tightly packed premultiplied RGBA8 buffers."""

from std.math import floor, isfinite

comptime Rgba8 = SIMD[DType.uint8, 4]


def _checked_rgba_len(width: UInt32, height: UInt32) raises -> Int:
    if width == 0 or height == 0:
        raise Error("SVG filter buffer is empty")
    if Int(width) > (0x7FFF_FFFF_FFFF_FFFF // 4) // Int(height):
        raise Error("SVG filter buffer size overflow")
    return Int(width) * Int(height) * 4


def _validate(width: UInt32, height: UInt32, length: Int) raises:
    if _checked_rgba_len(width, height) != length:
        raise Error("SVG filter buffer size mismatch")


def source_alpha[o: ImmOrigin](
    width: UInt32, height: UInt32, pixels: Span[UInt8, o]
) raises -> List[UInt8]:
    _validate(width, height, len(pixels))
    var result = List[UInt8](length=len(pixels), fill=0)
    for i in range(3, len(pixels), 4):
        result[i] = pixels[i]
    return result^


def fe_flood(width: UInt32, height: UInt32, color: Rgba8) raises -> List[UInt8]:
    var length = _checked_rgba_len(width, height)
    var result = List[UInt8](capacity=length)
    var alpha = Int(color[3])
    var red = UInt8((Int(color[0]) * alpha + 127) // 255)
    var green = UInt8((Int(color[1]) * alpha + 127) // 255)
    var blue = UInt8((Int(color[2]) * alpha + 127) // 255)
    for _ in range(length // 4):
        result.append(red)
        result.append(green)
        result.append(blue)
        result.append(color[3])
    return result^


def _round_offset(value: Float32) -> Int:
    # Rust rounds halfway cases away from zero and saturates the cast to i32.
    var magnitude = floor(abs(Float64(value)) + 0.5)
    var rounded = -magnitude if value < 0 else magnitude
    return Int(max(-2147483648.0, min(2147483647.0, rounded)))


def fe_offset[o: ImmOrigin](
    width: UInt32, height: UInt32, pixels: Span[UInt8, o], dx: Float32, dy: Float32
) raises -> List[UInt8]:
    _validate(width, height, len(pixels))
    var result = List[UInt8](capacity=len(pixels))
    for i in range(len(pixels)):
        result.append(pixels[i])
    _offset(Int(width), Int(height), result, dx, dy)
    return result^


def fe_offset_in_place(
    width: UInt32, height: UInt32, mut pixels: List[UInt8], dx: Float32, dy: Float32
) raises:
    _validate(width, height, len(pixels))
    _offset(Int(width), Int(height), pixels, dx, dy)


def _offset(width: Int, height: Int, mut pixels: List[UInt8], dx: Float32, dy: Float32):
    if not isfinite(dx) or not isfinite(dy):
        return
    var ox = _round_offset(dx)
    var oy = _round_offset(dy)

    # Visit destinations in the opposite order of the shift so overlapping
    # writes cannot clobber any source pixel that is still needed.
    var reverse = oy > 0 or (oy == 0 and ox > 0)
    var pixel_count = len(pixels) // 4
    for i in range(pixel_count):
        var pixel = pixel_count - 1 - i if reverse else i
        var x = pixel % width - ox
        var y = pixel // width - oy
        var target = pixel * 4
        if 0 <= x and x < width and 0 <= y and y < height:
            var source = (y * width + x) * 4
            if pixels[source + 3] != 0:
                for channel in range(4):
                    pixels[target + channel] = pixels[source + channel]
                continue
        for channel in range(4):
            pixels[target + channel] = 0
