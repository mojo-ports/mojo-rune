from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.otl import FeatureSetting
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def tag4(value: String) -> Tag:
    var b = value.as_bytes()
    return Tag.from_u32(
        (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
    )


def main() raises:
    var args = argv()
    var path = String(args[1])
    var script = tag4(String(args[2]))
    var feature_tag = String(args[3])
    var feature_value = UInt32(Int(String(args[4])))
    var features = List[FeatureSetting]()
    if feature_tag != "-":
        features.append(FeatureSetting(tag4(feature_tag), feature_value))
    var font = FontRef(open(path, "r").read_bytes())
    var plan = ShapePlan(font, script, Direction.Ltr, features)
    var texts = List[String]()
    for i in range(5, len(args)):
        var spec = String(args[i])
        if spec.startswith("@"):
            var corpus = Path(spec[byte=1:]).read_text()
            for line in corpus.split("\n"):
                var text = String(line)
                if text.byte_length() != 0:
                    texts.append(text^)
        else:
            texts.append(spec^)
    for text in texts:
        print("text=" + text)
        for glyph in plan.shape(font, text):
            print(
                String(glyph.gid) + "," + String(glyph.cluster) + ","
                + String(bitcast[DType.uint32](glyph.x_advance)) + ","
                + String(bitcast[DType.uint32](glyph.y_advance)) + ","
                + String(bitcast[DType.uint32](glyph.x_offset)) + ","
                + String(bitcast[DType.uint32](glyph.y_offset))
            )
