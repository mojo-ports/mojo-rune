# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte-level tag scanning helpers for the HTML sanitizer and static diff extraction.

Upstream scan.rs imports `local_tag_name` from sanitize.rs. Mojo has no module cycle here,
so `local_tag_name` (as an index range, `local_tag_start`) lives in this file and mod.mojo
imports it. Also holds the UTF-8 / Unicode-whitespace helpers the byte scanners share.

Conventions: indices are byte offsets. A missing result is -1 (Rust `None`). Every boundary
the scanners return is an ASCII byte, so slices of valid UTF-8 stay valid UTF-8.
"""


def lower_ascii(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def is_ascii_ws(b: UInt8) -> Bool:
    """Rust `u8::is_ascii_whitespace`: space, tab, LF, FF, CR."""
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def is_ascii_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def is_ascii_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def is_ascii_alnum(b: UInt8) -> Bool:
    return is_ascii_alpha(b) or is_ascii_digit(b)


def digit_value(b: UInt8, radix: Int) -> Int:
    """Value of one digit in `radix` (10 or 16), or -1."""
    if is_ascii_digit(b):
        var v = Int(b) - 48
        return v if v < radix else -1
    if radix == 16:
        var l = Int(lower_ascii(b))
        if l >= 97 and l <= 102:
            return l - 87
    return -1


def utf8_at(b: Span[mut=False, UInt8, _], i: Int) -> Tuple[Int, Int]:
    """Decodes the code point starting at byte `i` of valid UTF-8: (code point, byte length)."""
    var c = Int(b[i])
    var n = len(b)
    if c < 0x80:
        return (c, 1)
    if c < 0xE0 and i + 1 < n:
        return (((c & 0x1F) << 6) | (Int(b[i + 1]) & 0x3F), 2)
    if c < 0xF0 and i + 2 < n:
        return (((c & 0x0F) << 12) | ((Int(b[i + 1]) & 0x3F) << 6) | (Int(b[i + 2]) & 0x3F), 3)
    if i + 3 < n:
        return (
            ((c & 0x07) << 18)
            | ((Int(b[i + 1]) & 0x3F) << 12)
            | ((Int(b[i + 2]) & 0x3F) << 6)
            | (Int(b[i + 3]) & 0x3F),
            4,
        )
    return (c, 1)


def is_ws_cp(cp: Int) -> Bool:
    """Rust `char::is_whitespace` (Unicode White_Space)."""
    if cp >= 9 and cp <= 13:
        return True
    if cp == 32 or cp == 0x85 or cp == 0xA0 or cp == 0x1680:
        return True
    if cp >= 0x2000 and cp <= 0x200A:
        return True
    return cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000


def is_control_cp(cp: Int) -> Bool:
    """Rust `char::is_control` (Unicode Cc): C0, DEL, and C1."""
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def trim_range(b: Span[mut=False, UInt8, _], start: Int, end: Int) -> Tuple[Int, Int]:
    """Byte range of `b[start:end]` after Rust `str::trim` (Unicode whitespace)."""
    var a = start
    while a < end:
        var r = utf8_at(b, a)
        if not is_ws_cp(r[0]):
            break
        a += r[1]
    var z = end
    while z > a:
        var p = z - 1
        while p > a and (b[p] & 0xC0) == 0x80:
            p -= 1
        var r = utf8_at(b, p)
        if not is_ws_cp(r[0]):
            break
        z = p
    return (a, z)


def eq_ci_range(b: Span[mut=False, UInt8, _], start: Int, end: Int, tag: String) -> Bool:
    """ASCII case-insensitive equality of `b[start:end]` with `tag`."""
    var t = tag.as_bytes()
    if end - start != len(t):
        return False
    for k in range(len(t)):
        if lower_ascii(b[start + k]) != lower_ascii(t[k]):
            return False
    return True


def local_tag_start(b: Span[mut=False, UInt8, _], start: Int, end: Int) -> Int:
    """Start of the local name in `b[start:end]`: the bytes after the last ':' (Rust rsplit)."""
    var i = end
    while i > start:
        if b[i - 1] == 58:
            return i
        i -= 1
    return start


def local_tag_eq(b: Span[mut=False, UInt8, _], start: Int, end: Int, tag: String) -> Bool:
    return eq_ci_range(b, local_tag_start(b, start, end), end, tag)


def scan_tag_name_end(b: Span[mut=False, UInt8, _], start: Int) -> Int:
    if start >= len(b) or not is_ascii_alpha(b[start]):
        return start
    var i = start
    while i < len(b) and (is_ascii_alnum(b[i]) or b[i] == 45 or b[i] == 58 or b[i] == 95):
        i += 1
    return i


def starts_with_tag_ci(b: Span[mut=False, UInt8, _], start: Int, tag: String) -> Bool:
    var t = tag.as_bytes()
    if start + len(t) > len(b):
        return False
    for k in range(len(t)):
        if lower_ascii(b[start + k]) != lower_ascii(t[k]):
            return False
    var nxt = start + len(t)
    if nxt >= len(b):
        return True
    var c = b[nxt]
    return is_ascii_ws(c) or c == 62 or c == 47


def scan_tag_end(b: Span[mut=False, UInt8, _], start: Int, stop_at_lt: Bool) -> Int:
    """End of an opening tag. Quoted values open only after `=` (optional ASCII whitespace
    between), so a stray quote like `<p a">b">` cannot swallow the closing `>`."""
    var i = start
    var quote: UInt8 = 0
    var expect_val = False
    while i < len(b):
        var c = b[i]
        if quote != 0:
            if c == quote:
                quote = 0
                expect_val = False
        elif c == 62:
            return i
        elif stop_at_lt and c == 60:
            return i
        elif c == 61:
            expect_val = True
        elif expect_val and (c == 34 or c == 39):
            quote = c
            expect_val = False
        elif expect_val and is_ascii_ws(c):
            pass
        else:
            expect_val = False
        i += 1
    return -1


def find_closing_tag_delim(b: Span[mut=False, UInt8, _], start: Int) -> Int:
    """HTML5 closing tags have no quoted values: stop at the first `>` or `<`."""
    var i = start
    while i < len(b):
        if b[i] == 62 or b[i] == 60:
            return i
        i += 1
    return -1


def find_tag_end(b: Span[mut=False, UInt8, _], i: Int) -> Int:
    return scan_tag_end(b, i, False)


def find_closing_tag_span_ci(
    b: Span[mut=False, UInt8, _], start: Int, tag: String
) -> Tuple[Int, Int]:
    """(start, end) of the first `</tag ...>` at or after `start`, or (-1, -1)."""
    var tl = len(tag.as_bytes())
    var i = start
    while i + 2 + tl <= len(b):
        if b[i] == 60 and b[i + 1] == 47:
            var name_end = scan_tag_name_end(b, i + 2)
            if (
                name_end > i + 2
                and local_tag_eq(b, i + 2, name_end, tag)
                and (
                    name_end >= len(b)
                    or is_ascii_ws(b[name_end])
                    or b[name_end] == 62
                    or b[name_end] == 47
                )
            ):
                var end = find_closing_tag_delim(b, name_end)
                if end < 0:
                    return (-1, -1)
                if b[end] == 62:
                    return (i, end + 1)
        i += 1
    return (-1, -1)


def find_closing_tag_end_ci(b: Span[mut=False, UInt8, _], start: Int, tag: String) -> Int:
    var span = find_closing_tag_span_ci(b, start, tag)
    return span[1] if span[0] >= 0 else -1


def find_bytes(b: Span[mut=False, UInt8, _], start: Int, pat: String) -> Int:
    """Absolute index of the first `pat` at or after `start`, or -1."""
    var p = pat.as_bytes()
    var i = start
    while i + len(p) <= len(b):
        var ok = True
        for k in range(len(p)):
            if b[i + k] != p[k]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1
