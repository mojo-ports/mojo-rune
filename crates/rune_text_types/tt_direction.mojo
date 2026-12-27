# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/direction.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text and layout direction primitives: `Direction`, resolved `Flow`, per-text `TextDir`,
and UAX #9 first-strong / paragraph-boundary helpers. Needs `-I unicode`."""
from rune_text_types.engine_types import BaseDirection
from rune_unicode.lib import bidi_class
from rune_unicode.enums import BidiClass
from rune_unicode.utf8 import cp_at, cp_len


enum Direction(Copyable, ImplicitlyCopyable, Equatable):
    case Ltr
    case Rtl
    case Auto

    @staticmethod
    def default() -> Direction:
        return Direction.Ltr

    @staticmethod
    def of(text: String) -> Optional[Direction]:
        return first_strong_char(text, False)

    def is_rtl(self) -> Bool:
        return self == Direction.Rtl


enum Flow(Copyable, ImplicitlyCopyable, Equatable):
    case Ltr
    case Rtl

    @staticmethod
    def default() -> Flow:
        return Flow.Ltr

    def base(self) -> BaseDirection:
        match self:
            case Flow.Ltr:
                return BaseDirection.Ltr
            case Flow.Rtl:
                return BaseDirection.Rtl


union TextDir(Copyable, ImplicitlyCopyable):
    case Auto()
    case Fixed(Flow)
    case Plaintext(Optional[Flow])
    case ByteOrder()

    @staticmethod
    def default() -> TextDir:
        return TextDir.Auto()

    def __eq__(self, o: TextDir) -> Bool:
        match self:
            case TextDir.Auto():
                match o:
                    case TextDir.Auto():
                        return True
                    case _:
                        return False
            case TextDir.Fixed(a):
                match o:
                    case TextDir.Fixed(b):
                        return a == b
                    case _:
                        return False
            case TextDir.Plaintext(a):
                match o:
                    case TextDir.Plaintext(b):
                        return a == b
                    case _:
                        return False
            case TextDir.ByteOrder():
                match o:
                    case TextDir.ByteOrder():
                        return True
                    case _:
                        return False

    def __ne__(self, o: TextDir) -> Bool:
        return not (self == o)


def first_strong_char(text: String, across: Bool) -> Optional[Direction]:
    """The direction of `text`'s first strong character outside isolates, or None."""
    var isolates: UInt32 = 0
    var b = text.as_bytes()
    var pos = 0
    while pos < len(b):
        var c = cp_at(b, pos)
        pos += cp_len(c)
        var k = bidi_class(c)
        if k == BidiClass.LeftToRightIsolate or k == BidiClass.RightToLeftIsolate or k == BidiClass.FirstStrongIsolate:
            isolates += 1
        elif k == BidiClass.PopDirectionalIsolate:
            if isolates > 0:
                isolates -= 1
        elif k == BidiClass.ParagraphSeparator:
            if across:
                isolates = 0
            elif isolates == 0:
                return None
        elif k == BidiClass.LeftToRight:
            if isolates == 0:
                return Direction.Ltr
        elif k == BidiClass.RightToLeft or k == BidiClass.ArabicLetter:
            if isolates == 0:
                return Direction.Rtl
    return None


def paragraph_ranges(content: String) -> List[Tuple[Int, Int]]:
    """Byte ranges of the paragraphs, separators left out (CR LF as one)."""
    var out = List[Tuple[Int, Int]]()
    var b = content.as_bytes()
    var start = 0
    var pos = 0
    while pos < len(b):
        var i = pos
        var c = cp_at(b, pos)
        pos += cp_len(c)
        if bidi_class(c) != BidiClass.ParagraphSeparator:
            continue
        var end = pos
        if c == 13 and pos < len(b) and b[pos] == 10:
            pos += 1
            end = pos
        out.append((start, i))
        start = end
    out.append((start, len(b)))
    return out^
