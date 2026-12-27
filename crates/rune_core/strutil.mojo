# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src (string helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ASCII string helpers standing in for Rust `str` methods used by the ported modules."""


def to_ascii_lower(s: String) -> String:
    var out = String("")
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += chr(Int(b) + 32)
        else:
            out += chr(Int(b))
    return out


def eq_ignore_ascii_case(a: String, b: String) -> Bool:
    return to_ascii_lower(a) == to_ascii_lower(b)


def is_ws(b: UInt8) -> Bool:
    return b == 32 or (b >= 9 and b <= 13)


def trim(s: String) -> String:
    """Trims ASCII whitespace (sufficient for the ported call sites)."""
    var bs = s.as_bytes()
    var lo = 0
    var hi = len(bs)
    while lo < hi and is_ws(bs[lo]):
        lo += 1
    while hi > lo and is_ws(bs[hi - 1]):
        hi -= 1
    return String(StringSpan(unsafe_from_utf8=bs[lo:hi]))


def split_any(s: String, seps: String) -> List[String]:
    """Rust `s.split([a, b, ...])` for ASCII separators; keeps empty pieces."""
    var sb = seps.as_bytes()
    var out = List[String]()
    var cur = List[UInt8]()
    for b in s.as_bytes():
        var is_sep = False
        for i in range(len(sb)):
            if sb[i] == b:
                is_sep = True
        if is_sep:
            out.append(String(StringSpan(unsafe_from_utf8=Span(cur))))
            cur = List[UInt8]()
        else:
            cur.append(b)
    out.append(String(StringSpan(unsafe_from_utf8=Span(cur))))
    return out^
