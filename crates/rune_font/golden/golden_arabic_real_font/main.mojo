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
    var font = FontRef(open(path, "r").read_bytes())
    var plan = ShapePlan(font, Tag.new("arab"), Direction.Rtl)
    var corpus = Path(String(args[2])).read_text()
    for line in corpus.split("\n"):
        var text = String(line)
        if text.byte_length() == 0:
            continue
        print("text=" + text)
        for glyph in plan.shape(font, text):
            print(
                String(glyph.gid) + "," + String(glyph.cluster) + ","
                + String(bitcast[DType.uint32](glyph.x_advance)) + ","
                + String(bitcast[DType.uint32](glyph.y_advance)) + ","
                + String(bitcast[DType.uint32](glyph.x_offset)) + ","
                + String(bitcast[DType.uint32](glyph.y_offset))
            )
