from rune_font.otl import GlyphInfo
from rune_font.use_reorder_layout import reorder_use_layout_slots


def main():
    var glyphs: List[GlyphInfo] = [GlyphInfo(1, 10), GlyphInfo(2, 7)]
    glyphs[0].codepoint = 0x61
    glyphs[0].indic_cat = 1
    glyphs[0].syllable = 0x13
    glyphs[1].codepoint = 0x62
    glyphs[1].indic_cat = 22
    glyphs[1].syllable = 0x13
    reorder_use_layout_slots(glyphs)
    for glyph in glyphs:
        print(String(glyph.gid) + ":" + String(glyph.cluster) + ":" + String(glyph.codepoint) + " ")
