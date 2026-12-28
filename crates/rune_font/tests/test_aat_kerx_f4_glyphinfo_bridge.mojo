"""Exercise format-4 anchor attachment through the production GlyphInfo bridge."""

from std.testing import TestSuite, assert_equal

from rune_font.aat_kerx_glyphinfo import aat_kerx_apply_glyphinfo
from rune_font.be import Tag
from rune_font.otl import GlyphInfo
from rune_font.sfnt import FontRef


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def pi16(mut out: List[UInt8], value: Int):
    pu16(out, value & 0xFFFF)


def make_min_font() -> List[UInt8]:
    var font = List[UInt8]()
    pu32(font, 0x00010000)
    pu16(font, 1)
    pu16(font, 0); pu16(font, 0); pu16(font, 0)
    pu32(font, Int(Tag.new("head").to_u32()))
    pu32(font, 0)
    pu32(font, 28)
    pu32(font, 54)
    for _ in range(54):
        font.append(0)
    return font^


def make_kerx_format4() -> List[UInt8]:
    var body = List[UInt8]()
    pu32(body, 3)
    pu32(body, 20)
    pu32(body, 28)
    pu32(body, 34)
    pu32(body, 0x40000034)
    pu16(body, 0); pu16(body, 1); pu16(body, 1); pu16(body, 2)
    pu16(body, 0); pu16(body, 1); pu16(body, 2)
    pu16(body, 0); pu16(body, 0); pu16(body, 0xFFFF)
    pu16(body, 0); pu16(body, 0x8000); pu16(body, 0xFFFF)
    pu16(body, 0); pu16(body, 0); pu16(body, 0)
    pu16(body, 0); pu16(body, 0)
    var kerx = List[UInt8]()
    pu16(kerx, 2); pu16(kerx, 0); pu32(kerx, 1)
    pu32(kerx, 12 + len(body)); pu32(kerx, 4); pu32(kerx, 0)
    for byte in body:
        kerx.append(byte)
    return kerx^


def make_ankr() -> List[UInt8]:
    var ankr = List[UInt8]()
    pu16(ankr, 0); pu16(ankr, 0); pu32(ankr, 12); pu32(ankr, 20)
    pu16(ankr, 0); pu16(ankr, 0); pu16(ankr, 0); pu16(ankr, 8)
    pu32(ankr, 1); pi16(ankr, 10); pi16(ankr, 20)
    pu32(ankr, 1); pi16(ankr, 3); pi16(ankr, 5)
    return ankr^


def test_format4_ankr_attachments_survive_glyphinfo_bridge() raises:
    var font_bytes = make_min_font()
    var font = FontRef(font_bytes^)
    var glyphs = List[GlyphInfo]()
    var mark = GlyphInfo(1, 7)
    mark.x_advance = 500
    glyphs.append(mark)
    var current = GlyphInfo(2, 9)
    current.x_advance = 450
    glyphs.append(current)
    var enabled = List[UInt32]()
    enabled.append(7)
    enabled.append(9)
    var kerx = make_kerx_format4()
    var ankr = make_ankr()
    var budget = UInt32(64)

    aat_kerx_apply_glyphinfo(
        Span(kerx), Span(ankr), font, List[Int16](), False, Span(enabled), glyphs, budget
    )

    # Rust's kerx_formats_0_1_2_4_6_and_ankr fixture resolves these anchors to (7, 15).
    assert_equal(glyphs[1].x_advance, 450.0)
    assert_equal(glyphs[1].x_offset, 7.0)
    assert_equal(glyphs[1].y_offset, 15.0)
    assert_equal(Int(glyphs[1].attach_type), 2)
    assert_equal(Int(glyphs[1].attach_chain), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
