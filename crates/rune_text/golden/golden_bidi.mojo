# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/bidi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden runner: reads `corpus.txt` (argv[1]) lines `A|L|R hex...` and prints levels,
paragraph base levels and L2 visual order, same text format as the Rust scratch crate."""
from std.sys import argv

from rune_text_types.engine_types import BaseDirection
from rune_text.bidi import BidiResolver, BidiChar, bidi_char, reorder_visual


def main() raises:
    var path = String(argv()[1])
    var text = open(path, "r").read()
    var r = BidiResolver()
    var out = String()
    for line in text.split("\n"):
        if line.byte_length() == 0:
            continue
        var parts = line.split(" ")
        var base = BaseDirection.Rtl
        if parts[0] == "A":
            base = BaseDirection.Auto
        elif parts[0] == "L":
            base = BaseDirection.Ltr
        var cs = List[BidiChar]()
        for i in range(1, len(parts)):
            if parts[i].byte_length() == 0:
                continue
            cs.append(bidi_char(UInt32(atol(parts[i], 16))))
        r.resolve(cs, base, False)
        out += String(Int(r.base_level().to_u8())) + " |"
        for i in range(len(r.levels)):
            out += " " + String(Int(r.levels[i].to_u8()))
        out += " |"
        for i in range(len(r.para_base_levels)):
            out += (
                " "
                + String(Int(r.para_base_levels[i].start))
                + ":"
                + String(Int(r.para_base_levels[i].level.to_u8()))
            )
        out += " |"
        var order = reorder_visual(r.levels)
        for i in range(len(order)):
            out += " " + String(order[i])
        out += "\n"
    print(out, end="")
