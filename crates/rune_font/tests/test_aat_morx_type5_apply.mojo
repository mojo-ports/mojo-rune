"""Focused standalone tests for morx type-5 insertion execution."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.aat_morx_type5_apply import aat_morx_type5_apply
from rune_font.otl import GlyphInfo

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def type5_body(flags: Int = 0x21, current: Int = 1, marked: Int = 0) -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 20); pu32(body, 30); pu32(body, 42); pu32(body, 66)
    pu16(body, 8); pu16(body, 1); pu16(body, 2); pu16(body, 2); pu16(body, 2)
    for index in [0, 0, 1, 0, 0, 2]: pu16(body, index)
    for value in [0, 0, 0xFFFF, 0xFFFF, 1, 0x8000, 0xFFFF, 0xFFFF, 1, flags, current, marked]:
        pu16(body, value)
    pu16(body, 8); pu16(body, 9)
    return body^

def test_morx_type5_inserts_at_mark_and_current() raises:
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(1, 10)); glyphs.append(GlyphInfo(2, 20))
    var budget = UInt32(20)
    var result = aat_morx_type5_apply(Span(type5_body()), glyphs, 10, budget)
    assert_false(result.expansion_limit_exceeded)
    assert_equal(Int(result.budget_left), 17)
    assert_equal(len(glyphs), 4)
    assert_equal(Int(glyphs[0].gid), 1); assert_equal(Int(glyphs[1].gid), 8)
    assert_equal(Int(glyphs[2].gid), 2); assert_equal(Int(glyphs[3].gid), 9)
    assert_equal(Int(glyphs[1].cluster), 10); assert_equal(Int(glyphs[3].cluster), 20)
    assert_true(glyphs[1].substituted); assert_true(glyphs[3].substituted)

def test_morx_type5_reports_expansion_limit_with_partial_edits() raises:
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(1, 10)); glyphs.append(GlyphInfo(2, 20))
    var budget = UInt32(20)
    var result = aat_morx_type5_apply(Span(type5_body()), glyphs, 3, budget)
    assert_true(result.expansion_limit_exceeded)
    assert_equal(len(glyphs), 3)
    assert_equal(Int(glyphs[1].gid), 8)

def test_morx_type5_ignores_invalid_body() raises:
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(1, 10)); glyphs.append(GlyphInfo(2, 20))
    var body = List[UInt8](length=19, fill=0)
    var budget = UInt32(20)
    var result = aat_morx_type5_apply(Span(body), glyphs, 10, budget)
    assert_false(result.expansion_limit_exceeded)
    assert_equal(len(glyphs), 2)
    assert_equal(Int(glyphs[0].gid), 1)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
