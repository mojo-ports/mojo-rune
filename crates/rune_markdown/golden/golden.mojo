# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: `mojo run -I markdown golden.mojo <corpus>` prints the same text as the Rust dumper."""

from std.sys import argv

from rune_markdown.md_dump import dump_events, dump_refs
from rune_markdown.md_parser import parse_ext, parse_inline_only, root_table_rows
from rune_markdown.md_inlines import parse_inline
from rune_markdown.md_types import Options
from rune_markdown.md_util import to_bytes


def unhex(h: String) -> String:
    var hb = h.as_bytes()
    var raw = List[UInt8]()
    var n = len(hb) // 2
    for i in range(n):
        var a = Int(hb[2 * i])
        var b = Int(hb[2 * i + 1])
        a = a - 48 if a < 97 else a - 87
        b = b - 48 if b < 97 else b - 87
        raw.append(UInt8(a * 16 + b))
    return String(unsafe_from_utf8=Span(raw))


def main() raises:
    var path = argv()[1]
    var f = open(path, "r")
    var text = f.read()
    var lines = text.split("\n")
    for li in range(len(lines)):
        var line = String(lines[li])
        if line.byte_length() == 0:
            continue
        var parts = line.split(" ")
        var mode = Int(parts[0])
        var bits = Int(parts[1])
        var depth = Int(parts[2])
        var hex = String("")
        if len(parts) > 3:
            hex = String(parts[3])
        var src = unhex(hex)
        var opts = Options.from_bits_truncate(bits)
        var out = String("## ") + String(li) + " mode=" + String(mode) + " opts=" + String(bits) + " depth=" + String(depth) + "\n"
        if mode == 0 or mode == 1:
            var d = 128 if mode == 0 else depth
            var r = parse_ext(src, opts, d)
            out += dump_refs(r.refdefs)
            out += dump_events(r.events)
        elif mode == 2:
            out += dump_events(parse_inline_only(src, opts))
        elif mode == 3:
            var rows = root_table_rows(src, opts, depth)
            for k in range(len(rows)):
                out += "ROW " + String(rows[k][0]) + ".." + String(rows[k][1]) + "\n"
        elif mode == 4:
            var r = parse_ext(src, opts)
            out += dump_events(parse_inline(to_bytes(src), opts, r.refdefs))
        print(out, end="")
