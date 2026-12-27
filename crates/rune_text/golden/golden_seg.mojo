# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden runner for the segmenters: argv[1] lines of hex scalars; prints OS `words`, `word_ends`,
grapheme boundaries and line-break boundaries (4 strictness x 3 word options x ja_zh) in the format
of the Rust scratch crate (`step38b/src/bin/seg.rs`)."""
from std.sys import argv

from rune_unicode.utf8 import encode_all
from rune_unicode.grapheme import grapheme_boundaries
from rune_unicode.linebreak import (
    LineBreakOptions, LineBreakStrictness, LineBreakWordOption, line_break_boundaries,
)
from rune_text.segmenter_os import OsSegmenter, words_os, word_ends_os


def j(v: List[Int]) -> String:
    var s = String()
    for i in range(len(v)):
        if i > 0:
            s += ","
        s += String(v[i])
    return s


def main() raises:
    var text = open(String(argv()[1]), "r").read()
    var seg = OsSegmenter(False)
    var res = String()
    var strict = [LineBreakStrictness.Normal, LineBreakStrictness.Loose, LineBreakStrictness.Strict, LineBreakStrictness.Anywhere]
    var wopts = [LineBreakWordOption.Normal, LineBreakWordOption.BreakAll, LineBreakWordOption.KeepAll]
    var lines = text.split("\n")
    for li in range(len(lines) - 1):
        var line = lines[li]
        var cps = List[UInt32]()
        for p in line.split(" "):
            if p.byte_length() > 0:
                cps.append(UInt32(atol(p, 16)))
        var s = encode_all(cps)
        res += "W " + j(words_os(seg, s)) + "\n"
        res += "E " + j(word_ends_os(seg, s)) + "\n"
        res += "G " + j(grapheme_boundaries(s)) + "\n"
        res += "L"
        for a in range(4):
            for b in range(3):
                for c in range(2):
                    res += " " + j(line_break_boundaries(s, LineBreakOptions(strict[a], wopts[b], c == 1))) + "|"
        res += "\n"
    print(res, end="")
