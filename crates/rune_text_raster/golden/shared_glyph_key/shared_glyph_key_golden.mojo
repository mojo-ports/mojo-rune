# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints GlyphKey fields, meta words and Fx hash values for 1500 xorshift64 cases, for diff against
rust/main.rs. Each case prints four lines: `new`, `raw`, `fc` (for_color) and `wf`/`wg` (with_font, with_glyph).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/shared_glyph_key/shared_glyph_key_golden.mojo"""
from rune_text_raster.shared.glyph_key import GlyphKey


def draw(mut st: UInt64) -> UInt64:
    st = st ^ (st << 13)
    st = st ^ (st >> 7)
    st = st ^ (st << 17)
    return st


def main():
    var st: UInt64 = 88172645463325252
    for i in range(1500):
        var font = draw(st)
        var coords = draw(st)
        var index = UInt32(draw(st) & 0xFFFF)
        var glyph = UInt32(draw(st) & 0xFFFFFF)
        var size = UInt32(draw(st) & 0xFFFFFFFF)
        var dilation = UInt32(draw(st) & 0xFFFFFFFF)
        var subpx = UInt8(draw(st) & 63)
        var subpy = UInt8(draw(st) & 3)
        var apple = UInt8(draw(st) & 0xFF)
        var skew = UInt8(draw(st) & 63)
        var bold = (draw(st) & 1) == 1
        var color = (draw(st) & 1) == 1
        var font2 = draw(st)
        var glyph2 = UInt32(draw(st) & 0xFFFFFF)

        var key = GlyphKey.new(font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold)
        print(
            "new", i, key.font, key.coords, key.size, key.dilation, key.glyph(), key.index(),
            key.subpx(), key.subpy(), key.apple(), key.skew(), Int(key.bold()), Int(key.color()),
            key.meta, key.fx_hash(),
        )

        var raw = GlyphKey.from_raw(font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold, color)
        print("raw", i, raw.meta, raw.fx_hash(), Int(raw.bold()), Int(raw.color()), raw.glyph())

        var fc = raw.for_color()
        print("fc", i, fc.meta, fc.fx_hash(), fc.dilation, Int(fc.color()))

        var wf = raw.with_font(font2, not color)
        print("wf", i, wf.font, wf.meta, wf.fx_hash(), Int(wf.color()))

        var wg = raw.with_glyph(glyph2)
        print("wg", i, wg.meta, wg.fx_hash(), wg.glyph())
