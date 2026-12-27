# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/ltr_units.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text.break_override import ascii_alnum
from rune_unicode.utf8 import cp_at, prev_cp_start, utf8_len


@fieldwise_init
struct LtrUnit(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


@always_inline
def _whitespace(cp: UInt32) -> Bool:
    return (
        cp == 32 or 9 <= cp <= 13 or cp == 0x85 or cp == 0xA0 or cp == 0x1680
        or 0x2000 <= cp <= 0x200A or 0x2028 <= cp <= 0x2029 or cp == 0x202F
        or cp == 0x205F or cp == 0x3000
    )


@always_inline
def _open_bracket(cp: UInt32) -> UInt8:
    if cp == 40:
        return 1
    if cp == 91:
        return 2
    if cp == 123:
        return 4
    return 8 if cp == 60 else 0


@always_inline
def _close_bracket(cp: UInt32) -> UInt8:
    if cp == 41:
        return 1
    if cp == 93:
        return 2
    if cp == 125:
        return 4
    return 8 if cp == 62 else 0


def _opening_punctuation(cp: UInt32) -> Bool:
    return cp == 34 or cp == 39 or cp == 0xAB or cp == 0x201C or cp == 0x2018


def _ending_punctuation(cp: UInt32) -> Bool:
    return (
        cp == 46 or cp == 44 or cp == 59 or cp == 58 or cp == 33 or cp == 63
        or cp == 34 or cp == 39 or cp == 0xBB or cp == 0x201D or cp == 0x2019
        or cp == 0x60C or cp == 0x61B or cp == 0x61F or cp == 0x6D4 or cp == 0x2026
    )


def _looks_like_path[origin: ImmOrigin](bytes: Span[UInt8, origin], start: Int, end: Int) -> Bool:
    var first = bytes[start]
    if first == 47 or first == 126 or first == 46:
        return True
    if (
        end - start > 3 and (65 <= first <= 90 or 97 <= first <= 122)
        and bytes[start + 1] == 58 and (bytes[start + 2] == 47 or bytes[start + 2] == 92)
    ):
        return True
    var at = end - 1
    while at > start and end - at <= 8 and ascii_alnum(UInt32(bytes[at])):
        at -= 1
    return at > start and bytes[at] == 46 and at < end - 1


def _unit[origin: ImmOrigin](
    bytes: Span[UInt8, origin], var start: Int, var end: Int, opens: UInt8, closes: UInt8,
) -> Optional[LtrUnit]:
    # Peeling stops at a paired bracket, so its partner cannot have been peeled.
    while start < end:
        var cp = cp_at(bytes, start)
        var bracket = _open_bracket(cp)
        if (bracket == 0 and not _opening_punctuation(cp)) or (bracket & closes) != 0:
            break
        start += utf8_len(bytes[start])
    while start < end:
        var last = prev_cp_start(bytes, end)
        var cp = cp_at(bytes, last)
        var bracket = _close_bracket(cp)
        if (bracket == 0 and not _ending_punctuation(cp)) or (bracket & opens) != 0:
            break
        end = last

    var has_alnum = False
    var has_ascii_symbol = False
    var has_non_ascii = False
    var has_slash = False
    for i in range(start, end):
        var byte = bytes[i]
        if byte >= 128:
            has_non_ascii = True
        elif ascii_alnum(UInt32(byte)):
            has_alnum = True
        else:
            has_ascii_symbol = True
            has_slash |= byte == 47 or byte == 92
    if has_alnum and (
        (not has_non_ascii and has_ascii_symbol)
        or (has_non_ascii and has_slash and _looks_like_path(bytes, start, end))
    ):
        return LtrUnit(start, end)
    return None


def ltr_units(text: String) -> List[LtrUnit]:
    """Return byte ranges of paths, identifiers, and other LTR prose units."""
    var out = List[LtrUnit]()
    var bytes = text.as_bytes()
    var i = 0
    while i < len(bytes):
        if _whitespace(cp_at(bytes, i)):
            i += utf8_len(bytes[i])
            continue
        var start = i
        var opens: UInt8 = 0
        var closes: UInt8 = 0
        var has_non_alnum = False
        while i < len(bytes):
            var byte = bytes[i]
            if ascii_alnum(UInt32(byte)):
                i += 1
                continue
            var cp = cp_at(bytes, i)
            if _whitespace(cp):
                break
            has_non_alnum = True
            opens |= _open_bracket(cp)
            closes |= _close_bracket(cp)
            i += utf8_len(byte)
        if has_non_alnum:
            var unit = _unit(bytes, start, i, opens, closes)
            if unit:
                out.append(unit.value())
    return out^
