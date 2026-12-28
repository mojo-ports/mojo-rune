# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fresh shape key composed from all shaping-relevant TextInput fields."""
from rune_text_types.tt_break_key import byte_ordered, directed
from rune_text_types.tt_shape_context import (
    mix_element_features,
    mix_inline_boxes,
    mix_language,
    mix_line_height_mode,
    mix_line_widgets,
    mix_mono_tab_columns,
    mix_no_wrap_ranges,
    mix_span_boxes,
    mix_span_styles,
)
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_text_input import TextInput
from rune_text_types.tt_text_shape_hash import shape_key_with_proof


def fresh_shape_key[P: Copyable & Deinitable](input: TextInput[P], scale: Float32) -> UInt64:
    """Hashes a complete text input's shaping data in upstream mix order."""
    return fresh_shape_key_with_proof(input, SpanProof.UNCERTIFIED, scale)


def fresh_shape_key_with_proof[P: Copyable & Deinitable](
    input: TextInput[P], proof: SpanProof, scale: Float32,
) -> UInt64:
    """Hashes TextInput while honoring a caller's internally-verified span proof."""
    var key = shape_key_with_proof(
        StringSpan(input.content), Span(input.spans), proof, input.style, scale,
        input.wrap_anywhere, Span(input.pills),
    )
    key = mix_span_boxes(key, Span(input.span_boxes))
    key = mix_inline_boxes(key, Span(input.inline_boxes))
    key = mix_line_widgets(key, Span(input.line_widgets))
    key = mix_no_wrap_ranges(key, Span(input.no_wrap_ranges))
    key = mix_span_styles(key, Span(input.span_styles))
    key = mix_element_features(key, Span(input.element_features))
    key = mix_mono_tab_columns(key, input.mono_tab_columns)
    key = mix_line_height_mode(key, input.line_height_mode)
    key = mix_language(key, input.language)
    key = directed(key, input.base())
    return byte_ordered(key, input.is_byte_order())
