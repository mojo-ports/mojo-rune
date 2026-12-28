# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto/scan.rs and auto/quotes.rs (shared byte and UTF-8 helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte, UTF-8 and output helpers shared by the Lang::AUTO scanners.

A line is a `List[UInt8]` (its UTF-8 bytes) addressed with byte offsets, as Rust `&str` slices are.
Positions past the end read as Rust's `None` where the Rust code uses `get`.
"""

from rune_unicode.lib import is_xid_continue, is_xid_start
from rune_highlights.auto.types import AutoRun, NO_BLOCKER
from rune_highlights.token import Token, token_none


def B(c: StringLiteral) -> UInt8:
    """The byte value of a one-byte ASCII literal."""
    return UInt8(ord(c))


@always_inline
def is_ascii_ident_start(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95


@always_inline
def is_ascii_ident_continue(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or (b >= 48 and b <= 57) or b == 95


@always_inline
def is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


@always_inline
def is_ascii_hexdigit(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)


@always_inline
def is_ascii_lower(b: UInt8) -> Bool:
    return b >= 97 and b <= 122


@always_inline
def is_ascii_upper(b: UInt8) -> Bool:
    return b >= 65 and b <= 90


@always_inline
def is_ascii_whitespace(b: UInt8) -> Bool:
    """Rust `u8::is_ascii_whitespace`: space, tab, LF, FF and CR (not VT)."""
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


@always_inline
def is_value_end_byte(b: UInt8) -> Bool:
    return is_ascii_ident_continue(b) or b == B(")") or b == B("]") or b == B("_")


def is_char_boundary(b: List[UInt8], i: Int) -> Bool:
    if i >= len(b):
        return i == len(b)
    return (b[i] & 0xC0) != 0x80


def floor_or_ceil_char_boundary(b: List[UInt8], idx: Int) -> Int:
    var i = min(idx, len(b))
    while i < len(b) and not is_char_boundary(b, i):
        i += 1
    return i


def utf8_len_of_lead(lead: UInt8) -> Int:
    if lead < 0xC0:
        return 1
    if lead < 0xE0:
        return 2
    if lead < 0xF0:
        return 3
    return 4


def decode_char(b: List[UInt8], i: Int) -> UInt32:
    """The code point starting at byte `i` (`i < len(b)`, valid UTF-8)."""
    var lead = b[i]
    if lead < 0x80:
        return UInt32(lead)
    var n = utf8_len_of_lead(lead)
    if n == 2:
        return (UInt32(lead & 0x1F) << 6) | UInt32(b[i + 1] & 0x3F)
    if n == 3:
        return (UInt32(lead & 0x0F) << 12) | (UInt32(b[i + 1] & 0x3F) << 6) | UInt32(b[i + 2] & 0x3F)
    return (
        (UInt32(lead & 0x07) << 18)
        | (UInt32(b[i + 1] & 0x3F) << 12)
        | (UInt32(b[i + 2] & 0x3F) << 6)
        | UInt32(b[i + 3] & 0x3F)
    )


def char_len_or_one(b: List[UInt8], i: Int) -> Int:
    """Rust `line[i..].chars().next().map_or(1, char::len_utf8)`."""
    if i >= len(b):
        return 1
    return utf8_len_of_lead(b[i]) if b[i] >= 0x80 else 1


def is_xid_start_at(b: List[UInt8], i: Int) -> Bool:
    """`line[i..].chars().next().is_some_and(is_xid_start)`."""
    if i >= len(b):
        return False
    return is_xid_start(decode_char(b, i))


def is_xid_continue_at(b: List[UInt8], i: Int) -> Bool:
    if i >= len(b):
        return False
    return is_xid_continue(decode_char(b, i))


def is_word_char_at(b: List[UInt8], idx: Int) -> Bool:
    if idx >= len(b):
        return False
    var c = b[idx]
    if c < 0x80:
        return is_ascii_ident_continue(c)
    return is_xid_continue(decode_char(b, idx))


def is_word_char_before(b: List[UInt8], idx: Int) -> Bool:
    if idx == 0:
        return False
    var prev = b[idx - 1]
    if prev < 0x80:
        return is_ascii_ident_continue(prev)
    var j = idx - 1
    while j > 0 and (b[j] & 0xC0) == 0x80:
        j -= 1
    return is_xid_continue(decode_char(b, j))


def push_run(mut out: List[AutoRun], start: Int, end: Int, token: Token):
    """Appends a run, extending the previous one when it touches with the same token."""
    if start >= end or token == token_none():
        return
    if len(out) > 0 and out[len(out) - 1].end == start and out[len(out) - 1].token == token:
        out[len(out) - 1].end = end
        return
    out.append(AutoRun(start, end, token))


def consume_fixed_hex(b: List[UInt8], start: Int, count: Int) -> Int:
    """End of `count` hex digits at `start`, or `-1` (Rust `None`)."""
    var end = start + count
    if end > len(b):
        return -1
    for k in range(start, end):
        if not is_ascii_hexdigit(b[k]):
            return -1
    return end


def scan_escape(b: List[UInt8], slash: Int) -> Int:
    """End of the escape whose backslash is at `slash`."""
    if slash + 1 >= len(b):
        return slash + 1
    var nxt = b[slash + 1]
    if nxt == B("u") and slash + 2 < len(b) and b[slash + 2] == B("{"):
        var j = slash + 3
        var digits = 0
        while j < len(b) and digits < 8 and (is_ascii_hexdigit(b[j]) or b[j] == B("_")):
            j += 1
            digits += 1
        if digits > 0 and j < len(b) and b[j] == B("}"):
            return j + 1
        return slash + 2
    if nxt == B("u"):
        var r = consume_fixed_hex(b, slash + 2, 4)
        return r if r >= 0 else slash + 2
    if nxt == B("U"):
        var r = consume_fixed_hex(b, slash + 2, 8)
        return r if r >= 0 else slash + 2
    if nxt == B("x"):
        var r = consume_fixed_hex(b, slash + 2, 2)
        return r if r >= 0 else slash + 2
    if nxt >= B("0") and nxt <= B("7"):
        var j = slash + 2
        while j < len(b) and j < slash + 4 and b[j] >= B("0") and b[j] <= B("7"):
            j += 1
        return j
    if nxt < 0x80:
        return slash + 2
    return slash + 1 + char_len_or_one(b, slash + 1)


def char_literal_end_at(b: List[UInt8], at: Int) -> Int:
    """End of a `'x'` char literal starting at `at`, or `-1` (Rust `None`)."""
    if at >= len(b) or b[at] != B("'"):
        return -1
    if at + 1 >= len(b):
        return -1
    var first = b[at + 1]
    var inner_end: Int
    if first == B("'"):
        return -1
    elif first == B("\\"):
        inner_end = scan_escape(b, at + 1)
    elif first < 0x80:
        inner_end = at + 2
    else:
        inner_end = at + 1 + char_len_or_one(b, at + 1)
    if inner_end < len(b) and b[inner_end] == B("'"):
        return inner_end + 1
    return -1


def bytes_of(line: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(start, end):
        out.append(line[k])
    return out^


def bytes_eq_lit(b: List[UInt8], start: Int, end: Int, lit: StringLiteral) -> Bool:
    var lb = lit.as_bytes()
    if end - start != len(lb):
        return False
    for k in range(len(lb)):
        if b[start + k] != lb[k]:
            return False
    return True


def fits_u32(x: Int) -> Bool:
    return x >= 0 and x <= 4294967295


def pack_blocker(blocker: Int) -> Int:
    """`Option<usize>` (`-1` for None) packed into the u32 slot of `LexCtx`."""
    return NO_BLOCKER if blocker < 0 else blocker
