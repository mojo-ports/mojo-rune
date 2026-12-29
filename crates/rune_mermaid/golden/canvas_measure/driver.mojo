# Golden driver for rune_mermaid.canvas.measure (builder lines 1-135, native branch) with the
# fallback measurer. Reads the corpus from gen_cases.py and prints, line for line, what main.rs
# prints: `measure`, `measure_wrap` and `measure_balanced`, each as text, size bits (hex),
# wrap, whole, code ranges, tab-separated. Run: mojo run ... driver.mojo <corpus>.
from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast
from rune_core.tok import TextStyle, Family
from rune_mermaid.canvas.measure import (
    Measured, FallbackMeasurer, measure, measure_wrap, measure_balanced,
)


def _hex8(v: Float32) -> String:
    var bits = bitcast[DType.uint32](v)
    var out = String("")
    var k = 7
    while k >= 0:
        var nib = Int((bits >> UInt32(4 * k)) & UInt32(0xF))
        var code = nib + 48 if nib < 10 else nib + 87
        out += String(chr(code))
        k -= 1
    return out


def _parse_hex(s: String) -> Float32:
    var v = UInt32(0)
    for b in s.as_bytes():
        var c = Int(b)
        var d = (c - 48) if (c >= 48 and c <= 57) else ((c - 97 + 10) if (c >= 97 and c <= 102) else (c - 65 + 10))
        v = (v << UInt32(4)) | UInt32(d)
    return bitcast[DType.float32](v)


def _fmt(m: Measured) -> String:
    var ranges = String("")
    var first = True
    for r in m.code.ranges:
        if not first:
            ranges += ","
        first = False
        ranges += String(r.start) + "-" + String(r.end)
    var wrap = "true" if m.wrap else "false"
    var whole = "true" if m.code.whole else "false"
    return m.text + "\t" + _hex8(m.size[0]) + "\t" + _hex8(m.size[1]) + "\t" + wrap + "\t" + whole + "\t" + ranges


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var fm = FallbackMeasurer()
    for line in text.splitlines():
        var p = List[String]()
        for part in String(line).split("\t"):
            p.append(String(part))
        var family = Family.Mono() if p[5] == "1" else Family.Sans()
        var font = TextStyle(_parse_hex(p[0]), _parse_hex(p[1]))
        font.line_height = _parse_hex(p[2])
        font.family = family^
        font.italic = p[4] == "1"
        var max_w = _parse_hex(p[3])
        var s = p[6]
        var a = measure(fm, s, font)
        var b = measure_wrap(fm, s, font, max_w)
        var c = measure_balanced(fm, s, font)
        print(_fmt(a) + "\t" + _fmt(b) + "\t" + _fmt(c))
