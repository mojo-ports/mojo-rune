# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/whitespace.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden runner for whitespace collapsing: lines of hex code points."""
from std.sys import argv

from rune_unicode.utf8 import decode_all, encode_all
from rune_text.whitespace import collapse_whitespace, is_whitespace_collapsed


def hex2(v: UInt32) -> String:
    var digits = "0123456789ABCDEF"
    if v == 0:
        return "0"
    var x = v
    var rev = List[String]()
    while x > 0:
        var d = Int(x & 15)
        rev.append(String(digits[byte=d]))
        x >>= 4
    var out = String()
    for i in range(len(rev) - 1, -1, -1):
        out += rev[i]
    return out^


def main() raises:
    var text = open(String(argv()[1]), "r").read()
    var out = String()
    var lines = text.split("\n")
    for li in range(len(lines) - 1):  # last element is the empty tail
        var line = lines[li]
        var cps = List[UInt32]()
        for p in line.split(" "):
            if p.byte_length() > 0:
                cps.append(UInt32(atol(p, 16)))
        var s = encode_all(cps)
        var c = decode_all(collapse_whitespace(s))
        out += String(1 if is_whitespace_collapsed(s) else 0)
        for i in range(len(c)):
            out += " " + hex2(c[i])
        out += "\n"
    print(out, end="")
