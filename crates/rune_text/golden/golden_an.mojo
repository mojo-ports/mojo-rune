# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden runner for the analyzer: argv[1] is the corpus, output is the Rust scratch crate's text."""
from std.sys import argv

from rune_text_types.engine_types import BaseDirection
from rune_unicode.utf8 import encode_all
from rune_text.analyze_core import (
    Analyzer, Analysis, AnalysisMode, LineBreakConfig, LineBreakStrictness,
    WordBreakMode, NoWrapRange,
)
from rune_text.analyze import analyze
from rune_text.bidi_unicode import Whitespace, EmojiSegmentationCategory


def ws_name(w: Whitespace) -> String:
    if w == Whitespace.Space:
        return "Space"
    if w == Whitespace.NoBreakSpace:
        return "NoBreakSpace"
    if w == Whitespace.IdeographicSpace:
        return "IdeographicSpace"
    if w == Whitespace.OtherSpaceSeparator:
        return "OtherSpaceSeparator"
    if w == Whitespace.Tab:
        return "Tab"
    if w == Whitespace.Newline:
        return "Newline"
    if w == Whitespace.ControlWhitespace:
        return "ControlWhitespace"
    return "None"


def em_name(e: EmojiSegmentationCategory) -> String:
    if e == EmojiSegmentationCategory.Emoji:
        return "Emoji"
    if e == EmojiSegmentationCategory.EmojiPresentation:
        return "EmojiPresentation"
    if e == EmojiSegmentationCategory.EmojiModifier:
        return "EmojiModifier"
    if e == EmojiSegmentationCategory.EmojiModifierBase:
        return "EmojiModifierBase"
    if e == EmojiSegmentationCategory.KeycapBase:
        return "KeycapBase"
    if e == EmojiSegmentationCategory.KeycapEnd:
        return "KeycapEnd"
    if e == EmojiSegmentationCategory.TagBase:
        return "TagBase"
    if e == EmojiSegmentationCategory.TagSpec:
        return "TagSpec"
    if e == EmojiSegmentationCategory.TagEnd:
        return "TagEnd"
    if e == EmojiSegmentationCategory.RegionalIndicator:
        return "RegionalIndicator"
    if e == EmojiSegmentationCategory.Vs15:
        return "Vs15"
    if e == EmojiSegmentationCategory.Vs16:
        return "Vs16"
    if e == EmojiSegmentationCategory.Zwj:
        return "Zwj"
    return "Other"


def hex_upper(v: Int) -> String:
    if v == 0:
        return "0"
    var digits = "0123456789ABCDEF"
    var r = String()
    var x = v
    while x > 0:
        var piece = String(digits[byte= x & 15])
        piece += r
        r = piece^
        x >>= 4
    return r


def main() raises:
    var text = open(String(argv()[1]), "r").read()
    var an = Analyzer()
    var out = Analysis()
    var res = String()
    for line in text.split("\n"):
        if line.byte_length() == 0:
            continue
        var p = line.split(" ")
        var dir = BaseDirection.Rtl
        if p[0] == "A":
            dir = BaseDirection.Auto
        elif p[0] == "L":
            dir = BaseDirection.Ltr
        var mode = AnalysisMode(p[1] == "1", p[2] == "1")
        var st = LineBreakStrictness.Anywhere
        if p[3] == "N":
            st = LineBreakStrictness.Normal
        elif p[3] == "L":
            st = LineBreakStrictness.Loose
        elif p[3] == "S":
            st = LineBreakStrictness.Strict
        var wb = WordBreakMode.KeepAll
        if p[4] == "N":
            wb = WordBreakMode.Normal
        elif p[4] == "B":
            wb = WordBreakMode.BreakAll
        var lb = LineBreakConfig(st, wb, p[5] == "1")
        var ranges = List[NoWrapRange]()
        if p[6] != "_":
            for r in p[6].split(","):
                var q = r.split("-")
                ranges.append(NoWrapRange(Int(atol(q[0])), Int(atol(q[1]))))
        var cps = List[UInt32]()
        for k in range(7, len(p)):
            if p[k].byte_length() > 0:
                cps.append(UInt32(atol(p[k], 16)))
        analyze(an, encode_all(cps), dir, mode, lb, ranges, out)
        var o = String()
        for i in range(len(out.info)):
            var ci = out.info[i]
            o += ci.script.iso15924_tag() + "/" + ws_name(ci.whitespace) + "/" + em_name(ci.emoji_cat) + "/" + hex_upper(Int(ci.flags)) + " "
        o += "| L "
        for i in range(len(out.levels)):
            if i > 0:
                o += ","
            o += String(Int(out.levels[i].value))
        o += " | P " + String(Int(out.paragraph_level.value))
        o += " | PL ["
        for i in range(len(out.para_levels)):
            if i > 0:
                o += ", "
            o += "(" + String(Int(out.para_levels[i].start)) + ", " + String(Int(out.para_levels[i].level.value)) + ")"
        o += "] | PB ["
        for i in range(len(out.para_byte_levels)):
            if i > 0:
                o += ", "
            o += "(" + String(Int(out.para_byte_levels[i].start)) + ", " + String(Int(out.para_byte_levels[i].level.value)) + ")"
        o += "] | A " + ("true" if out.is_plain_ascii else "false")
        res += o + "\n"
    print(res, end="")
