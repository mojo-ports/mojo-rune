"""Print the single-face layout using the Rust reference probe's format."""
from std.sys import argv
from rune_font.sfnt import FontRef
from rune_core.tok import TextStyle
from rune_text.ltr_layout import LtrTextLayouter


def main() raises:
    var args = argv()
    var layouter = LtrTextLayouter(FontRef(open(String(args[1]), "r").read_bytes()))
    var sample: List[String] = [
        "", "Hello", "a  b ", "x\n\ny\n", "a longword word", "fififlffi", " café ",
        "a\tb", "a\r\nb", "  ", "VAV away",
    ]
    if len(args) > 2:
        sample.clear()
        var corpus = open(String(args[2]), "r").read()
        for row in corpus.split("\n"):
            sample.append(String(row))
        if len(sample) > 0 and sample[len(sample) - 1].byte_length() == 0:
            _ = sample.pop()
    var widths: List[Optional[Float32]] = [None, Optional(Float32(0)), Optional(Float32(25)), Optional(Float32(50))]
    for text in sample:
        for width in widths:
            var result = layouter.layout(text, TextStyle(13, 400), max_width=width)
            print("=>", result.width, result.full_width, result.height)
            for line in result.lines:
                var out = String(
                    "  ", line.byte_start, "..", line.byte_end, " ", line.baseline, " ",
                    line.line_height, " ", line.advance, " ", line.hanging_advance, ":",
                )
                for i in range(line.glyph_start, line.glyph_end):
                    var glyph = result.glyphs[i]
                    out += String(" ", glyph.id, ":", glyph.x, ":", glyph.y, ":", glyph.advance)
                print(out)
