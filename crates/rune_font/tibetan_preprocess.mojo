# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/tibetan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent Tibetan vowel expansion followed by modified-class mark sorting."""

from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class
from rune_font.tibetan_vowels import TibetanVowelCmap, tibetan_vowel_decomposition


trait TibetanPreprocessGlyph(CombiningMarkGlyph):
    def tibetan_codepoint(self) -> UInt32:
        ...

    def with_tibetan_character(self, cp: UInt32, gid: UInt16) -> Self:
        """Copy the slot with the given code point and glyph ID."""
        ...


def _is_compound_tibetan_vowel(cp: UInt32) -> Bool:
    return cp == 0x0F73 or 0x0F75 <= cp <= 0x0F79 or cp == 0x0F81


def _expand_tibetan_vowels[Glyph: TibetanPreprocessGlyph, Cmap: TibetanVowelCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    var out_len = 0
    for glyph in glyphs:
        var parts = tibetan_vowel_decomposition(cmap, glyph.tibetan_codepoint())
        var count = parts.value().length if parts else 1
        if max_len < out_len or count > max_len - out_len:
            raise Error("Tibetan vowel expansion limit exceeded")
        out_len += count
    if out_len == len(glyphs):
        return

    scratch.clear()
    scratch.reserve(out_len)
    for glyph in glyphs:
        var mapped = tibetan_vowel_decomposition(cmap, glyph.tibetan_codepoint())
        if mapped:
            ref parts = mapped.value()
            for index in range(parts.length):
                scratch.append(
                    glyph.with_tibetan_character(parts.chars[index], parts.glyphs[index])
                )
        else:
            scratch.append(glyph.copy())
    swap(glyphs, scratch)
    scratch.clear()


def preprocess_tibetan[Glyph: TibetanPreprocessGlyph, Cmap: TibetanVowelCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Expand compound vowels and sort slots exposing Tibetan modified classes."""
    for glyph in glyphs:
        if _is_compound_tibetan_vowel(glyph.tibetan_codepoint()):
            _expand_tibetan_vowels(cmap, glyphs, scratch, max_len)
            break
    sort_marks_by_class[Glyph](Span(glyphs), scratch)
