# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/mips_convert/rust_driver (upstream mips/convert.rs, step 72.8).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/mips_convert/golden_mips_convert.mojo
Inputs come from the same LCG as the Rust driver. Output bytes are printed as lowercase hex.
Diff the two outputs; the golden diff must be empty.
"""

from rune_image.lib import ColorGamut
from rune_image.mips.convert import (
    straight_rgba_for_gamut,
    convert_straight_p3_to_srgb,
    convert_straight_bt2020_to_srgb,
    downsample_premul_to_srgb,
)


def hex_of(data: List[UInt8]) -> String:
    var h = String("0123456789abcdef")
    var s = String("")
    for b in data:
        var v = Int(b)
        s += String(h[byte=v >> 4]) + String(h[byte=v & 15])
    return s


def gamut_of(gi: Int) -> ColorGamut:
    if gi == 0:
        return ColorGamut.Srgb
    if gi == 1:
        return ColorGamut.DisplayP3
    return ColorGamut.Bt2020


struct Lcg(Movable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, m: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % m


def main() raises:
    var rng = Lcg(1)
    for idx in range(1000):
        var n = 1 + rng.next(16)
        var px = List[UInt8]()
        for _ in range(n * 4):
            px.append(UInt8(rng.next(256)))
        for p in range(n):
            var sel = rng.next(4)
            if sel == 0:
                px[p * 4 + 3] = 0
            elif sel == 1:
                px[p * 4 + 3] = 255
            else:
                px[p * 4 + 3] = UInt8(rng.next(256))
        for gi in range(3):
            var out = straight_rgba_for_gamut(px, gamut_of(gi))
            print("straight", gi, idx, hex_of(out))
        var p3 = px.copy()
        convert_straight_p3_to_srgb(p3)
        print("p3", idx, hex_of(p3))
        var bt = px.copy()
        convert_straight_bt2020_to_srgb(bt)
        print("bt2020", idx, hex_of(bt))
        for gi in range(3):
            var r = downsample_premul_to_srgb(n, 1, px, n, 1, gamut_of(gi))
            print("premul", gi, idx, r[0], r[1], hex_of(r[2]))
