# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print 2,048 deterministic atlas placements and sampled apron/mask bytes for the Rust diff."""
from rune_text_raster.atlas.mod import Atlas


def _sample(atlas: Atlas, page: Int, x: Int, y: Int) -> UInt8:
    var index = y * 2048 + x
    if page == 0:
        return atlas.data[index]
    return atlas.pages[page - 1].data[index]


def main() raises:
    var atlas = Atlas.new()
    for i in range(2048):
        var w = UInt32((i * 37 % 61) + 1)
        var h = UInt32((i * 53 % 67) + 1)
        var pixels = List[UInt8]()
        for j in range(Int(w * h)):
            pixels.append(UInt8((i * 17 + j * 29) % 251))
        var left = (i * 31 % 70001) - 35000
        var top = (i * 17 % 70001) - 35000
        var placed = atlas.put(w, h, pixels, left, top)
        if placed:
            var g = placed.value()
            var page = Int(g.page)
            var x = Int(g.x)
            var y = Int(g.y)
            var gx = Int(g.w)
            var gy = Int(g.h)
            print(
                "P",
                i,
                page,
                x,
                y,
                gx,
                gy,
                g.left,
                g.top,
                _sample(atlas, page, x - 1, y - 1),
                _sample(atlas, page, x, y),
                _sample(atlas, page, x + gx // 2, y + gy // 2),
                _sample(atlas, page, x + gx - 1, y + gy - 1),
                _sample(atlas, page, x + gx, y + gy),
                atlas.page_count(),
                atlas.resets(),
                atlas.global_clock(),
                atlas.rasterized(),
                atlas.missed(),
            )
        else:
            print(
                "N",
                i,
                atlas.page_count(),
                atlas.resets(),
                atlas.global_clock(),
                atlas.rasterized(),
                atlas.missed(),
            )
