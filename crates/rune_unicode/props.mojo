# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/props.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Packed 8-byte `CharProps` (the enumerations live in the generated `enums.mojo`).

Bit layout:
- `0..8`: `Script`; `8..13`: `GeneralCategory`; `13..16`: `EastAsianWidth`; `16..21`: `BidiClass`
- `21..23`: `IndicConjunctBreak`; `23`: `bidi_mirrored`; `24..29`: `GraphemeClusterBreak`
- `29..34`: `WordBreak`; `34..40`: `LineBreakClass`
- `40..47`: Emoji, Emoji_Presentation, Emoji_Modifier, Emoji_Modifier_Base, Extended_Pictographic,
  Variation_Selector, Regional_Indicator; `47..51`: XID_Start, XID_Continue, ID_Start, ID_Continue
"""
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

comptime UNASSIGNED_RAW: UInt64 = 0x0000000000000067
comptime NONCHARACTER_RAW: UInt64 = 0x0000000000120067
comptime PLANE14_IGNORABLE_RAW: UInt64 = 0x0000000001120067
comptime PRIVATE_USE_RAW: UInt64 = 0x0000000000003167


@fieldwise_init
struct CharProps(Copyable, ImplicitlyCopyable, Equatable, Writable):
    var raw: UInt64

    @staticmethod
    def UNASSIGNED() -> CharProps:
        return CharProps(UNASSIGNED_RAW)

    @staticmethod
    def NONCHARACTER() -> CharProps:
        return CharProps(NONCHARACTER_RAW)

    @staticmethod
    def PLANE14_IGNORABLE() -> CharProps:
        return CharProps(PLANE14_IGNORABLE_RAW)

    @staticmethod
    def PRIVATE_USE() -> CharProps:
        return CharProps(PRIVATE_USE_RAW)

    @staticmethod
    def from_raw(raw: UInt64) -> CharProps:
        return CharProps(raw)

    def to_raw(self) -> UInt64:
        return self.raw

    def write_to[W: Writer](self, mut w: W):
        w.write(self.raw)

    def script(self) -> Script:
        return Script.from_u8(UInt8(self.raw & 0xFF))

    def general_category(self) -> GeneralCategory:
        return GeneralCategory.from_u8(UInt8((self.raw >> 8) & 0x1F))

    def east_asian_width(self) -> EastAsianWidth:
        return EastAsianWidth.from_u8(UInt8((self.raw >> 13) & 0x07))

    def bidi_class(self) -> BidiClass:
        return BidiClass.from_u8(UInt8((self.raw >> 16) & 0x1F))

    def indic_conjunct_break(self) -> IndicConjunctBreak:
        return IndicConjunctBreak.from_u8(UInt8((self.raw >> 21) & 0x03))

    def is_bidi_mirrored(self) -> Bool:
        return ((self.raw >> 23) & 1) != 0

    def grapheme_cluster_break(self) -> GraphemeClusterBreak:
        return GraphemeClusterBreak.from_u8(UInt8((self.raw >> 24) & 0x1F))

    def word_break(self) -> WordBreak:
        return WordBreak.from_u8(UInt8((self.raw >> 29) & 0x1F))

    def line_break_class(self) -> LineBreakClass:
        return LineBreakClass.from_u8(UInt8((self.raw >> 34) & 0x3F))

    def is_emoji(self) -> Bool:
        return ((self.raw >> 40) & 1) != 0

    def is_emoji_presentation(self) -> Bool:
        return ((self.raw >> 41) & 1) != 0

    def is_emoji_modifier(self) -> Bool:
        return ((self.raw >> 42) & 1) != 0

    def is_emoji_modifier_base(self) -> Bool:
        return ((self.raw >> 43) & 1) != 0

    def is_extended_pictographic(self) -> Bool:
        return ((self.raw >> 44) & 1) != 0

    def is_variation_selector(self) -> Bool:
        return ((self.raw >> 45) & 1) != 0

    def is_regional_indicator(self) -> Bool:
        return ((self.raw >> 46) & 1) != 0

    def is_xid_start(self) -> Bool:
        return ((self.raw >> 47) & 1) != 0

    def is_xid_continue(self) -> Bool:
        return ((self.raw >> 48) & 1) != 0

    def is_id_start(self) -> Bool:
        return ((self.raw >> 49) & 1) != 0

    def is_id_continue(self) -> Bool:
        return ((self.raw >> 50) & 1) != 0
