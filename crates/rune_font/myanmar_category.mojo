# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/myanmar.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Myanmar categories used for OpenType syllable shaping."""

comptime MYANMAR_OTHER: UInt8 = 0
comptime MYANMAR_CONSONANT: UInt8 = 1
comptime MYANMAR_INDEPENDENT_VOWEL: UInt8 = 2
comptime MYANMAR_DOT_BELOW: UInt8 = 3
comptime MYANMAR_HALANT: UInt8 = 4
comptime MYANMAR_ZWNJ: UInt8 = 5
comptime MYANMAR_ZWJ: UInt8 = 6
comptime MYANMAR_SYLLABLE_MODIFIER: UInt8 = 7
comptime MYANMAR_A: UInt8 = 8
comptime MYANMAR_GENERIC_BASE: UInt8 = 9
comptime MYANMAR_DOTTED_CIRCLE: UInt8 = 10
comptime MYANMAR_RA: UInt8 = 11
comptime MYANMAR_ABOVE_VOWEL: UInt8 = 12
comptime MYANMAR_BELOW_VOWEL: UInt8 = 13
comptime MYANMAR_PREBASE_VOWEL: UInt8 = 14
comptime MYANMAR_POSTBASE_VOWEL: UInt8 = 15
comptime MYANMAR_ASAT: UInt8 = 16
comptime MYANMAR_MEDIAL_HA: UInt8 = 17
comptime MYANMAR_MEDIAL_RA: UInt8 = 18
comptime MYANMAR_MEDIAL_WA: UInt8 = 19
comptime MYANMAR_MEDIAL_YA: UInt8 = 20
comptime MYANMAR_MEDIAL_LA: UInt8 = 21
comptime MYANMAR_TONE: UInt8 = 22
comptime MYANMAR_VARIATION_SELECTOR: UInt8 = 23


def myanmar_category(cp: UInt32) -> UInt8:
    """Return the numeric category that Rune stores on Myanmar glyph slots."""
    if cp == 0x1004 or cp == 0x101B or cp == 0x105A:
        return MYANMAR_RA
    if (
        0x1000 <= cp <= 0x1020
        or cp == 0x103F or cp == 0x104E or 0x1050 <= cp <= 0x1051
        or 0x105B <= cp <= 0x105D or cp == 0x1061 or 0x1065 <= cp <= 0x1066
        or 0x106E <= cp <= 0x1070 or 0x1075 <= cp <= 0x1081 or cp == 0x108E
        or 0xA9E0 <= cp <= 0xA9E4 or 0xA9E7 <= cp <= 0xA9EF
        or 0xA9FA <= cp <= 0xA9FE or 0xAA60 <= cp <= 0xAA6F
        or 0xAA71 <= cp <= 0xAA73 or cp == 0xAA7A or 0xAA7E <= cp <= 0xAA7F
    ):
        return MYANMAR_CONSONANT
    if 0x1021 <= cp <= 0x102A or 0x1052 <= cp <= 0x1055:
        return MYANMAR_INDEPENDENT_VOWEL
    if (
        0x102B <= cp <= 0x102C or 0x1056 <= cp <= 0x1057 or cp == 0x1062
        or 0x1067 <= cp <= 0x1068 or cp == 0x1083
    ):
        return MYANMAR_POSTBASE_VOWEL
    if (
        0x102D <= cp <= 0x102E or 0x1033 <= cp <= 0x1035 or 0x1071 <= cp <= 0x1074
        or 0x1085 <= cp <= 0x1086 or cp == 0x109D or cp == 0xA9E5
    ):
        return MYANMAR_ABOVE_VOWEL
    if 0x102F <= cp <= 0x1030 or 0x1058 <= cp <= 0x1059:
        return MYANMAR_BELOW_VOWEL
    if cp == 0x1031 or cp == 0x1084:
        return MYANMAR_PREBASE_VOWEL
    if cp == 0x1032 or cp == 0x1036:
        return MYANMAR_A
    if cp == 0x1037 or 0xAA7C <= cp <= 0xAA7D:
        return MYANMAR_DOT_BELOW
    if cp == 0x1038 or 0x1087 <= cp <= 0x108D or cp == 0x108F or 0x109A <= cp <= 0x109C:
        return MYANMAR_SYLLABLE_MODIFIER
    if cp == 0x103B or 0x105E <= cp <= 0x105F:
        return MYANMAR_MEDIAL_YA
    if cp == 0x103D or cp == 0x1082:
        return MYANMAR_MEDIAL_WA
    if 0x1063 <= cp <= 0x1064 or 0x1069 <= cp <= 0x106D or cp == 0xAA7B:
        return MYANMAR_TONE
    if (
        cp == 0x00A0 or 0x1040 <= cp <= 0x104B or 0x1090 <= cp <= 0x1099
        or 0xA9F0 <= cp <= 0xA9F9 or 0xAA74 <= cp <= 0xAA76 or 0x116D0 <= cp <= 0x116E3
    ):
        return MYANMAR_GENERIC_BASE
    if 0xFE00 <= cp <= 0xFE0F:
        return MYANMAR_VARIATION_SELECTOR
    match cp:
        case 0x1039:
            return MYANMAR_HALANT
        case 0x103A:
            return MYANMAR_ASAT
        case 0x103C:
            return MYANMAR_MEDIAL_RA
        case 0x103E:
            return MYANMAR_MEDIAL_HA
        case 0x1060:
            return MYANMAR_MEDIAL_LA
        case 0x200C:
            return MYANMAR_ZWNJ
        case 0x200D:
            return MYANMAR_ZWJ
        case 0x25CC:
            return MYANMAR_DOTTED_CIRCLE
        case _:
            return MYANMAR_OTHER
