# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/util.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared character-classification, indentation, label-normalization and unescaping helpers.

Byte sources are `List[UInt8]` (a copy of the UTF-8 source) addressed with absolute `[start, end)`
offsets instead of Rust slices. Rust `Cow<str>` becomes an owned `String`.
"""

from rune_markdown.md_tables import (
    FOLD,
    FOLD_W,
    LOWER,
    N_FOLD,
    N_LOWER,
    N_PUNCT,
    PUNCT,
)
from rune_markdown.md_entities import decode_entity

comptime MAX_LABEL_CHARS = 999


@always_inline
def is_space_or_tab(b: UInt8) -> Bool:
    return b == 32 or b == 9


@always_inline
def is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 0x0B or b == 0x0C


@always_inline
def is_ascii_punct(b: UInt8) -> Bool:
    return (b >= 33 and b <= 47) or (b >= 58 and b <= 64) or (b >= 91 and b <= 96) or (b >= 123 and b <= 126)


@always_inline
def is_ascii_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


@always_inline
def is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


@always_inline
def is_ascii_alnum(b: UInt8) -> Bool:
    return is_ascii_alpha(b) or is_ascii_digit(b)


@always_inline
def to_ascii_lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def find_byte(bytes: List[UInt8], needle: UInt8, start: Int, end: Int) -> Int:
    """Absolute offset of the first `needle` in `bytes[start..end]`, or -1."""
    var i = start
    while i < end:
        if bytes[i] == needle:
            return i
        i += 1
    return -1


def find_byte2(bytes: List[UInt8], a: UInt8, b: UInt8, start: Int, end: Int) -> Int:
    var i = start
    while i < end:
        if bytes[i] == a or bytes[i] == b:
            return i
        i += 1
    return -1


def find_line_ending(bytes: List[UInt8], start: Int) -> Int:
    """Offset of the first `\\n` or `\\r` at or after `start`, or `len(bytes)`."""
    var n = len(bytes)
    var i = start
    while i < n:
        if bytes[i] == 10 or bytes[i] == 13:
            return i
        i += 1
    return n


def is_blank_slice(bytes: List[UInt8], start: Int, end: Int) -> Bool:
    var i = start
    while i < end:
        if not is_space_or_tab(bytes[i]):
            return False
        i += 1
    return True


@always_inline
def tab_stop(col: Int) -> Int:
    return (col & ~3) + 4


def is_unicode_whitespace(c: UInt32) -> Bool:
    if c == 9 or c == 10 or c == 0x0C or c == 13 or c == 32 or c == 0xA0 or c == 0x1680:
        return True
    if c >= 0x2000 and c <= 0x200A:
        return True
    return c == 0x202F or c == 0x205F or c == 0x3000


def _hex8(s: Span[UInt8, _], idx: Int) -> UInt32:
    var base = idx * 8
    var v: UInt32 = 0
    for k in range(8):
        var c = s[base + k]
        var d: UInt32
        if c >= 97:
            d = UInt32(c - 97 + 10)
        else:
            d = UInt32(c - 48)
        v = (v << 4) | d
    return v


def _hex8_at(s: Span[UInt8, _], pos: Int) -> UInt32:
    var v: UInt32 = 0
    for k in range(8):
        var c = s[pos + k]
        var d: UInt32
        if c >= 97:
            d = UInt32(c - 97 + 10)
        else:
            d = UInt32(c - 48)
        v = (v << 4) | d
    return v


def is_unicode_punctuation(c: UInt32) -> Bool:
    if c < 128:
        return is_ascii_punct(UInt8(c))
    var t = PUNCT.as_bytes()
    var lo = 0
    var hi = N_PUNCT
    # first range with end >= c
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var e = _hex8_at(t, mid * 16 + 8)
        if e < c:
            lo = mid + 1
        else:
            hi = mid
    if lo >= N_PUNCT:
        return False
    return _hex8_at(t, lo * 16) <= c


def is_cjk_close_punctuation(c: UInt32) -> Bool:
    if c == 0x3001 or c == 0x3002 or c == 0x3009 or c == 0x300B or c == 0x300D or c == 0x300F:
        return True
    if c == 0x3011 or c == 0x3015 or c == 0x3017 or c == 0x3019 or c == 0x301B or c == 0x301C:
        return True
    if c == 0x301E or c == 0x301F or c == 0x3030 or c == 0x30FB or c == 0xFF01 or c == 0xFF05:
        return True
    if c == 0xFF09 or c == 0xFF0C or c == 0xFF0E or c == 0xFF1A or c == 0xFF1B or c == 0xFF1E:
        return True
    if c == 0xFF1F or c == 0xFF3D or c == 0xFF5D or c == 0xFF5E or c == 0xFF60 or c == 0xFF61:
        return True
    return c >= 0xFF63 and c <= 0xFF65


def is_cjk_char(c: UInt32) -> Bool:
    return (
        (c >= 0x1100 and c <= 0x11FF)
        or (c >= 0x3005 and c <= 0x3007)
        or (c >= 0x3040 and c <= 0x309F)
        or (c >= 0x30A0 and c <= 0x30FF)
        or (c >= 0x3100 and c <= 0x312F)
        or (c >= 0x3130 and c <= 0x318F)
        or (c >= 0x31A0 and c <= 0x31BF)
        or (c >= 0x3400 and c <= 0x4DBF)
        or (c >= 0x4E00 and c <= 0x9FFF)
        or (c >= 0xAC00 and c <= 0xD7AF)
        or (c >= 0xF900 and c <= 0xFAFF)
        or (c >= 0xFF66 and c <= 0xFF9F)
        or (c >= 0x20000 and c <= 0x323AF)
    )


# ---------------------------------------------------------------- UTF-8


def utf8_len_at(bytes: List[UInt8], i: Int) -> Int:
    var b = bytes[i]
    if b < 0x80:
        return 1
    if b < 0xE0:
        return 2
    if b < 0xF0:
        return 3
    return 4


def decode_at(bytes: List[UInt8], i: Int) -> UInt32:
    """Decodes the scalar starting at `i` (assumes valid UTF-8)."""
    var b = bytes[i]
    if b < 0x80:
        return UInt32(b)
    if b < 0xE0:
        return (UInt32(b & 0x1F) << 6) | UInt32(bytes[i + 1] & 0x3F)
    if b < 0xF0:
        return (UInt32(b & 0x0F) << 12) | (UInt32(bytes[i + 1] & 0x3F) << 6) | UInt32(bytes[i + 2] & 0x3F)
    return (
        (UInt32(b & 0x07) << 18)
        | (UInt32(bytes[i + 1] & 0x3F) << 12)
        | (UInt32(bytes[i + 2] & 0x3F) << 6)
        | UInt32(bytes[i + 3] & 0x3F)
    )


def decode_before(bytes: List[UInt8], end: Int) -> UInt32:
    """Decodes the scalar that ends at `end` (exclusive); `end > 0`."""
    var j = end - 1
    while j > 0 and (bytes[j] & 0xC0) == 0x80:
        j -= 1
    return decode_at(bytes, j)


def push_cp(mut out: String, cp: UInt32):
    out.append(Codepoint(unsafe_unchecked_codepoint=cp))


def is_valid_scalar(cp: UInt32) -> Bool:
    return cp <= 0x10FFFF and not (cp >= 0xD800 and cp <= 0xDFFF)


def sub(bytes: List[UInt8], start: Int, end: Int) -> String:
    """`src[start..end]` as an owned string (the range must lie on char boundaries)."""
    if start >= end:
        return String()
    return String(unsafe_from_utf8=Span(bytes)[start:end])


def to_bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def starts_with(bytes: List[UInt8], at: Int, end: Int, lit: StringLiteral) -> Bool:
    """True when `bytes[at..end]` begins with `lit`."""
    var p = lit.as_bytes()
    var n = len(p)
    if at + n > end:
        return False
    for k in range(n):
        if bytes[at + k] != p[k]:
            return False
    return True


def eq_lit(bytes: List[UInt8], start: Int, end: Int, lit: StringLiteral) -> Bool:
    var p = lit.as_bytes()
    if end - start != len(p):
        return False
    for k in range(len(p)):
        if bytes[start + k] != p[k]:
            return False
    return True


def eq_ignore_ascii_case_lit(bytes: List[UInt8], start: Int, end: Int, lit: StringLiteral) -> Bool:
    """`lit` must already be lowercase ASCII."""
    var p = lit.as_bytes()
    if end - start != len(p):
        return False
    for k in range(len(p)):
        if to_ascii_lower(bytes[start + k]) != p[k]:
            return False
    return True


def find_bytes(bytes: List[UInt8], start: Int, end: Int, needle: StringLiteral) -> Int:
    """Absolute offset of the first occurrence of `needle` in `bytes[start..end]`, or -1."""
    var p = needle.as_bytes()
    var n = len(p)
    if n == 0 or n > end - start:
        return -1
    var i = start
    var last = end - n
    var first = p[0]
    while i <= last:
        if bytes[i] == first:
            var ok = True
            for k in range(1, n):
                if bytes[i + k] != p[k]:
                    ok = False
                    break
            if ok:
                return i
        i += 1
    return -1


# ---------------------------------------------------------------- labels


def _push_lower(mut out: String, cp: UInt32):
    var t = LOWER.as_bytes()
    var lo = 0
    var hi = N_LOWER
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var k = _hex8_at(t, mid * 16)
        if k < cp:
            lo = mid + 1
        else:
            hi = mid
    if lo < N_LOWER and _hex8_at(t, lo * 16) == cp:
        push_cp(out, _hex8_at(t, lo * 16 + 8))
    else:
        push_cp(out, cp)


def _push_with_iota(mut out: String, base: UInt32):
    push_cp(out, base)
    push_cp(out, 0x03B9)


def push_case_folded(mut out: String, ch: UInt32):
    """Appends the Unicode full case folding of a non-ASCII scalar (CommonMark section 4.7)."""
    if ch >= 0x13A0 and ch <= 0x13F5:
        push_cp(out, ch)
        return
    if ch >= 0x13F8 and ch <= 0x13FD:
        push_cp(out, ch - 0x08)
        return
    if ch >= 0xAB70 and ch <= 0xABBF:
        push_cp(out, ch - 0x97D0)
        return
    if ch >= 0x1F80 and ch <= 0x1F8F:
        _push_with_iota(out, 0x1F00 | (ch & 7))
        return
    if ch >= 0x1F90 and ch <= 0x1F9F:
        _push_with_iota(out, 0x1F20 | (ch & 7))
        return
    if ch >= 0x1FA0 and ch <= 0x1FAF:
        _push_with_iota(out, 0x1F60 | (ch & 7))
        return
    if ch >= 0x10D50 and ch <= 0x10D65:
        push_cp(out, ch + 0x20)
        return
    if ch >= 0x16EA0 and ch <= 0x16EB8:
        push_cp(out, ch + 0x1B)
        return
    var t = FOLD.as_bytes()
    var row = 9 + FOLD_W * 8
    var lo = 0
    var hi = N_FOLD
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var k = _hex8_at(t, mid * row)
        if k < ch:
            lo = mid + 1
        else:
            hi = mid
    if lo < N_FOLD and _hex8_at(t, lo * row) == ch:
        var cnt = Int(t[lo * row + 8]) - 48
        for j in range(cnt):
            push_cp(out, _hex8_at(t, lo * row + 9 + j * 8))
        return
    _push_lower(out, ch)


def normalize_label_into(bytes: List[UInt8], start: Int, end: Int, mut out: String) -> Bool:
    """Normalizes a link label; returns False (leaving `out` empty) when empty, blank or too long."""
    out = String()
    if end - start > MAX_LABEL_CHARS * 4:
        return False
    var char_count = 0
    var pending_space = False
    var started = False
    var i = start
    while i < end:
        var b = bytes[i]
        char_count += 1
        if char_count > MAX_LABEL_CHARS:
            out = String()
            return False
        if b == 32 or b == 9 or b == 10 or b == 13 or b == 0x0B or b == 0x0C:
            if started:
                pending_space = True
            i += 1
            continue
        if pending_space:
            push_cp(out, 32)
            pending_space = False
        started = True
        if b < 0x80:
            push_cp(out, UInt32(to_ascii_lower(b)))
            i += 1
        else:
            push_case_folded(out, decode_at(bytes, i))
            i += utf8_len_at(bytes, i)
    return out.byte_length() > 0


def normalize_label(bytes: List[UInt8], start: Int, end: Int) -> Optional[String]:
    var out = String()
    if normalize_label_into(bytes, start, end, out):
        return out^
    return None


def normalize_label_str(raw: String) -> Optional[String]:
    return normalize_label(to_bytes(raw), 0, raw.byte_length())


# ---------------------------------------------------------------- unescape


def unescape_and_decode(bytes: List[UInt8], start: Int, end: Int) -> String:
    """Resolves backslash escapes, character references and U+0000 in `bytes[start..end]`."""
    var out = String()
    var copy_from = start
    var i = start
    while i < end:
        var b = bytes[i]
        if b == 92 and i + 1 < end and is_ascii_punct(bytes[i + 1]):
            out += sub(bytes, copy_from, i)
            out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(bytes[i + 1])))
            i += 2
            copy_from = i
        elif b == 38:
            var r = decode_entity(bytes, i, end)
            if r.ok:
                out += sub(bytes, copy_from, i)
                out += r.value
                i += r.length
                copy_from = i
            else:
                i += 1
        elif b == 0:
            out += sub(bytes, copy_from, i)
            push_cp(out, 0xFFFD)
            i += 1
            copy_from = i
        else:
            i += 1
    out += sub(bytes, copy_from, end)
    return out^


def replace_nul(bytes: List[UInt8], start: Int, end: Int) -> String:
    var out = String()
    var copy_from = start
    var i = start
    while i < end:
        if bytes[i] == 0:
            out += sub(bytes, copy_from, i)
            push_cp(out, 0xFFFD)
            copy_from = i + 1
        i += 1
    out += sub(bytes, copy_from, end)
    return out^


def replace_nul_str(s: String) -> String:
    var b = to_bytes(s)
    return replace_nul(b, 0, len(b))


def trim_span(bytes: List[UInt8], start: Int, end: Int) -> Tuple[Int, Int]:
    var s = start
    var e = end
    while s < e and is_space_or_tab(bytes[s]):
        s += 1
    while e > s and is_space_or_tab(bytes[e - 1]):
        e -= 1
    return (s, e)
