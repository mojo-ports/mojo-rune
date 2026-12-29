# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/edit_stub/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Module root of the inert edit stub (`rune::edit` when `text-edit` is off).

Ported: `home_end_is_doc`, the re-exports of the value types, `step_dir_chord` (non-Windows branch only) and `TextEdit`.
Not ported (reason): `prev_word_in`, `next_word_in`, `next_word_in_on`, `prev_char`,
`prev_backspace`, `next_char` (need the grapheme and word segmenter, not in the golden);
`classify_caret_key` and `classify_caret_key_on` (need the `Key` enum and `EditCmd`);
`collapse_edge`, `visual_in` and `space_ahead` (take a layout trait, `EditFlowRef`);
The secure-input and file-dialog submodules belong to
other parts (89.6).
"""
from rune_core.keys import Mods

from rune_el.edit_stub.types import (
    BudgetScope,
    Caret,
    DirChord,
    DisplayMap,
    EditOutcome,
    HtmlImage,
    HtmlPill,
    IMAGE_FALLBACK_LABEL,
    InputBudget,
    LengthUnit,
    Mark,
    Masking,
    QuoteStyle,
    RichStyle,
    TextReplacement,
    TextSubstitutions,
    step_dir_chord,
)
from rune_el.edit_stub.text_edit import TextEdit


def home_end_is_doc(m: Mods, macos: Bool, line_home_end: Bool) -> Bool:
    return m.ctrl or (macos and (m.cmd or m.logo or not line_home_end))
