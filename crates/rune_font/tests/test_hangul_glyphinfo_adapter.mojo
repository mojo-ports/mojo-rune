from std.testing import TestSuite, assert_equal

from rune_font.cmap import Cmap
from rune_font.hangul_glyphinfo import preprocess_hangul_glyphinfo
from rune_font.otl import GlyphInfo


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def test_decomposed_beoss_composes_through_glyphinfo_adapter() raises:
    # Format 12 groups map the three Jamo and composed U+BC98 to their codepoints.
    var cmap_data = List[UInt8]()
    pu16(cmap_data, 0)
    pu16(cmap_data, 1)
    pu16(cmap_data, 3)
    pu16(cmap_data, 10)
    pu32(cmap_data, 12)
    pu16(cmap_data, 12)
    pu16(cmap_data, 0)
    pu32(cmap_data, 64)
    pu32(cmap_data, 0)
    pu32(cmap_data, 4)
    for cp in [0x1107, 0x1165, 0x11BB, 0xBC98]:
        pu32(cmap_data, cp)
        pu32(cmap_data, cp)
        pu32(cmap_data, cp)
    var cmap = Cmap(cmap_data^)

    var glyphs = List[GlyphInfo]()
    for i, cp in enumerate([0x1107, 0x1165, 0x11BB]):
        var glyph = GlyphInfo(UInt16(100 + i), UInt32(i * 3))
        glyph.codepoint = UInt32(cp)
        glyph.mask = UInt32(1 << i)
        glyph.x_advance = Float32(40 + i)
        glyph.feat_mask = UInt64(0x1234)
        glyphs.append(glyph)

    preprocess_hangul_glyphinfo(cmap, glyphs, 3)

    assert_equal(len(glyphs), 1)
    assert_equal(Int(glyphs[0].codepoint), 0xBC98)
    assert_equal(Int(glyphs[0].gid), 0xBC98)
    assert_equal(Int(glyphs[0].cluster), 0)
    assert_equal(Int(glyphs[0].mask), (1 << 30) | 1)
    assert_equal(glyphs[0].x_advance, 40.0)
    assert_equal(Int(glyphs[0].feat_mask), 0x1234)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
