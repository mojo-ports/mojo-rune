from std.memory import bitcast
from std.pathlib import Path
from std.sys import argv

from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan


def main() raises:
    var args = argv()
    var path = String(args[1])
    var script_bytes = String(args[2]).as_bytes()
    var script = Tag.from_u32(
        (UInt32(script_bytes[0]) << 24) | (UInt32(script_bytes[1]) << 16)
        | (UInt32(script_bytes[2]) << 8) | UInt32(script_bytes[3])
    )
    var font = FontRef(open(path, "r").read_bytes())
    var plan = ShapePlan(font, script, Direction.Ltr)
    var texts = List[String]()
    for i in range(3, len(args)):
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
