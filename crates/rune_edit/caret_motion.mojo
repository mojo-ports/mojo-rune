# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/caret_motion.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout-free word and hard-line caret destinations."""

from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category
from rune_unicode.utf8 import cp_at, floor_boundary, utf8_len
from rune_text_types.tt_segmenter import (
    WORD_WINDOW_HALF,
    word_ends,
    word_window,
)


enum RunKind(Copyable, Equatable, ImplicitlyCopyable):
    case Word
    case Punct
    case Space
    case Break


@fieldwise_init
struct CaretRun(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var kind: RunKind


def _is_space(cp: UInt32) -> Bool:
    return (
        0x09 <= cp <= 0x0D
        or cp == 0x20
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or 0x2000 <= cp <= 0x200A
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _is_alnum_or_underscore(cp: UInt32) -> Bool:
    var cat = general_category(cp)
    return (
        cp == 0x5F
        or cat == GeneralCategory.UppercaseLetter
        or cat == GeneralCategory.LowercaseLetter
        or cat == GeneralCategory.TitlecaseLetter
        or cat == GeneralCategory.ModifierLetter
        or cat == GeneralCategory.OtherLetter
        or cat == GeneralCategory.DecimalNumber
        or cat == GeneralCategory.LetterNumber
        or cat == GeneralCategory.OtherNumber
    )


def _segment_kind(text: String) -> RunKind:
    var bytes = text.as_bytes()
    var at = 0
    var has_word = False
    var has_nonspace = False
    while at < len(bytes):
        var cp = cp_at(bytes, at)
        has_word = has_word or _is_alnum_or_underscore(cp)
        has_nonspace = has_nonspace or not _is_space(cp)
        at += utf8_len(bytes[at])
    if not has_nonspace:
        return RunKind.Space
    if has_word:
        return RunKind.Word
    return RunKind.Punct


def _push_run(mut runs: List[CaretRun], start: Int, end: Int, kind: RunKind):
    if start >= end:
        return
    if (
        len(runs) != 0
        and runs[len(runs) - 1].kind == kind
        and kind != RunKind.Word
    ):
        runs[len(runs) - 1].end = end
    else:
        runs.append(CaretRun(start, end, kind))


def _push_segmented_chunk(line: String, base: Int, mut runs: List[CaretRun]):
    var start = 0
    for end in word_ends(line):
        if start < end:
            var part = String(line[byte=start:end])
            _push_run(runs, base + start, base + end, _segment_kind(part))
        start = end


def _push_line_runs(line: String, base: Int, mut runs: List[CaretRun]):
    var bytes = line.as_bytes()
    if len(bytes) < 64:
        _push_segmented_chunk(line, base, runs)
        return

    # Long plain ASCII space runs are already known word separators. Keep them out
    # of Unicode dictionary segmentation, which otherwise walks every byte in the run.
    var chunk_start = 0
    var i = 0
    while i < len(bytes):
        if bytes[i] == 0x20:
            var space_start = i
            while i < len(bytes) and bytes[i] == 0x20:
                i += 1
            var space_end = i
            var right_safe = space_end == len(bytes) or bytes[space_end] < 0x80
            var cut_start = space_start
            if space_start > chunk_start and bytes[space_start - 1] >= 0x80:
                cut_start += 1
            if right_safe and space_end - cut_start >= 64:
                _push_segmented_chunk(
                    String(line[byte=chunk_start:cut_start]),
                    base + chunk_start,
                    runs,
                )
                _push_run(
                    runs, base + cut_start, base + space_end, RunKind.Space
                )
                chunk_start = space_end
        else:
            i += 1
    _push_segmented_chunk(
        String(line[byte=chunk_start:]), base + chunk_start, runs
    )


def caret_runs(text: String) -> List[CaretRun]:
    """Split text into word, punctuation, whitespace and line-break runs."""
    var out = List[CaretRun]()
    var bytes = text.as_bytes()
    var line_start = 0
    var i = 0
    while i < len(bytes):
        if bytes[i] == 10:
            var line_end = i
            if line_end > line_start and bytes[line_end - 1] == 13:
                line_end -= 1
            _push_line_runs(
                String(text[byte=line_start:line_end]), line_start, out
            )
            _push_run(out, line_end, i + 1, RunKind.Break)
            line_start = i + 1
            i += 1
        else:
            i += 1
    if line_start < len(bytes):
        _push_line_runs(String(text[byte=line_start:]), line_start, out)
    return out^


def _line_window_runs(text: String, at: Int) -> List[CaretRun]:
    """Segment only the safe word window around `at` in its hard line."""
    var bytes = text.as_bytes()
    var line_start = at
    while line_start > 0 and bytes[line_start - 1] != 10:
        line_start -= 1
    var line_end = at
    while line_end < len(bytes) and bytes[line_end] != 10:
        line_end += 1
    if line_end > line_start and bytes[line_end - 1] == 13:
        line_end -= 1
    var line = String(text[byte=line_start:line_end])
    var relative = min(at - line_start, line.byte_length())
    var window = word_window(line, relative, WORD_WINDOW_HALF)
    var out = List[CaretRun]()
    _push_line_runs(
        String(line[byte = window[0] : window[1]]), line_start + window[0], out
    )
    return out^


def _snap_back_crlf(bytes: Span[UInt8, _], at: Int) -> Int:
    if at > 0 and at < len(bytes) and bytes[at - 1] == 13 and bytes[at] == 10:
        return at - 1
    return at


def _snap_forward_crlf(bytes: Span[UInt8, _], at: Int) -> Int:
    if at > 0 and at < len(bytes) and bytes[at - 1] == 13 and bytes[at] == 10:
        return at + 1
    return at


def prev_word_in(text: String, index: Int) -> Int:
    """Move to the previous word or punctuation run, skipping intervening whitespace.
    """
    var bytes = text.as_bytes()
    var at = _snap_back_crlf(bytes, floor_boundary(bytes, max(0, index)))
    while at > 0:
        var runs = _line_window_runs(text, at)
        var found = False
        for run in runs:
            if run.start < at and at <= run.end:
                if (
                    run.kind == RunKind.Space
                    and run.start > 0
                    and bytes[run.start - 1] == 10
                ):
                    return run.start
                if run.kind == RunKind.Space or run.kind == RunKind.Break:
                    at = run.start
                else:
                    return run.start
                found = True
                break
        if not found:
            if bytes[at - 1] == 10:
                at -= 1
                if at > 0 and bytes[at - 1] == 13:
                    at -= 1
            else:
                return 0
    return 0


def next_word_in(text: String, index: Int, macos: Bool = False) -> Int:
    """Move one word forward, with macOS ending at the word and other hosts skipping spaces.
    """
    var bytes = text.as_bytes()
    var at = _snap_forward_crlf(bytes, floor_boundary(bytes, max(0, index)))
    if at >= len(bytes):
        return len(bytes)
    if bytes[at] == 10:
        return at + 1
    if bytes[at] == 13 and at + 1 < len(bytes) and bytes[at + 1] == 10:
        return at + 2
    var runs = _line_window_runs(text, at)
    var current_index = -1
    for i in range(len(runs)):
        if runs[i].start <= at and at < runs[i].end:
            current_index = i
            break
        if at < runs[i].start:
            current_index = i
            break
    if current_index < 0:
        return len(bytes)
    var current = runs[current_index]
    if current.kind == RunKind.Space or current.kind == RunKind.Break:
        return _snap_forward_crlf(bytes, current.end)
    var end = current.end
    if macos or current_index + 1 >= len(runs):
        return end
    var after = runs[current_index + 1]
    if after.kind != RunKind.Space:
        return end
    if current_index + 2 < len(runs):
        var next = runs[current_index + 2]
        if next.kind == RunKind.Word or next.kind == RunKind.Punct:
            return after.end
    return end


def line_edge(text: String, index: Int, end: Bool) -> Int:
    """Return the logical start or end of the hard line containing `index`."""
    var bytes = text.as_bytes()
    var at = _snap_back_crlf(bytes, floor_boundary(bytes, max(0, index)))
    if end:
        var i = at
        while i < len(bytes) and bytes[i] != 10:
            i += 1
        if i > 0 and i < len(bytes) and bytes[i - 1] == 13:
            i -= 1
        return i
    var i = at
    while i > 0 and bytes[i - 1] != 10:
        i -= 1
    return i


def paragraph_edge(text: String, index: Int, end: Bool) -> Int:
    """Return the start or end of the hard paragraph containing `index`."""
    return line_edge(text, index, end)
