from std.memory import bitcast
from std.sys import argv

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.otl import FeatureSetting
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def _emit(font: FontRef, text: String, tag: String) raises:
    var settings = List[FeatureSetting]()
    if tag != "base":
        var bytes = tag.as_bytes()
        var feature_tag = Tag.from_u32(
            (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
        )
        settings.append(FeatureSetting(feature_tag, 0))
    var plan = ShapePlan(font, Tag.new("arab"), Direction.Rtl, settings)
    print(tag + "|", end="")
    for glyph in plan.shape(font, text):
        print(
            String(glyph.gid) + ":" + String(glyph.cluster) + ":"
            + String(bitcast[DType.uint32](glyph.x_advance)) + ":"
            + String(bitcast[DType.uint32](glyph.y_advance)) + ":"
            + String(bitcast[DType.uint32](glyph.x_offset)) + ":"
            + String(bitcast[DType.uint32](glyph.y_offset)) + ";",
            end="",
        )
    print()


def main() raises:
    var args = argv()
    var font = FontRef(open(String(args[1]), "r").read_bytes())
    var text = String(args[2])
    var cmap = font.cmap()
    print("cmap|", end="")
    for cp in text.codepoints():
        var codepoint = UInt32(cp)
        print(String(codepoint) + ":" + String(cmap.map_codepoint(codepoint).or_else(0)) + ";", end="")
    print()
    _emit(font, text, "base")
    for tag in ["isol", "fina", "medi", "init", "rlig", "rclt", "calt", "liga", "clig", "mark", "mkmk"]:
        _emit(font, text, tag)
