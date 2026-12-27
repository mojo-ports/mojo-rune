# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/normalize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.sys import argv
from rune_font.gpos import Direction
from rune_font.shape_buffer import guess_script_direction_cps


def parse_hex(s: String) -> UInt32:
    var v: UInt32 = 0
    for b in s.as_bytes():
        v = (v << 4) | (UInt32(b - 48) if b <= 57 else UInt32(b - 97 + 10))
    return v


def main() raises:
    var args = argv()
    var src = open(String(args[1]), "r").read()
    var lines = src.split("\n")
    for i in range(len(lines)):
        if i == len(lines) - 1 and lines[i].byte_length() == 0:
            continue
        var cps = List[UInt32]()
        for part in String(lines[i]).split(" "):
            if part.byte_length() > 0:
                cps.append(parse_hex(String(part)))
        var r = guess_script_direction_cps(cps)
        print(r[0].to_string() + " " + ("R" if r[1] == Direction.Rtl else "L"))
