# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`expected.txt` in this directory) for the Vorbis tables.

Usage (from the repo root):
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/vorbis_tables/tables_golden.mojo > scratch/vt_mojo.txt
  diff crates/rune_audio/golden/vorbis_tables/expected.txt <that file>
"""

from std.memory import bitcast

from rune_audio.vorbis.tables import floor1_fromdb_inverse, floor1_ranges


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def main() raises:
    var out = String()
    var table = floor1_fromdb_inverse()
    for i in range(len(table)):
        out += "fromdb " + String(i) + " " + hex8(bitcast[DType.uint32](table[i])) + "\n"
    var ranges = floor1_ranges()
    for i in range(len(ranges)):
        out += "ranges " + String(i) + " " + String(ranges[i]) + "\n"
    print(out, end="")
