# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/subpixel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints deterministic subpixel, cache-state, and synthetic-bold parity cases."""

from rune_text_raster.raster.subpixel import (
    SubpixelState,
    from_dwrite_pixel_geometry,
    from_fontconfig_rgba,
    from_windows_smoothing,
    parse_rgba_name,
    parse_xft_rgba,
    parse_xsettings_rgba,
    swap_lcd_bgr,
)
from rune_text_raster.raster.synthetic_bold import stroke
from rune_text_types.tt_raster import SubpixelOrder


def tag(order: Optional[SubpixelOrder]) -> Int:
    if order:
        return Int(order.value().to_tag())
    return 0


def main() raises:
    for value in range(8):
        print("F", value, tag(from_fontconfig_rgba(Int32(value))))
    for value in range(4):
        print("D", value, from_dwrite_pixel_geometry(Int32(value)).to_tag())
    var enabled: List[Bool] = [False, True, True, True, True]
    var smoothing: List[UInt32] = [2, 1, 2, 2, 2]
    var orientation: List[UInt32] = [0, 0, 0, 1, 9]
    for i in range(len(enabled)):
        print(
            "W",
            Int(enabled[i]),
            smoothing[i],
            orientation[i],
            from_windows_smoothing(
                enabled[i], smoothing[i], orientation[i]
            ).to_tag(),
        )
    var names: List[String] = ["rgb", " BGR \n", "vrgb", "vbgr", "none", "bad"]
    for name in names:
        print("N", name, tag(parse_rgba_name(name)))
    print(
        "X",
        tag(
            parse_xft_rgba(
                "Xft.rgba: rgb\n  Xft.rgba: invalid\nXft.rgba: BGR\n"
            )
        ),
    )
    var little: List[UInt8] = [
        0x6C,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        0,
        8,
        0,
        88,
        102,
        116,
        47,
        82,
        71,
        66,
        65,
        0,
        0,
        0,
        0,
        3,
        0,
        0,
        0,
        98,
        103,
        114,
        0,
    ]
    var big: List[UInt8] = [
        0x42,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        1,
        0,
        0,
        8,
        88,
        102,
        116,
        47,
        82,
        71,
        66,
        65,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        3,
        114,
        103,
        98,
        0,
    ]
    print("L", tag(parse_xsettings_rgba(little)))
    print("B", tag(parse_xsettings_rgba(big)))
    var channels: List[UInt8] = [1, 2, 3, 4, 5]
    swap_lcd_bgr(channels)
    var swap_line = String("S")
    for byte in channels:
        swap_line += " " + String(Int(byte))
    print(swap_line)
    for ppem in [0, 9, 18, 36, 48]:
        print("T", ppem, Int(stroke(Float32(ppem)) * 1000000.0 + 0.5))
    var explicit = SubpixelState.Explicit(SubpixelOrder.Bgr)
    var detected = SubpixelState.Detected(SubpixelOrder.Bgr)
    var automatic = SubpixelState.Auto()
    print("C", explicit.current(False).to_tag())
    print("C", detected.current(False).to_tag())
    print("C", detected.resolve(True).to_tag())
    print("C", automatic.resolve(True).to_tag())
