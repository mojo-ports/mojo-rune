from std.testing import assert_equal, TestSuite
from rune_font.otl import GlyphInfo
from rune_font.use_syllable import find_use_syllables


def test_standard_and_broken_syllable_tags() raises:
    var glyphs: List[GlyphInfo] = [
        GlyphInfo(1, 0), GlyphInfo(2, 1), GlyphInfo(3, 2),
    ]
    glyphs[0].codepoint = 0x0915
    glyphs[0].indic_cat = 1
    glyphs[1].codepoint = 0x093F
    glyphs[1].indic_cat = 22
    glyphs[2].codepoint = 0x0301
    glyphs[2].indic_cat = 31
    var broken = find_use_syllables(Span(glyphs))
    assert_equal(broken, True)
    assert_equal(glyphs[0].syllable, UInt8(0x13))
    assert_equal(glyphs[1].syllable, UInt8(0x13))
    assert_equal(glyphs[2].syllable, UInt8(0x28))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
