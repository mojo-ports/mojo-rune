# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/bidi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #9 conformance over Unicode 17.0.0 BidiTest.txt and BidiCharacterTest.txt. Like the
UCD suites in rune_unicode, it reads the files from the directory named by `RUNE_UCD_DIR` and
passes trivially when it is unset. Upstream has no test that reads these files, so the check
against the Rust function is the golden in golden/bidi_conformance (run.sh, diff 0); this test
checks the official expected levels, paragraph levels and visual order.

Run: `RUNE_UCD_DIR=<dir> pixi run mojo run --Werror --fp-mode contract=off -I crates tests/test_bidi_conformance.mojo`.
"""
from std.os import getenv
from std.testing import assert_equal, TestSuite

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
    raise Error("unknown bidi class " + name)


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


def ucd_dir() -> String:
    return getenv("RUNE_UCD_DIR")


def int_list(line: String) raises -> List[Int]:
    """Whitespace-separated integers; `x` becomes -1 (removed by X9)."""
    var out = List[Int]()
    for t in String(line).split():
        if String(t) == "x":
            out.append(-1)
        else:
            out.append(atol(String(t)))
    return out^


def check_case(
    mut r: BidiResolver,
    exp_levels: List[Int],
    exp_order: List[Int],
    mut fails: Int,
    mut first_fail: String,
    where: String,
):
    """Compares the resolved levels of the non-removed characters and their visual order."""
    var n = len(exp_levels)
    var ok = len(r.levels) == n
    var idx = List[Int]()
    var sub = List[BidiLevel]()
    if ok:
        for i in range(n):
            if exp_levels[i] == -1:
                continue
            if Int(r.levels[i].to_u8()) != exp_levels[i]:
                ok = False
            idx.append(i)
            sub.append(r.levels[i])
    if ok:
        var order = reorder_visual(sub)
        if len(order) != len(exp_order):
            ok = False
        else:
            for k in range(len(order)):
                if idx[order[k]] != exp_order[k]:
                    ok = False
    if not ok:
        fails += 1
        if first_fail.byte_length() == 0:
            first_fail = where


def test_bidi_conformance_ucd() raises:
    var dir = ucd_dir()
    if dir.byte_length() == 0:
        return

    var r = BidiResolver()
    var fails = 0
    var cases = 0
    var first_fail = String()

    # BidiTest.txt: `@Levels:` and `@Reorder:` headers, then `classes; bitset` lines.
    var text = open(dir + "/BidiTest.txt", "r").read()
    var exp_levels = List[Int]()
    var exp_order = List[Int]()
    var lineno = 0
    for raw in text.split("\n"):
        lineno += 1
        var line = String(raw)
        if line.startswith("@Levels:"):
            exp_levels = int_list(String(line[byte=8:]))
            continue
        if line.startswith("@Reorder:"):
            exp_order = int_list(String(line[byte=9:]))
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
            chars.append(BidiChar(rep_cp(c), class_of(c), BidiMirroringGlyph(Optional[UInt32](), False, BidiPairedBracketType.None_)))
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
            cases += 1
            check_case(r, exp_levels, exp_order, fails, first_fail, "BidiTest line " + String(lineno))

    var bidi_test_fails = fails
    print("BidiTest.txt cases:", cases, "fail:", bidi_test_fails)

    # BidiCharacterTest.txt: code points; direction; paragraph level; levels; order.
    var ctext = open(dir + "/BidiCharacterTest.txt", "r").read()
    var ccases = 0
    lineno = 0
    for raw in ctext.split("\n"):
        lineno += 1
        var line = String(raw)
        if line.byte_length() == 0 or line.startswith("#"):
            continue
        var f = line.split(";")
        if len(f) < 5:
            continue
        ccases += 1
        var chars = List[BidiChar]()
        for c in String(f[0]).split():
            chars.append(bidi_char(UInt32(atol(String(c), 16))))
        var d = atol(String(f[1]).strip())
        var base = BaseDirection.Auto
        if d == 0:
            base = BaseDirection.Ltr
        elif d == 1:
            base = BaseDirection.Rtl
        r.resolve(chars, base, False)
        var plevel = atol(String(f[2]).strip())
        var before = fails
        if Int(r.base_level().to_u8()) != plevel:
            fails += 1
        check_case(r, int_list(String(f[3])), int_list(String(f[4])), fails, first_fail, "BidiCharacterTest line " + String(lineno))
        if fails != before and first_fail.byte_length() == 0:
            first_fail = "BidiCharacterTest line " + String(lineno)

    print("BidiCharacterTest.txt cases:", ccases, "fail:", fails - bidi_test_fails)
    if first_fail.byte_length() > 0:
        print("first failure:", first_fail)
    assert_equal(fails, 0, "bidi conformance failures")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
