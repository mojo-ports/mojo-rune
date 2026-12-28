# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite


def segoe_style_bit(weight: Float32, italic: Bool) -> UInt16:
    """Select the Segoe UI fallback face bit for a weight and italic flag."""
    var w = weight if isfinite(weight) else Float32(400)
    if not italic:
        if w <= Float32(325):
            return UInt16(1 << 3)
        if w <= Float32(375):
            return UInt16(1 << 4)
        if w < Float32(500):
            return UInt16(1 << 0)
        if w < Float32(650):
            return UInt16(1 << 2)
        return UInt16(1 << 1)
    if w <= Float32(325):
        return UInt16(1 << 8)
    if w <= Float32(375):
        return UInt16(1 << 9)
    if w < Float32(500):
        return UInt16(1 << 5)
    if w < Float32(650):
        return UInt16(1 << 7)
    return UInt16(1 << 6)
