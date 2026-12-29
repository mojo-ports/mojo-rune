# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/mips/rust_driver (upstream mips/halve.rs, part 72.5).

Usage: sh crates/rune_image/golden/mips/run.sh
Each line: `<straight|premul> <case> <w> <h> <alpha-mode> <hex of the halved rows>`.
Inputs come from the same LCG and the same alpha patterns as the Rust driver.
"""

from rune_image.mips.halve import downsample_mip_rows
from rune_image.mips.srgb import srgb_table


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
    var tab = srgb_table()

    for idx in range(1000):
        var w = 1 + rng.next(24)
        var h = 1 + rng.next(24)
        var mode = idx % 4
        var src = List[UInt8](capacity=w * h * 4)
        for _ in range(w * h):
            src.append(UInt8(rng.next(256)))
            src.append(UInt8(rng.next(256)))
            src.append(UInt8(rng.next(256)))
            var a: Int
            if mode == 0:
                a = rng.next(256)
            elif mode == 1:
                a = 255
            elif mode == 2:
                a = 0
            else:
                a = 0 if rng.next(2) == 0 else 255
            src.append(UInt8(a))
        var nh = max(h // 2, 1)
        for pass_i in range(2):
            var straight = pass_i == 0
            var out = List[UInt8]()
            var y = 0
            while y < nh:
                var end = min(y + 32, nh)
                downsample_mip_rows(w, h, src, straight, y, end, out, tab)
                y = end
            var tag = String("straight") if straight else String("premul")
            print(tag, idx, w, h, mode, hex_of(out))
