# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden driver (`step71_golden`) for a manifest of fixtures.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/golden_step71.mojo <manifest.txt> <fixture dir>
Lines: `decode NAME WxH HASH` and `crop NAME WxH HASH`, HASH = FNV-1a 64 of the RGBA8 bytes.
"""

from std.sys import argv
from std.pathlib import Path

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits, limits_new
from rune_image.contain import raster_rgba_contain
from rune_image.transform import CropRect, crop_pixels
from rune_image.probe import probe_raster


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
        s += String(digits[byte=nib:nib+1])
        shift -= 4
    return s


def read_bytes(path: String) raises -> List[UInt8]:
    var raw = Path(path).read_bytes()
    var out = List[UInt8](capacity=len(raw))
    for i in range(len(raw)):
        out.append(UInt8(raw[i]))
    return out^


def main() raises:
    var args = argv()
    var manifest = args[1]
    var dir = args[2]
    var text = Path(manifest).read_text()
    var names = text.split("\n")
    for nm in names:
        var name = String(nm)
        if name.strip().byte_length() == 0:
            continue
        var bytes = read_bytes(dir + "/" + name)
        var limits = limits_new()
        try:
            var pr = probe_raster(bytes, limits)
            var up = "none"
            if pr.has_upright:
                up = String(pr.upright_w) + "x" + String(pr.upright_h)
            print("probe", name, String(pr.encoded_w) + "x" + String(pr.encoded_h), up)
            var dec = raster_rgba_contain(bytes, 8192, 8192, limits)
            print("decode", name, String(dec[0]) + "x" + String(dec[1]), hex16(fnv1a(dec[2])))
            var w = dec[0]
            var h = dec[1]
            if w >= 4 and h >= 4:
                var rect = CropRect(1, 1, w - 2, h - 2)
                var c = crop_pixels(bytes, rect, 8192, limits)
                print("crop", name, String(c[0]) + "x" + String(c[1]), hex16(fnv1a(c[2])))
        except e:
            print("decode", name, "ERR", String(e))
