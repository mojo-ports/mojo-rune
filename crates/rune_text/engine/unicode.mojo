# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/unicode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-sized `rune-unicode` property facade (`UnicodeData`), 3-bit `Whitespace` classification,
ISO 15924 script conversion, and the compact UTS #51 emoji sequence DFA (`EmojiDFA`).

`char` becomes `UInt32` scalar values. Rust `Whitespace::None` is `None_` (keyword clash).
Rust `tags::*` constants are written inline as `Tag.new(...)`: rune_font has no `tags` module."""
from rune_font.be import Tag
from rune_unicode.bidi_data import BidiMirroringGlyph, bidi_mirroring_glyph
from rune_unicode.enums import GeneralCategory, BidiClass, GraphemeClusterBreak
from rune_unicode.lookup import lookup
from rune_unicode.script import Script as UScript
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script
from rune_text_fonts.fonts_scripts import is_cjk_common_char as _cjk_common_char


# ---------------------------------------------------------------------------------------------
# Whitespace
# ---------------------------------------------------------------------------------------------


enum Whitespace(Copyable, ImplicitlyCopyable, Equatable):
    """3-bit whitespace class matching CSS Text 4 and Unicode `White_Space`."""

    case None_
    case Space
    case NoBreakSpace
    case IdeographicSpace
    case OtherSpaceSeparator
    case Tab
    case Newline
    case ControlWhitespace

    @staticmethod
    def default() -> Whitespace:
        return Whitespace.None_

    @staticmethod
    def from_char(c: UInt32) -> Whitespace:
        if c == 0x20:
            return Whitespace.Space
        if c == 0xA0:
            return Whitespace.NoBreakSpace
        if c == 0x3000:
            return Whitespace.IdeographicSpace
        if c == 0x1680 or (c >= 0x2000 and c <= 0x200A) or c == 0x202F or c == 0x205F:
            return Whitespace.OtherSpaceSeparator
        if c == 0x09:
            return Whitespace.Tab
        if c == 0x0A or c == 0x0D or c == 0x2028 or c == 0x2029:
            return Whitespace.Newline
        if c == 0x0B or c == 0x0C or c == 0x85:
            return Whitespace.ControlWhitespace
        return Whitespace.None_

    @staticmethod
    def from_bits(bits: UInt8) -> Whitespace:
        var v = bits & 0b111
        if v == 1:
            return Whitespace.Space
        if v == 2:
            return Whitespace.NoBreakSpace
        if v == 3:
            return Whitespace.IdeographicSpace
        if v == 4:
            return Whitespace.OtherSpaceSeparator
        if v == 5:
            return Whitespace.Tab
        if v == 6:
            return Whitespace.Newline
        if v == 7:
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

    def is_space_or_nbsp(self) -> Bool:
        return self == Whitespace.Space or self == Whitespace.NoBreakSpace

    def is_whitespace(self) -> Bool:
        return self != Whitespace.None_


# ---------------------------------------------------------------------------------------------
# UnicodeData
# ---------------------------------------------------------------------------------------------


struct UnicodeData(Copyable, ImplicitlyCopyable):
    """Zero-sized handle delegating per-scalar lookups to `rune-unicode`."""

    def __init__(out self):
        pass

    @staticmethod
    def new() -> UnicodeData:
        return UnicodeData()

    def script(self, ch: UInt32) -> UScript:
        return lookup(ch).script()

    def general_category(self, ch: UInt32) -> GeneralCategory:
        return lookup(ch).general_category()

    def bidi_class(self, ch: UInt32) -> BidiClass:
        return lookup(ch).bidi_class()

    def bracket(self, ch: UInt32) -> BidiMirroringGlyph:
        return bidi_mirroring_glyph(ch)

    def grapheme_cluster_break(self, ch: UInt32) -> GraphemeClusterBreak:
        return lookup(ch).grapheme_cluster_break()

    def is_emoji(self, ch: UInt32) -> Bool:
        return lookup(ch).is_emoji()

    def is_emoji_presentation(self, ch: UInt32) -> Bool:
        return lookup(ch).is_emoji_presentation()

    def is_emoji_modifier(self, ch: UInt32) -> Bool:
        return lookup(ch).is_emoji_modifier()

    def is_emoji_modifier_base(self, ch: UInt32) -> Bool:
        return lookup(ch).is_emoji_modifier_base()

    def is_emoji_or_pictograph(self, ch: UInt32) -> Bool:
        var props = lookup(ch)
        return props.is_emoji() or props.is_extended_pictographic()

    def is_variation_selector(self, ch: UInt32) -> Bool:
        return lookup(ch).is_variation_selector()

    def is_region_indicator(self, ch: UInt32) -> Bool:
        return lookup(ch).is_regional_indicator()

    def emoji_category(self, ch: UInt32) -> EmojiSegmentationCategory:
        var props = lookup(ch)
        return EmojiSegmentationCategory.from_codepoint(
            ch,
            props.is_emoji(),
            props.is_emoji_presentation(),
            props.is_emoji_modifier(),
            props.is_emoji_modifier_base(),
            props.is_regional_indicator(),
        )


# ---------------------------------------------------------------------------------------------
# Script conversions
# ---------------------------------------------------------------------------------------------


def _key4(b0: UInt8, b1: UInt8, b2: UInt8, b3: UInt8) -> UInt32:
    return (UInt32(b0) << 24) | (UInt32(b1) << 16) | (UInt32(b2) << 8) | UInt32(b3)


def _lit_key(s: StringLiteral) -> UInt32:
    var b = s.as_bytes()
    return _key4(b[0], b[1], b[2], b[3])


def _ascii_lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def script_to_iso15924(script: UScript) -> Script:
    """Converts a `rune_unicode.Script` to a 4-byte ISO 15924 `Script` tag."""
    return Script.from_str(script.iso15924_tag())


def script_to_opentype(script: Script) -> Tag:
    """Converts an ISO 15924 `Script` to its OpenType four-byte script `Tag`."""
    var b = script.to_bytes()
    var k = _key4(b[0], b[1], b[2], b[3])
    if k == _lit_key("Aran"):
        return Tag.new("arab")
    if k == _lit_key("Beng"):
        return Tag.new("bng2")
    if k == _lit_key("Cyrs"):
        return Tag.new("cyrl")
    if k == _lit_key("Deva"):
        return Tag.new("dev2")
    if k == _lit_key("Geok"):
        return Tag.new("geor")
    if k == _lit_key("Gujr"):
        return Tag.new("gjr2")
    if k == _lit_key("Guru"):
        return Tag.new("gur2")
    if k == _lit_key("Hans") or k == _lit_key("Hant"):
        return Tag.new("hani")
    if k == _lit_key("Hira") or k == _lit_key("Kana") or k == _lit_key("Hrkt"):
        return Tag.new("kana")
    if k == _lit_key("Jamo"):
        return Tag.new("hang")
    if k == _lit_key("Knda"):
        return Tag.new("knd2")
    if k == _lit_key("Laoo"):
        return Tag.new("lao ")
    if k == _lit_key("Latf") or k == _lit_key("Latg"):
        return Tag.new("latn")
    if k == _lit_key("Mlym"):
        return Tag.new("mlm2")
    if k == _lit_key("Mymr"):
        return Tag.new("mym2")
    if k == _lit_key("Nkoo"):
        return Tag.new("nko ")
    if k == _lit_key("Orya"):
        return Tag.new("ory2")
    if k == _lit_key("Syre") or k == _lit_key("Syrj") or k == _lit_key("Syrn"):
        return Tag.new("syrc")
    if k == _lit_key("Taml"):
        return Tag.new("tml2")
    if k == _lit_key("Telu"):
        return Tag.new("tel2")
    if k == _lit_key("Vaii"):
        return Tag.new("vai ")
    if k == _lit_key("Yiii"):
        return Tag.new("yi  ")
    if k == _lit_key("Zmth"):
        return Tag.new("math")
    if k == _lit_key("Zyyy") or k == _lit_key("Zinh") or k == _lit_key("Zzzz"):
        return Tag.new("DFLT")
    return Tag.from_u32(
        _key4(_ascii_lower(b[0]), _ascii_lower(b[1]), _ascii_lower(b[2]), _ascii_lower(b[3]))
    )


def is_neutral_script(script: UScript) -> Bool:
    """Whether `script` is Common (`Zyyy`), Inherited (`Zinh`), or Unknown (`Zzzz`)."""
    return script.is_neutral()


def is_cjk_script(script: UScript) -> Bool:
    """Whether `script` is a CJK script (`Han`, `Hiragana`, `Katakana`, `Hangul`, or `Bopomofo`)."""
    return script.is_cjk()


def is_cjk_common_char(ch: UInt32, script: UScript) -> Bool:
    """Whether `ch` is a Unicode `Common`-script CJK punctuation, symbol, or fullwidth character.

    Explicitly requires `Common` so `Inherited` combining marks stay attached to their base script.
    """
    return _cjk_common_char(ch, script)


def contributes_to_shaping(
    gc: GeneralCategory, script: UScript, gcb: GraphemeClusterBreak
) -> Bool:
    """Whether a character contributes to font coverage / shaping.

    Visible prepended `Cf` controls (`Prepend`, `U+06DD`, `U+0605`, `U+08E2`) and Mongolian's
    format separator (`U+180E`) vote in `cmap` coverage; invisible bidi and zero-width `Cf`
    controls do not.
    """
    if gc == GeneralCategory.Format:
        return gcb == GraphemeClusterBreak.Prepend or script == UScript.Mongolian
    if (
        gc == GeneralCategory.Control
        or gc == GeneralCategory.LineSeparator
        or gc == GeneralCategory.ParagraphSeparator
        or gc == GeneralCategory.Surrogate
        or gc == GeneralCategory.Unassigned
    ):
        return False
    return True


def should_force_normalize(ch: UInt32, gcb: GraphemeClusterBreak, is_variation_selector: Bool) -> Bool:
    """Whether a character should prefer composed normalization during cluster coverage matching."""
    if gcb == GraphemeClusterBreak.Extend and ch != 0x200C and not is_variation_selector:
        return True
    return gcb == GraphemeClusterBreak.SpacingMark


def is_zero_width_format_control(c: UInt32) -> Bool:
    """Invisible zero-width Unicode formatting controls excluded from `letter_spacing`."""
    return (
        c == 0x00AD
        or c == 0x061C
        or c == 0x200B
        or c == 0x200E
        or c == 0x200F
        or (c >= 0x202A and c <= 0x202E)
        or (c >= 0x2060 and c <= 0x2064)
        or (c >= 0x2066 and c <= 0x2069)
        or c == 0xFEFF
    )


# ---------------------------------------------------------------------------------------------
# Compact UTS #51 Emoji Sequence DFA (13 states x 14 categories)
# ---------------------------------------------------------------------------------------------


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
        if (cp >= 0x30 and cp <= 0x39) or cp == 0x23 or cp == 0x2A:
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
        if (cp >= 0xE0030 and cp <= 0xE0039) or (cp >= 0xE0061 and cp <= 0xE007A):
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

    def to_u8(self) -> UInt8:
        if self == EmojiSegmentationCategory.Emoji:
            return 0
        if self == EmojiSegmentationCategory.EmojiPresentation:
            return 1
        if self == EmojiSegmentationCategory.EmojiModifier:
            return 2
        if self == EmojiSegmentationCategory.EmojiModifierBase:
            return 3
        if self == EmojiSegmentationCategory.KeycapBase:
            return 4
        if self == EmojiSegmentationCategory.KeycapEnd:
            return 5
        if self == EmojiSegmentationCategory.TagBase:
            return 6
        if self == EmojiSegmentationCategory.TagSpec:
            return 7
        if self == EmojiSegmentationCategory.TagEnd:
            return 8
        if self == EmojiSegmentationCategory.RegionalIndicator:
            return 9
        if self == EmojiSegmentationCategory.Vs15:
            return 10
        if self == EmojiSegmentationCategory.Vs16:
            return 11
        if self == EmojiSegmentationCategory.Zwj:
            return 12
        return 13


enum EmojiPresentationStyle(Copyable, ImplicitlyCopyable, Equatable):
    case Default
    case Text
    case Emoji

    @staticmethod
    def default() -> EmojiPresentationStyle:
        return EmojiPresentationStyle.Default

    def is_emoji(self) -> Bool:
        return self == EmojiPresentationStyle.Emoji

    def to_u8(self) -> UInt8:
        if self == EmojiPresentationStyle.Default:
            return 0
        if self == EmojiPresentationStyle.Text:
            return 1
        return 2


enum EmojiState(Copyable, ImplicitlyCopyable, Equatable):
    case Reject
    case Start
    case Terminal
    case Emoji
    case EmojiModifierBase
    case OptionalZwj
    case KeycapVs
    case TagBase
    case RegionalIndicator
    case TagSpec
    case TagEmpty
    case KeycapBase
    case Zwj

    def index(self) -> Int:
        """Bit position of this state in `EmojiDFA.states_seen` (Rust `state as u8`)."""
        if self == EmojiState.Start:
            return 1
        if self == EmojiState.Terminal:
            return 2
        if self == EmojiState.Emoji:
            return 3
        if self == EmojiState.EmojiModifierBase:
            return 4
        if self == EmojiState.OptionalZwj:
            return 5
        if self == EmojiState.KeycapVs:
            return 6
        if self == EmojiState.TagBase:
            return 7
        if self == EmojiState.RegionalIndicator:
            return 8
        if self == EmojiState.TagSpec:
            return 9
        if self == EmojiState.TagEmpty:
            return 10
        if self == EmojiState.KeycapBase:
            return 11
        if self == EmojiState.Zwj:
            return 12
        return 0


def _emoji_next(state: EmojiState, cat: EmojiSegmentationCategory) -> EmojiState:
    """Transition table of the UTS #51 sequence DFA; anything not listed rejects."""
    if state == EmojiState.Start:
        if cat == EmojiSegmentationCategory.Emoji or cat == EmojiSegmentationCategory.EmojiPresentation:
            return EmojiState.Emoji
        if cat == EmojiSegmentationCategory.EmojiModifierBase:
            return EmojiState.EmojiModifierBase
        if cat == EmojiSegmentationCategory.EmojiModifier:
            return EmojiState.Terminal
        if cat == EmojiSegmentationCategory.RegionalIndicator:
            return EmojiState.RegionalIndicator
        if cat == EmojiSegmentationCategory.TagBase:
            return EmojiState.TagBase
        if cat == EmojiSegmentationCategory.KeycapBase:
            return EmojiState.KeycapBase
        return EmojiState.Reject
    if state == EmojiState.Emoji:
        if cat == EmojiSegmentationCategory.Vs15:
            return EmojiState.Terminal
        if cat == EmojiSegmentationCategory.Vs16:
            return EmojiState.OptionalZwj
        if cat == EmojiSegmentationCategory.Zwj:
            return EmojiState.Zwj
        return EmojiState.Reject
    if state == EmojiState.EmojiModifierBase:
        if cat == EmojiSegmentationCategory.Vs15:
            return EmojiState.Terminal
        if cat == EmojiSegmentationCategory.Vs16:
            return EmojiState.OptionalZwj
        if cat == EmojiSegmentationCategory.Zwj:
            return EmojiState.Zwj
        if cat == EmojiSegmentationCategory.EmojiModifier:
            return EmojiState.OptionalZwj
        return EmojiState.Reject
    if state == EmojiState.RegionalIndicator:
        if cat == EmojiSegmentationCategory.RegionalIndicator:
            return EmojiState.Terminal
        return EmojiState.Reject
    if state == EmojiState.TagBase:
        if cat == EmojiSegmentationCategory.Vs15:
            return EmojiState.Terminal
        if cat == EmojiSegmentationCategory.Vs16:
            return EmojiState.OptionalZwj
        if cat == EmojiSegmentationCategory.TagSpec:
            return EmojiState.TagSpec
        if cat == EmojiSegmentationCategory.TagEnd:
            return EmojiState.TagEmpty
        if cat == EmojiSegmentationCategory.Zwj:
            return EmojiState.Zwj
        return EmojiState.Reject
    if state == EmojiState.TagSpec:
        if cat == EmojiSegmentationCategory.TagSpec:
            return EmojiState.TagSpec
        if cat == EmojiSegmentationCategory.TagEnd:
            return EmojiState.Terminal
        return EmojiState.Reject
    if state == EmojiState.KeycapBase:
        if cat == EmojiSegmentationCategory.KeycapEnd:
            return EmojiState.Terminal
        if cat == EmojiSegmentationCategory.Vs15 or cat == EmojiSegmentationCategory.Vs16:
            return EmojiState.KeycapVs
        return EmojiState.Reject
    if state == EmojiState.KeycapVs:
        if cat == EmojiSegmentationCategory.KeycapEnd:
            return EmojiState.Terminal
        return EmojiState.Reject
    if state == EmojiState.OptionalZwj:
        if cat == EmojiSegmentationCategory.Zwj:
            return EmojiState.Zwj
        return EmojiState.Reject
    if state == EmojiState.Zwj:
        if cat == EmojiSegmentationCategory.Emoji or cat == EmojiSegmentationCategory.EmojiPresentation:
            return EmojiState.Emoji
        if cat == EmojiSegmentationCategory.EmojiModifierBase:
            return EmojiState.EmojiModifierBase
        return EmojiState.Reject
    return EmojiState.Reject


def _cat_bit(cat: EmojiSegmentationCategory) -> UInt16:
    return UInt16(1) << UInt16(Int(cat.to_u8()))


def _state_bit(s: EmojiState) -> UInt16:
    return UInt16(1) << UInt16(s.index())


struct EmojiDFA(Copyable, ImplicitlyCopyable):
    """UTS #51 emoji sequence recognizer determining cluster presentation style."""

    var state: EmojiState
    var states_seen: UInt16
    var cats_seen: UInt16

    def __init__(out self):
        self.state = EmojiState.Start
        self.states_seen = 0
        self.cats_seen = 0

    @staticmethod
    def new() -> EmojiDFA:
        return EmojiDFA()

    def step(mut self, cat: EmojiSegmentationCategory):
        if self.state == EmojiState.Reject:
            return
        var nxt = _emoji_next(self.state, cat)
        self.state = nxt
        if nxt == EmojiState.Reject:
            return
        self.states_seen = self.states_seen | _state_bit(nxt)
        self.cats_seen = self.cats_seen | _cat_bit(cat)

    def is_accepting(self) -> Bool:
        var s = self.state
        return (
            s == EmojiState.Terminal
            or s == EmojiState.Emoji
            or s == EmojiState.EmojiModifierBase
            or s == EmojiState.OptionalZwj
            or s == EmojiState.KeycapVs
            or s == EmojiState.TagBase
            or s == EmojiState.RegionalIndicator
        )

    def has_state(self, s: EmojiState) -> Bool:
        return (self.states_seen & _state_bit(s)) != 0

    def has_cat(self, c: EmojiSegmentationCategory) -> Bool:
        return (self.cats_seen & _cat_bit(c)) != 0

    def presentation_style(self, leading_emoji_pres: Bool) -> EmojiPresentationStyle:
        """Resolves the UTS #51 presentation style of the scanned cluster."""
        if self.state == EmojiState.Reject:
            if leading_emoji_pres:
                return EmojiPresentationStyle.Emoji
            return EmojiPresentationStyle.Text
        if self.has_cat(EmojiSegmentationCategory.Vs15):
            return EmojiPresentationStyle.Text
        if self.has_cat(EmojiSegmentationCategory.Vs16):
            return EmojiPresentationStyle.Emoji
        # Compound sequences (ZWJ, tag, flag, modifier, keycap) count as emoji only when the DFA
        # ended in an accepting state (an incomplete trailing ZWJ ends in `EmojiState.Zwj`).
        var is_compound = self.is_accepting() and (
            self.has_cat(EmojiSegmentationCategory.Zwj)
            or (
                self.has_cat(EmojiSegmentationCategory.TagBase)
                and self.has_cat(EmojiSegmentationCategory.TagEnd)
            )
            or (
                self.has_state(EmojiState.RegionalIndicator)
                and self.has_state(EmojiState.Terminal)
            )
            or (
                self.has_cat(EmojiSegmentationCategory.EmojiModifierBase)
                and self.has_cat(EmojiSegmentationCategory.EmojiModifier)
            )
            or self.has_cat(EmojiSegmentationCategory.KeycapEnd)
        )
        if is_compound or leading_emoji_pres:
            return EmojiPresentationStyle.Emoji
        return EmojiPresentationStyle.Text
