# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-scalar property shortcuts (`script(ch)`, `general_category(ch)`, ...). All take a Unicode
scalar value as `UInt32`; the rest of the API lives in the sibling modules (`lookup`, `props`,
`normalize`, `grapheme`, `word`, `linebreak`, `script_ext`, `bidi_data`)."""
from rune_unicode.lookup import lookup
from rune_unicode.script import Script
from rune_unicode.enums import (
    GeneralCategory,
    EastAsianWidth,
    BidiClass,
    IndicConjunctBreak,
    GraphemeClusterBreak,
    WordBreak,
    LineBreakClass,
)


def script(ch: UInt32) -> Script:
    return lookup(ch).script()


def general_category(ch: UInt32) -> GeneralCategory:
    return lookup(ch).general_category()


def bidi_class(ch: UInt32) -> BidiClass:
    return lookup(ch).bidi_class()


def east_asian_width(ch: UInt32) -> EastAsianWidth:
    return lookup(ch).east_asian_width()


def grapheme_cluster_break(ch: UInt32) -> GraphemeClusterBreak:
    return lookup(ch).grapheme_cluster_break()


def word_break(ch: UInt32) -> WordBreak:
    return lookup(ch).word_break()


def line_break_class(ch: UInt32) -> LineBreakClass:
    return lookup(ch).line_break_class()


def indic_conjunct_break(ch: UInt32) -> IndicConjunctBreak:
    return lookup(ch).indic_conjunct_break()


def is_bidi_mirrored(ch: UInt32) -> Bool:
    return lookup(ch).is_bidi_mirrored()


def is_emoji(ch: UInt32) -> Bool:
    return lookup(ch).is_emoji()


def is_emoji_presentation(ch: UInt32) -> Bool:
    return lookup(ch).is_emoji_presentation()


def is_emoji_modifier(ch: UInt32) -> Bool:
    return lookup(ch).is_emoji_modifier()


def is_emoji_modifier_base(ch: UInt32) -> Bool:
    return lookup(ch).is_emoji_modifier_base()


def is_extended_pictographic(ch: UInt32) -> Bool:
    return lookup(ch).is_extended_pictographic()


def is_variation_selector(ch: UInt32) -> Bool:
    return lookup(ch).is_variation_selector()


def is_regional_indicator(ch: UInt32) -> Bool:
    return lookup(ch).is_regional_indicator()


def is_xid_start(ch: UInt32) -> Bool:
    return lookup(ch).is_xid_start()


def is_xid_continue(ch: UInt32) -> Bool:
    return lookup(ch).is_xid_continue()


def is_id_start(ch: UInt32) -> Bool:
    return lookup(ch).is_id_start()


def is_id_continue(ch: UInt32) -> Bool:
    return lookup(ch).is_id_continue()
