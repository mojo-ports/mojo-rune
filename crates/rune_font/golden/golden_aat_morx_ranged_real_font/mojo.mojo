from std.memory import bitcast
from std.sys import argv

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.otl import FeatureSetting
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import Shaper, ShaperData, ShapeOptions, UnicodeBuffer
from rune_font.shape_ranged import Feature


def main() raises:
    var args = argv()
    var font = FontRef(open(String(args[1]), "r").read_bytes())
    var case_id = Int(String(args[2]))
    var data = ShaperData(font)
    var shaper = Shaper(font^, data^)
    var features = List[Feature]()
    if case_id == 0:
        features.append(Feature.with_range(Tag.new("liga"), UInt32(0), 0, 4))
    elif case_id == 1:
        features.append(Feature.with_range(Tag.new("liga"), UInt32(0), 7, 12))
    elif case_id == 2:
        features.append(Feature.with_range(Tag.new("liga"), UInt32(0), 2, 4))
    elif case_id == 3:
        features.append(Feature.with_range(Tag.new("dlig"), UInt32(1), 0, 6))
    elif case_id == 4:
        features.append(Feature.with_range(Tag.new("tnum"), UInt32(1), 0, 6))
    elif case_id == 5:
        features.append(Feature.with_range(Tag.new("liga"), UInt32(0), 0, 6))
        features.append(Feature.with_range(Tag.new("liga"), UInt32(1), 2, 4))
    elif case_id == 6:
        features.append(Feature.with_range(Tag.new("liga"), UInt32(0), 0, 6))
        features.append(Feature.with_range(Tag.new("dlig"), UInt32(1), 2, 5))
    else:
        raise Error("unknown ranged AAT case")
    var buffer = UnicodeBuffer()
    buffer.set_direction(Direction.Ltr)
    buffer.set_script(Tag.new("latn"))
    buffer.push_str("office office")
    var glyphs = shaper.shape(buffer^, ShapeOptions(features^))
    for i in range(glyphs.len()):
        var info = glyphs.glyph_infos()[i]
        var pos = glyphs.glyph_positions()[i]
        print(
            String(info.glyph_id) + "," + String(info.cluster) + ","
            + String(bitcast[DType.uint32](pos.x_advance)) + ","
            + String(bitcast[DType.uint32](pos.y_advance)) + ","
            + String(bitcast[DType.uint32](pos.x_offset)) + ","
            + String(bitcast[DType.uint32](pos.y_offset))
        )
