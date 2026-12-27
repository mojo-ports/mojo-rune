# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/{mod,project}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Conceal and replacement projection, including optional hard-line-break folding."""
from rune_text_types.tt_case_lines import contains_hard_line_break, is_hard_line_break
from rune_text_types.tt_case_source import CaseBoundary, CaseRange, CaseReplacement, CaseSource, canonicalize_concealed, sort_dedup_replacements
from rune_unicode.utf8 import cp_at, floor_boundary, utf8_len

comptime ActiveTransform = Tuple[Int, Int, String]
comptime _PendingTransform = Tuple[Int, Int, Bool]


def _push_active(mut out: List[ActiveTransform], start: Int, end: Int, var replacement: String):
    var last = len(out) - 1
    if replacement.byte_length() == 0 and last >= 0 and out[last][2].byte_length() == 0 and start <= out[last][1]:
        out[last][1] = max(out[last][1], end)
    else:
        out.append((start, end, replacement^))


def merge_active_transforms(
    text: StringSpan, concealed: Span[CaseBoundary, _], replacements: Span[CaseReplacement, _],
) raises -> List[ActiveTransform]:
    """Merges normalized spans, prioritizing concealment over overlapping replacements."""
    var ranges = List[CaseRange](capacity=len(concealed))
    for span in concealed:
        ranges.append((UInt(span[0]), UInt(span[1])))
    var hidden = canonicalize_concealed(text, Span(ranges))
    var bytes = text.as_bytes()
    var canonical = List[CaseReplacement](capacity=len(replacements))
    for span in replacements:
        var start = floor_boundary(bytes, Int(span[0]))
        var end = floor_boundary(bytes, Int(span[1]))
        if start < end:
            canonical.append((UInt32(start), UInt32(end), span[2].copy()))
    sort_dedup_replacements(canonical)

    var out = List[ActiveTransform](capacity=len(hidden) + len(canonical))
    var ci = 0
    var ri = 0
    while ci < len(hidden) and ri < len(canonical):
        if hidden[ci][1] <= canonical[ri][0]:
            _push_active(out, Int(hidden[ci][0]), Int(hidden[ci][1]), "")
            ci += 1
        else:
            if canonical[ri][1] <= hidden[ci][0]:
                _push_active(out, Int(canonical[ri][0]), Int(canonical[ri][1]), canonical[ri][2].copy())
            ri += 1
    for i in range(ci, len(hidden)):
        _push_active(out, Int(hidden[i][0]), Int(hidden[i][1]), "")
    for i in range(ri, len(canonical)):
        _push_active(out, Int(canonical[i][0]), Int(canonical[i][1]), canonical[i][2].copy())
    return out^


def _flush_pending(
    mut pending: List[_PendingTransform], mut out: List[ActiveTransform], before: Bool, after: Bool,
):
    var can_space = before and after
    for entry in pending:
        var emits_space = entry[2] and can_space
        _push_active(out, entry[0], entry[1], String(" " if emits_space else ""))
        if emits_space:
            can_space = False
    pending.clear()


def _scan_gap(
    bytes: Span[UInt8, _], start: Int, end: Int,
    mut pending: List[_PendingTransform], mut out: List[ActiveTransform], mut seen_visible: Bool,
):
    var pos = start
    var break_start = -1
    while pos < end:
        var cp = cp_at(bytes, pos)
        if is_hard_line_break(cp):
            if break_start < 0:
                break_start = pos
        else:
            if break_start >= 0:
                pending.append((break_start, pos, True))
                break_start = -1
            if len(pending) != 0:
                _flush_pending(pending, out, seen_visible, True)
            seen_visible = True
        pos += utf8_len(bytes[pos])
    if break_start >= 0:
        pending.append((break_start, end, True))


def fold_hard_line_breaks(
    text: StringSpan, active: Span[ActiveTransform, _],
) -> List[ActiveTransform]:
    """Folds maximal untransformed breaks around sorted, disjoint active transforms."""
    var bytes = text.as_bytes()
    var pending = List[_PendingTransform]()
    var out = List[ActiveTransform](capacity=len(active) + 2)
    var seen_visible = False
    var cursor = 0
    for entry in active:
        if cursor < entry[0]:
            _scan_gap(bytes, cursor, entry[0], pending, out, seen_visible)
        if entry[2].byte_length() == 0:
            pending.append((entry[0], entry[1], False))
        else:
            if len(pending) != 0:
                _flush_pending(pending, out, seen_visible, True)
            seen_visible = True
            out.append(entry.copy())
        cursor = entry[1]
    if cursor < len(bytes):
        _scan_gap(bytes, cursor, len(bytes), pending, out, seen_visible)
    _flush_pending(pending, out, seen_visible, False)
    return out^


def _push_gap(
    bytes: Span[UInt8, _], start: Int, end: Int, mut shown: String, mut bounds: List[CaseBoundary],
):
    var at = UInt32(shown.byte_length())
    var pos = start
    while pos < end:
        bounds.append((UInt32(pos), at + UInt32(pos - start)))
        pos += utf8_len(bytes[pos])
    shown += StringSpan(unsafe_from_utf8=bytes[start:end])


def project_uncased(
    var text: String, concealed: Span[CaseBoundary, _],
    replacements: Span[CaseReplacement, _], collapse_hard_breaks: Bool = False,
) raises -> Tuple[String, CaseSource]:
    """Projects only conceal/replacement transforms and optional hard-break folding."""
    var active = merge_active_transforms(text, concealed, replacements)
    if collapse_hard_breaks and contains_hard_line_break(text):
        var folded = fold_hard_line_breaks(text, Span(active))
        active = folded^
    var bytes = text.as_bytes()
    var shown = String()
    var bounds = List[CaseBoundary]()
    var has_concealed = False
    var cursor = 0
    for entry in active:
        if cursor < entry[0]:
            _push_gap(bytes, cursor, entry[0], shown, bounds)
        bounds.append((UInt32(entry[0]), UInt32(shown.byte_length())))
        shown += entry[2]
        has_concealed = has_concealed or entry[2].byte_length() == 0
        cursor = entry[1]
    if cursor < len(bytes):
        _push_gap(bytes, cursor, len(bytes), shown, bounds)
    bounds.append((UInt32(len(bytes)), UInt32(shown.byte_length())))
    var source = CaseSource(text^, bounds^, has_concealed)
    return (shown^, source^)
