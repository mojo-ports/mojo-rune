# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain R8 Windfoil masks with quarter-pixel Skia placement."""
from std.math import floor, ceil
from rune_text_raster.outline.mod import Outline, V2
from rune_text_raster.windfoil.build import Built
from rune_text_raster.windfoil.fill import fill_mask


@fieldwise_init
struct Mask(Copyable):
    var left: Int
    var top: Int
    var width: Int
    var height: Int
    var pixels: List[UInt8]


def windfoil_mask(g: Built, ppem: Float32, subpx: Int, subpy: Int = 0,
                  radius: Float32 = 0, whole: Bool = False) -> Mask:
    """subpx is in sixtieths, subpy in quarters. Top is relative to the baseline, y down."""
    var phase = Float32(0) if whole else Float32(subpx) / 60
    var scale = ppem / g.upem
    var o = Outline(V2(phase, 0), scale, 1, 0, 0, radius, 0)
    var r = o.rect(g.bbox)
    var left = floor(r[0])
    var top = floor(r[1])
    var width = Int(ceil(r[0] + r[2]) - left)
    var height = Int(ceil(r[1] + r[3]) + 1 - top)
    var pen = V2(phase - left, Float32(subpy) / 4 - top)
    var pixels = fill_mask(g, scale, radius, pen, width, height)
    return Mask(Int(left) + Int(whole and subpx >= 30), Int(top), width, height, pixels^)
