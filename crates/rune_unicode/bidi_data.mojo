# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/bidi_data.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #9 `Bidi_Mirroring_Glyph`, `Bidi_Mirrored`, and `Bidi_Paired_Bracket_Type`."""
from rune_unicode.lookup import lookup
from rune_unicode.tables import BIDI_MIRROR_BRACKETS, BIDI_MIRROR_OVERFLOW, N_BIDI_MIRROR_BRACKETS
from rune_unicode.tabread import rd, bsearch
from rune_unicode.utf8 import char_from_u32


enum BidiPairedBracketType(Copyable, ImplicitlyCopyable, Equatable, Writable):
    case None_
    case Open
    case Close

    def write_to[W: Writer](self, mut w: W):
        match self:
            case BidiPairedBracketType.None_:
                w.write("None")
            case BidiPairedBracketType.Open:
                w.write("Open")
            case BidiPairedBracketType.Close:
                w.write("Close")


@fieldwise_init
struct BidiMirroringGlyph(Copyable, ImplicitlyCopyable):
    var mirroring_glyph: Optional[UInt32]
    var mirrored: Bool
    var paired_bracket_type: BidiPairedBracketType


def canonical_bracket_equivalent(ch: UInt32) -> UInt32:
    """`U+2329 <-> U+3008` and `U+232A <-> U+3009`."""
    if ch == 0x2329:
        return 0x3008
    if ch == 0x232A:
        return 0x3009
    return ch


def bidi_brackets_match(expected_close: UInt32, actual_close: UInt32) -> Bool:
    return expected_close == actual_close or canonical_bracket_equivalent(
        expected_close
    ) == canonical_bracket_equivalent(actual_close)


def bidi_mirroring_glyph(ch: UInt32) -> BidiMirroringGlyph:
    if not lookup(ch).is_bidi_mirrored():
        return BidiMirroringGlyph(Optional[UInt32](), False, BidiPairedBracketType.None_)
    var t = BIDI_MIRROR_BRACKETS.as_bytes()
    var idx = bsearch(t, N_BIDI_MIRROR_BRACKETS, 4, UInt64(ch), 0, 0x001F_FFFF)
    if idx < 0:
        return BidiMirroringGlyph(Optional[UInt32](), True, BidiPairedBracketType.None_)
    var entry = rd(t, idx, 4)
    var kind = (entry >> 21) & 0x3
    var bt = BidiPairedBracketType.None_
    if kind == 1:
        bt = BidiPairedBracketType.Open
    elif kind == 2:
        bt = BidiPairedBracketType.Close
    var payload = UInt32(entry >> 24)
    var mirror_cp: UInt32
    if (entry & (1 << 23)) != 0:
        mirror_cp = UInt32(rd(BIDI_MIRROR_OVERFLOW.as_bytes(), Int(payload), 4))
    else:
        var delta = Int(payload)
        if delta >= 128:
            delta -= 256
        mirror_cp = UInt32((Int(ch) + delta) & 0xFFFFFFFF)
    return BidiMirroringGlyph(char_from_u32(mirror_cp), True, bt)
