# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite


def msyh_weight_bit(weight: Float32) -> UInt8:
    """Select the Microsoft YaHei light, regular, or bold weight bit."""
    if not isfinite(weight):
        return UInt8(1)
    if weight <= Float32(345):
        return UInt8(4)
    if weight >= Float32(550):
        return UInt8(2)
    return UInt8(1)
