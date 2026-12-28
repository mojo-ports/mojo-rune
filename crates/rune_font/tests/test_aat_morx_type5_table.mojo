"""Focused tests for the bounded morx type-5 table wrapper."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.aat_morx_type5_table import aat_morx_type5_table_supported, aat_morx_apply_type5_table
from rune_font.otl import GlyphInfo

def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF)); out.append(UInt8(value & 0xFF))

def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16); pu16(out, value)

def append(mut out: List[UInt8], data: List[UInt8]):
    for byte in data: out.append(byte)

def make_table(kind: Int = 5, feature_count: Int = 0, subflags: Int = 1) -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3); pu32(body, 20); pu32(body, 30); pu32(body, 42); pu32(body, 66)
    pu16(body, 8); pu16(body, 1); pu16(body, 2); pu16(body, 2); pu16(body, 2)
    for index in [0, 0, 1, 0, 0, 2]: pu16(body, index)
    for value in [0, 0, 0xFFFF, 0xFFFF, 1, 0x8000, 0xFFFF, 0xFFFF, 1, 0x21, 1, 0]: pu16(body, value)
    pu16(body, 8); pu16(body, 9)
    var sub = List[UInt8]()
    pu32(sub, 12 + len(body)); pu32(sub, kind); pu32(sub, subflags); append(sub, body)
    var chain = List[UInt8]()
    pu32(chain, 1); pu32(chain, 16 + feature_count * 12 + len(sub)); pu32(chain, feature_count); pu32(chain, 1)
    for _ in range(feature_count * 3): pu32(chain, 0)
    append(chain, sub)
    var table = List[UInt8]()
    pu16(table, 2); pu16(table, 0); pu32(table, 1); append(table, chain)
    return table^

def glyph_pair() -> List[GlyphInfo]:
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(1, 10)); glyphs.append(GlyphInfo(2, 20))
    return glyphs^

def test_type5_table_supported_and_applied() raises:
    var table = make_table()
    assert_true(aat_morx_type5_table_supported(Span(table), False))
    var glyphs = glyph_pair(); var budget = UInt32(20)
    var result = aat_morx_apply_type5_table(Span(table), False, glyphs, 10, budget)
    assert_true(result.supported); assert_false(result.expansion_limit_exceeded)
    assert_equal(len(glyphs), 4)
    assert_equal(Int(glyphs[1].gid), 8); assert_equal(Int(glyphs[3].gid), 9)

def test_type5_table_rejects_other_types_and_feature_records_without_mutation() raises:
    var wrong = make_table(4)
    var glyphs = glyph_pair(); var budget = UInt32(20)
    var result = aat_morx_apply_type5_table(Span(wrong), False, glyphs, 10, budget)
    assert_false(result.supported); assert_equal(Int(glyphs[0].gid), 1); assert_equal(Int(glyphs[1].gid), 2)
    var featured = make_table(5, 1)
    var other = glyph_pair(); var budget2 = UInt32(20)
    var unsupported = aat_morx_apply_type5_table(Span(featured), False, other, 10, budget2)
    assert_false(unsupported.supported); assert_equal(len(other), 2)

def test_type5_table_reports_expansion_limit() raises:
    var table = make_table()
    var glyphs = glyph_pair(); var budget = UInt32(20)
    var result = aat_morx_apply_type5_table(Span(table), False, glyphs, 3, budget)
    assert_true(result.supported); assert_true(result.expansion_limit_exceeded)
    assert_equal(len(glyphs), 3)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
