# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden driver for avif/orientation.rs and avif/codec/dynlib.rs.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/avif_codec_dynlib/golden_avif_codec_dynlib.mojo \
  crates/rune_image/golden/avif_codec_dynlib/orientation_cases.txt
Manifest lines: `NAME HEXBYTES` (ISO-BMFF bytes). Output: `NAME none` or
`NAME AvifOrientation { cw_turns: N, flip_h: B } VARIANT`, then four dlopen/dlsym lines.
"""

from std.sys import argv
from std.pathlib import Path

from rune_image.avif.orientation import AvifOrientation, parse_orientation
from rune_image.avif.codec.dynlib import DynLib
from rune_image.decode.orient import Orientation


def hex_val(c: UInt8) -> Int:
    if c >= UInt8(97):
        return Int(c) - 97 + 10
    return Int(c) - 48


def unhex(s: String) -> List[UInt8]:
    var b = s.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i + 1 < len(b):
        out.append(UInt8(hex_val(b[i]) * 16 + hex_val(b[i + 1])))
        i += 2
    return out^


def variant_name(o: Orientation) -> String:
    match o:
        case Orientation.NoTransforms:
            return "NoTransforms"
        case Orientation.Rotate90:
            return "Rotate90"
        case Orientation.Rotate180:
            return "Rotate180"
        case Orientation.Rotate270:
            return "Rotate270"
        case Orientation.FlipHorizontal:
            return "FlipHorizontal"
        case Orientation.FlipVertical:
            return "FlipVertical"
        case Orientation.Rotate90FlipH:
            return "Rotate90FlipH"
        case _:
            return "Rotate270FlipH"


def flag(b: Bool) -> String:
    return "true" if b else "false"


def main() raises:
    var args = argv()
    var text = Path(args[1]).read_text()
    for line in text.splitlines():
        var parts = line.split(" ")
        if len(parts) < 2:
            continue
        var name = String(parts[0])
        var parsed = parse_orientation(unhex(String(parts[1])))
        if not parsed:
            print(name, "none")
        else:
            var o = parsed.value()
            print(
                name,
                "AvifOrientation { cw_turns: " + String(o.cw_turns) + ", flip_h: " + flag(o.flip_h) + " }",
                variant_name(o.to_image_orientation()),
            )

    var ok_sys = True
    try:
        _ = DynLib.open("libSystem.B.dylib")
    except:
        ok_sys = False
    print("dlopen libSystem.B.dylib", "ok" if ok_sys else "err")

    var ok_missing = True
    try:
        _ = DynLib.open("no_such_lib_xyz.dylib")
    except:
        ok_missing = False
    print("dlopen no_such_lib_xyz.dylib", "ok" if ok_missing else "err")

    var lib = DynLib.open("libSystem.B.dylib")
    print("sym libSystem.B.dylib getpid", "some" if lib.sym_opt("getpid") else "none")
    print("sym libSystem.B.dylib no_such_symbol_xyz", "some" if lib.sym_opt("no_such_symbol_xyz") else "none")
