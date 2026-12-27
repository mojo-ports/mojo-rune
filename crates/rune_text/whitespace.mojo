# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/whitespace.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-line whitespace collapsing (`collapse_whitespace`, `collapse_whitespace_owned`).

`Cow<str>` becomes `String` (borrowing is not expressible); `is_whitespace_collapsed`
tells callers whether the input was already canonical."""
from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category
from rune_unicode.utf8 import decode_all, encode_all


def is_ascii_ws(b: UInt32) -> Bool:
    return b == 0x20 or (b >= 0x09 and b <= 0x0D)


def is_unicode_whitespace(c: UInt32) -> Bool:
    """Rust `char::is_whitespace` (Unicode `White_Space`)."""
    if c <= 0x20:
        return c == 0x20 or (c >= 0x09 and c <= 0x0D)
    return (
        c == 0x85
        or c == 0xA0
        or c == 0x1680
        or (c >= 0x2000 and c <= 0x200A)
        or c == 0x2028
        or c == 0x2029
        or c == 0x202F
        or c == 0x205F
        or c == 0x3000
    )


def is_collapsible_ws(c: UInt32) -> Bool:
    return is_unicode_whitespace(c) and c != 0xA0 and c != 0x2007 and c != 0x202F


def is_space_base(c: UInt32) -> Bool:
    """Not a control (Cc) and not U+2028/U+2029."""
    return (
        general_category(c) != GeneralCategory.Control
        and c != 0x2028
        and c != 0x2029
    )


def is_combining_mark(c: UInt32) -> Bool:
    return c >= 0x80 and general_category(c).is_mark()


def _is_collapsed_cps(cps: List[UInt32]) -> Bool:
    var n = len(cps)
    if n == 0:
        return True
    var ascii = True
    for i in range(n):
        if cps[i] >= 0x80:
            ascii = False
            break
    if ascii:
        if is_ascii_ws(cps[0]) or is_ascii_ws(cps[n - 1]):
            return False
        var prev_space = False
        for i in range(n):
            var b = cps[i]
            if b == 0x20:
                if prev_space:
                    return False
                prev_space = True
            elif is_ascii_ws(b):
                return False
            else:
                prev_space = False
        return True

    var first = cps[0]
    var pos = 1
    var prev_space = False
    if is_collapsible_ws(first):
        if first != 0x20:
            return False
        if pos < n:
            var second = cps[pos]
            pos += 1
            if not (not is_collapsible_ws(second) and is_combining_mark(second)):
                return False
        else:
            return False
    while pos < n:
        var c = cps[pos]
        pos += 1
        if is_collapsible_ws(c):
            if c != 0x20 or prev_space:
                return False
            prev_space = True
        else:
            prev_space = False
    return not prev_space


def is_whitespace_collapsed(s: String) -> Bool:
    return _is_collapsed_cps(decode_all(s))


def collapse_alloc(s: String) -> String:
    var cps = decode_all(s)
    var out = List[UInt32]()
    var pending = False
    var last_is_base = False
    for i in range(len(cps)):
        var c = cps[i]
        if is_collapsible_ws(c):
            pending = True
            last_is_base = is_space_base(c)
        else:
            if pending:
                if len(out) > 0 or (last_is_base and is_combining_mark(c)):
                    out.append(0x20)
                pending = False
            out.append(c)
    return encode_all(out)


def collapse_whitespace(s: String) -> String:
    """Collapses runs of Unicode `White_Space` (excluding U+00A0, U+2007, U+202F) to
    single ASCII spaces and trims leading/trailing collapsible runs."""
    if is_whitespace_collapsed(s):
        return s
    return collapse_alloc(s)


def collapse_whitespace_owned(var s: String) -> String:
    if is_whitespace_collapsed(s):
        return s^
    return collapse_alloc(s)
