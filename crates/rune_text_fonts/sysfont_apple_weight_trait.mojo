# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite

def apple_weight_trait_to_css(trait_weight: Float64) -> UInt16:
    if not isfinite(trait_weight):
        return UInt16(400)
    var stops: List[Float64] = [
        -0.80, -0.60, -0.40, 0.00, 0.23, 0.30, 0.40, 0.56, 0.62,
    ]
    var weights: List[UInt16] = [
        100, 200, 300, 400, 500, 600, 700, 800, 900,
    ]
    var best = 0
    var best_distance = abs(trait_weight - stops[0])
    for i in range(1, len(stops)):
        var distance = abs(trait_weight - stops[i])
        if distance < best_distance:
            best = i
            best_distance = distance
    return weights[best]
