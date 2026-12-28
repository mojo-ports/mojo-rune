# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""USE staged-GSUB masks and substitution recording over production layout slots."""

from rune_font.otl import GlyphInfo
from rune_font.use_category import R, V_PRE
from rune_font.use_syllable import USE_HIEROGLYPH_CLUSTER, USE_NON_CLUSTER

comptime USE_RPHF_MASK: UInt32 = 1 << 12
comptime USE_TOPO_ALL: UInt32 = (1 << 0) | (1 << 1) | (1 << 4) | (1 << 6)
comptime USE_ISOL: UInt32 = 1 << 0
comptime USE_INIT: UInt32 = 1 << 6
comptime USE_MEDI: UInt32 = 1 << 4
comptime USE_FINA: UInt32 = 1 << 1


def _next_syllable(glyphs: Span[GlyphInfo, _], start: Int) -> Int:
    var end = start + 1
    while end < len(glyphs) and glyphs[end].syllable == glyphs[start].syllable:
        end += 1
    return end


def setup_use_rphf_layout(mut glyphs: List[GlyphInfo], has_rphf: Bool):
    if not has_rphf:
        return
    var start = 0
    while start < len(glyphs):
        var end = _next_syllable(Span(glyphs), start)
        var count = 1 if glyphs[start].indic_cat == R else min(3, end - start)
        for i in range(start, start + count):
            glyphs[i].mask |= USE_RPHF_MASK
        start = end


def setup_use_topographical_layout(mut glyphs: List[GlyphInfo], active: UInt32):
    if active == 0:
        return
    var forms = List[UInt32](length=4, fill=0)
    forms[0] = active & USE_ISOL
    forms[1] = active & USE_INIT
    forms[2] = active & USE_MEDI
    forms[3] = active & USE_FINA
    var other = ~active
    var last_start = 0
    var last_form = -1
    var start = 0
    while start < len(glyphs):
        var end = _next_syllable(Span(glyphs), start)
        var kind = glyphs[start].syllable & 0x0F
        if kind == USE_HIEROGLYPH_CLUSTER or kind == USE_NON_CLUSTER:
            last_form = -1
        else:
            var joins = last_form == 0 or last_form == 3
            if joins:
                var previous = 2 if last_form == 3 else 1
                for i in range(last_start, start):
                    glyphs[i].mask = (glyphs[i].mask & other) | forms[previous]
            last_form = 3 if joins else 0
            for i in range(start, end):
                glyphs[i].mask = (glyphs[i].mask & other) | forms[last_form]
        last_start = start
        start = end


def clear_use_substitution_flags(mut glyphs: List[GlyphInfo]):
    for i in range(len(glyphs)):
        glyphs[i].substituted = False


def record_use_rphf(mut glyphs: List[GlyphInfo], has_rphf: Bool):
    if not has_rphf:
        return
    var start = 0
    while start < len(glyphs):
        var end = _next_syllable(Span(glyphs), start)
        for i in range(start, end):
            if glyphs[i].mask & USE_RPHF_MASK == 0:
                break
            if glyphs[i].substituted:
                glyphs[i].indic_cat = R
                break
        start = end


def record_use_pref(mut glyphs: List[GlyphInfo]):
    var start = 0
    while start < len(glyphs):
        var end = _next_syllable(Span(glyphs), start)
        for i in range(start, end):
            if glyphs[i].substituted:
                glyphs[i].indic_cat = V_PRE
                break
        start = end


def clear_use_syllables(mut glyphs: List[GlyphInfo]):
    for i in range(len(glyphs)):
        glyphs[i].syllable = 0
