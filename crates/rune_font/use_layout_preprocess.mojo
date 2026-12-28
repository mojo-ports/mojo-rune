# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adapter for applying USE text preprocessing directly to production layout glyph slots."""

from rune_font.cmap import Cmap
from rune_font.otl import GlyphInfo
from rune_font.mark_sort import CombiningMarkGlyph
from rune_unicode.normalize import canonical_combining_class
from rune_font.use_preprocess import UsePreprocessGlyph, preprocess_use
from rune_font.use_split_marks import UseSplitMarkCmap, UseSplitMarkGlyph
from rune_font.use_vowel_slots import UseVowelGlyph


@fieldwise_init
struct _LayoutUseCmap(UseSplitMarkCmap):
    var cmap: Cmap

    def map(self, cp: UInt32) -> UInt16:
        return self.cmap.map_codepoint(cp).or_else(0)


@fieldwise_init
struct _LayoutUsePreprocessGlyph(UsePreprocessGlyph):
    var slot: GlyphInfo

    def use_codepoint(self) -> UInt32:
        return self.slot.codepoint

    def use_dotted_circle(self, gid: UInt16) -> Self:
        var circ = GlyphInfo(gid, self.slot.cluster)
        circ.codepoint = 0x25CC
        circ.mask = self.slot.mask
        circ.allow_rtlm = self.slot.allow_rtlm
        circ.indic_cat = 1
        return Self(circ)

    def with_use_character(self, cp: UInt32, gid: UInt16) -> Self:
        var copy = self.slot.copy()
        copy.codepoint = cp
        copy.gid = gid
        return Self(copy)

    def mark_class(self) -> UInt8:
        return canonical_combining_class(self.slot.codepoint)

    def mark_cluster(self) -> UInt32:
        return self.slot.cluster

    def set_mark_cluster(mut self, cluster: UInt32):
        self.slot.cluster = cluster

    def use_mask(self) -> UInt32:
        return self.slot.mask

    def set_use_mask(mut self, mask: UInt32):
        self.slot.mask = mask

    def set_use_category(mut self, category: UInt8):
        self.slot.indic_cat = category

    def clear_substituted(mut self):
        self.slot.substituted = False


def preprocess_use_layout_slots(
    script: String, cmap: Cmap, mut glyphs: List[GlyphInfo], max_len: Int,
) raises:
    var pre_codepoints = List[UInt32]()
    var post_codepoints = List[UInt32]()
    preprocess_use_layout_slots(
        script, cmap, glyphs, max_len, pre_codepoints, post_codepoints,
    )


def preprocess_use_layout_slots(
    script: String,
    cmap: Cmap,
    mut glyphs: List[GlyphInfo],
    max_len: Int,
    pre_codepoints: List[UInt32],
    post_codepoints: List[UInt32],
) raises:
    """Preprocess production slots with logical-order Unicode boundary context.

    Pre context is farthest-to-nearest; post context is nearest-to-farthest,
    matching `OuterContext` and the upstream `LazyContext` interface.
    """
    var adapted = List[_LayoutUsePreprocessGlyph](capacity=len(glyphs))
    for glyph in glyphs:
        adapted.append(_LayoutUsePreprocessGlyph(glyph.copy()))
    var scratch = List[_LayoutUsePreprocessGlyph]()
    var wrapped_cmap = _LayoutUseCmap(cmap.copy())
    preprocess_use[_LayoutUsePreprocessGlyph, _LayoutUseCmap](
        script, wrapped_cmap, Span(pre_codepoints), Span(post_codepoints), adapted, scratch, max_len,
    )
    glyphs.clear()
    for glyph in adapted:
        glyphs.append(glyph.slot.copy())
