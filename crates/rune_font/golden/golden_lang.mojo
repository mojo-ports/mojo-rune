# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/lang.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.sys import argv
from rune_font.be import Tag
from rune_font.lang import Language


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(8):
        var nib = Int((v >> UInt32(28 - 4 * i)) & 0xF)
        out += String(digits[byte=nib])
    return out


def main() raises:
    var args = argv()
    var src = open(String(args[1]), "r").read()
    for line in src.split("\n"):
        var parsed = Language.parse(String(line))
        if not parsed:
            print("ERR")
            continue
        var lang = parsed.take()
        var tags = lang.to_opentype_tags()
        var out = "OK " + lang.as_str() + " " + String(tags.len())
        for tag in tags.tags:
            out += " " + hex8(tag.to_u32())
        var p = lang.primary_tag()
        print(out + " " + (hex8(p.value().to_u32()) if p else String("-")))
