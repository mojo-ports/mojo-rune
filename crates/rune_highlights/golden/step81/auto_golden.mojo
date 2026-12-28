# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints Lang::AUTO token runs for every file listed in a list file, in the same text format as the
scratch Rust driver (`F <index>` then `start end token_index` per run)."""

from std.pathlib import Path

from rune_highlights.auto.mod import highlight_auto

comptime LIST = "scratch/step81/corpus/list.txt"


def main() raises:
    var names = Path(LIST).read_text().split("\n")
    var out = String()
    var idx = 0
    for name in names:
        if name.byte_length() == 0:
            continue
        var src = Path(String(name)).read_bytes()
        out += "F " + String(idx) + "\n"
        var runs = highlight_auto(src)
        for r in runs:
            out += String(r.start) + " " + String(r.end) + " " + String(Int(r.token.id)) + "\n"
        idx += 1
    print(out, end="")
