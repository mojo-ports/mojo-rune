"""Compare exact layout fields and time the ASCII and general entry points."""

from std.memory import bitcast
from std.sys import argv
from std.time import perf_counter_ns
from rune_text.ascii_layout import AsciiTextLayouter, supports_ascii_layout
from rune_text.ltr_layout import LtrTextLayouter, TextLayout
from rune_font.sfnt import FontRef
from rune_core.tok import TextStyle


def same(a: Float32, b: Float32) -> Bool:
    return bitcast[DType.uint32](a) == bitcast[DType.uint32](b)


def verify(a: TextLayout, b: TextLayout) raises:
    if (
        not (same(a.width, b.width) and same(a.full_width, b.full_width) and same(a.height, b.height))
        or len(a.lines) != len(b.lines) or len(a.glyphs) != len(b.glyphs)
    ):
        raise Error("Layout dimensions or lengths differ")
    for i in range(len(a.lines)):
        var l = a.lines[i]
        var r = b.lines[i]
        if (
            l.byte_start != r.byte_start or l.byte_end != r.byte_end
            or l.glyph_start != r.glyph_start or l.glyph_end != r.glyph_end
            or not (same(l.top, r.top) and same(l.baseline, r.baseline) and same(l.bottom, r.bottom))
            or not (same(l.line_height, r.line_height) and same(l.advance, r.advance) and same(l.hanging_advance, r.hanging_advance))
        ):
            raise Error("Line differs", i)
    for i in range(len(a.glyphs)):
        var l = a.glyphs[i]
        var r = b.glyphs[i]
        if (
            l.id != r.id or l.byte_start != r.byte_start
            or not (same(l.x, r.x) and same(l.y, r.y) and same(l.advance, r.advance))
        ):
            raise Error("Glyph differs", i)


def print_reference(result: TextLayout):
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


def bench[use_fast: Bool](
    full: LtrTextLayouter, fast: AsciiTextLayouter, sample: List[String], repeat: Int,
) raises -> Tuple[Int, Int]:
    var count = 0
    var start = perf_counter_ns()
    for _ in range(repeat):
        for text in sample:
            var width = Optional(Float32(50))
            var result: TextLayout
            comptime if use_fast:
                result = fast.layout(text, TextStyle(13, 400), max_width=width)
            else:
                result = full.layout(text, TextStyle(13, 400), max_width=width)
            count += len(result.glyphs)
    return (perf_counter_ns() - start, count)


def main() raises:
    var args = argv()
    var fast = AsciiTextLayouter(FontRef(open(String(args[1]), "r").read_bytes()))
    var full = LtrTextLayouter(FontRef(open(String(args[1]), "r").read_bytes()))
    var sample = String(open(String(args[2]), "r").read()).split("\n")
    if len(sample) > 0 and sample[len(sample) - 1].byte_length() == 0:
        _ = sample.pop()
    var widths: List[Optional[Float32]] = [None, Optional(Float32(0)), Optional(Float32(25)), Optional(Float32(50))]
    var ascii = List[String]()
    for row in sample:
        var text = String(row)
        if supports_ascii_layout(text):
            ascii.append(text)
        for width in widths:
            var result = fast.layout(text, TextStyle(13, 400), max_width=width)
            verify(result, full.layout(text, TextStyle(13, 400), max_width=width))
            if len(args) > 3 and String(args[3]) == "golden":
                print_reference(result)

    if len(args) > 3 and String(args[3]) == "golden":
        return
    var targeted: List[String] = [
        "", "a\r\nb", "x\n\ny\n", "\r\r", "\t\t", "a-0 -0\t b ", "é", "a\x0bb",
        "ffi\tAV ff AV  ",
    ]
    for text in targeted:
        for width in widths:
            var style = TextStyle(13, 400)
            style.tracking = -0.25
            verify(fast.layout(text, style, 1.5, width), full.layout(text, style, 1.5, width))

    var mixed = List[String]()
    for row in sample:
        mixed.append(String(row))
    print("Exact corpus layouts", len(sample) * len(widths), "ASCII layouts", len(ascii) * len(widths))
    print("Exact targeted layouts", len(targeted) * len(widths), "direct glyph table", fast._direct)
    for _ in range(5):
        var full_ascii = bench[False](full, fast, ascii, 25)
        var fast_ascii = bench[True](full, fast, ascii, 25)
        var full_mixed = bench[False](full, fast, mixed, 25)
        var fast_mixed = bench[True](full, fast, mixed, 25)
        if full_ascii[1] != fast_ascii[1] or full_mixed[1] != fast_mixed[1]:
            raise Error("Benchmark glyph counts differ")
        print("ns full/fast ASCII", full_ascii[0], fast_ascii[0], "mixed", full_mixed[0], fast_mixed[0])
