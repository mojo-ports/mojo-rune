# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/indic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent canonical split-matra expansion for Indic shaping."""

import rune_font.indic_category as ic
from rune_font.indic_syllable import IndicSyllableGlyph
from rune_unicode.normalize import Decomposed, decompose_canonical_one


trait IndicMatraCmap:
    def map(self, cp: UInt32) -> Optional[UInt16]:
        """Return a mapped ID, preserving an explicit .notdef as a mapping."""
        ...


trait IndicMatraGlyph(IndicSyllableGlyph, Copyable, Deinitable):
    def with_indic_character(self, cp: UInt32, gid: UInt16, category: UInt8) -> Self:
        """Return a copy replacing only code point, glyph ID, and Indic category."""
        ...


def _is_matra(cp: UInt32, script: ic.IndicScript) -> Bool:
    return ic.MATRA_PRE <= ic.indic_category(cp, script) <= ic.MATRA_BELOW


def _check_capacity[Glyph: IndicMatraGlyph](scratch: List[Glyph], count: Int, max_len: Int) raises:
    if len(scratch) > max_len or count > max_len - len(scratch):
        raise Error("Indic matra expansion limit exceeded")


def _expand_matra[Glyph: IndicMatraGlyph, Cmap: IndicMatraCmap](
    cmap: Cmap, glyph: Glyph, script: ic.IndicScript, mut scratch: List[Glyph], max_len: Int
) raises -> Bool:
    match decompose_canonical_one(glyph.indic_codepoint()):
        case Decomposed.Singleton(_):
            return False
        case Decomposed.Expansion(first, trailing):
            var trailing_gid = cmap.map(trailing)
            if not trailing_gid:
                return False
            var trailing_category = (
                ic.MATRA_POST if ic.indic_category(trailing, script) == ic.HALANT else UInt8(0)
            )
            var category = glyph.indic_category_override()
            match decompose_canonical_one(first):
                case Decomposed.Expansion(a, b):
                    var a_gid = cmap.map(a)
                    var b_gid = cmap.map(b)
                    if a_gid and b_gid:
                        _check_capacity(scratch, 3, max_len)
                        scratch.append(glyph.with_indic_character(a, a_gid.value(), category))
                        scratch.append(glyph.with_indic_character(b, b_gid.value(), category))
                        scratch.append(
                            glyph.with_indic_character(trailing, trailing_gid.value(), trailing_category)
                        )
                        return True
                case Decomposed.Singleton(_):
                    pass
            var first_gid = cmap.map(first)
            if not first_gid:
                return False
            _check_capacity(scratch, 2, max_len)
            scratch.append(glyph.with_indic_character(first, first_gid.value(), category))
            scratch.append(
                glyph.with_indic_character(trailing, trailing_gid.value(), trailing_category)
            )
            return True


def split_indic_matras[Glyph: IndicMatraGlyph, Cmap: IndicMatraCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph],
    script: ic.IndicScript, max_len: Int,
) raises:
    """Expand mapped matras. If the limit fails, scratch holds the expanded prefix."""
    var has_matra = False
    for glyph in glyphs:
        if _is_matra(glyph.indic_codepoint(), script):
            has_matra = True
            break
    if not has_matra:
        return

    scratch.clear()
    for glyph in glyphs:
        if _is_matra(glyph.indic_codepoint(), script):
            if _expand_matra(cmap, glyph, script, scratch, max_len):
                continue
        _check_capacity(scratch, 1, max_len)
        scratch.append(glyph.copy())
    swap(glyphs, scratch)
    scratch.clear()
