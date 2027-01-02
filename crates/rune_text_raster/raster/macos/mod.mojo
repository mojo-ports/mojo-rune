# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS CoreGraphics raster helpers shared by smoothing and HVGL masks."""

from std.math import fma, round
from std.collections import Optional

comptime WHITE_BUCKET: UInt8 = 4


union Cmd(Copyable, ImplicitlyCopyable):
    """One command in a device-pixel outline, with y increasing upward."""

    case Move(Tuple[Float64, Float64])
    case Line(Tuple[Float64, Float64])
    case Quad(Tuple[Float64, Float64], Tuple[Float64, Float64])
    case Cubic(
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    )
    case Close()

    def end(self) -> Optional[Tuple[Float64, Float64]]:
        match self:
            case Cmd.Move(point):
                return Optional[Tuple[Float64, Float64]](point)
            case Cmd.Line(point):
                return Optional[Tuple[Float64, Float64]](point)
            case Cmd.Quad(_, point):
                return Optional[Tuple[Float64, Float64]](point)
            case Cmd.Cubic(_, _, point):
                return Optional[Tuple[Float64, Float64]](point)
            case Cmd.Close():
                return None


def f32p(point: Tuple[Float64, Float64]) -> Tuple[Float64, Float64]:
    return (Float64(Float32(point[0])), Float64(Float32(point[1])))


def lerp(
    a: Tuple[Float64, Float64], b: Tuple[Float64, Float64], t: Float64
) -> Tuple[Float64, Float64]:
    return (
        fma(b[0] - a[0], t, a[0]),
        fma(b[1] - a[1], t, a[1]),
    )


def split(
    p: Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    t: Float64,
) -> Tuple[
    Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
    Tuple[
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
        Tuple[Float64, Float64],
    ],
]:
    var a = lerp(p[0], p[1], t)
    var b = lerp(p[1], p[2], t)
    var c = lerp(p[2], p[3], t)
    var d = lerp(a, b, t)
    var e = lerp(b, c, t)
    var f = lerp(d, e, t)
    return ((p[0], a, d, f), (f, e, c, p[3]))


def hvgl_raster_colors(smooth: Bool, lum: UInt8) -> Tuple[Float64, UInt8]:
    """Return the grayscale ink and background used for one luminance bucket."""
    if not smooth:
        return (1.0, 0)
    var bucket = min(Int(lum), 4)
    var gray = 0.0
    if bucket == 1:
        gray = 0.5
    elif bucket == 2:
        gray = 0.75
    elif bucket == 3:
        gray = 0.875
    elif bucket >= 4:
        gray = 1.0
    var bg = UInt8(255) if bucket <= 1 else UInt8(0)
    return (gray, bg)


def recover_hvgl_coverage(mut data: List[UInt8], gray: Float64, bg: UInt8):
    """Recover alpha coverage from CoreGraphics' DeviceGray composite in place.
    """
    var fg = Int(round(gray * 255.0))
    fg = min(max(fg, 0), 255)
    var span = abs(Int(bg) - fg)
    if span == 0:
        for i in range(len(data)):
            data[i] = 0
        return
    if bg == 0 and span == 255:
        return
    if bg == 255 and span == 255:
        for i in range(len(data)):
            data[i] = UInt8(255 - Int(data[i]))
        return
    var half = span // 2
    for i in range(len(data)):
        var distance = abs(Int(bg) - Int(data[i]))
        data[i] = UInt8(min(((distance * 255 + half) // span), 255))
