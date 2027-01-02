# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/coretext_match.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreText-compatible glyph phases and text-gamma correction helpers."""

from std.math import floor, ceil
from rune_motion.oklab import srgb_decode
from rune_text_types.tt_raster import FontSmoothing

comptime PHASES: Float32 = 60.0
comptime WINDOWS_GAMMA: Tuple[Float32, Float32] = (1.12, 0.45)
comptime LINUX_GAMMA: Tuple[Float32, Float32] = (1.02, 0.83)


def quantisation_steps(ppem: Float32) -> Float32:
    """CoreGraphics' fifth, quarter, third, half and whole-pixel phase bands."""
    if ppem > 0.0:
        return min(1.0 + floor(Float32(100.0 / 3.0) / ppem), 5.0)
    return 5.0


def _round_away(value: Float32) -> Float32:
    if value >= 0.0:
        return floor(value + 0.5)
    return ceil(value - 0.5)


def glyph_x(x: Float32, ppem: Float32) -> Tuple[Float32, UInt8]:
    """Device-pixel origin and CoreGraphics phase (sixtieths of a pixel)."""
    var steps = quantisation_steps(ppem)
    var snapped = floor((_round_away(x * 256.0) / 256.0) * steps) / steps
    var whole = floor(snapped)
    var phase = _round_away((snapped - whole) * steps)
    if phase >= steps:
        return (whole + 1.0, 0)
    return (whole, UInt8(phase * (PHASES / steps)))


def apple_platform(platform: String) -> Bool:
    """Whether a browser platform label names macOS, iPhone, iPad, or iPod."""
    var name = platform.lower()
    return (
        name.starts_with("mac")
        or name.starts_with("iphone")
        or name.starts_with("ipad")
        or name.starts_with("ipod")
    )


def windows_platform(platform: String) -> Bool:
    """Whether a browser platform label names Windows."""
    return platform.lower().starts_with("win")


def windows_correction(luma: Float32) -> Float32:
    """Chromium's measured Windows gamma-table correction, linearly interpolated.
    """
    var at: List[Float32] = [
        22.5,
        48.0,
        80.0,
        92.0,
        112.0,
        127.5,
        128.5,
        144.0,
        173.5,
    ]
    var by: List[Float32] = [
        0.0,
        0.143,
        0.148,
        0.177,
        0.107,
        0.0,
        0.0,
        0.078,
        0.0,
    ]
    var prev_x: Float32 = 0.0
    var prev_y: Float32 = 0.0
    for i in range(len(at)):
        if luma <= at[i]:
            return prev_y + (by[i] - prev_y) * (luma - prev_x) / (
                at[i] - prev_x
            )
        prev_x = at[i]
        prev_y = by[i]
    return 0.0


def coverage_exponent(
    mode: FontSmoothing,
    fill: SIMD[DType.float32, 4],
    apple: Bool,
    windows: Bool,
) -> Float32:
    """Gamma exponent for premultiplied text colour and the selected smoothing mode.
    """
    var direct_write = windows and (
        mode == FontSmoothing.DirectWrite or mode == FontSmoothing.ClearType
    )
    var chromium = False
    var look = mode.look()
    if look:
        chromium = not look.value().macos_weight
    if (
        (apple and not chromium)
        or direct_write
        or mode == FontSmoothing.On
        or mode == FontSmoothing.Windfoil
        or fill[3] <= 0.0
    ):
        return 1.0
    var black: Float32 = LINUX_GAMMA[0]
    var white: Float32 = LINUX_GAMMA[1]
    if windows or apple:
        black = WINDOWS_GAMMA[0]
        white = WINDOWS_GAMMA[1]
    var luma = (
        (0.2126 * fill[0] + 0.7152 * fill[1] + 0.0722 * fill[2]) / fill[3]
    ).clamp(0.0, 1.0)
    var line = black + (white - black) * luma
    if windows:
        line += windows_correction(luma * 255.0)
    return line


def unbake_platform_mask(mut data: List[UInt8], apple: Bool, windows: Bool):
    """Remove the platform text gamma baked into browser-canvas white coverage masks.
    """
    if apple:
        return
    for i in range(len(data)):
        var encoded = Float32(data[i]) / 255.0
        var linear: Float32
        if windows:
            linear = srgb_decode(encoded)
        else:
            linear = encoded ** (1.0 / LINUX_GAMMA[1])
        data[i] = UInt8(Int(floor(255.0 * linear + 0.5)).clamp(0, 255))
