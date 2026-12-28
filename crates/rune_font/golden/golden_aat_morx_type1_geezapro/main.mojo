from std.sys import argv

from rune_font.aat_morx_type1_table import aat_morx_apply_type1_table
from rune_font.be import Tag
from rune_font.otl import GlyphInfo
from rune_font.sfnt import FontRef


def main() raises:
    var font = FontRef(open(String(argv()[1]), "r").read_bytes())
    var morx = font.table_data(Tag.new("morx")).value().copy()
    var cmap = font.cmap()
    var glyphs = List[GlyphInfo]()
    for i, cp in enumerate([0x0637, 0x0631, 0x064A, 0x0642]):
        var slot = GlyphInfo(cmap.map_codepoint(UInt32(cp)).value(), UInt32(i * 2))
        slot.codepoint = UInt32(cp)
        glyphs.append(slot)
    var budget = UInt32(1000)
    if not aat_morx_apply_type1_table(Span(morx), True, glyphs, budget):
        raise Error("isolated type-1 morx table rejected")
    for glyph in glyphs:
        print(String(glyph.gid) + ":" + String(glyph.cluster))
