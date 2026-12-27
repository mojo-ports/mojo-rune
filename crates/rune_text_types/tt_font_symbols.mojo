# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font fallback symbol predicates."""
from rune_unicode.lib import is_extended_pictographic


def is_keyboard_symbol(codepoint: UInt32) -> Bool:
    """True for dedicated keyboard modifier and key-symbol glyphs, excluding plain arrows."""
    return (
        codepoint == 0x2318 or codepoint == 0x21E7 or codepoint == 0x2325
        or codepoint == 0x2303 or codepoint == 0x23CE or codepoint == 0x21A9
        or codepoint == 0x21B5 or codepoint == 0x232B or codepoint == 0x2326
        or codepoint == 0x238B or codepoint == 0x21E5 or codepoint == 0x21E4
        or codepoint == 0x21EA or codepoint == 0x21DE or codepoint == 0x21DF
        or codepoint == 0x2324 or codepoint == 0x2327 or codepoint == 0x23CF
    )


def is_pictographic(codepoint: UInt32) -> Bool:
    """Unicode Extended_Pictographic property used for emoji fallback selection."""
    return is_extended_pictographic(codepoint)
