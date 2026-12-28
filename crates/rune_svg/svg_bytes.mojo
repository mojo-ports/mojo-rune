# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg (shared byte-string
# helpers used by the xml, css and compile modules; Rust uses str methods directly).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte-level string helpers with Rust str semantics for ASCII input."""


def sub(s: String, start: Int, end: Int) -> String:
    """Byte range [start, end) of s as a new String."""
    if end <= start:
        return String("")
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def byte_string(b: UInt8) -> String:
    var buf = List[UInt8]()
    buf.append(b)
    return String(unsafe_from_utf8=buf)


def is_ascii_ws(b: UInt8) -> Bool:
    """Rust u8::is_ascii_whitespace: space, tab, LF, FF, CR (no VT)."""
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def is_trim_ws(b: UInt8) -> Bool:
    """Whitespace removed by Rust str::trim for ASCII bytes (adds VT)."""
    return b == 32 or b == 9 or b == 10 or b == 11 or b == 12 or b == 13


def trim(s: String) -> String:
    var b = s.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi and is_trim_ws(b[lo]):
        lo += 1
    while hi > lo and is_trim_ws(b[hi - 1]):
        hi -= 1
    return sub(s, lo, hi)


def trim_start(s: String) -> String:
    var b = s.as_bytes()
    var lo = 0
    while lo < len(b) and is_trim_ws(b[lo]):
        lo += 1
    return sub(s, lo, len(b))


def is_blank(s: String) -> Bool:
    """Rust str::trim().is_empty()."""
    for b in s.as_bytes():
        if not is_trim_ws(b):
            return False
    return True


def split_ascii_ws(s: String) -> List[String]:
    """Rust split_ascii_whitespace: non-empty runs separated by ASCII whitespace."""
    var out = List[String]()
    var b = s.as_bytes()
    var i = 0
    while i < len(b):
        while i < len(b) and is_ascii_ws(b[i]):
            i += 1
        var start = i
        while i < len(b) and not is_ascii_ws(b[i]):
            i += 1
        if i > start:
            out.append(sub(s, start, i))
    return out^


def eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        var p = x[i]
        var q = y[i]
        if 65 <= p <= 90:
            p += 32
        if 65 <= q <= 90:
            q += 32
        if p != q:
            return False
    return True


def to_ascii_lower(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        if 65 <= b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(unsafe_from_utf8=out)


def find_str(hay: String, needle: String, start: Int = 0) -> Int:
    """Byte offset of needle in hay at or after start, or -1."""
    var h = hay.as_bytes()
    var n = needle.as_bytes()
    if len(n) == 0:
        return start
    var i = start
    while i + len(n) <= len(h):
        var ok = True
        for k in range(len(n)):
            if h[i + k] != n[k]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def starts_with_at(hay: String, pos: Int, needle: String) -> Bool:
    var h = hay.as_bytes()
    var n = needle.as_bytes()
    if pos < 0 or pos + len(n) > len(h):
        return False
    for k in range(len(n)):
        if h[pos + k] != n[k]:
            return False
    return True


def parse_decimal(s: String) -> Optional[Float64]:
    """Decimal float with the grammar of Rust's str::parse::<f64> for finite inputs.

    Accepts [+-]? digits [. digits]? ([eE] [+-]? digits)? with at least one mantissa digit.
    Returns None for anything else (including inf and nan, which callers reject anyway).
    """
    var b = s.as_bytes()
    var n = len(b)
    var i = 0
    if i < n and (b[i] == 43 or b[i] == 45):
        i += 1
    var mant = 0
    while i < n and 48 <= b[i] <= 57:
        i += 1
        mant += 1
    if i < n and b[i] == 46:
        i += 1
        while i < n and 48 <= b[i] <= 57:
            i += 1
            mant += 1
    if mant == 0:
        return None
    if i < n and (b[i] == 101 or b[i] == 69):
        i += 1
        if i < n and (b[i] == 43 or b[i] == 45):
            i += 1
        var exp_digits = 0
        while i < n and 48 <= b[i] <= 57:
            i += 1
            exp_digits += 1
        if exp_digits == 0:
            return None
    if i != n:
        return None
    try:
        return Optional(Float64(atof(s)))
    except:
        return None
