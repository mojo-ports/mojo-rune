# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/cover.rs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cover raster for px 6 and px 40 over the fixtures; prints `cover NAME PX FNV`.

Mirrors the Rust `cover` golden binary line for line.
"""

from std.pathlib import Path
from rune_image.limits import limits_new
from rune_image.cover import raster_rgba_cover


def read_bytes(path: String) raises -> List[UInt8]:
    var raw = Path(path).read_bytes()
    var out = List[UInt8](capacity=len(raw))
    for i in range(len(raw)):
        out.append(raw[i])
    return out^


def fnv1a(px: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for i in range(len(px)):
        h = h ^ UInt64(px[i])
        h = h * UInt64(0x100000001B3)
    return h


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var s = String()
    var shift = 60
    while shift >= 0:
        var nib = Int((v >> UInt64(shift)) & UInt64(15))
        s += String(digits[byte=nib : nib + 1])
        shift -= 4
    return s


def main() raises:
    var base = "scratch/step71/"
    var names = Path(base + "manifest.txt").read_text().split("\n")
    for px in [6, 40]:
        for nm in names:
            var name = String(nm)
            if name.strip().byte_length() == 0:
                continue
            var bytes = read_bytes(base + "fixtures/" + name)
            var out = raster_rgba_cover(bytes, px, limits_new())
            print("cover", name, px, hex16(fnv1a(out)))
