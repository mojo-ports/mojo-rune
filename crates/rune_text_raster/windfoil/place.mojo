# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Whole-pixel origin and x/y phase keys for atlas placement."""
from std.math import floor, ceil
from rune_text_raster.outline.mod import V2


def _round(x: Float32) -> Float32:
    var trunc = floor(x) if x >= 0 else ceil(x)
    if abs(x - trunc) < 0.5:
        return trunc
    return trunc + 1 if x >= 0 else trunc - 1


def quantisation_steps(ppem: Float32) -> Float32:
    if ppem <= 0:
        return 5
    return min(Float32(5), 1 + floor(Float32(100) / 3 / ppem))


@fieldwise_init
struct Placed(Copyable, ImplicitlyCopyable):
    var x: Float32
    var y: Float32
    var subpx: Int
    var subpy: Int


def place(x: Float32, y: Float32, ppem: Float32, glide: V2 = V2(0), skia: Bool = True) -> Placed:
    var snapped = _round(x * 256) / 256
    var gx: Float32
    if skia:
        var q = floor((snapped + 0.125) * 4)
        var fx = floor(q / 4)
        gx = fx * 60 + (q - fx * 4) * 15
    else:
        var steps = quantisation_steps(ppem)
        var q = floor(snapped * steps) / steps
        var fx = floor(q)
        var phase = _round((q - fx) * steps)
        gx = (fx + 1) * 60 if phase >= steps else fx * 60 + phase * (60 / steps)
    gx += _round(glide[0] * 4) * 15
    var gy = (_round(y) * 4 + _round(glide[1] * 4)) + 0.0
    var fx = floor(gx / 60)
    var fy = floor(gy / 4)
    return Placed(fx, fy, min(59, Int(gx - fx * 60)), min(3, Int(gy - fy * 4)))
