# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/replace.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UTF-8-safe disjoint replacement planning for plain text edits."""

from rune_unicode.utf8 import is_boundary


@fieldwise_init
struct TextReplacement(Movable):
    var start: Int
    var end: Int
    var text: String


def apply_replacements(
    source: String, replacements: List[TextReplacement]
) -> Optional[String]:
    """Apply sorted, non-overlapping byte ranges or return None if any range is invalid.

    Empty ranges insert at a boundary. All coordinates are checked against the original text,
    which lets callers combine multi-caret edits without offset drift.
    """
    var bytes = source.as_bytes()
    var cursor = 0
    var previous_start = -1
    var previous_end = -1
    var result = String()
    for i in range(len(replacements)):
        ref item = replacements[i]
        if (
            item.start < cursor
            or item.end < item.start
            or item.end > len(bytes)
            or not is_boundary(bytes, item.start)
            or not is_boundary(bytes, item.end)
        ):
            return None
        if (
            item.start == previous_start
            and item.start == item.end
            and previous_start == previous_end
        ):
            return None
        result += source[byte = cursor : item.start]
        result += item.text
        cursor = item.end
        previous_start = item.start
        previous_end = item.end
    result += source[byte=cursor:]
    return Optional[String](result^)
