# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/convert.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Straight-alpha sRGB RGBA8 to premultiplied, channel-swapped, or white-composited layouts.

Deviation: `&[u8]` / `&mut [u8]` become `List[UInt8]` (the caller passes the buffer it owns).
`premultiply` writes into `out` for the shorter of `out` and `rgba` (in whole pixels).
"""


def premultiply(rgba: List[UInt8], mut out: List[UInt8]):
    """Scales each straight-alpha sRGB pixel's channels by its alpha, rounded, into `out`."""
    var npx = min(len(rgba), len(out)) // 4
    for p in range(npx):
        var i = p * 4
        var a = Int(rgba[i + 3])
        out[i] = UInt8((Int(rgba[i]) * a + 127) // 255)
        out[i + 1] = UInt8((Int(rgba[i + 1]) * a + 127) // 255)
        out[i + 2] = UInt8((Int(rgba[i + 2]) * a + 127) // 255)
        out[i + 3] = rgba[i + 3]


def over_white(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> SIMD[DType.uint8, 4]:
    """`px` composited over opaque white paper, as straight `[r, g, b]`.

    Lanes 0..2 hold the result; lane 3 is unused (Rust returns `[u8; 3]`).
    """
    if a == 255:
        return SIMD[DType.uint8, 4](r, g, b, 0)
    if a == 0:
        return SIMD[DType.uint8, 4](255, 255, 255, 0)
    var alpha = Int(a)
    var inv = 255 - alpha
    return SIMD[DType.uint8, 4](
        UInt8((Int(r) * alpha + 255 * inv + 127) // 255),
        UInt8((Int(g) * alpha + 255 * inv + 127) // 255),
        UInt8((Int(b) * alpha + 255 * inv + 127) // 255),
        0,
    )


def to_bgra_premul(rgba: List[UInt8]) -> List[UInt8]:
    """Straight RGBA8 to premultiplied BGRA8 (X11 32-bit TrueColor, LSB first)."""
    var out = List[UInt8](capacity=len(rgba))
    var npx = len(rgba) // 4
    for p in range(npx):
        var i = p * 4
        var a = Int(rgba[i + 3])
        var r = UInt8((Int(rgba[i]) * a + 127) // 255)
        var g = UInt8((Int(rgba[i + 1]) * a + 127) // 255)
        var b = UInt8((Int(rgba[i + 2]) * a + 127) // 255)
        out.append(b)
        out.append(g)
        out.append(r)
        out.append(rgba[i + 3])
    return out^


def to_argb8888_premul(rgba: List[UInt8]) -> List[UInt8]:
    """Straight RGBA8 to native-endian premultiplied Wayland `ARGB8888` words (little-endian bytes)."""
    var out = List[UInt8](capacity=len(rgba))
    var npx = len(rgba) // 4
    for p in range(npx):
        var i = p * 4
        var a = Int(rgba[i + 3])
        var r = ((Int(rgba[i]) * a + 127) // 255) & 0xFF
        var g = ((Int(rgba[i + 1]) * a + 127) // 255) & 0xFF
        var b = ((Int(rgba[i + 2]) * a + 127) // 255) & 0xFF
        var word = (a << 24) | (r << 16) | (g << 8) | b
        out.append(UInt8(word & 0xFF))
        out.append(UInt8((word >> 8) & 0xFF))
        out.append(UInt8((word >> 16) & 0xFF))
        out.append(UInt8((word >> 24) & 0xFF))
    return out^


def to_bgrx_on_white(rgba: List[UInt8]) -> List[UInt8]:
    """Straight RGBA8 composited onto opaque white paper, as 32-bit BGRX (`[B, G, R, 0xff]`)."""
    var out = List[UInt8](capacity=len(rgba))
    var npx = len(rgba) // 4
    for p in range(npx):
        var i = p * 4
        var c = over_white(rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3])
        out.append(c[2])
        out.append(c[1])
        out.append(c[0])
        out.append(UInt8(0xFF))
    return out^
