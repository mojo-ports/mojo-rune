# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/indic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Indic syllable boundaries using Unicode categories and glyph-slot overrides."""

import rune_font.indic_category as ic


trait IndicSyllableGlyph:
    def indic_codepoint(self) -> UInt32:
        ...

    def indic_category_override(self) -> UInt8:
        """Return zero to classify by code point or a stored Indic category."""
        ...


def _category[Glyph: IndicSyllableGlyph](glyph: Glyph, script: ic.IndicScript) -> UInt8:
    var stored = glyph.indic_category_override()
    if stored == 0:
        return ic.indic_category(glyph.indic_codepoint(), script)
    return stored if stored <= ic.DOTTED_CIRCLE else ic.OTHER


def _is_consonant(category: UInt8) -> Bool:
    return category == ic.CONSONANT or category == ic.RA


def _skip_nukta[Glyph: IndicSyllableGlyph](
    glyphs: Span[Glyph, _], index: Int, limit: Int, script: ic.IndicScript
) -> Int:
    if index < limit and _category(glyphs[index], script) == ic.NUKTA:
        return index + 1
    return index


def scan_indic_syllable[Glyph: IndicSyllableGlyph](
    glyphs: Span[Glyph, _], start: Int, script: ic.IndicScript
) -> Int:
    """Return the exclusive end of the syllable at start."""
    if start < 0 or start >= len(glyphs):
        return len(glyphs)

    var limit = start + min(len(glyphs) - start, ic.MAX_SYLLABLE_LEN)
    var first = _category(glyphs[start], script)
    var index = start + 1
    if _is_consonant(first):
        index = _skip_nukta(glyphs, index, limit, script)
        while index < limit and _category(glyphs[index], script) == ic.HALANT:
            index += 1
            if index < limit:
                var joiner = _category(glyphs[index], script)
                if joiner == ic.ZWJ or joiner == ic.ZWNJ:
                    index += 1
            if index == limit or not _is_consonant(_category(glyphs[index], script)):
                break
            index = _skip_nukta(glyphs, index + 1, limit, script)
    elif first == ic.VOWEL or first == ic.DOTTED_CIRCLE:
        index = _skip_nukta(glyphs, index, limit, script)
    else:
        return index

    while index < limit:
        var category = _category(glyphs[index], script)
        if category != ic.NUKTA and not (ic.MATRA_PRE <= category <= ic.MATRA_BELOW):
            break
        index += 1
    while index < limit and _category(glyphs[index], script) == ic.SYLLABLE_MODIFIER:
        index += 1
    return index
