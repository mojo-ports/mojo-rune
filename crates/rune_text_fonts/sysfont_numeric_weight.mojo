# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite
from rune_text_fonts.collection import round_away


def clamp_installed_weight(weight: Float32) -> UInt16:
    if not isfinite(weight):
        return UInt16(400)
    # Avoid an integer conversion on extreme finite inputs; the Rust result is already clamped.
    if weight <= Float32(99.5):
        return UInt16(100)
    if weight >= Float32(899.5):
        return UInt16(900)
    return UInt16(round_away(weight))
