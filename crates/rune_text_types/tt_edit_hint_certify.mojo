# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure shape-key certification check for one edit hint snapshot."""
from rune_text_types.tt_edit_hint_records import EditHintRecord


def certify_edit_hint_shape(
    hint: EditHintRecord, ptr: UInt, length: UInt, content_hash: UInt64, shape_key: UInt64,
) -> EditHintRecord:
    """Adds a shape key only when pointer, byte length, and effective text hash all match."""
    if hint.ptr != ptr or hint.len != length or hint.content_hash() != content_hash:
        return hint
    return EditHintRecord(
        hint.ptr, hint.len, hint.model_id, hint.rev, hint.text_hash, hint.preedit,
        Optional(shape_key), hint.prev_edit, hint.last_edit,
    )
