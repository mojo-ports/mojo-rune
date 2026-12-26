# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/word.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #29 rule-based word segmentation (`WB1..WB999`).

The Rust SWAR ASCII fast paths are performance shortcuts of the same state machine and are
not ported (the general path handles ASCII); iterators become eager lists.
"""
from enums import WordBreak
from lookup import lookup
from utf8 import cp_at, utf8_len


enum WordState(Copyable, ImplicitlyCopyable, Equatable):
    """`WSegSpace` carries a `clean` flag and `FormatExtend` a `FormatExtendKind`; both live in
    `WordScan` next to the state because payload enums cannot be compared with `==`."""

    case Start
    case Letter
    case HLetter
    case Numeric
    case Katakana
    case ExtendNumLet
    case RegionalHalf
    case RegionalFull
    case FormatExtend
    case Zwj
    case Emoji
    case WSegSpace


enum FormatExtendKind(Copyable, ImplicitlyCopyable, Equatable):
    case AcceptNone
    case RequireLetter
    case RequireHLetter
    case AcceptQLetter
    case RequireNumeric

    def requires_following(self) -> Bool:
        return (
            self == FormatExtendKind.RequireLetter
            or self == FormatExtendKind.RequireHLetter
            or self == FormatExtendKind.RequireNumeric
        )


struct WordScan(Copyable):
    """Segmenter state across `next()` calls: the byte offset and the cached look-ahead class."""

    var pos: Int
    var cached: Optional[WordBreak]

    def __init__(out self):
        self.pos = 0
        self.cached = Optional[WordBreak]()


def _next_prop[o: ImmOrigin](b: Span[UInt8, o], idx: Int) -> Optional[WordBreak]:
    """Word_Break of the scalar after the one at `idx`."""
    var next_idx = idx + utf8_len(b[idx])
    if next_idx >= len(b):
        return Optional[WordBreak]()
    return Optional[WordBreak](lookup(cp_at(b, next_idx)).word_break())


def _is_wb4_ignored(cat: WordBreak) -> Bool:
    return cat == WordBreak.Extend or cat == WordBreak.Format or cat == WordBreak.ZWJ


def _letter_state(cat: WordBreak) -> WordState:
    """State after `cat` for the ALetter/HebrewLetter/Numeric/ExtendNumLet transitions."""
    if cat == WordBreak.ALetter:
        return WordState.Letter
    if cat == WordBreak.HebrewLetter:
        return WordState.HLetter
    if cat == WordBreak.Numeric:
        return WordState.Numeric
    return WordState.ExtendNumLet


def next_word[o: ImmOrigin](b: Span[UInt8, o], mut scan: WordScan) -> Optional[Int]:
    """Advances `scan` by one segment and returns its end offset (`scan.pos` before the call is
    its start), or `None` at the end of input. Mirrors `WordBoundIndices::next`."""
    var base = scan.pos
    var n = len(b)
    if base >= n:
        return Optional[Int]()

    var state = WordState.Start
    var fe_kind = FormatExtendKind.AcceptNone
    var clean = True
    var idx = base
    var take_curr = True
    var take_cat = True
    var save_idx = 0
    var cat = WordBreak.Other
    var save_cat = WordBreak.Other
    var pos = base

    while pos < n:
        idx = pos
        var ch = cp_at(b, pos)
        var clen = utf8_len(b[pos])
        pos += clen
        var prev_zwj = cat == WordBreak.ZWJ
        var next_cat: WordBreak
        var is_ext_pict = False
        if scan.cached:
            next_cat = scan.cached.value()
            scan.cached = Optional[WordBreak]()
            if prev_zwj:
                is_ext_pict = lookup(ch).is_extended_pictographic()
        else:
            var props = lookup(ch)
            next_cat = props.word_break()
            is_ext_pict = props.is_extended_pictographic()
        cat = next_cat
        take_cat = True

        # WB4: ignore Extend, Format, and ZWJ after any character except SOT/CR/LF/Newline.
        if state != WordState.Start and _is_wb4_ignored(cat):
            if state == WordState.WSegSpace:
                clean = False
            continue

        # WB3c: ZWJ x Extended_Pictographic.
        if prev_zwj and is_ext_pict:
            var satisfies = True
            if state == WordState.FormatExtend:
                if fe_kind == FormatExtendKind.RequireLetter:
                    satisfies = cat == WordBreak.ALetter or cat == WordBreak.HebrewLetter
                elif fe_kind == FormatExtendKind.RequireHLetter:
                    satisfies = cat == WordBreak.HebrewLetter
                elif fe_kind == FormatExtendKind.RequireNumeric:
                    satisfies = cat == WordBreak.Numeric
            if not satisfies:
                break
            if cat == WordBreak.ALetter:
                state = WordState.Letter
            elif cat == WordBreak.HebrewLetter:
                state = WordState.HLetter
            elif cat == WordBreak.Numeric:
                state = WordState.Numeric
            elif cat == WordBreak.Katakana:
                state = WordState.Katakana
            elif cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            elif cat == WordBreak.RegionalIndicator and state == WordState.RegionalHalf:
                state = WordState.RegionalFull
            elif cat == WordBreak.RegionalIndicator:
                state = WordState.RegionalHalf
            elif cat == WordBreak.WSegSpace:
                state = WordState.WSegSpace
                clean = True
            else:
                state = WordState.Emoji
            continue

        if state == WordState.Start:
            if cat == WordBreak.CR:
                var np = _next_prop(b, idx)
                if np and np.value() == WordBreak.LF:
                    idx += 1  # WB3: CR x LF
                break  # WB3a
            elif cat == WordBreak.ALetter:
                state = WordState.Letter
            elif cat == WordBreak.HebrewLetter:
                state = WordState.HLetter
            elif cat == WordBreak.Numeric:
                state = WordState.Numeric
            elif cat == WordBreak.Katakana:
                state = WordState.Katakana
            elif cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            elif cat == WordBreak.RegionalIndicator:
                state = WordState.RegionalHalf
            elif cat == WordBreak.LF or cat == WordBreak.Newline:
                break  # WB3a
            elif cat == WordBreak.ZWJ:
                state = WordState.Zwj  # WB3c
            elif cat == WordBreak.WSegSpace:
                state = WordState.WSegSpace
                clean = True
            else:
                var np = _next_prop(b, idx)
                if np and _is_wb4_ignored(np.value()):
                    state = WordState.FormatExtend
                    fe_kind = FormatExtendKind.AcceptNone
                    scan.cached = np
                    continue
                break  # WB999
        elif state == WordState.WSegSpace:
            if cat == WordBreak.WSegSpace and clean:
                clean = True  # WB3d
            else:
                take_curr = False
                break
        elif state == WordState.Zwj or state == WordState.Emoji or state == WordState.RegionalFull:
            take_curr = False
            break
        elif state == WordState.RegionalHalf:
            if cat == WordBreak.RegionalIndicator:
                state = WordState.RegionalFull  # WB15/WB16
            else:
                take_curr = False
                break
        elif state == WordState.Letter or state == WordState.HLetter:
            if cat == WordBreak.ALetter:
                state = WordState.Letter
            elif cat == WordBreak.HebrewLetter:
                state = WordState.HLetter
            elif cat == WordBreak.Numeric:
                state = WordState.Numeric
            elif cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            elif cat == WordBreak.DoubleQuote and state == WordState.HLetter:
                save_cat = cat
                save_idx = idx
                state = WordState.FormatExtend
                fe_kind = FormatExtendKind.RequireHLetter  # WB7b
            elif cat == WordBreak.SingleQuote and state == WordState.HLetter:
                state = WordState.FormatExtend
                fe_kind = FormatExtendKind.AcceptQLetter  # WB7a
            elif (
                cat == WordBreak.MidLetter
                or cat == WordBreak.MidNumLet
                or cat == WordBreak.SingleQuote
            ):
                save_cat = cat
                save_idx = idx
                state = WordState.FormatExtend
                fe_kind = FormatExtendKind.RequireLetter  # WB6
            else:
                take_curr = False
                break
        elif state == WordState.Numeric:
            if cat == WordBreak.Numeric:
                state = WordState.Numeric
            elif cat == WordBreak.ALetter:
                state = WordState.Letter
            elif cat == WordBreak.HebrewLetter:
                state = WordState.HLetter
            elif cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            elif (
                cat == WordBreak.MidNum
                or cat == WordBreak.MidNumLet
                or cat == WordBreak.SingleQuote
            ):
                save_cat = cat
                save_idx = idx
                state = WordState.FormatExtend
                fe_kind = FormatExtendKind.RequireNumeric  # WB12
            else:
                take_curr = False
                break
        elif state == WordState.Katakana:
            if cat == WordBreak.Katakana:
                state = WordState.Katakana
            elif cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            else:
                take_curr = False
                break
        elif state == WordState.ExtendNumLet:
            if cat == WordBreak.ExtendNumLet:
                state = WordState.ExtendNumLet
            elif cat == WordBreak.ALetter:
                state = WordState.Letter
            elif cat == WordBreak.HebrewLetter:
                state = WordState.HLetter
            elif cat == WordBreak.Numeric:
                state = WordState.Numeric
            elif cat == WordBreak.Katakana:
                state = WordState.Katakana
            else:
                take_curr = False
                break
        else:  # WordState.FormatExtend
            if fe_kind == FormatExtendKind.RequireNumeric and cat == WordBreak.Numeric:
                state = WordState.Numeric  # WB11
            elif (
                fe_kind == FormatExtendKind.RequireLetter
                or fe_kind == FormatExtendKind.AcceptQLetter
            ) and cat == WordBreak.ALetter:
                state = WordState.Letter  # WB7
            elif (
                fe_kind == FormatExtendKind.RequireLetter
                or fe_kind == FormatExtendKind.AcceptQLetter
            ) and cat == WordBreak.HebrewLetter:
                state = WordState.HLetter  # WB7 / WB7a
            elif fe_kind == FormatExtendKind.RequireHLetter and cat == WordBreak.HebrewLetter:
                state = WordState.HLetter  # WB7b
            elif (
                fe_kind == FormatExtendKind.AcceptNone
                or fe_kind == FormatExtendKind.AcceptQLetter
            ):
                take_curr = False
                take_cat = False
                break
            else:
                break

    if state == WordState.FormatExtend and fe_kind.requires_following():
        idx = save_idx
        cat = save_cat
        take_curr = False

    if take_curr:
        if idx < n:
            idx += utf8_len(b[idx])
        scan.cached = Optional[WordBreak]()
    elif take_cat:
        scan.cached = Optional[WordBreak](cat)
    else:
        scan.cached = Optional[WordBreak]()

    scan.pos = idx
    return Optional[Int](idx)


@fieldwise_init
struct WordSegment(Copyable):
    var start: Int
    var text: String


def split_word_bound_indices(text: String) -> List[WordSegment]:
    """`(byte_offset, slice)` word segments of `text`."""
    var out = List[WordSegment]()
    var b = text.as_bytes()
    var scan = WordScan()
    while True:
        var start = scan.pos
        var e = next_word(b, scan)
        if not e:
            break
        out.append(WordSegment(start, String(unsafe_from_utf8=b[start : e.value()])))
    return out^


def word_break_boundaries(text: String) -> List[Int]:
    """Word boundary byte offsets (`0..=text.len()`); `[0]` for empty text."""
    var out = List[Int]()
    out.append(0)
    var b = text.as_bytes()
    var scan = WordScan()
    while True:
        var e = next_word(b, scan)
        if not e:
            break
        out.append(e.value())
    return out^
