# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/mips_precise/rust_driver (upstream mips/precise.rs, step 72.6).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/mips_precise/golden_mips_precise.mojo
Inputs come from the same LCG as the Rust driver. Output bytes are printed as lowercase hex.
Diff the two outputs; the golden diff must be empty.
"""

from rune_image.mips.precise import downsample_opaque_f64, downsample_rgba_f64


def hex_of(data: List[UInt8]) -> String:
    var h = String("0123456789abcdef")
    var s = String("")
    for b in data:
        var v = Int(b)
        s += String(h[byte=v >> 4]) + String(h[byte=v & 15])
    return s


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
        var w = 1 + rng.next(24)
        var h = 1 + rng.next(24)
        var nw = 1 + rng.next(w)
        var nh = 1 + rng.next(h)
        var src = List[UInt8]()
        for _ in range(w * h * 4):
            src.append(UInt8(rng.next(256)))
        var out = downsample_opaque_f64(w, h, src, nw, nh)
        print("opaque", idx, w, h, nw, nh, hex_of(out))
        out = downsample_rgba_f64[False](w, h, src, nw, nh)
        print("rgba", idx, w, h, nw, nh, hex_of(out))
        out = downsample_rgba_f64[True](w, h, src, nw, nh)
        print("premul", idx, w, h, nw, nh, hex_of(out))
