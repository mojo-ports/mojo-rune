# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/unicode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""3-bit `Whitespace` classification, UTS #51 emoji segmentation category, and the two property
predicates the analyzer needs (`contributes_to_shaping`, `should_force_normalize`).

Only the parts of engine/unicode.rs used by the analyzer are here; the script-tag conversions and
the emoji sequence DFA belong to the shaper steps."""
from rune_unicode.enums import GeneralCategory, GraphemeClusterBreak
from rune_unicode.script import Script


enum Whitespace(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Space
    case NoBreakSpace
    case IdeographicSpace
    case OtherSpaceSeparator
    case Tab
    case Newline
    case ControlWhitespace

    @staticmethod
    def from_char(c: UInt32) -> Whitespace:
        if c == 0x20:
            return Whitespace.Space
        if c == 0xA0:
            return Whitespace.NoBreakSpace
        if c == 0x3000:
            return Whitespace.IdeographicSpace
        if (
            c == 0x1680
            or (0x2000 <= c and c <= 0x200A)
            or c == 0x202F
            or c == 0x205F
        ):
            return Whitespace.OtherSpaceSeparator
        if c == 0x09:
            return Whitespace.Tab
        if c == 0x0A or c == 0x0D or c == 0x2028 or c == 0x2029:
            return Whitespace.Newline
        if c == 0x0B or c == 0x0C or c == 0x85:
            return Whitespace.ControlWhitespace
        return Whitespace.None_

    def to_bits(self) -> UInt8:
        if self == Whitespace.Space:
            return 1
        if self == Whitespace.NoBreakSpace:
            return 2
        if self == Whitespace.IdeographicSpace:
            return 3
        if self == Whitespace.OtherSpaceSeparator:
            return 4
        if self == Whitespace.Tab:
            return 5
        if self == Whitespace.Newline:
            return 6
        if self == Whitespace.ControlWhitespace:
            return 7
        return 0

    @staticmethod
    def from_bits(bits: UInt8) -> Whitespace:
        var b = bits & 7
        if b == 1:
            return Whitespace.Space
        if b == 2:
            return Whitespace.NoBreakSpace
        if b == 3:
            return Whitespace.IdeographicSpace
        if b == 4:
            return Whitespace.OtherSpaceSeparator
        if b == 5:
            return Whitespace.Tab
        if b == 6:
            return Whitespace.Newline
        if b == 7:
            return Whitespace.ControlWhitespace
        return Whitespace.None_

    def is_space_or_nbsp(self) -> Bool:
        return self == Whitespace.Space or self == Whitespace.NoBreakSpace

    def is_whitespace(self) -> Bool:
        return self != Whitespace.None_


enum EmojiSegmentationCategory(Copyable, ImplicitlyCopyable, Equatable):
    case Emoji
    case EmojiPresentation
    case EmojiModifier
    case EmojiModifierBase
    case KeycapBase
    case KeycapEnd
    case TagBase
    case TagSpec
    case TagEnd
    case RegionalIndicator
    case Vs15
    case Vs16
    case Zwj
    case Other

    @staticmethod
    def from_codepoint(
        cp: UInt32,
        is_emoji: Bool,
        is_emoji_presentation: Bool,
        is_emoji_modifier: Bool,
        is_emoji_modifier_base: Bool,
        is_regional_indicator: Bool,
    ) -> EmojiSegmentationCategory:
        if (0x30 <= cp and cp <= 0x39) or cp == 0x23 or cp == 0x2A:
            return EmojiSegmentationCategory.KeycapBase
        if cp == 0x200D:
            return EmojiSegmentationCategory.Zwj
        if cp == 0x20E3:
            return EmojiSegmentationCategory.KeycapEnd
        if cp == 0xFE0E:
            return EmojiSegmentationCategory.Vs15
        if cp == 0xFE0F:
            return EmojiSegmentationCategory.Vs16
        if cp == 0x1F3F4:
            return EmojiSegmentationCategory.TagBase
        if (0xE0030 <= cp and cp <= 0xE0039) or (0xE0061 <= cp and cp <= 0xE007A):
            return EmojiSegmentationCategory.TagSpec
        if cp == 0xE007F:
            return EmojiSegmentationCategory.TagEnd
        if is_regional_indicator:
            return EmojiSegmentationCategory.RegionalIndicator
        if is_emoji_modifier_base:
            return EmojiSegmentationCategory.EmojiModifierBase
        if is_emoji_modifier:
            return EmojiSegmentationCategory.EmojiModifier
        if is_emoji_presentation:
            return EmojiSegmentationCategory.EmojiPresentation
        if is_emoji:
            return EmojiSegmentationCategory.Emoji
        return EmojiSegmentationCategory.Other


def contributes_to_shaping(
    gc: GeneralCategory, sc: Script, gcb: GraphemeClusterBreak
) -> Bool:
    if gc == GeneralCategory.Format:
        return gcb == GraphemeClusterBreak.Prepend or sc == Script.Mongolian
    if (
        gc == GeneralCategory.Control
        or gc == GeneralCategory.LineSeparator
        or gc == GeneralCategory.ParagraphSeparator
        or gc == GeneralCategory.Surrogate
        or gc == GeneralCategory.Unassigned
    ):
        return False
    return True


def should_force_normalize(
    ch: UInt32, gcb: GraphemeClusterBreak, is_variation_selector: Bool
) -> Bool:
    if gcb == GraphemeClusterBreak.Extend and ch != 0x200C and not is_variation_selector:
        return True
    return gcb == GraphemeClusterBreak.SpacingMark
