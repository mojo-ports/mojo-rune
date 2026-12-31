"""Mojo side of the reachable-glyph storage golden."""
from rune_text.layout.tabular.tables.run import PosGlyphs


def main() raises:
    for count in [0, 1, 10, 12, 13, 24]:
        var glyphs = PosGlyphs()
        for raw in range(1, count + 1):
            glyphs.push_unique(UInt16(raw))
        glyphs.push_unique(UInt16(1))
        print(count, glyphs.len(), 1 if glyphs.spilled else 0, 1 if glyphs.contains(UInt16(1)) else 0)
