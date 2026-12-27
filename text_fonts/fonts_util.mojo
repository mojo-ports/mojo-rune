# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts (shared helpers for the ported modules)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Small string helpers shared by the `fonts_*` modules (UTF-8 decoding, ASCII case folding)."""


def decode_at(b: Span[UInt8, _], i: Int) -> Tuple[UInt32, Int]:
    """The code point at byte `i` of valid UTF-8 and its length in bytes."""
    var c = UInt32(b[i])
    if c < 0x80:
        return (c, 1)
    if c < 0xE0:
        return (((c & 0x1F) << 6) | UInt32(b[i + 1] & 0x3F), 2)
    if c < 0xF0:
        return (((c & 0x0F) << 12) | (UInt32(b[i + 1] & 0x3F) << 6) | UInt32(b[i + 2] & 0x3F), 3)
    return (
        ((c & 0x07) << 18) | (UInt32(b[i + 1] & 0x3F) << 12) | (UInt32(b[i + 2] & 0x3F) << 6) | UInt32(b[i + 3] & 0x3F),
        4,
    )


def is_ascii_str(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 0x80:
            return False
    return True


def ascii_lower(s: String) -> String:
    """`str::to_ascii_lowercase`: only `A`-`Z` change, every other byte (including non-ASCII) is kept."""
    var upper = False
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            upper = True
            break
    if not upper:
        return s.copy()
    var bytes = List[UInt8](capacity=len(s.as_bytes()))
    for b in s.as_bytes():
        bytes.append(b + 32 if (b >= 65 and b <= 90) else b)
    return String(unsafe_from_utf8=bytes)


def eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        var p = x[i]
        var q = y[i]
        if p >= 65 and p <= 90:
            p += 32
        if q >= 65 and q <= 90:
            q += 32
        if p != q:
            return False
    return True


def trim(s: String) -> String:
    """`str::trim` for ASCII whitespace (Unicode whitespace beyond ASCII is left as is)."""
    return String(s.strip())


def is_char_boundary(text: String, at: Int) -> Bool:
    var b = text.as_bytes()
    if at == 0 or at == len(b):
        return True
    if at > len(b):
        return False
    return (b[at] & 0xC0) != 0x80


def contains_ascii_ci(haystack: String, needle: String) -> Bool:
    var h = haystack.as_bytes()
    var n = needle.as_bytes()
    if len(n) == 0:
        return True
    if len(h) < len(n):
        return False
    if not is_ascii_str(needle):
        return needle in haystack
    for i in range(len(h) - len(n) + 1):
        var ok = True
        for j in range(len(n)):
            var p = h[i + j]
            var q = n[j]
            if p >= 65 and p <= 90:
                p += 32
            if q >= 65 and q <= 90:
                q += 32
            if p != q:
                ok = False
                break
        if ok:
            return True
    return False
