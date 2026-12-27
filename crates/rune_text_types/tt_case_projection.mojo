# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/{mod,project}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unicode casing and per-range display projection with authored byte mappings."""
from rune_alloc.alloc_sort import sort_usize
from rune_hunspell.hunspell_case import _sigma_cased, _sigma_ignorable, lower_map, upper_map
from rune_text_types.tt_case_lines import contains_hard_line_break
from rune_text_types.tt_case_source import CaseBoundary, CaseReplacement, CaseSource, TextCase
from rune_text_types.tt_case_transform import fold_hard_line_breaks, merge_active_transforms, project_uncased
from rune_unicode.utf8 import cp_at, is_boundary, push_cp, utf8_len

comptime CaseOverride = Tuple[UInt32, UInt32, TextCase]
comptime _ValidCase = Tuple[Int, Int, TextCase]
comptime CaseProjection = Tuple[String, CaseSource]


def _following_cased(bytes: Span[UInt8, _], var pos: Int, end: Int) -> Bool:
    while pos < end:
        var cp = cp_at(bytes, pos)
        if not _sigma_ignorable(cp):
            return _sigma_cased(cp)
        pos += utf8_len(bytes[pos])
    return False


def _append_run(
    bytes: Span[UInt8, _], start: Int, end: Int, kind: Optional[TextCase],
    mut shown: String, mut bounds: List[CaseBoundary],
):
    var pos = start
    if not kind:
        var shown_start = shown.byte_length()
        while pos < end:
            bounds.append((UInt32(pos), UInt32(shown_start + pos - start)))
            pos += utf8_len(bytes[pos])
        shown += StringSpan(unsafe_from_utf8=bytes[start:end])
        return

    var uppercase = kind.value() == TextCase.Uppercase
    var has_sigma = False
    if not uppercase:
        for i in range(start, end - 1):
            if bytes[i] == 0xCE and bytes[i + 1] == 0xA3:
                has_sigma = True
                break
    var preceding_cased = False
    while pos < end:
        bounds.append((UInt32(pos), UInt32(shown.byte_length())))
        var c = cp_at(bytes, pos)
        var next = pos + utf8_len(bytes[pos])
        if uppercase:
            var mapped = upper_map(c)
            for i in range(mapped.n):
                push_cp(shown, mapped.get(i))
        else:
            if c == 0x03A3:
                var final = preceding_cased and not _following_cased(bytes, next, end)
                push_cp(shown, UInt32(0x03C2) if final else UInt32(0x03C3))
            else:
                var mapped = lower_map(c)
                for i in range(mapped.n):
                    push_cp(shown, mapped.get(i))
            if has_sigma and not _sigma_ignorable(c):
                preceding_cased = _sigma_cased(c)
        pos = next


def _effective(
    cases: Span[_ValidCase, _], start: Int, end: Int, default_case: Optional[TextCase],
) -> Optional[TextCase]:
    for i in range(len(cases) - 1, -1, -1):
        var chosen = cases[i]
        if chosen[0] <= start and end <= chosen[1]:
            return chosen[2]
    return default_case


def _append_gap(
    bytes: Span[UInt8, _], start: Int, end: Int, default_case: Optional[TextCase],
    cases: Span[_ValidCase, _], mut shown: String, mut bounds: List[CaseBoundary],
):
    var cuts = List[Int]()
    for entry in cases:
        if start < entry[0] < end:
            cuts.append(entry[0])
        if start < entry[1] < end:
            cuts.append(entry[1])
    if len(cuts) == 0:
        _append_run(bytes, start, end, _effective(cases, start, end, default_case), shown, bounds)
        return
    cuts.append(end)
    sort_usize(cuts)
    var run_start = start
    var cursor = cuts[0]
    var run_case = _effective(cases, start, cursor, default_case)
    for i in range(1, len(cuts)):
        var cut = cuts[i]
        if cut == cursor:
            continue
        var next_case = _effective(cases, cursor, cut, default_case)
        if next_case != run_case:
            _append_run(bytes, run_start, cursor, run_case, shown, bounds)
            run_start = cursor
            run_case = next_case
        cursor = cut
    _append_run(bytes, run_start, end, run_case, shown, bounds)


def case_source(kind: TextCase, var text: String) -> CaseProjection:
    """Returns one whole-string case transformation and its authored byte map."""
    var shown = String()
    var bounds = List[CaseBoundary]()
    var length = text.byte_length()
    _append_run(text.as_bytes(), 0, length, kind, shown, bounds)
    bounds.append((UInt32(length), UInt32(shown.byte_length())))
    var source = CaseSource(text^, bounds^, False)
    return (shown^, source^)


def project_with(
    var text: String, default_case: Optional[TextCase], case_ranges: Span[CaseOverride, _],
    concealed: Span[CaseBoundary, _], replacements: Span[CaseReplacement, _],
    collapse_hard_breaks: Bool,
) raises -> CaseProjection:
    """Applies casing to gaps between literal/hidden replacements, with later case ranges winning."""
    var length = text.byte_length()
    var valid_cases = List[_ValidCase](capacity=len(case_ranges))
    for entry in case_ranges:
        var start = min(Int(entry[0]), length)
        var end = min(Int(entry[1]), length)
        if start < end and is_boundary(text.as_bytes(), start) and is_boundary(text.as_bytes(), end):
            valid_cases.append((start, end, entry[2]))
    if len(valid_cases) == 0 and not default_case:
        return project_uncased(text^, concealed, replacements, collapse_hard_breaks)
    var fold = collapse_hard_breaks and contains_hard_line_break(text)
    if not fold and len(valid_cases) == 0 and len(concealed) == 0 and len(replacements) == 0:
        return case_source(default_case.value(), text^)

    var active = merge_active_transforms(text, concealed, replacements)
    if fold:
        var folded = fold_hard_line_breaks(text, Span(active))
        active = folded^
    var shown = String()
    var bounds = List[CaseBoundary]()
    var cursor = 0
    var has_concealed = False
    for entry in active:
        if cursor < entry[0]:
            _append_gap(text.as_bytes(), cursor, entry[0], default_case, Span(valid_cases), shown, bounds)
        bounds.append((UInt32(entry[0]), UInt32(shown.byte_length())))
        shown += entry[2]
        has_concealed = has_concealed or entry[2].byte_length() == 0
        cursor = entry[1]
    if cursor < length:
        _append_gap(text.as_bytes(), cursor, length, default_case, Span(valid_cases), shown, bounds)
    bounds.append((UInt32(length), UInt32(shown.byte_length())))
    var source = CaseSource(text^, bounds^, has_concealed)
    return (shown^, source^)


def project(
    var text: String, default_case: Optional[TextCase], case_ranges: Span[CaseOverride, _],
    concealed: Span[CaseBoundary, _], replacements: Span[CaseReplacement, _],
) raises -> CaseProjection:
    return project_with(text^, default_case, case_ranges, concealed, replacements, False)
