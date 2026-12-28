from rune_font.combining_class import hebrew_combining_class
from rune_font.hebrew_marks import reorder_hebrew_marks
from rune_font.mark_sort import CombiningMarkGlyph
from rune_font.sfnt import FontRef


@fieldwise_init
struct Slot(CombiningMarkGlyph):
    var cp: UInt32
    var cluster: UInt32
    var gid: UInt16

    def mark_class(self) -> UInt8:
        return hebrew_combining_class(self.cp)

    def mark_cluster(self) -> UInt32:
        return self.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.cluster = cluster


def main() raises:
    var font = FontRef(
        open("/System/Library/Fonts/Supplemental/NewPeninimMT.ttc", "r").read_bytes()
    )
    var cmap = font.cmap()
    var cps: List[UInt32] = [0x05D1, 0x05B0, 0x05BC]
    var clusters: List[UInt32] = [0, 2, 4]
    var glyphs = List[Slot](capacity=3)
    for index in range(3):
        glyphs.append(Slot(cps[index], clusters[index], cmap.map_codepoint(cps[index]).value()))
    var scratch = List[Slot]()
    reorder_hebrew_marks[Slot](Span(glyphs), scratch)
    for glyph in glyphs:
        print(String(glyph.gid) + "," + String(glyph.cluster))
