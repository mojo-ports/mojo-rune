from rune_font.cmap import Cmap
from rune_font.hangul_glyphinfo import preprocess_hangul_glyphinfo
from rune_font.otl import GlyphInfo


def pu16(mut out: List[UInt8], value: Int):
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def pu32(mut out: List[UInt8], value: Int):
    pu16(out, value >> 16)
    pu16(out, value)


def main() raises:
    var data = List[UInt8]()
    pu16(data, 0); pu16(data, 1); pu16(data, 3); pu16(data, 10); pu32(data, 12)
    pu16(data, 12); pu16(data, 0); pu32(data, 64); pu32(data, 0); pu32(data, 4)
    for cp in [0x1107, 0x1165, 0x11BB, 0xBC98]:
        pu32(data, cp); pu32(data, cp); pu32(data, cp)
    var cmap = Cmap(data^)
    var glyphs = List[GlyphInfo]()
    for i, cp in enumerate([0x1107, 0x1165, 0x11BB]):
        var glyph = GlyphInfo(UInt16(100 + i), UInt32(i * 3))
        glyph.codepoint = UInt32(cp)
        glyph.mask = UInt32(1 << i)
        glyph.x_advance = Float32(40 + i)
        glyphs.append(glyph)
    preprocess_hangul_glyphinfo(cmap, glyphs, 3)
    var slot = glyphs[0]
    print(
        String(slot.codepoint) + ":" + String(Int(slot.gid)) + ":"
        + String(Int(slot.cluster)) + ":" + String(Int(slot.mask))
    )
