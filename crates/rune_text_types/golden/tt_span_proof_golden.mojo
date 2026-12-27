# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/proof.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_core.color import Color
from rune_text_types.tt_span import ColorSpan, Span as TextSpan
from rune_text_types.tt_span_proof import CertifiedSpans, SpanProof, resolve_layout_spans


def _next(mut state: UInt32, count: UInt32) -> UInt32:
    state = state * 1664525 + 1013904223
    return (state >> 16) % count


def _flags(proof: SpanProof) -> Int:
    return Int(proof.is_paint_only()) + 2 * Int(proof.is_sorted_disjoint())


def _describe(c: CertifiedSpans) -> String:
    var resolved = resolve_layout_spans(c.as_slice(), c.proof())
    var out = String(_flags(c.proof())) + "/" + String(Int(resolved[1])) + "/" + String(Int(resolved[2]))
    for span in c.as_slice():
        out += "," + String(span.start) + ":" + String(span.end) + ":" + String(Int(span.affects_layout()))
    out += ";"
    for span in resolved[0]:
        out += "," + String(span.start) + ":" + String(span.end)
    return out^


def main() raises:
    var state = UInt32(44)
    for case_id in range(4096):
        var count = case_id % 16
        var base = UInt32.max - 255 if case_id % 5 == 0 else UInt32(0)
        var c = CertifiedSpans()
        var colors = List[ColorSpan]()
        for i in range(count):
            var start = base + _next(state, 40)
            var end = base + _next(state, 40)
            if case_id % 3 == 0:
                start = base + UInt32(i * 2)
                end = start + 2
            var span = TextSpan(Int(start), Int(end))
            if case_id % 4 < 2 and i % 3 == 1:
                span = (span^).bold()
            c.push(span^)
            colors.append(ColorSpan(start, end, Color()))
        var original = _describe(c)
        var verified = _flags(SpanProof.verify(c.as_slice()))
        var color_verified = _flags(SpanProof.verify_color_spans(Span(colors)))
        var start = Int(_next(state, UInt32(count + 1)))
        var end = start + Int(_next(state, UInt32(count - start + 1)))
        var delta = Int(_next(state, 40)) - 20
        var replacement = List[TextSpan]()
        for i in range(case_id % 4):
            replacement.append(TextSpan(i, i + 1).with_italic())
        c.splice_in_place(start, end, Span(replacement), delta)
        var spliced = _describe(c)
        c.truncate(Int(_next(state, UInt32(len(c) + 1))))
        var truncated = _describe(c)
        var old_start = base + _next(state, 40)
        var old_end = base + _next(state, 40)
        var new_len = UInt32.max if case_id % 7 == 0 else UInt32(case_id % 25)
        c.replace_byte_range(old_start, old_end, new_len)
        var replaced = _describe(c)
        _ = c.recertify()
        print(case_id, verified, color_verified, original, spliced, truncated, replaced, _describe(c))
