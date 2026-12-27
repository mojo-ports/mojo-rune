# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/indic.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Coarse character categories for OpenType Indic syllable shaping."""

comptime MAX_SYLLABLE_LEN = 256


enum IndicScript(Copyable, Equatable, ImplicitlyCopyable):
    case Devanagari
    case Bengali
    case Gurmukhi
    case Gujarati
    case Oriya
    case Tamil
    case Telugu
    case Kannada
    case Malayalam
    case Sinhala


# The category codes are the values stored in the Indic shaping glyph slots.
comptime OTHER: UInt8 = 0
comptime CONSONANT: UInt8 = 1
comptime RA: UInt8 = 2
comptime VOWEL: UInt8 = 3
comptime NUKTA: UInt8 = 4
comptime HALANT: UInt8 = 5
comptime MATRA_PRE: UInt8 = 6
comptime MATRA_POST: UInt8 = 7
comptime MATRA_ABOVE: UInt8 = 8
comptime MATRA_BELOW: UInt8 = 9
comptime SYLLABLE_MODIFIER: UInt8 = 10
comptime ZWJ: UInt8 = 11
comptime ZWNJ: UInt8 = 12
comptime DOTTED_CIRCLE: UInt8 = 13


@fieldwise_init
struct _ScriptBlock(Copyable):
    var base: UInt32
    var virama: UInt32
    var ra: UInt32


def _script_block(script: IndicScript) -> _ScriptBlock:
    match script:
        case IndicScript.Devanagari:
            return _ScriptBlock(0x0900, 0x094D, 0x0930)
        case IndicScript.Bengali:
            return _ScriptBlock(0x0980, 0x09CD, 0x09B0)
        case IndicScript.Gurmukhi:
            return _ScriptBlock(0x0A00, 0x0A4D, 0x0A30)
        case IndicScript.Gujarati:
            return _ScriptBlock(0x0A80, 0x0ACD, 0x0AB0)
        case IndicScript.Oriya:
            return _ScriptBlock(0x0B00, 0x0B4D, 0x0B30)
        case IndicScript.Tamil:
            return _ScriptBlock(0x0B80, 0x0BCD, 0x0BB0)
        case IndicScript.Telugu:
            return _ScriptBlock(0x0C00, 0x0C4D, 0x0C30)
        case IndicScript.Kannada:
            return _ScriptBlock(0x0C80, 0x0CCD, 0x0CB0)
        case IndicScript.Malayalam:
            return _ScriptBlock(0x0D00, 0x0D4D, 0x0D30)
        case IndicScript.Sinhala:
            return _ScriptBlock(0x0D80, 0x0DCA, 0x0DBB)


def _sinhala_category(offset: UInt32) -> UInt8:
    if 0x02 <= offset <= 0x03:
        return SYLLABLE_MODIFIER
    if 0x05 <= offset <= 0x16:
        return VOWEL
    if 0x1A <= offset <= 0x46:
        return CONSONANT
    if 0x59 <= offset <= 0x5B:
        return MATRA_PRE
    if 0x52 <= offset <= 0x53:
        return MATRA_ABOVE
    if offset == 0x54 or offset == 0x56:
        return MATRA_BELOW
    if (
        0x4F <= offset <= 0x51
        or offset == 0x58
        or 0x5C <= offset <= 0x5F
        or 0x72 <= offset <= 0x73
    ):
        return MATRA_POST
    return OTHER


def _is_prebase_matra(offset: UInt32, script: IndicScript) -> Bool:
    match script:
        case IndicScript.Devanagari:
            return offset == 0x3F or offset == 0x4E
        case IndicScript.Bengali:
            return offset == 0x3F or offset == 0x47 or offset == 0x48
        case IndicScript.Gurmukhi:
            return offset == 0x3F
        case IndicScript.Gujarati:
            return offset == 0x3F
        case IndicScript.Oriya:
            return offset == 0x47
        case IndicScript.Tamil:
            return 0x46 <= offset <= 0x48
        case IndicScript.Malayalam:
            return 0x46 <= offset <= 0x48
        case _:
            return False


def indic_category(cp: UInt32, script: IndicScript) -> UInt8:
    """Classify a code point for Indic syllable shaping under script."""
    if cp == 0x200C:
        return ZWNJ
    if cp == 0x200D:
        return ZWJ
    if cp == 0x25CC:
        return DOTTED_CIRCLE

    var block = _script_block(script)
    if cp == block.virama:
        return HALANT
    if cp == block.ra or (script == IndicScript.Bengali and cp == 0x09F0):
        return RA
    if cp < block.base or cp >= block.base + 0x80:
        return OTHER

    var offset = cp - block.base
    if script == IndicScript.Sinhala:
        return _sinhala_category(offset)
    if offset <= 0x03 or 0x51 <= offset <= 0x54 or 0x70 <= offset <= 0x71:
        return SYLLABLE_MODIFIER
    if (
        0x04 <= offset <= 0x14
        or 0x60 <= offset <= 0x61
        or 0x72 <= offset <= 0x77
    ):
        return VOWEL
    if (
        0x15 <= offset <= 0x39
        or 0x58 <= offset <= 0x5F
        or 0x78 <= offset <= 0x7F
    ):
        return CONSONANT
    if offset == 0x3C:
        return NUKTA
    if (
        offset == 0x3A
        or 0x3E <= offset <= 0x4C
        or 0x4E <= offset <= 0x4F
        or 0x55 <= offset <= 0x57
        or 0x62 <= offset <= 0x63
    ):
        if _is_prebase_matra(offset, script):
            return MATRA_PRE
        if 0x41 <= offset <= 0x44 or 0x62 <= offset <= 0x63:
            return MATRA_BELOW
        if offset == 0x3A or 0x45 <= offset <= 0x48 or 0x55 <= offset <= 0x56:
            return MATRA_ABOVE
        return MATRA_POST
    return OTHER
