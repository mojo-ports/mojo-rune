# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/shaper.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the public shaper API (`Shaper`/`UnicodeBuffer`/ranged `Feature`); compare with the Rust twin."""
from std.sys import argv
from rune_font.be import Tag
from rune_font.fvar import AxisSetting
from rune_font.gpos import Direction
from rune_font.lang import Language
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import ShaperData, ShaperInstance, Shaper, ShapeOptions, UnicodeBuffer, Variation
from rune_font.shape_cluster import BufferClusterLevel
from rune_font.shape_ranged import Feature, USIZE_MAX


def tag4(s: String) -> Tag:
    var b = s.as_bytes()
    var v: UInt32 = 0
    for i in range(4):
        v = (v << 8) | (UInt32(b[i]) if i < len(b) else UInt32(32))
    return Tag(v)


def parse_hex(s: String) -> UInt32:
    var v: UInt32 = 0
    for b in s.as_bytes():
        var d: UInt32
        if 48 <= b <= 57:
            d = UInt32(b - 48)
        else:
            d = UInt32(b - 97 + 10)
        v = (v << 4) | d
    return v


def hexlist(s: String) -> List[UInt32]:
    var out = List[UInt32]()
    if s == "-":
        return out^
    for part in s.split(" "):
        if part.byte_length() > 0:
            out.append(parse_hex(String(part)))
    return out^


def main() raises:
    var args = argv()
    var font = FontRef(open(String(args[1]), "r").read_bytes())
    var src = open(String(args[2]), "r").read()
    var data = ShaperData(font)
    var instance = Optional[ShaperInstance]()
    if len(args) > 3 and args[3] != "-":
        var vars = List[Variation]()
        for kv in String(args[3]).split(","):
            var pair = String(kv).split("=")
            vars.append(Variation(tag4(String(pair[0])), Float32(atof(String(pair[1])))))
        instance = ShaperInstance.from_variations(font, vars)
    var shaper = Shaper(font^, data^, instance)
    var buf = UnicodeBuffer()
    for line in src.split("\n"):
        if line.byte_length() == 0:
            continue
        var f = String(line).split("\t")
        if len(f) < 9:
            print("BAD")
            continue
        buf.clear()
        buf.set_direction(Direction.Rtl if f[0] == "R" else Direction.Ltr)
        if f[1] != "-":
            buf.set_script(tag4(String(f[1])))
        if f[2] != "-":
            var l = Language.parse(String(f[2]))
            if l:
                buf.set_language(l.take())
        if f[3] == "G":
            buf.set_cluster_level(BufferClusterLevel.MonotoneGraphemes)
        elif f[3] == "C":
            buf.set_cluster_level(BufferClusterLevel.MonotoneCharacters)
        else:
            buf.set_cluster_level(BufferClusterLevel.Characters)
        var text = hexlist(String(f[8]))
        var clusters = hexlist(String(f[4]))
        for i in range(len(text)):
            buf.add(text[i], clusters[i])
        buf.set_pre_context_codepoints(hexlist(String(f[5])))
        buf.set_post_context_codepoints(hexlist(String(f[6])))
        var feats = List[Feature]()
        if f[7] != "-":
            for item in String(f[7]).split(";"):
                var p = String(item).split(":")
                var end = USIZE_MAX if p[3] == "max" else atol(String(p[3]))
                feats.append(Feature.with_range(
                    tag4(String(p[0])), UInt32(atol(String(p[1]))), atol(String(p[2])), end,
                ))
        var out = shaper.shape(buf^, ShapeOptions(feats^))
        var o = String("")
        var infos = out.glyph_infos()
        var poss = out.glyph_positions()
        for i in range(len(infos)):
            o += String(infos[i].glyph_id) + "," + String(infos[i].cluster) + ","
            o += String(poss[i].x_advance) + "," + String(poss[i].y_advance) + ","
            o += String(poss[i].x_offset) + "," + String(poss[i].y_offset) + " "
        print(o)
        buf = out.clear()
