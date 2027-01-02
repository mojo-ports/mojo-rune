# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/selection_rects.rs
# (re-exports of the leaf types in field_selection_keys.mojo; the LayoutRects helpers are in
# shared_types_86_5.mojo).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The focused field's selection types. Defined in `field_selection_keys` (import-cycle break, 86.5)."""
from rune_el.runtime.field_selection_keys import (
    F4,
    FIELD_SELECTION,
    FIELD_SELECTION_BOUNDS,
    SELECTION,
    FieldSelection,
    FieldSelectionBounds,
    field_path_matches,
    field_selection_bounds_key,
    field_selection_bounds_read_key,
    field_selection_key,
    field_selection_read_key,
    is_field_selection_read_key,
)
