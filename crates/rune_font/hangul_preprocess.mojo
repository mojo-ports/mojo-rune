# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hangul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent Hangul composition, decomposition, and Jamo masks."""

from rune_font.hangul import HangulJamo, compose_syllable, decompose_syllable
from rune_font.hangul_stage import (
    HANGUL_CALT_MASK,
    HANGUL_LJMO_MASK,
    HANGUL_TJMO_MASK,
    HANGUL_VJMO_MASK,
)


trait HangulCmap:
    def map(self, cp: UInt32) -> Optional[UInt16]:
        ...


trait HangulPreprocessGlyph(Copyable, Deinitable):
    def hangul_codepoint(self) -> UInt32:
        ...

    def hangul_glyph_id(self) -> UInt16:
        ...

    def hangul_cluster(self) -> UInt32:
        ...

    def with_hangul(
        self, cp: UInt32, gid: UInt16, cluster: UInt32, mask: UInt32
    ) -> Self:
        """Copy the slot with new character, ID and cluster, adding mask bits."""
        ...


def _is_leading(cp: UInt32) -> Bool:
    return 0x1100 <= cp <= 0x115F or 0xA960 <= cp <= 0xA97C


def _is_vowel(cp: UInt32) -> Bool:
    return 0x1160 <= cp <= 0x11A7 or 0xD7B0 <= cp <= 0xD7C6


def _is_trailing(cp: UInt32) -> Bool:
    return 0x11A8 <= cp <= 0x11FF or 0xD7CB <= cp <= 0xD7FB


def _push[Glyph: HangulPreprocessGlyph](
    mut out: List[Glyph], var glyph: Glyph, max_len: Int
) raises:
    if len(out) >= max_len:
        raise Error("Hangul expansion limit exceeded")
    out.append(glyph^)


def _append_form[Glyph: HangulPreprocessGlyph](
    mut out: List[Glyph], glyph: Glyph, cluster: UInt32, mask: UInt32, max_len: Int
) raises:
    _push(out, glyph.with_hangul(glyph.hangul_codepoint(), glyph.hangul_glyph_id(), cluster, mask), max_len)


def _push_composed[Glyph: HangulPreprocessGlyph, Cmap: HangulCmap](
    cmap: Cmap, mut out: List[Glyph], base: Glyph, cluster: UInt32,
    cp: Optional[UInt32], max_len: Int,
) raises -> Bool:
    if not cp:
        return False
    var gid = cmap.map(cp.value())
    if not gid:
        return False
    _push(out, base.with_hangul(cp.value(), gid.value(), cluster, HANGUL_CALT_MASK), max_len)
    return True


def _append_jamo[Glyph: HangulPreprocessGlyph, Cmap: HangulCmap](
    cmap: Cmap, mut out: List[Glyph], base: Glyph, parts: HangulJamo,
    cluster: UInt32, max_len: Int,
) raises -> Bool:
    var leading = cmap.map(parts.leading)
    var vowel = cmap.map(parts.vowel)
    if not leading or not vowel:
        return False
    var trailing = Optional[UInt16]()
    if parts.trailing:
        trailing = cmap.map(parts.trailing.value())
        if not trailing:
            return False

    _push(out, base.with_hangul(parts.leading, leading.value(), cluster, HANGUL_LJMO_MASK), max_len)
    _push(out, base.with_hangul(parts.vowel, vowel.value(), cluster, HANGUL_VJMO_MASK), max_len)
    if trailing:
        _push(out, base.with_hangul(parts.trailing.value(), trailing.value(), cluster, HANGUL_TJMO_MASK), max_len)
    return True


def _preprocess_syllable[Glyph: HangulPreprocessGlyph, Cmap: HangulCmap](
    cmap: Cmap, glyphs: List[Glyph], mut out: List[Glyph], index: Int,
    parts: HangulJamo, max_len: Int,
) raises -> Int:
    ref base = glyphs[index]
    var mapped = Bool(cmap.map(base.hangul_codepoint()))
    if not parts.trailing and index + 1 < len(glyphs):
        ref next_slot = glyphs[index + 1]
        var cp = next_slot.hangul_codepoint()
        if _is_trailing(cp):
            var cluster = min(base.hangul_cluster(), next_slot.hangul_cluster())
            var composed = compose_syllable(parts.leading, parts.vowel, Optional[UInt32](cp))
            if _push_composed(cmap, out, base, cluster, composed, max_len):
                return index + 2
            if _append_jamo(cmap, out, base, parts, cluster, max_len):
                _append_form(out, next_slot, cluster, HANGUL_TJMO_MASK, max_len)
                return index + 2

    if not mapped and _append_jamo(cmap, out, base, parts, base.hangul_cluster(), max_len):
        return index + 1
    _append_form(out, base, base.hangul_cluster(), HANGUL_CALT_MASK, max_len)
    return index + 1


def _preprocess_jamo_run[Glyph: HangulPreprocessGlyph, Cmap: HangulCmap](
    cmap: Cmap, glyphs: List[Glyph], mut out: List[Glyph], start: Int, max_len: Int
) raises -> Int:
    var end = start + 1
    while end < len(glyphs) and _is_leading(glyphs[end].hangul_codepoint()):
        end += 1
    var vowel_start = end
    while end < len(glyphs) and _is_vowel(glyphs[end].hangul_codepoint()):
        end += 1
    var trailing_start = end
    while end < len(glyphs) and _is_trailing(glyphs[end].hangul_codepoint()):
        end += 1

    if vowel_start == start + 1 and trailing_start == vowel_start + 1 and end - trailing_start <= 1:
        var trailing = Optional[UInt32]()
        if trailing_start < end:
            trailing = glyphs[trailing_start].hangul_codepoint()
        var composed = compose_syllable(
            glyphs[start].hangul_codepoint(), glyphs[vowel_start].hangul_codepoint(), trailing,
        )
        var cluster = glyphs[start].hangul_cluster()
        for index in range(start + 1, end):
            cluster = min(cluster, glyphs[index].hangul_cluster())
        if _push_composed(cmap, out, glyphs[start], cluster, composed, max_len):
            return end

    for index in range(start, end):
        var mask = HANGUL_CALT_MASK
        if vowel_start < trailing_start:
            if index < vowel_start:
                mask = HANGUL_LJMO_MASK
            elif index < trailing_start:
                mask = HANGUL_VJMO_MASK
            else:
                mask = HANGUL_TJMO_MASK
        _append_form(out, glyphs[index], glyphs[index].hangul_cluster(), mask, max_len)
    return end


def preprocess_hangul[Glyph: HangulPreprocessGlyph, Cmap: HangulCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Compose where supported, otherwise decompose or tag positional Jamo."""
    scratch.clear()
    var index = 0
    while index < len(glyphs):
        var cp = glyphs[index].hangul_codepoint()
        var parts = decompose_syllable(cp)
        if parts:
            index = _preprocess_syllable(cmap, glyphs, scratch, index, parts.value(), max_len)
        elif _is_leading(cp):
            index = _preprocess_jamo_run(cmap, glyphs, scratch, index, max_len)
        else:
            ref glyph = glyphs[index]
            _append_form(scratch, glyph, glyph.hangul_cluster(), HANGUL_CALT_MASK, max_len)
            index += 1
    swap(glyphs, scratch)
    scratch.clear()
