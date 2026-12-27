# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_case_source import CaseBoundary, CaseRange, CaseSource, canonicalize_concealed, canonicalize_replacements


def _next(mut state: UInt32, modulus: UInt32) -> UInt32:
    state = state * 1664525 + 1013904223
    return (state >> 16) % modulus


def _range(pair: Optional[CaseBoundary]) -> String:
    if not pair:
        return "-"
    return String(pair.value()[0]) + "," + String(pair.value()[1])


def main() raises:
    var state = UInt32(44)
    var chars: List[String] = ["a", "é", "א", "🙂", "\n", "́", "\x00"]
    for case_id in range(4096):
        var bounds = List[CaseBoundary]()
        var text = String()
        var shown: UInt32 = 0
        var hidden = False
        var prev_hidden = False
        for _ in range(case_id % 31):
            var cp = chars[Int(_next(state, UInt32(len(chars))))]
            var width = _next(state, 8)
            if width == 0 and prev_hidden:
                width = 1
            bounds.append((UInt32(text.byte_length()), shown))
            text += cp
            shown += width
            prev_hidden = width == 0
            hidden = hidden or prev_hidden
        bounds.append((UInt32(text.byte_length()), shown))
        var source = CaseSource(text.copy(), bounds^, hidden)
        var row = String(case_id) + " " + String(source.shown_len()) + " " + String(Int(source.has_concealed()))
        for i in range(max(text.byte_length(), Int(shown)) + 2):
            var at = UInt32(i)
            row += "|" + String(source.shown(at, False)) + "," + String(source.shown(at, True))
            row += "," + String(source.source(at, False)) + "," + String(source.source(at, True))
            var end = _next(state, shown + 3)
            row += ":" + _range(source.source_range(at, end)) + ":" + _range(source.inner_source_range(at, end))
        var raw = List[CaseRange]()
        var replacement = List[Tuple[CaseRange, String]]()
        for j in range(case_id % 23):
            var start = UInt(_next(state, UInt32(text.byte_length() + 4)))
            var end = UInt(_next(state, UInt32(text.byte_length() + 4)))
            raw.append((start, end))
            replacement.append(((start, end), String(j)))
        row += " "
        for pair in canonicalize_concealed(text, Span(raw)):
            row += "|" + String(pair[0]) + "," + String(pair[1])
        row += " "
        for pair in canonicalize_replacements(text, Span(replacement)):
            row += "|" + String(pair[0]) + "," + String(pair[1]) + "," + pair[2]
        print(row)
