# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/transform.rs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crop (1,1,w-2,h-2) then downscale to max_side 5; prints `cropscale NAME WxH FNV png FNV`.

Mirrors the Rust `cropscale` golden binary line for line.
"""

from std.pathlib import Path
from rune_image.limits import limits_new
from rune_image.probe import probe_raster
from rune_image.transform import CropRect, crop_pixels, crop_and_encode_png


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
    for nm in names:
        var name = String(nm)
        if name.strip().byte_length() == 0:
            continue
        var bytes = read_bytes(base + "fixtures/" + name)
        var limits = limits_new()
        var pr = probe_raster(bytes, limits)
        var w = pr.upright_w if pr.has_upright else pr.encoded_w
        var h = pr.upright_h if pr.has_upright else pr.encoded_h
        if w < 4 or h < 4:
            continue
        var r = crop_pixels(bytes, CropRect(1, 1, w - 2, h - 2), 5, limits)
        var png = crop_and_encode_png(bytes, Optional[CropRect](CropRect(1, 1, w - 2, h - 2)), 5, limits)
        print("cropscale", name, String(r[0]) + "x" + String(r[1]), hex16(fnv1a(r[2])), "png", hex16(fnv1a(png)))
