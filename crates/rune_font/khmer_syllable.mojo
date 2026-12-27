# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/khmer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Khmer character categories, split matras, and syllable boundaries."""

from rune_font.indic_category import MAX_SYLLABLE_LEN

comptime KHMER_OTHER: UInt8 = 0
comptime KHMER_CONSONANT: UInt8 = 1
comptime KHMER_VOWEL: UInt8 = 2
comptime KHMER_COENG: UInt8 = 3
comptime KHMER_ZWNJ: UInt8 = 4
comptime KHMER_ZWJ: UInt8 = 5
comptime KHMER_PLACEHOLDER: UInt8 = 6
comptime KHMER_DOTTED_CIRCLE: UInt8 = 7
comptime KHMER_RO: UInt8 = 8
comptime KHMER_ABOVE_VOWEL: UInt8 = 9
comptime KHMER_BELOW_VOWEL: UInt8 = 10
comptime KHMER_PREBASE_VOWEL: UInt8 = 11
comptime KHMER_POSTBASE_VOWEL: UInt8 = 12
comptime KHMER_ROBATIC: UInt8 = 13
comptime KHMER_XGROUP: UInt8 = 14
comptime KHMER_YGROUP: UInt8 = 15


def khmer_category(cp: UInt32) -> UInt8:
    if 0x1780 <= cp <= 0x17B3:
        if cp == 0x179A:
            return KHMER_RO
        return KHMER_CONSONANT if cp < 0x17A3 else KHMER_VOWEL
    if cp == 0x17D2:
        return KHMER_COENG
    if cp == 0x200C:
        return KHMER_ZWNJ
    if cp == 0x200D:
        return KHMER_ZWJ
    if cp == 0x00A0 or cp == 0x17D9 or 0x17E0 <= cp <= 0x17E9:
        return KHMER_PLACEHOLDER
    if cp == 0x25CC:
        return KHMER_DOTTED_CIRCLE
    if 0x17B7 <= cp <= 0x17BA or cp == 0x17BE:
        return KHMER_ABOVE_VOWEL
    if 0x17BB <= cp <= 0x17BD:
        return KHMER_BELOW_VOWEL
    if 0x17C1 <= cp <= 0x17C3:
        return KHMER_PREBASE_VOWEL
    if cp == 0x17B6 or 0x17BF <= cp <= 0x17C0 or 0x17C4 <= cp <= 0x17C5:
        return KHMER_POSTBASE_VOWEL
    if 0x17C9 <= cp <= 0x17CA or cp == 0x17CC:
        return KHMER_ROBATIC
    if cp == 0x17C6 or cp == 0x17CB or 0x17CD <= cp <= 0x17D1:
        return KHMER_XGROUP
    if 0x17C7 <= cp <= 0x17C8 or cp == 0x17D3 or cp == 0x17DD:
        return KHMER_YGROUP
    return KHMER_OTHER


def is_khmer_split_matra(cp: UInt32) -> Bool:
    return 0x17BE <= cp <= 0x17C0 or 0x17C4 <= cp <= 0x17C5


def _is_consonant(category: UInt8) -> Bool:
    return (
        category == KHMER_CONSONANT
        or category == KHMER_RO
        or category == KHMER_VOWEL
    )


def _is_joiner(category: UInt8) -> Bool:
    return category == KHMER_ZWJ or category == KHMER_ZWNJ


def _consume_consonant(chars: Span[UInt32, _], index: Int, limit: Int) -> Int:
    var next = index + 1
    if next < limit and khmer_category(chars[next]) == KHMER_ROBATIC:
        return next + 1
    if (
        next + 1 < limit
        and _is_joiner(khmer_category(chars[next]))
        and khmer_category(chars[next + 1]) == KHMER_ROBATIC
    ):
        return next + 2
    return next


def _consume_xgroup(chars: Span[UInt32, _], start: Int, limit: Int) -> Int:
    var index = start
    while index < limit:
        var next = index
        while next < limit and _is_joiner(khmer_category(chars[next])):
            next += 1
        if next >= limit or khmer_category(chars[next]) != KHMER_XGROUP:
            break
        index = next + 1
    return index


def _consume_tail(chars: Span[UInt32, _], start: Int, limit: Int) -> Int:
    var index = start
    if index < limit and khmer_category(chars[index]) == KHMER_ROBATIC:
        index += 1
    while (
        index + 1 < limit
        and khmer_category(chars[index]) == KHMER_COENG
        and _is_consonant(khmer_category(chars[index + 1]))
    ):
        index = _consume_consonant(chars, index + 1, limit)
    if index < limit and khmer_category(chars[index]) == KHMER_COENG:
        return index + 1

    index = _consume_xgroup(chars, index, limit)
    if index < limit and khmer_category(chars[index]) == KHMER_PREBASE_VOWEL:
        index += 1
    index = _consume_xgroup(chars, index, limit)
    if index < limit and khmer_category(chars[index]) == KHMER_BELOW_VOWEL:
        index += 1
    index = _consume_xgroup(chars, index, limit)
    if index < limit and khmer_category(chars[index]) == KHMER_ABOVE_VOWEL:
        index += 1
    elif (
        index + 1 < limit
        and _is_joiner(khmer_category(chars[index]))
        and khmer_category(chars[index + 1]) == KHMER_ABOVE_VOWEL
    ):
        index += 2
    index = _consume_xgroup(chars, index, limit)
    if index < limit and khmer_category(chars[index]) == KHMER_POSTBASE_VOWEL:
        index += 1
    index = _consume_xgroup(chars, index, limit)
    if (
        index + 1 < limit
        and khmer_category(chars[index]) == KHMER_COENG
        and _is_consonant(khmer_category(chars[index + 1]))
    ):
        index += 2
    while index < limit and khmer_category(chars[index]) == KHMER_YGROUP:
        index += 1
    return index


def scan_khmer_syllable(chars: Span[UInt32, _], start: Int) -> Tuple[Int, Bool]:
    """Return the exclusive end and whether this is a Khmer cluster."""
    if start < 0 or start >= len(chars):
        return (len(chars), False)
    var limit = start + min(len(chars) - start, MAX_SYLLABLE_LEN)
    var first = khmer_category(chars[start])
    var tail_start = start
    if _is_consonant(first):
        tail_start = _consume_consonant(chars, start, limit)
    elif first == KHMER_PLACEHOLDER or first == KHMER_DOTTED_CIRCLE:
        tail_start += 1
    var end = _consume_tail(chars, tail_start, limit)
    if end > start:
        return (end, True)
    return (start + 1, False)
