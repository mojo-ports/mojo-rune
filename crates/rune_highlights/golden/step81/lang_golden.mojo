# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/lib.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints token runs for every `<lang>\t<path>` line of a list file, in the same text format as the scratch
Rust driver: `F <index> <lang>` then `start end token_index` per run. Shares one Highlighter, as the Rust does."""

from std.pathlib import Path

from rune_highlights.lib import Highlighter, lang_from_name

comptime LIST = "scratch/step81/corpus/lang_list.txt"


def main() raises:
    var lines = Path(LIST).read_text().split("\n")
    var out = String()
    var h = Highlighter()
    var idx = 0
    for line in lines:
        if line.byte_length() == 0:
            continue
        var parts = line.split("\t")
        var lang_name = String(parts[0])
        var lang = lang_from_name(lang_name).value()
        var src = Path(String(parts[1])).read_bytes()
        out += "F " + String(idx) + " " + lang_name + "\n"
        var runs = h.highlight(lang, src)
        for r in runs:
            out += String(r.start) + " " + String(r.end) + " " + String(Int(r.token.id)) + "\n"
        idx += 1
    print(out, end="")
