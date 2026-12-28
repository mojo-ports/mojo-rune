# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hangul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adapter from the generic Hangul preprocessor to the production GlyphInfo slots."""

from rune_font.cmap import Cmap
from rune_font.hangul_preprocess import HangulCmap, HangulPreprocessGlyph, preprocess_hangul
from rune_font.otl import GlyphInfo


@fieldwise_init
struct _GlyphInfoSlot(Copyable, ImplicitlyCopyable, HangulPreprocessGlyph):
    var glyph: GlyphInfo

    def hangul_codepoint(self) -> UInt32:
        return self.glyph.codepoint

    def hangul_glyph_id(self) -> UInt16:
        return self.glyph.gid

    def hangul_cluster(self) -> UInt32:
        return self.glyph.cluster

    def with_hangul(
        self, cp: UInt32, gid: UInt16, cluster: UInt32, mask: UInt32
    ) -> Self:
        var result = self.glyph
        result.codepoint = cp
        result.gid = gid
        result.cluster = cluster
        result.mask |= mask
        return _GlyphInfoSlot(result)


@fieldwise_init
struct _CmapAdapter(Copyable, HangulCmap):
    var cmap: Cmap

    def map(self, cp: UInt32) -> Optional[UInt16]:
        return self.cmap.map_codepoint(cp)


def preprocess_hangul_glyphinfo(
    cmap: Cmap, mut glyphs: List[GlyphInfo], max_len: Int
) raises:
    """Apply Hangul composition and positional masks to production glyph slots."""
    var slots = List[_GlyphInfoSlot](capacity=len(glyphs))
    for glyph in glyphs:
        slots.append(_GlyphInfoSlot(glyph))
    var scratch = List[_GlyphInfoSlot](capacity=max_len)
    preprocess_hangul(_CmapAdapter(cmap.copy()), slots, scratch, max_len)
    glyphs.clear()
    for slot in slots:
        glyphs.append(slot.glyph)
