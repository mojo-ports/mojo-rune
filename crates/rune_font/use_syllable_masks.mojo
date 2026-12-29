# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mask assignment and substitution recording for tagged USE syllables."""

from rune_font.use_category import R, V_PRE

comptime USE_RPHF_MASK: UInt32 = 1 << 12
comptime USE_HIEROGLYPH_KIND: UInt8 = 7
comptime USE_NONCLUSTER_KIND: UInt8 = 9
comptime ISOL_FORM: UInt32 = 1 << 0
comptime INIT_FORM: UInt32 = 1 << 6
comptime MEDI_FORM: UInt32 = 1 << 4
comptime FINA_FORM: UInt32 = 1 << 1


trait UseSyllableMaskGlyph:
    def use_syllable(self) -> UInt8:
        ...

    def use_category(self) -> UInt8:
        ...

    def set_use_category(mut self, category: UInt8):
        ...

    def use_mask(self) -> UInt32:
        ...

    def set_use_mask(mut self, mask: UInt32):
        ...

    def was_substituted(self) -> Bool:
        ...

    def clear_substituted(mut self):
        ...


def next_use_syllable[Glyph: UseSyllableMaskGlyph](glyphs: Span[Glyph, _], start: Int) -> Int:
    if start < 0 or start >= len(glyphs):
        return len(glyphs)
    var tag = glyphs[start].use_syllable()
    var end = start + 1
    while end < len(glyphs) and glyphs[end].use_syllable() == tag:
        end += 1
    return end


def setup_use_rphf[Glyph: UseSyllableMaskGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], has_rphf: Bool
):
    if not has_rphf:
        return
    var start = 0
    while start < len(glyphs):
        var end = next_use_syllable[Glyph](glyphs, start)
        var count = 1 if glyphs[start].use_category() == R else min(3, end - start)
        for index in range(start, start + count):
            glyphs[index].set_use_mask(glyphs[index].use_mask() | USE_RPHF_MASK)
        start = end


def _set_form[Glyph: UseSyllableMaskGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], start: Int, end: Int, active: UInt32, form: UInt32
):
    for index in range(start, end):
        glyphs[index].set_use_mask((glyphs[index].use_mask() & ~active) | (form & active))


def setup_use_topographical_masks[Glyph: UseSyllableMaskGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], active: UInt32
):
    if active == 0:
        return
    var last_start = 0
    var last_form = UInt32(0)
    var start = 0
    while start < len(glyphs):
        var end = next_use_syllable[Glyph](glyphs, start)
        var kind = glyphs[start].use_syllable() & 0x0F
        if kind == USE_HIEROGLYPH_KIND or kind == USE_NONCLUSTER_KIND:
            last_form = 0
        else:
            if last_form == ISOL_FORM or last_form == FINA_FORM:
                var previous = MEDI_FORM if last_form == FINA_FORM else INIT_FORM
                _set_form[Glyph](glyphs, last_start, start, active, previous)
                last_form = FINA_FORM
            else:
                last_form = ISOL_FORM
            _set_form[Glyph](glyphs, start, end, active, last_form)
        last_start = start
        start = end


def clear_use_substitutions[Glyph: UseSyllableMaskGlyph](glyphs: Span[Glyph, MutAnyOrigin]):
    for index in range(len(glyphs)):
        glyphs[index].clear_substituted()


def record_use_rphf[Glyph: UseSyllableMaskGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], has_rphf: Bool
):
    if not has_rphf:
        return
    var start = 0
    while start < len(glyphs):
        var end = next_use_syllable[Glyph](glyphs, start)
        for index in range(start, end):
            if glyphs[index].use_mask() & USE_RPHF_MASK == 0:
                break
            if glyphs[index].was_substituted():
                glyphs[index].set_use_category(R)
                break
        start = end


def record_use_pref[Glyph: UseSyllableMaskGlyph](glyphs: Span[Glyph, MutAnyOrigin]):
    var start = 0
    while start < len(glyphs):
        var end = next_use_syllable[Glyph](glyphs, start)
        for index in range(start, end):
            if glyphs[index].was_substituted():
                glyphs[index].set_use_category(V_PRE)
                break
        start = end
