# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/bidi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the golden diff for the bidi conformance step (38.1). Reads BidiTest.txt and
BidiCharacterTest.txt from RUNE_UCD_DIR and prints the same lines as the Rust driver in this
directory (src/main.rs). Run through run.sh, which diffs the two outputs."""
from std.os import getenv

from rune_unicode.enums import BidiClass
from rune_unicode.bidi_data import BidiMirroringGlyph, BidiPairedBracketType
from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.bidi import BidiChar, BidiResolver, bidi_char, reorder_visual


def class_of(name: String) raises -> BidiClass:
    if name == "L":
        return BidiClass.LeftToRight
    if name == "R":
        return BidiClass.RightToLeft
    if name == "AL":
        return BidiClass.ArabicLetter
    if name == "EN":
        return BidiClass.EuropeanNumber
    if name == "ES":
        return BidiClass.EuropeanSeparator
    if name == "ET":
        return BidiClass.EuropeanTerminator
    if name == "AN":
        return BidiClass.ArabicNumber
    if name == "CS":
        return BidiClass.CommonSeparator
    if name == "NSM":
        return BidiClass.NonspacingMark
    if name == "BN":
        return BidiClass.BoundaryNeutral
    if name == "B":
        return BidiClass.ParagraphSeparator
    if name == "S":
        return BidiClass.SegmentSeparator
    if name == "WS":
        return BidiClass.WhiteSpace
    if name == "ON":
        return BidiClass.OtherNeutral
    if name == "LRE":
        return BidiClass.LeftToRightEmbedding
    if name == "LRO":
        return BidiClass.LeftToRightOverride
    if name == "RLE":
        return BidiClass.RightToLeftEmbedding
    if name == "RLO":
        return BidiClass.RightToLeftOverride
    if name == "PDF":
        return BidiClass.PopDirectionalFormat
    if name == "LRI":
        return BidiClass.LeftToRightIsolate
    if name == "RLI":
        return BidiClass.RightToLeftIsolate
    if name == "FSI":
        return BidiClass.FirstStrongIsolate
    if name == "PDI":
        return BidiClass.PopDirectionalIsolate
    raise Error("unknown class " + name)


def rep_cp(name: String) -> UInt32:
    """Representative code point for a class; the class itself comes from the file."""
    if name == "L":
        return 0x0041
    if name == "R":
        return 0x05D0
    if name == "AL":
        return 0x0627
    if name == "EN":
        return 0x0031
    if name == "ES":
        return 0x002B
    if name == "ET":
        return 0x0023
    if name == "AN":
        return 0x0660
    if name == "CS":
        return 0x002C
    if name == "NSM":
        return 0x0300
    if name == "BN":
        return 0x00AD
    if name == "B":
        return 0x2029
    if name == "S":
        return 0x0009
    if name == "WS":
        return 0x0020
    if name == "ON":
        return 0x0021
    if name == "LRE":
        return 0x202A
    if name == "LRO":
        return 0x202D
    if name == "RLE":
        return 0x202B
    if name == "RLO":
        return 0x202E
    if name == "PDF":
        return 0x202C
    if name == "LRI":
        return 0x2066
    if name == "RLI":
        return 0x2067
    if name == "FSI":
        return 0x2068
    return 0x2069


def no_bracket() -> BidiMirroringGlyph:
    return BidiMirroringGlyph(Optional[UInt32](), False, BidiPairedBracketType.None_)


def format_case(r: BidiResolver, removed: List[Bool]) raises -> String:
    """` L=<levels> O=<order>`; `x` for removed characters, order over the rest."""
    var n = len(removed)
    if len(r.levels) != n:
        raise Error("levels length mismatch")
    var s = String(" L=")
    for i in range(n):
        if i > 0:
            s += " "
        if removed[i]:
            s += "x"
        else:
            s += String(Int(r.levels[i].to_u8()))
    var sub = List[BidiLevel]()
    var idx = List[Int]()
    for i in range(n):
        if not removed[i]:
            sub.append(r.levels[i])
            idx.append(i)
    var order = reorder_visual(sub)
    s += " O="
    for k in range(len(order)):
        if k > 0:
            s += " "
        s += String(idx[order[k]])
    return s


def run_bidi_test(path: String, mut out: String) raises -> None:
    var text = open(path, "r").read()
    var removed = List[Bool]()
    var r = BidiResolver()
    var lineno = 0
    for raw in text.split("\n"):
        lineno += 1
        var line = String(raw)
        if line.startswith("@Levels:"):
            removed = List[Bool]()
            for t in String(line[byte=8:]).split():
                removed.append(String(t) == "x")
            continue
        if line.byte_length() == 0 or line.startswith("#") or line.startswith("@"):
            continue
        var parts = String(line.split("#")[0]).split(";")
        if len(parts) < 2:
            continue
        var types = List[String]()
        for t in String(parts[0]).split():
            types.append(String(t))
        var chars = List[BidiChar]()
        for c in types:
            chars.append(BidiChar(rep_cp(c), class_of(c), no_bracket()))
        var bits = atol(String(parts[1]).strip())
        for b in range(3):
            var mask = 1 << b
            if bits & mask == 0:
                continue
            var base = BaseDirection.Auto
            if mask == 2:
                base = BaseDirection.Ltr
            elif mask == 4:
                base = BaseDirection.Rtl
            r.resolve(chars, base, False)
            out += "BT " + String(lineno) + " " + String(mask) + format_case(r, removed) + "\n"


def run_char_test(path: String, mut out: String) raises -> None:
    var text = open(path, "r").read()
    var r = BidiResolver()
    var lineno = 0
    for raw in text.split("\n"):
        lineno += 1
        var line = String(raw)
        if line.byte_length() == 0 or line.startswith("#"):
            continue
        var f = line.split(";")
        if len(f) < 5:
            continue
        var chars = List[BidiChar]()
        for c in String(f[0]).split():
            chars.append(bidi_char(UInt32(atol(String(c), 16))))
        var d = atol(String(f[1]).strip())
        var base = BaseDirection.Auto
        if d == 0:
            base = BaseDirection.Ltr
        elif d == 1:
            base = BaseDirection.Rtl
        var removed = List[Bool]()
        for t in String(f[3]).split():
            removed.append(String(t) == "x")
        r.resolve(chars, base, False)
        var plevel = Int(r.base_level().to_u8())
        out += "BC " + String(lineno) + " P=" + String(plevel) + format_case(r, removed) + "\n"


def main() raises:
    var dir = getenv("RUNE_UCD_DIR")
    if dir.byte_length() == 0:
        raise Error("RUNE_UCD_DIR must name the UCD directory")
    var out = String()
    run_bidi_test(dir + "/BidiTest.txt", out)
    run_char_test(dir + "/BidiCharacterTest.txt", out)
    print(out, end="")
