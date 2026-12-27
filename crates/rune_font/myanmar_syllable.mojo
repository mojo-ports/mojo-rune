# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/myanmar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Myanmar syllable scanning for the OpenType mym2 shaper."""

import rune_font.myanmar_category as mc
from rune_font.indic_category import MAX_SYLLABLE_LEN


def _category(chars: Span[UInt32, _], index: Int, limit: Int) -> UInt8:
    return mc.myanmar_category(chars[index]) if index < limit else mc.MYANMAR_OTHER


def _optional(chars: Span[UInt32, _], index: Int, limit: Int, kind: UInt8) -> Int:
    return index + Int(_category(chars, index, limit) == kind)


def _repeat(chars: Span[UInt32, _], start: Int, limit: Int, kind: UInt8) -> Int:
    var index = start
    while _category(chars, index, limit) == kind:
        index += 1
    return index


def _is_consonant_or_vowel(kind: UInt8) -> Bool:
    return (
        kind == mc.MYANMAR_CONSONANT
        or kind == mc.MYANMAR_RA
        or kind == mc.MYANMAR_INDEPENDENT_VOWEL
    )


def _is_base(kind: UInt8) -> Bool:
    return (
        _is_consonant_or_vowel(kind)
        or kind == mc.MYANMAR_GENERIC_BASE
        or kind == mc.MYANMAR_DOTTED_CIRCLE
    )


def _is_joiner(kind: UInt8) -> Bool:
    return kind == mc.MYANMAR_ZWJ or kind == mc.MYANMAR_ZWNJ


def _has_kinzi(chars: Span[UInt32, _], index: Int, limit: Int) -> Bool:
    return (
        index + 2 < limit
        and mc.myanmar_category(chars[index]) == mc.MYANMAR_RA
        and mc.myanmar_category(chars[index + 1]) == mc.MYANMAR_ASAT
        and mc.myanmar_category(chars[index + 2]) == mc.MYANMAR_HALANT
    )


def _medial_group(chars: Span[UInt32, _], start: Int, limit: Int) -> Int:
    var index = _optional(chars, start, limit, mc.MYANMAR_MEDIAL_YA)
    index = _optional(chars, index, limit, mc.MYANMAR_ASAT)
    index = _optional(chars, index, limit, mc.MYANMAR_MEDIAL_RA)
    var before_tail = index
    index = _optional(chars, index, limit, mc.MYANMAR_MEDIAL_WA)
    index = _optional(chars, index, limit, mc.MYANMAR_MEDIAL_HA)
    index = _optional(chars, index, limit, mc.MYANMAR_MEDIAL_LA)
    if index > before_tail:
        index = _optional(chars, index, limit, mc.MYANMAR_ASAT)
    return index


def _dot_below_group(chars: Span[UInt32, _], index: Int, limit: Int) -> Int:
    if _category(chars, index, limit) == mc.MYANMAR_DOT_BELOW:
        return _optional(chars, index + 1, limit, mc.MYANMAR_ASAT)
    return index


def _syllable_tail(chars: Span[UInt32, _], start: Int, limit: Int) -> Int:
    var index = start
    while (
        index + 1 < limit
        and _category(chars, index, limit) == mc.MYANMAR_HALANT
        and _is_consonant_or_vowel(_category(chars, index + 1, limit))
    ):
        index = _optional(chars, index + 2, limit, mc.MYANMAR_VARIATION_SELECTOR)
    if _category(chars, index, limit) == mc.MYANMAR_HALANT:
        return index + 1
    index = _repeat(chars, index, limit, mc.MYANMAR_ASAT)
    index = _medial_group(chars, index, limit)

    while _category(chars, index, limit) == mc.MYANMAR_PREBASE_VOWEL:
        index = _optional(chars, index + 1, limit, mc.MYANMAR_VARIATION_SELECTOR)
    index = _repeat(chars, index, limit, mc.MYANMAR_ABOVE_VOWEL)
    index = _repeat(chars, index, limit, mc.MYANMAR_BELOW_VOWEL)
    index = _repeat(chars, index, limit, mc.MYANMAR_A)
    index = _dot_below_group(chars, index, limit)

    while _category(chars, index, limit) == mc.MYANMAR_POSTBASE_VOWEL:
        index = _optional(chars, index + 1, limit, mc.MYANMAR_MEDIAL_HA)
        index = _optional(chars, index, limit, mc.MYANMAR_MEDIAL_LA)
        index = _repeat(chars, index, limit, mc.MYANMAR_ASAT)
        index = _repeat(chars, index, limit, mc.MYANMAR_ABOVE_VOWEL)
        index = _repeat(chars, index, limit, mc.MYANMAR_A)
        index = _dot_below_group(chars, index, limit)

    while True:
        var category = _category(chars, index, limit)
        if category == mc.MYANMAR_SYLLABLE_MODIFIER:
            index += 1
        elif category == mc.MYANMAR_TONE:
            index = _repeat(chars, index + 1, limit, mc.MYANMAR_A)
            index = _optional(chars, index, limit, mc.MYANMAR_DOT_BELOW)
            index = _optional(chars, index, limit, mc.MYANMAR_ASAT)
        else:
            break
    return index + Int(_is_joiner(_category(chars, index, limit)))


def scan_myanmar_syllable(chars: Span[UInt32, _], start: Int) -> Tuple[Int, Bool]:
    """Return the exclusive end and whether the range is a Myanmar cluster."""
    if start < 0 or start >= len(chars):
        return (len(chars), False)
    var limit = start + min(len(chars) - start, MAX_SYLLABLE_LEN)
    var first = _category(chars, start, limit)
    if _is_joiner(first):
        return (start + 1, False)
    var has_kinzi = _has_kinzi(chars, start, limit)
    if has_kinzi and _is_base(_category(chars, start + 3, limit)):
        var tail = _optional(chars, start + 4, limit, mc.MYANMAR_VARIATION_SELECTOR)
        return (_syllable_tail(chars, tail, limit), True)
    if _is_base(first):
        var tail = _optional(chars, start + 1, limit, mc.MYANMAR_VARIATION_SELECTOR)
        return (_syllable_tail(chars, tail, limit), True)

    var index = start + 3 if has_kinzi else start
    index = _optional(chars, index, limit, mc.MYANMAR_VARIATION_SELECTOR)
    var end = _syllable_tail(chars, index, limit)
    if end > start:
        return (end, True)
    return (start + 1, False)
