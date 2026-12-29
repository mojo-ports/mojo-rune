from std.testing import assert_equal, assert_true, TestSuite
from std.collections import List
from rune_font.sfnt import FontRef
from rune_core.tok import TextStyle
from rune_text.ltr_layout import LtrTextLayouter


comptime ARIAL_PATH: String = "/System/Library/Fonts/Supplemental/Arial.ttf"
comptime GOLDEN_DIR: String = "crates/rune_text/golden/rtl_glyphs/"
comptime FLOAT_TOLERANCE: Float64 = 1e-3


def _decode_row(row: String) -> String:
    """Maps the corpus escapes `\\n` and `\\t` to control characters, as the Rust probe does."""
    return row.replace("\\n", "\n").replace("\\t", "\t")


def _read_lines(path: String) raises -> List[String]:
    var out = List[String]()
    for row in open(path, "r").read().split("\n"):
        out.append(String(row))
    if len(out) > 0 and out[len(out) - 1].byte_length() == 0:
        _ = out.pop()
    return out^


def _mojo_lines(layouter: LtrTextLayouter, corpus: List[String]) raises -> List[String]:
    """Formats each row like `golden_rtl_layout.mojo`, for every wrap width the Rust probe uses."""
    var widths: List[Optional[Float32]] = [None, Optional(Float32(0)), Optional(Float32(25)), Optional(Float32(50))]
    var out = List[String]()
    for row in corpus:
        var text = _decode_row(row)
        for width in widths:
            var result = layouter.layout(text, TextStyle(13, 400), max_width=width)
            out.append(String("=> ", result.width, " ", result.full_width, " ", result.height))
            for line in result.lines:
                var s = String(
                    "  ", line.byte_start, "..", line.byte_end, " ", line.baseline, " ",
                    line.line_height, " ", line.advance, " ", line.hanging_advance, ":",
                )
                for i in range(line.glyph_start, line.glyph_end):
                    var glyph = result.glyphs[i]
                    s += String(" ", glyph.id, ":", glyph.x, ":", glyph.y, ":", glyph.advance)
                out.append(s)
    return out^


def _tokens(line: String) -> List[String]:
    """Splits on spaces and colons. A Rust header `"text" <width> => ...` keeps only tokens from `=>`."""
    var out = List[String]()
    var header = line.startswith("\"")
    var seen_arrow = not header
    for part in line.split(" "):
        for sub in String(part).split(":"):
            if sub.byte_length() == 0:
                continue
            if not seen_arrow:
                if sub == "=>":
                    seen_arrow = True
                else:
                    continue
            out.append(String(sub))
    return out^


def _same_token(a: String, b: String) raises -> Bool:
    if a == b:
        return True
    var fa = _as_float(a)
    var fb = _as_float(b)
    if not fa or not fb:
        return False
    var diff = fa.value() - fb.value()
    if diff < 0:
        diff = -diff
    return diff <= FLOAT_TOLERANCE


def _as_float(s: String) -> Optional[Float64]:
    var value = Float64(0)
    var sign = Float64(1)
    var seen_digit = False
    var scale = Float64(0)
    var fraction = False
    var index = 0
    var bytes = s.as_bytes()
    if len(bytes) > 0 and bytes[0] == UInt8(ord("-")):
        sign = -1
        index = 1
    while index < len(bytes):
        var c = bytes[index]
        if c == UInt8(ord(".")) and not fraction:
            fraction = True
            scale = 0.1
        elif c >= UInt8(ord("0")) and c <= UInt8(ord("9")):
            seen_digit = True
            var digit = Float64(Int(c) - ord("0"))
            if fraction:
                value += digit * scale
                scale *= 0.1
            else:
                value = value * 10 + digit
        else:
            return None
        index += 1
    if not seen_digit:
        return None
    return sign * value


def _diff_lines(expected: List[String], actual: List[String], label: String) raises -> Int:
    """Counts lines whose tokens differ, using float tolerance for numbers. Prints the first few."""
    var differing = 0
    var shown = 0
    var count = max(len(expected), len(actual))
    for i in range(count):
        if i >= len(expected) or i >= len(actual):
            differing += 1
            continue
        var a = _tokens(expected[i])
        var b = _tokens(actual[i])
        var same = len(a) == len(b)
        if same:
            for k in range(len(a)):
                if not _same_token(a[k], b[k]):
                    same = False
                    break
        if not same:
            differing += 1
            if shown < 3:
                print(label, "line", i + 1, "rust:", expected[i])
                print(label, "line", i + 1, "mojo:", actual[i])
                shown += 1
    return differing


def _check_corpus(input_name: String, golden_name: String, layouter: LtrTextLayouter) raises:
    var corpus = _read_lines(GOLDEN_DIR + input_name)
    var expected = _read_lines(GOLDEN_DIR + golden_name)
    var actual = _mojo_lines(layouter, corpus)
    var diff = _diff_lines(expected, actual, input_name)
    print(input_name, "rust lines:", len(expected), "mojo lines:", len(actual), "diff lines:", diff)
    assert_equal(diff, 0)


def test_arabic_golden_matches_rust() raises:
    var data = open(ARIAL_PATH, "r").read_bytes()
    var layouter = LtrTextLayouter(FontRef(data^))
    _check_corpus("arabic_in.txt", "arabic_rust.txt", layouter)


def test_hebrew_golden_matches_rust() raises:
    var data = open(ARIAL_PATH, "r").read_bytes()
    var layouter = LtrTextLayouter(FontRef(data^))
    _check_corpus("hebrew_in.txt", "hebrew_rust.txt", layouter)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
