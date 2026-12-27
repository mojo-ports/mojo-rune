# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/myanmar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Myanmar canonical mark ordering and initial mym2 syllable tagging."""

from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class
from rune_font.myanmar_category import myanmar_category
from rune_font.myanmar_syllable import scan_myanmar_syllable

comptime NON_MYANMAR_CATEGORY_BIT: UInt8 = 0x80
comptime MYANMAR_BASE_POSITION: UInt8 = 4


trait MyanmarPreprocessGlyph(CombiningMarkGlyph):
    def myanmar_codepoint(self) -> UInt32:
        ...

    def set_myanmar_syllable(mut self, syllable: UInt8, category: UInt8, position: UInt8):
        ...


def preprocess_myanmar[Glyph: MyanmarPreprocessGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    """Sort slots by canonical combining class and tag syllables in mym2 order."""
    sort_marks_by_class[Glyph](glyphs, scratch)
    var chars = List[UInt32](capacity=len(glyphs))
    for glyph in glyphs:
        chars.append(glyph.myanmar_codepoint())

    var syllable = UInt8(1)
    var start = 0
    while start < len(chars):
        var cluster = scan_myanmar_syllable(Span(chars), start)
        var end = cluster[0]
        var flags = UInt8(0) if cluster[1] else NON_MYANMAR_CATEGORY_BIT
        for index in range(start, end):
            var category = myanmar_category(chars[index]) | flags
            glyphs[index].set_myanmar_syllable(syllable, category, MYANMAR_BASE_POSITION)
        syllable = 1 if syllable == 255 else syllable + 1
        start = end
