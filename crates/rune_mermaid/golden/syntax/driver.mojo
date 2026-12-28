# Golden driver: prints, for each corpus line, the same fields as rust_driver_main.rs through
# rune_mermaid.syntax. Strings are hex-encoded; floats print their bit patterns.
# Corpus: gen_corpus.py (python3 -I gen_corpus.py <out>). Run: mojo run ... driver.mojo <corpus>.
from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast
from rune_mermaid.syntax import (
    clean, clean_quoted, keyword, parse_title_rest, statements,
    parse_f32, parse_f64, push_trimmed_fixed, floor_pow10, push_hex_byte,
)


def hx(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        push_hex_byte(out, b)
    return out


def hex_bits(v: UInt64, width: Int) -> String:
    var out = String("")
    var k = width - 1
    while k >= 0:
        var nib = Int((v >> UInt64(4 * k)) & 0xF)
        out += String(unsafe_from_utf8=String("0123456789abcdef").as_bytes()[nib : nib + 1])
        k -= 1
    return out


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    for line in text.splitlines():
        var s = String(line)
        var fields = List[String]()
        fields.append(hx(clean(s)))
        fields.append(hx(clean_quoted(s)))
        fields.append(hx(keyword(s)))
        var title = parse_title_rest(s) if s.startswith("title") else None
        if title:
            fields.append("S" + hx(title.value()))
        else:
            fields.append("N")
        var stmts = statements(s)
        var joined = String("")
        for k in range(len(stmts)):
            if k > 0:
                joined += String(chr(31))
            joined += stmts[k]
        fields.append(hx(joined))
        var f32v = parse_f32(s)
        if f32v:
            fields.append("F" + hex_bits(UInt64(bitcast[DType.uint32](f32v.value())), 8))
        else:
            fields.append("N")
        var f64v = parse_f64(s)
        if f64v:
            var v = f64v.value()
            fields.append("F" + hex_bits(bitcast[DType.uint64](v), 16))
            for d in [0, 2, 9]:
                var out = String("")
                push_trimmed_fixed(out, v, d)
                fields.append(hx(out))
            fields.append(hex_bits(bitcast[DType.uint64](floor_pow10(v)), 16))
        else:
            fields.append("N")
        var joined_out = String("")
        for k in range(len(fields)):
            if k > 0:
                joined_out += "\t"
            joined_out += fields[k]
        print(joined_out)
