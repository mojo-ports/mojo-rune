# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape_styles/spans.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolved per-span style storage and pure range helpers.

The `TextSystem` family/font resolution methods stay with the TextSystem owner in 50.1. This
module keeps the data shape and helpers that can be exercised without a font registry.
"""

from std.collections import List
from rune_text.layout.shape_styles.mod import FamilyStack, ResolvedSpanStyles
from rune_text_types.tt_span import LineHeightMode, Span as TextSpan, SpanStyle
from rune_unicode.utf8 import is_boundary


def resized_span_ranges(text: String, spans: Span[TextSpan, _], flat_styles: Span[SpanStyle, _]) -> List[Tuple[Int, Int]]:
    """Return valid byte ranges whose span changes size under relative line height."""
    var has_relative = False
    for style in flat_styles:
        var mode = style.span_line_height_mode()
        if mode and mode.value() == LineHeightMode.Relative:
            has_relative = True
            break
    var out = List[Tuple[Int, Int]]()
    if not has_relative:
        return out^
    var bytes = text.as_bytes()
    for span in spans:
        if span.start >= span.end or not span.size:
            continue
        var start = min(Int(span.start), len(bytes))
        var end = min(Int(span.end), len(bytes))
        if start < end and is_boundary(bytes, start) and is_boundary(bytes, end):
            out.append((start, end))
    return out^


def push_script_stack(mut resolved: ResolvedSpanStyles, range: Tuple[Int, Int], stack: FamilyStack):
    """Merge adjacent runs only when they refer to the same cached stack identity."""
    var primary_len = stack.explicit_len()
    var merge_previous = False
    if len(resolved.scripts) > 0 and stack.shared_id != 0:
        var previous_range = resolved.scripts[len(resolved.scripts) - 1][0]
        var previous_stack = resolved.scripts[len(resolved.scripts) - 1][1].copy()
        merge_previous = (
            previous_range[1] == range[0]
            and previous_stack.shared_id == stack.shared_id
            and resolved.script_primary_lens[len(resolved.script_primary_lens) - 1] == primary_len
        )
    if merge_previous:
        var previous_range = resolved.scripts[len(resolved.scripts) - 1][0]
        resolved.scripts[len(resolved.scripts) - 1] = (
            (previous_range[0], range[1]), resolved.scripts[len(resolved.scripts) - 1][1].copy()
        )
    else:
        var inserted = stack.copy()
        resolved.scripts.append((range, inserted^))
        resolved.script_primary_lens.append(primary_len)
