# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite


def css_weights_in_range(minimum: Float32, maximum: Float32) -> List[UInt16]:
    """Return CSS hundred-step weights in the inclusive finite interval."""
    var weights = List[UInt16]()
    if not isfinite(minimum) or not isfinite(maximum) or maximum <= minimum:
        return weights^
    for weight in range(100, 901, 100):
        if minimum <= Float32(weight) <= maximum:
            weights.append(UInt16(weight))
    return weights^
