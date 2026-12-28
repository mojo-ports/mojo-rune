# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adapter from production OpenType layout slots to the generic USE reorder pipeline."""

from rune_font.otl import GlyphInfo
from rune_font.cmap import Cmap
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


def reorder_use_layout_slots_with_broken(
    mut glyphs: List[GlyphInfo], cmap: Cmap, has_broken: Bool, max_len: Int,
) raises:
    """Insert mapped dotted circles for broken USE clusters, then reorder all syllables."""
    if has_broken:
        var dotted_gid = cmap.map_codepoint(0x25CC).or_else(0)
        if dotted_gid != 0:
            var inserts = 0
            var start = 0
            while start < len(glyphs):
                var tag = glyphs[start].syllable
                var end = start + 1
                while end < len(glyphs) and glyphs[end].syllable == tag:
                    end += 1
                if (tag & 0x0F) == 8 and glyphs[start].codepoint != 0x25CC:
                    inserts += 1
                start = end
            if inserts > 0:
                if len(glyphs) > max_len or inserts > max_len - len(glyphs):
                    raise Error("USE dotted-circle expansion limit exceeded")
                var expanded = List[GlyphInfo](capacity=len(glyphs) + inserts)
                start = 0
                while start < len(glyphs):
                    var tag = glyphs[start].syllable
                    var end = start + 1
                    while end < len(glyphs) and glyphs[end].syllable == tag:
                        end += 1
                    if (tag & 0x0F) == 8 and glyphs[start].codepoint != 0x25CC:
                        var i = start
                        while i < end and glyphs[i].indic_cat == 18:
                            expanded.append(glyphs[i].copy())
                            i += 1
                        var first = glyphs[start]
                        var dotted = GlyphInfo(dotted_gid, first.cluster)
                        dotted.codepoint = 0x25CC
                        dotted.mask = first.mask
                        dotted.syllable = first.syllable
                        dotted.indic_cat = 1
                        expanded.append(dotted)
                        while i < end:
                            expanded.append(glyphs[i].copy())
                            i += 1
                    else:
                        for i in range(start, end):
                            expanded.append(glyphs[i].copy())
                    start = end
                glyphs.clear()
                for glyph in expanded:
                    glyphs.append(glyph.copy())
    reorder_use_layout_slots(glyphs)
