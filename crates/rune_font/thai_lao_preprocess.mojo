# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/thai_lao.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Initial Thai and Lao glyph preprocessing."""

from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class
from rune_font.sara_am import SaraAmCmap, SaraAmGlyph, decompose_sara_am
from rune_font.thai_pua import ThaiPuaCmap, apply_thai_pua_fallback


trait ThaiLaoPreprocessCmap(SaraAmCmap, ThaiPuaCmap):
    pass


trait ThaiLaoPreprocessGlyph(SaraAmGlyph, CombiningMarkGlyph):
    def glyph_id(self) -> UInt16:
        ...

    def set_glyph_id(mut self, glyph_id: UInt16):
        ...


def preprocess_thai_lao[Glyph: ThaiLaoPreprocessGlyph, Cmap: ThaiLaoPreprocessCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph],
    is_lao: Bool, has_ot: Bool, max_len: Int,
) raises:
    """Process slots exposing Thai/Lao modified combining classes."""
    for glyph in glyphs:
        var cp = glyph.codepoint()
        if cp == 0x0E33 or cp == 0x0EB3:
            decompose_sara_am(cmap, glyphs, scratch, max_len)
            break
    sort_marks_by_class[Glyph](Span(glyphs), scratch)
    if is_lao or has_ot:
        return

    var chars = List[UInt32](capacity=len(glyphs))
    var ids = List[UInt16](capacity=len(glyphs))
    for glyph in glyphs:
        chars.append(glyph.codepoint())
        ids.append(glyph.glyph_id())
    apply_thai_pua_fallback(cmap, Span(chars), Span(ids))
    for index in range(len(glyphs)):
        glyphs[index].set_glyph_id(ids[index])
