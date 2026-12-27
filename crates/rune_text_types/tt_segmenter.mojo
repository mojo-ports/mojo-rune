# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #29 word boundaries and Chromium word-end tailoring.

Call tailor_word_ends with platform dictionary offsets when available. The
default words and word_ends entry points use the Unicode rule-based fallback.
"""
from rune_unicode.enums import GeneralCategory, WordBreak
from rune_unicode.lib import general_category, word_break
from rune_unicode.utf8 import cp_at, floor_boundary, prev_cp_start, utf8_len
from rune_unicode.word import WordSegment, split_word_bound_indices, word_break_boundaries
from rune_unicode.grapheme import (
    GraphemeIndex,
    ceil_grapheme_boundary,
    floor_grapheme_boundary,
    grapheme_indices,
    graphemes,
    next_grapheme_boundary,
    prev_grapheme_boundary,
)


def words(text: String) -> List[Int]:
    var boundaries = word_break_boundaries(text)
    var out = List[Int](capacity=len(boundaries) - 1)
    for i in range(1, len(boundaries)):
        out.append(boundaries[i])
    return out^


def _full_stop(cp: UInt32) -> Bool:
    return cp == 0x2E or cp == 0x2024 or cp == 0xFE52 or cp == 0xFF0E


def _splits(cp: UInt32) -> Bool:
    return _full_stop(cp) or cp == 0x3A or cp == 0xFE13 or cp == 0xFE55 or cp == 0xFF1A


def _is_numeric(cp: UInt32) -> Bool:
    var category = general_category(cp)
    return (
        category == GeneralCategory.DecimalNumber
        or category == GeneralCategory.LetterNumber
        or category == GeneralCategory.OtherNumber
    )


def _append_distinct(mut out: List[Int], offset: Int):
    if len(out) == 0 or out[len(out) - 1] != offset:
        out.append(offset)


def tailor_word_ends(text: String, raw_ends: List[Int]) -> List[Int]:
    """Split full stops and colons in word segments, preserving decimal full stops."""
    var out = List[Int](capacity=len(raw_ends))
    var bytes = text.as_bytes()
    var start = 0
    for end in raw_ends:
        var at = start
        while at < end:
            var cp = cp_at(bytes, at)
            var next_pos = at + utf8_len(bytes[at])
            if at > start and _splits(cp):
                var joins_digits = (
                    _full_stop(cp)
                    and next_pos < len(bytes)
                    and _is_numeric(cp_at(bytes, prev_cp_start(bytes, at)))
                    and _is_numeric(cp_at(bytes, next_pos))
                )
                if not joins_digits:
                    _append_distinct(out, at)
                    _append_distinct(out, next_pos)
            at = next_pos
        _append_distinct(out, end)
        start = end
    return out^


def word_ends(text: String) -> List[Int]:
    return tailor_word_ends(text, words(text))


def _is_whitespace(cp: UInt32) -> Bool:
    return (
        (cp >= 0x09 and cp <= 0x0D)
        or cp == 0x20
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200A)
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def is_word_segment(seg: String) -> Bool:
    """Return whether the segment contains a non-whitespace, non-format scalar."""
    var bytes = seg.as_bytes()
    var at = 0
    while at < len(bytes):
        var cp = cp_at(bytes, at)
        if not _is_whitespace(cp) and (cp < 0x80 or word_break(cp) != WordBreak.Format):
            return True
        at += utf8_len(bytes[at])
    return False


def non_complex_word_starts(text: String, max_byte: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for seg in split_word_bound_indices(text):
        if seg.start >= max_byte or seg.start >= 256:
            break
        if seg.start > 0 and is_word_segment(seg.text):
            out.append(UInt8(seg.start))
    return out^


def word_starts_for_lengths(text: String, lengths: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    var byte_pos = 0
    var char_idx = 0
    for seg in split_word_bound_indices(text):
        if seg.start == 0 or not is_word_segment(seg.text):
            continue
        while char_idx < len(lengths) and byte_pos < seg.start:
            byte_pos += Int(lengths[char_idx])
            char_idx += 1
        if char_idx >= 256:
            break
        if byte_pos == seg.start and char_idx < len(lengths):
            out.append(UInt8(char_idx))
    return out^


comptime WORD_WINDOW_HALF = 256


def _is_graphic(byte: UInt8) -> Bool:
    return byte >= 0x21 and byte <= 0x7E


def _is_safe_space_run(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    return (
        start > 0 and end < len(bytes) and _is_graphic(bytes[start - 1]) and _is_graphic(bytes[end])
    )


def word_window(line: String, at: Int, half: Int) -> Tuple[Int, Int]:
    var bytes = line.as_bytes()
    var cursor = floor_boundary(bytes, max(0, at))
    var left = cursor
    var non_space = 0
    var win_start = 0
    while left > 0:
        if bytes[left - 1] == 0x20:
            var space_end = left
            while left > 0 and bytes[left - 1] == 0x20:
                left -= 1
            if (
                non_space >= half
                and space_end < cursor
                and _is_safe_space_run(bytes, left, space_end)
            ):
                win_start = space_end
                break
        else:
            left -= 1
            non_space += 1

    var right = cursor
    non_space = 0
    var win_end = len(bytes)
    while right < len(bytes):
        if bytes[right] == 0x20:
            var space_start = right
            while right < len(bytes) and bytes[right] == 0x20:
                right += 1
            if (
                non_space >= half
                and space_start > cursor
                and _is_safe_space_run(bytes, space_start, right)
            ):
                win_end = space_start
                break
        else:
            right += 1
            non_space += 1
    return (win_start, win_end)
