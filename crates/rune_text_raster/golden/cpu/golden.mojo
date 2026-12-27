# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Write one ASCII header and raw R8 bytes per mask. Arguments are font and output paths."""
from rune_text_raster.windfoil.build import extract
from rune_text_raster.windfoil.mask import windfoil_mask
from rune_font.glyf import GlyphScratch
from rune_font.sfnt import FontRef
from std.sys import argv


def main() raises:
    with open(String(argv()[1]), "r") as f:
        var font = FontRef(f.read_bytes(), 0)
        var scratch = GlyphScratch()
        with open(String(argv()[2]), "w") as out_file:
            for gid in range(Int(font.maxp().num_glyphs)):
                var g = extract(font, UInt16(gid), scratch)
                if not g:
                    continue
                for size in range(9, 49):
                    for phase in range(4):
                        var m = windfoil_mask(g.value(), Float32(size), phase * 15)
                        out_file.write(String(gid, " ", size, " ", phase, " ", m.left,
                                              " ", m.top, " ", m.width, " ", m.height, "\n"))
                        out_file.write_bytes(m.pixels)
