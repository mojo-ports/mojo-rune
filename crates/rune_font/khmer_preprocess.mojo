# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/khmer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Khmer split-matra expansion, syllable tagging, and initial glyph ordering."""

from rune_font.khmer_matras import KhmerMatraGlyph, split_khmer_matras
from rune_font.khmer_reorder import KhmerReorderGlyph, reorder_khmer_syllable
from rune_font.khmer_syllable import is_khmer_split_matra, khmer_category, scan_khmer_syllable


trait KhmerPreprocessGlyph(KhmerMatraGlyph, KhmerReorderGlyph):
    def set_khmer_syllable(mut self, syllable: UInt8, category: UInt8):
        ...


def preprocess_khmer[Glyph: KhmerPreprocessGlyph](
    prefix_gid: UInt16, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Preprocess mapped slots using the cmap glyph ID for U+17C1."""
    for glyph in glyphs:
        if is_khmer_split_matra(glyph.matra_codepoint()):
            split_khmer_matras(prefix_gid, glyphs, scratch, max_len)
            break

    var chars = List[UInt32](capacity=len(glyphs))
    for glyph in glyphs:
        chars.append(glyph.matra_codepoint())

    # Reordering only touches a scanned syllable, so later boundaries can still
    # be read from the post-expansion, pre-reordering code-point sequence.
    var syllable = UInt8(1)
    var start = 0
    while start < len(chars):
        var result = scan_khmer_syllable(Span(chars), start)
        var end = result[0]
        for index in range(start, end):
            glyphs[index].set_khmer_syllable(syllable, khmer_category(chars[index]))
        if result[1]:
            reorder_khmer_syllable[Glyph](Span(glyphs)[start:end])
        syllable = 1 if syllable == 255 else syllable + 1
        start = end
