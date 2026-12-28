# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/contain.rs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scaled decode (max side 5) of the fixtures; prints `scaled NAME WxH FNV`.

Mirrors the Rust `scaled` golden (decode_rgba_scaled(bytes, 5) = raster_rgba_contain(bytes, 5, 5)).
"""

from rune_image.contain import raster_rgba_contain
from rune_image.limits import limits_new
from std.pathlib import Path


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
    var names = Path("scratch/step71/manifest.txt").read_text().split("\n")
    for nm in names:
        var name = String(nm)
        if name.strip().byte_length() == 0:
            continue
        var bytes = read_bytes("scratch/step71/fixtures/" + name)
        var r = raster_rgba_contain(bytes, 5, 5, limits_new())
        print("scaled", name, String(r[0]) + "x" + String(r[1]), hex16(fnv1a(r[2])))
