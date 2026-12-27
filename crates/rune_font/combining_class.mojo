# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/{hebrew,thai_lao,tibetan}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Modified canonical combining classes for complex-script mark ordering."""

from rune_unicode.normalize import canonical_combining_class
from rune_unicode.tabread import rd

# Classes 10 through 25 in canonical order, mapped to OpenType Hebrew order.
comptime HEBREW_CLASSES = "160f101117121314150e180c190d0a0b"


def hebrew_combining_class(cp: UInt32) -> UInt8:
    var category = canonical_combining_class(cp)
    if 10 <= category <= 25:
        return UInt8(rd(HEBREW_CLASSES.as_bytes(), Int(category) - 10, 1))
    return category


def thai_combining_class(cp: UInt32) -> UInt8:
    var category = canonical_combining_class(cp)
    return 3 if category == 103 else category


def tibetan_combining_class(cp: UInt32) -> UInt8:
    if cp == 0x0FC6:
        return 254
    if cp == 0x0F39:
        return 127
    var category = canonical_combining_class(cp)
    if category == 130:
        return 132
    if category == 132:
        return 131
    return category
