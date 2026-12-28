# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/tests.rs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden for the EXIF-rotated JPEG case of `tests.rs`; prints `plain|rot ok WxH FNV` lines.

Mirrors the Rust `golden71_transform` scratch crate `src/bin/jpeg.rs`, which encodes the same 16x8 JPEG
(feature `jpeg-encode`), inserts the same APP1 Exif segment and prints `decode_rgba_scaled` output.
Reads the two fixture files written by that binary so both sides decode identical bytes.
"""

from std.pathlib import Path
from rune_image.contain import raster_rgba_contain
from rune_image.limits import limits_new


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


def hex16(v: UInt64) raises -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8]()
    var x = v
    for _ in range(16):
        out.append(digits[Int(x & UInt64(15))])
        x = x >> UInt64(4)
    var rev = List[UInt8]()
    for i in range(16):
        rev.append(out[15 - i])
    return String(from_utf8=rev)


def main() raises:
    var dir = "scratch/"
    var names = List[String]()
    names.append("plain")
    names.append("rot")
    var paths = List[String]()
    paths.append(dir + "jpeg16x8.jpg")
    paths.append(dir + "jpeg16x8_rot.jpg")
    for i in range(2):
        var r = raster_rgba_contain(read_bytes(paths[i]), 1000, 1000, limits_new())
        print(names[i], "ok", String(r[0]) + "x" + String(r[1]), hex16(fnv1a(r[2])))
