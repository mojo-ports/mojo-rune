# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/{mod,project}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_case_projection import CaseOverride, case_source, project_with
from rune_text_types.tt_case_source import CaseBoundary, CaseReplacement, TextCase
from rune_unicode.utf8 import push_cp


def _next(mut state: UInt32, modulus: UInt32) -> UInt32:
    state = state * 1664525 + 1013904223
    return (state >> 16) % modulus


def main() raises:
    var pieces: List[String] = ["A", "Σ", "ß", "ﬃ", "İ", "\u0301", "-", "'", "é", "ά", "א", "\n", "\r", "\u0085", "🙂", "\x00", " ", "ა", "ſ", "ẞ", "𐐨", "ᾀ"]
    var literal: List[String] = ["", "FI", "Σ", "İ", "ß", "🚀", "\n"]
    var state = UInt32(44)
    for case_id in range(4096):
        var text = String()
        for _ in range(case_id % 41):
            text += pieces[Int(_next(state, UInt32(len(pieces))))]
        var conceal = List[CaseBoundary]()
        var replacements = List[CaseReplacement]()
        var cases = List[CaseOverride]()
        var limit = UInt32(text.byte_length() + 3)
        for j in range(case_id % 17):
            var a = _next(state, limit)
            var b = _next(state, limit)
            if j % 4 == 0:
                conceal.append((a, b))
            elif j % 4 == 1:
                var rep = literal[Int(_next(state, UInt32(len(literal))))].copy()
                replacements.append((a, b, rep^))
            else:
                var kind = TextCase.Uppercase if j % 2 == 0 else TextCase.Lowercase
                cases.append((a, b, kind))
        var default_case = Optional[TextCase]()
        if case_id % 3 == 1:
            default_case = TextCase.Lowercase
        elif case_id % 3 == 2:
            default_case = TextCase.Uppercase
        var p = project_with(text^, default_case, Span(cases), Span(conceal), Span(replacements), case_id % 2 == 0)
        var row = String(case_id) + " "
        for byte in p[0].as_bytes():
            row += String(byte) + ","
        row += " " + String(Int(p[1].has_concealed()))
        for b in p[1]._bounds:
            row += "|" + String(b[0]) + ":" + String(b[1])
        print(row)

    # Compare the case mapping of every Unicode scalar. Batches keep output calls small.
    for start in range(0, 0x110000, 256):
        if 0xD800 <= start < 0xE000:
            continue
        var text = String()
        for codepoint in range(start, start + 256):
            push_cp(text, UInt32(codepoint))
        var upper = case_source(TextCase.Uppercase, text.copy())
        var lower = case_source(TextCase.Lowercase, text^)
        print(upper[0].byte_length(), upper[0])
        print(lower[0].byte_length(), lower[0])
