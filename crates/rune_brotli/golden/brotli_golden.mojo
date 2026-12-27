# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden harness: reads `name<TAB>hex` lines and prints the same text as the Rust driver
(scratchpad/step66/rs). Run: `pixi run mojo run --Werror -I brotli brotli/brotli_golden.mojo <corpus.txt>`."""

from std.pathlib import Path
from std.sys import argv

from rune_brotli.brotli_decode import decompress, decompress_into, decompress_limit
from rune_brotli.brotli_error import INT_MAX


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


def main() raises:
    var args = argv()
    var text = Path(String(args[1])).read_text()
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
        var d: String
        var lim = 1000
        try:
            var v = decompress(input)
            lim = len(v) // 2
            d = "OK " + String(len(v)) + " " + hex16(fnv(v))
        except e:
            d = "ERR " + String(e)
        var l: String
        try:
            var v = decompress_limit(input, lim)
            l = "OK " + String(len(v)) + " " + hex16(fnv(v))
        except e:
            l = "ERR " + String(e)
        var o: List[UInt8] = [0xAA, 0x55, 0x01, 0x7F]
        var i: String
        try:
            var c = decompress_into(input, o, INT_MAX)
            i = "OK " + String(c) + " n=" + String(len(o)) + " " + hex16(fnv(o))
        except e:
            i = "ERR " + String(e) + " n=" + String(len(o)) + " " + hex16(fnv(o))
        out += name + " | " + d + " | " + l + " | " + i + "\n"
    print(out, end="")
