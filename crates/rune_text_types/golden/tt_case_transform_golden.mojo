# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/project.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_case_source import CaseBoundary, CaseReplacement
from rune_text_types.tt_case_transform import ActiveTransform, fold_hard_line_breaks, merge_active_transforms, project_uncased


def _next(mut state: UInt32, modulus: UInt32) -> UInt32:
    state = state * 1664525 + 1013904223
    return (state >> 16) % modulus


def _bytes(text: StringSpan) -> String:
    var out = String()
    for byte in text.as_bytes():
        out += String(byte) + ","
    return out^


def _describe(spans: Span[ActiveTransform, _]) -> String:
    var out = String()
    for span in spans:
        out += "|" + String(span[0]) + ":" + String(span[1]) + ":" + _bytes(span[2])
    return out^


def main() raises:
    var state = UInt32(44)
    var pieces: List[String] = ["a", "é", "א", "🙂", "\n", "\r", "\x0B", "\x0C", "\u0085", "\u2028", "\u2029", " ", "\x00"]
    var values: List[String] = ["", "X", "YY", "\n", "É", "🙂", " \r\n"]
    for case_id in range(4096):
        var text = String()
        for _ in range(case_id % 39):
            text += pieces[Int(_next(state, UInt32(len(pieces))))]
        var concealed = List[CaseBoundary]()
        var replacements = List[CaseReplacement]()
        var limit = UInt32(text.byte_length() + 3)
        for j in range(case_id % 13):
            var a = _next(state, limit)
            var b = _next(state, limit)
            if j % 3 == 0:
                concealed.append((a, b))
            else:
                var v = values[Int(_next(state, UInt32(len(values))))].copy()
                replacements.append((a, b, v^))
        var c = Span(concealed)
        var r = Span(replacements)
        var active = merge_active_transforms(text, c, r)
        var folded = fold_hard_line_breaks(text, Span(active))
        var projected = project_uncased(text^, c, r, case_id % 2 == 0)
        var shown = projected[0]
        var source = projected[1].copy()
        var row = String(case_id) + " " + _describe(Span(active)) + " " + _describe(Span(folded))
        row += " " + _bytes(shown) + " " + String(Int(source.has_concealed()))
        for b in source._bounds:
            row += "|" + String(b[0]) + ":" + String(b[1])
        print(row)
