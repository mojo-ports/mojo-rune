# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Combined plain-text shape and break keys for a default-aligned layout."""
from rune_core.tok import TextStyle
from rune_text_types.engine_types import Alignment
from rune_text_types.tt_block import Block
from rune_text_types.tt_break_key import break_key
from rune_text_types.tt_run_hash import KeyHasher
from rune_text_types.tt_shape_context import mix_family_features_hash
from rune_text_types.tt_spec import HangingIndent
from rune_text_types.tt_span import Span as TextSpan
from rune_text_types.tt_text_shape_hash import text_hash


def plain_layout_keys(
    text: StringSpan,
    style: TextStyle,
    scale: Float32,
    max_width: Optional[Float32],
    family_features_hash: UInt64,
) -> Tuple[UInt64, UInt64, UInt64]:
    """Returns `(raw_shape_key, shape_key, break_key)` for plain start-aligned text."""
    var no_spans: List[TextSpan] = []
    var raw_shape = text_hash(text, Span(no_spans), style, scale)
    var shape = mix_family_features_hash(raw_shape, family_features_hash)
    var empty_blocks: List[Block] = []
    var no_blocks: Optional[Span[Block, origin_of(empty_blocks)]] = None
    var line_break = break_key(
        shape, max_width, Alignment.Start, no_blocks, 0.0, HangingIndent.default(),
    )
    return (raw_shape, shape, line_break)
