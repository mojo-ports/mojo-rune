# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden harness: reads `name<TAB>hex` WOFF2 inputs and prints the same text as the Rust driver
(scratchpad/step66/rs2). `real_*` results are also written to `<outdir>/<name>.sfnt`.
Run: `pixi run mojo run --Werror -I brotli brotli/woff2_golden.mojo <corpus.txt> [outdir]`."""

from std.pathlib import Path
from std.sys import argv

from rune_text_fonts.woff2_decode import decode_woff2_with_limit


def fnv(d: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xCBF29CE484222325
    for i in range(len(d)):
        h ^= UInt64(d[i])
        h = h * 0x100000001B3
    return h


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var s = String("")
    for i in range(16):
        var nib = Int((v >> UInt64(60 - 4 * i)) & 0xF)
        s += digits[byte=nib]
    return s


def hv(c: UInt8) -> Int:
    return Int((c & 0xF) + 9 * (c >> 6))


def run(input: List[UInt8], limit: Int, mut out_len: Int, mut ok: Bool, mut data: List[UInt8]) -> String:
    try:
        var v = decode_woff2_with_limit(input, limit)
        out_len = len(v)
        ok = True
        var s = "OK " + String(len(v)) + " " + hex16(fnv(v))
        data = v^
        return s
    except e:
        ok = False
        return "ERR " + String(e)


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
    var outdir = String("")
    if len(args) > 2:
        outdir = String(args[2])
    var tb = text.as_bytes()
    var out = String("")
    var pos = 0
    while pos < len(tb):
        var eol = pos
        while eol < len(tb) and tb[eol] != 10:
            eol += 1
        var tab = pos
        while tab < eol and tb[tab] != 9:
            tab += 1
        if eol == pos:
            pos = eol + 1
            continue
        var name = String(StringSpan(unsafe_from_utf8=tb[pos:tab]))
        var nh = (eol - tab - 1) // 2
        var input = List[UInt8](capacity=nh)
        for i in range(nh):
            input.append(UInt8((hv(tb[tab + 1 + 2 * i]) << 4) | hv(tb[tab + 2 + 2 * i])))
        pos = eol + 1

        var n1 = 0
        var ok1 = False
        var data1 = List[UInt8]()
        var r1 = run(input, 64 * 1024 * 1024, n1, ok1, data1)
        var l2 = n1 // 2 if ok1 else 70_000
        var l3 = n1 if ok1 else 1 << 20
        var l4 = n1 - 1 if ok1 else 100
        if ok1 and name.startswith("real_") and outdir.byte_length() > 0:
            Path(outdir + "/" + name + ".sfnt").write_bytes(data1)
        var d = List[UInt8]()
        var n = 0
        var ok = False
        var r2 = run(input, l2, n, ok, d)
        var r3 = run(input, l3, n, ok, d)
        var r4 = run(input, l4, n, ok, d)
        out += name + " | " + r1 + " | " + r2 + " | " + r3 + " | " + r4 + "\n"
    print(out, end="")
