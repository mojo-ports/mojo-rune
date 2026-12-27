# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/shape.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from std.sys import argv
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan, ShapedGlyph
from rune_font.gpos import Direction


def main() raises:
    var args = argv()
    var font = FontRef(open(String(args[1]), "r").read_bytes())
    var corpus = open(String(args[2]), "r").read()
    var direction = Direction.Rtl if len(args) > 3 and args[3] == "rtl" else Direction.Ltr
    var latin = ShapePlan(font, Tag.new("latn"), direction)
    var greek = ShapePlan(font, Tag.new("grek"), direction)
    var cyrillic = ShapePlan(font, Tag.new("cyrl"), direction)
    for line in corpus.split("\n"):
        if line.byte_length() < 2:
            continue
        var script = line[byte=0]
        var sample = String(line[byte=2:])
        var glyphs: List[ShapedGlyph]
        if script == "G":
            glyphs = greek.shape(font, sample)
        elif script == "C":
            glyphs = cyrillic.shape(font, sample)
        else:
            glyphs = latin.shape(font, sample)
        var result = String("")
        for glyph in glyphs:
            result += String(glyph.gid) + "," + String(glyph.cluster)
            result += "," + String(bitcast[DType.uint32](glyph.x_advance))
            result += "," + String(bitcast[DType.uint32](glyph.y_advance))
            result += "," + String(bitcast[DType.uint32](glyph.x_offset))
            result += "," + String(bitcast[DType.uint32](glyph.y_offset)) + " "
        print(result)
