# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/arabic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Arabic and Syriac joining masks with surrounding context."""

from rune_font.arabic_data import JOINING_TRANSITIONS
from rune_font.arabic_joining import (
    NO_ACTION,
    RAW_ALAPH,
    RAW_DALATH_RISH,
    RAW_RIGHT_JOINING,
    RAW_TRANSPARENT,
    _action_mask,
    _raw_joining,
)
from rune_unicode.tabread import rd

comptime ARABIC_FORM_MASK: UInt32 = 0x7F


def apply_arabic_masks_with_context(
    chars: Span[UInt32, _], pre: Span[UInt32, _], post: Span[UInt32, _],
    syriac: Bool, masks: Span[UInt32, MutAnyOrigin],
):
    """Apply form masks to the common prefix of chars and masks, preserving other bits."""
    var count = min(len(chars), len(masks))
    var state = 0
    var previous = -1
    var transitions = JOINING_TRANSITIONS.as_bytes()
    for index in range(-len(pre), count + len(post)):
        var cp: UInt32
        if index < 0:
            cp = pre[index + len(pre)]
        elif index < count:
            cp = chars[index]
        else:
            cp = post[index - count]

        var column = _raw_joining(cp)
        if column == RAW_TRANSPARENT:
            continue
        if not syriac and (column == RAW_ALAPH or column == RAW_DALATH_RISH):
            column = RAW_RIGHT_JOINING
        var transition = (state * 6 + column) * 3
        var previous_action = UInt32(rd(transitions, transition, 1))
        var current_action = UInt32(rd(transitions, transition + 1, 1))
        state = Int(rd(transitions, transition + 2, 1))

        if previous_action != NO_ACTION and 0 <= previous < count and chars[previous] != 0x200D:
            masks[previous] = (masks[previous] & ~ARABIC_FORM_MASK) | _action_mask(previous_action)
        if 0 <= index < count and cp != 0x200D:
            masks[index] = (masks[index] & ~ARABIC_FORM_MASK) | _action_mask(current_action)
        previous = index
