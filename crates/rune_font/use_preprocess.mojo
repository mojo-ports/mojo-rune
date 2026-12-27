# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Initial Universal Shaping Engine slot preparation."""

from rune_font.arabic_context import apply_arabic_masks_with_context
from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class
from rune_font.use_category import use_category
from rune_font.use_split_marks import UseSplitMarkCmap, UseSplitMarkGlyph, split_use_marks
from rune_font.use_stage import use_has_arabic_joining
from rune_font.use_vowel_slots import UseVowelGlyph, insert_use_vowel_circles


comptime USE_TOPO_MASK: UInt32 = (1 << 0) | (1 << 1) | (1 << 4) | (1 << 6)


trait UsePreprocessGlyph(UseVowelGlyph, UseSplitMarkGlyph, CombiningMarkGlyph):
    def use_mask(self) -> UInt32:
        ...

    def set_use_mask(mut self, mask: UInt32):
        ...

    def set_use_category(mut self, category: UInt8):
        ...


def _copy_mongolian_vs_masks(chars: Span[UInt32, _], masks: Span[UInt32, MutAnyOrigin]):
    var count = min(len(chars), len(masks))
    if count == 0:
        return
    var action = masks[0] & USE_TOPO_MASK
    for index in range(1, count):
        var cp = chars[index]
        if 0x180B <= cp <= 0x180D or cp == 0x180F:
            masks[index] = (masks[index] & ~USE_TOPO_MASK) | action
        action = masks[index] & USE_TOPO_MASK


def preprocess_use[Glyph: UsePreprocessGlyph, Cmap: UseSplitMarkCmap](
    script: String, cmap: Cmap, pre: Span[UInt32, _], post: Span[UInt32, _],
    mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int,
) raises:
    """Prepare USE slots exposing canonical combining classes; context is in logical order."""
    insert_use_vowel_circles(script, cmap.map(0x25CC), glyphs, scratch, max_len)
    split_use_marks(cmap, glyphs, scratch, max_len)
    sort_marks_by_class[Glyph](Span(glyphs), scratch)

    if use_has_arabic_joining(script):
        var chars = List[UInt32](capacity=len(glyphs))
        var masks = List[UInt32](capacity=len(glyphs))
        for glyph in glyphs:
            chars.append(glyph.use_codepoint())
            masks.append(glyph.use_mask())
        apply_arabic_masks_with_context(Span(chars), pre, post, False, Span(masks))
        if script == "mong":
            _copy_mongolian_vs_masks(Span(chars), Span(masks))
        for index in range(len(glyphs)):
            glyphs[index].set_use_mask(masks[index])

    for index in range(len(glyphs)):
        glyphs[index].set_use_category(use_category(glyphs[index].use_codepoint()))
