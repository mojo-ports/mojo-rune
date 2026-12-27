# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/indic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Indic split-matra expansion and initial glyph-slot tagging."""

from rune_font.indic_category import IndicScript, indic_category
from rune_font.indic_matras import IndicMatraCmap, IndicMatraGlyph, split_indic_matras
from rune_font.indic_syllable import scan_indic_syllable

comptime INDIC_BASE_POSITION: UInt8 = 4


trait IndicPreprocessGlyph(IndicMatraGlyph):
    def set_indic_syllable(mut self, syllable: UInt8, category: UInt8, position: UInt8):
        ...


def preprocess_indic[Glyph: IndicPreprocessGlyph, Cmap: IndicMatraCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph],
    script: IndicScript, max_len: Int,
) raises:
    """Expand mapped matras and seed Indic syllables before stage-zero lookups."""
    split_indic_matras(cmap, glyphs, scratch, script, max_len)
    var syllable = UInt8(1)
    var start = 0
    while start < len(glyphs):
        var end = scan_indic_syllable(Span(glyphs), start, script)
        for index in range(start, end):
            var category = glyphs[index].indic_category_override()
            if category == 0:
                category = indic_category(glyphs[index].indic_codepoint(), script)
            glyphs[index].set_indic_syllable(syllable, category, INDIC_BASE_POSITION)
        syllable = 1 if syllable == 255 else syllable + 1
        start = end
