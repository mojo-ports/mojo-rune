# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/common/mod.rs (synthetic sfnt builder)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, TestSuite
from rune_font.sfnt import FontRef, face_count
from rune_font.be import *


def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def tag_bytes(mut o: List[UInt8], s: String):
    for i in range(4):
        o.append(s.as_bytes()[i])


def pad4(mut o: List[UInt8]):
    while len(o) % 4 != 0:
        o.append(0)


def build_font() -> List[UInt8]:
    var head = List[UInt8](length=54, fill=0)
    head[18] = 0x03
    head[19] = 0xE8
    var hhea = List[UInt8](length=36, fill=0)
    hhea[35] = 3
    var maxp = List[UInt8]()
    pu32(maxp, 0x5000)
    pu16(maxp, 3)
    var hmtx = List[UInt8]()
    for i in range(3):
        pu16(hmtx, 600 + i * 100)
        pu16(hmtx, 10)
    var sub12 = List[UInt8]()
    pu16(sub12, 12)
    pu16(sub12, 0)
    pu32(sub12, 16 + 2 * 12)
    pu32(sub12, 0)
    pu32(sub12, 2)
    pu32(sub12, 65)
    pu32(sub12, 65)
    pu32(sub12, 1)
    pu32(sub12, 0x1F600)
    pu32(sub12, 0x1F600)
    pu32(sub12, 2)
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    cmap += sub12^
    var names = List[String]()
    names.append("cmap")
    names.append("head")
    names.append("hhea")
    names.append("hmtx")
    names.append("maxp")
    var tabs = List[List[UInt8]]()
    tabs.append(cmap^)
    tabs.append(head^)
    tabs.append(hhea^)
    tabs.append(hmtx^)
    tabs.append(maxp^)
    var out = List[UInt8]()
    pu32(out, 0x00010000)
    pu16(out, 5)
    pu16(out, 0)
    pu16(out, 0)
    pu16(out, 0)
    var off = 12 + 5 * 16
    for i in range(5):
        tag_bytes(out, names[i])
        pu32(out, 0)
        pu32(out, off)
        pu32(out, len(tabs[i]))
        off += (len(tabs[i]) + 3) & ~3
    for i in range(5):
        out += tabs[i].copy()
        pad4(out)
    return out^


def test_synthetic_font_basics() raises:
    var data = build_font()
    assert_equal(Int(face_count(data)), 1)
    var font = FontRef(data^, 0)
    assert_equal(Int(font.head().units_per_em), 1000)
    var cm = font.cmap()
    assert_equal(Int(cm.map_codepoint(65).value()), 1)
    assert_equal(Int(cm.map_codepoint(0x1F600).value()), 2)
    assert_true(not cm.map_codepoint(66))
    assert_equal(Int(font.advance_width(1).value()), 700)
    assert_equal(Int(font.advance_width(2).value()), 800)
    assert_true(not font.advance_width(3))


def test_truncated_font_fails() raises:
    var data = build_font()
    var short = List[UInt8]()
    for i in range(20):
        short.append(data[i])
    var failed = False
    try:
        _ = FontRef(short^, 0)
    except:
        failed = True
    assert_true(failed)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
