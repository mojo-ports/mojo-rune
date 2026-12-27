# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/arabic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Logical-order Arabic and Syriac joining and OpenType form masks."""

from rune_font.arabic_data import STAGE0, STAGE1, STAGE2, LEAVES, JOINING_TRANSITIONS
from rune_unicode.enums import GeneralCategory
from rune_unicode.lookup import lookup
from rune_unicode.tabread import rd

comptime RAW_NON_JOINING = 0
comptime RAW_LEFT_JOINING = 1
comptime RAW_RIGHT_JOINING = 2
comptime RAW_DUAL_JOINING = 3
comptime RAW_ALAPH = 4
comptime RAW_DALATH_RISH = 5
comptime RAW_TRANSPARENT = 6

comptime NO_ACTION = 7
comptime JOINING_TABLE_BYTES = 873


enum JoiningType(Copyable, Equatable, ImplicitlyCopyable):
    case NonJoining
    case LeftJoining
    case RightJoining
    case DualJoining
    case JoinCausing
    case Transparent


def _raw_joining(cp: UInt32) -> Int:
    if cp < 0x1EA00:
        var value = Int(cp)
        var stage1 = Int(rd(STAGE0.as_bytes(), value >> 9, 1))
        var stage2 = Int(
            rd(STAGE1.as_bytes(), (stage1 << 3) | ((value >> 6) & 7), 1)
        )
        var leaf = Int(
            rd(STAGE2.as_bytes(), (stage2 << 3) | ((value >> 3) & 7), 1)
        )
        var packed = Int(
            rd(LEAVES.as_bytes(), (leaf << 2) | ((value >> 1) & 3), 1)
        )
        var raw = (packed >> ((value & 1) << 2)) & 0xF
        if raw <= RAW_TRANSPARENT:
            return raw

    var category = lookup(cp).general_category()
    if (
        category == GeneralCategory.NonspacingMark
        or category == GeneralCategory.EnclosingMark
        or category == GeneralCategory.Format
    ):
        return RAW_TRANSPARENT
    return RAW_NON_JOINING


def joining_type(cp: UInt32) -> JoiningType:
    if (
        cp == 0x0640
        or cp == 0x07FA
        or 0x0883 <= cp <= 0x0885
        or cp == 0x180A
        or cp == 0x200D
    ):
        return JoiningType.JoinCausing
    var raw = _raw_joining(cp)
    if raw == RAW_LEFT_JOINING:
        return JoiningType.LeftJoining
    if raw == RAW_RIGHT_JOINING or raw == RAW_ALAPH or raw == RAW_DALATH_RISH:
        return JoiningType.RightJoining
    if raw == RAW_DUAL_JOINING:
        return JoiningType.DualJoining
    if raw == RAW_TRANSPARENT:
        return JoiningType.Transparent
    return JoiningType.NonJoining


def _action_mask(action: UInt32) -> UInt32:
    # Bits 0 through 6 are isol, fina, fin2, fin3, medi, med2, init.
    return UInt32(0) if action == NO_ACTION else UInt32(1) << action


def compute_joining_masks(
    chars: Span[UInt32, _], syriac: Bool, masks: Span[UInt32, MutAnyOrigin]
):
    """Write form masks for the common prefix of chars and masks."""
    var count = min(len(chars), len(masks))
    var state = 0
    var previous = -1
    var transitions = JOINING_TRANSITIONS.as_bytes()

    for index in range(count):
        masks[index] = 0
        var cp = chars[index]
        var column = _raw_joining(cp)
        if column == RAW_TRANSPARENT:
            continue
        if not syriac and (column == RAW_ALAPH or column == RAW_DALATH_RISH):
            column = RAW_RIGHT_JOINING

        var transition = (state * 6 + column) * 3
        var previous_action = UInt32(rd(transitions, transition, 1))
        var current_action = UInt32(rd(transitions, transition + 1, 1))
        state = Int(rd(transitions, transition + 2, 1))
        if (
            previous_action != NO_ACTION
            and previous >= 0
            and chars[previous] != 0x200D
        ):
            masks[previous] = _action_mask(previous_action)
        if cp != 0x200D:
            masks[index] = _action_mask(current_action)
        previous = index
