# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adapter from production OpenType layout slots to the generic USE reorder pipeline."""

from rune_font.otl import GlyphInfo
from rune_font.use_reorder import UseReorderGlyph, reorder_use_syllables


@fieldwise_init
struct _LayoutUseGlyph(UseReorderGlyph):
    var slot: GlyphInfo

    def use_cluster(self) -> UInt32:
        return self.slot.cluster

    def set_use_cluster(mut self, value: UInt32):
        self.slot.cluster = value

    def is_use_pre(self) -> Bool:
        return (
            (self.slot.indic_cat == 22 or self.slot.indic_cat == 23)
            and self.slot.lig_comp == 0
        )

    def use_syllable_tag(self) -> UInt8:
        return self.slot.syllable

    def use_syllable_kind(self) -> UInt8:
        return self.slot.syllable & 0x0F

    def use_category(self) -> UInt8:
        return self.slot.indic_cat

    def use_lig_id(self) -> UInt16:
        return self.slot.lig_id

    def use_lig_comp(self) -> UInt8:
        return self.slot.lig_comp

    def set_use_category(mut self, category: UInt8):
        self.slot.indic_cat = category


def reorder_use_layout_slots(mut glyphs: List[GlyphInfo]):
    """Run USE reordering over production OpenType glyph slots carrying USE tags/categories."""
    var adapted = List[_LayoutUseGlyph](capacity=len(glyphs))
    for glyph in glyphs:
        adapted.append(_LayoutUseGlyph(glyph.copy()))
    var scratch = List[_LayoutUseGlyph]()
    reorder_use_syllables[_LayoutUseGlyph](Span(adapted), scratch)
    glyphs.clear()
    for glyph in adapted:
        glyphs.append(glyph.slot.copy())
