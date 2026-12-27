# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/entities.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Full WHATWG HTML5 named (2,125-entry) and numeric character reference decoder.

The Rust block-32 front-coded table is replaced by fixed-width rows generated into
`md_tables.mojo` (32-byte space padded names, 8-byte values), searched by binary search.
"""

from rune_markdown.md_tables import ENT_LENS, ENT_NAMES, ENT_VALS, N_ENT


struct EntityResult(Copyable, Movable):
    var ok: Bool
    var value: String
    var length: Int

    def __init__(out self):
        self.ok = False
        self.value = String()
        self.length = 0


def _hexval(c: UInt8) -> Int:
    if c >= 97:
        return Int(c) - 97 + 10
    return Int(c) - 48


def _scalar_or_replacement(code: UInt32) -> UInt32:
    if code == 0:
        return 0xFFFD
    if code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF):
        return 0xFFFD
    return code


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alnum(b: UInt8) -> Bool:
    return _is_alpha(b) or (b >= 48 and b <= 57)


def _lookup_named(bytes: List[UInt8], start: Int, end: Int) -> Optional[String]:
    var n = end - start
    if n == 0 or n > 32:
        return None
    var names = ENT_NAMES.as_bytes()
    var lo = 0
    var hi = N_ENT
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        # compare names[mid] (padded with spaces) against the key
        var cmp = 0
        var base = mid * 32
        for k in range(32):
            var a = names[base + k]
            var b: UInt8 = 32
            if k < n:
                b = bytes[start + k]
            if a != b:
                cmp = -1 if a < b else 1
                break
        if cmp == 0:
            var vals = ENT_VALS.as_bytes()
            var lens = ENT_LENS.as_bytes()
            var l = _hexval(lens[mid])
            var raw = List[UInt8]()
            for k in range(l):
                raw.append(UInt8(_hexval(vals[mid * 16 + k * 2]) * 16 + _hexval(vals[mid * 16 + k * 2 + 1])))
            return String(unsafe_from_utf8=Span(raw))
        if cmp < 0:
            lo = mid + 1
        else:
            hi = mid
    return None


def decode_entity(bytes: List[UInt8], i0: Int, end: Int) -> EntityResult:
    """Decodes a character reference at `bytes[i0..end]` (which begins with `&`).

    `length` counts the bytes consumed, including the leading `&` and trailing `;`.
    """
    var res = EntityResult()
    var n = end - i0
    if n < 4 or bytes[i0] != 38:
        return res^
    if bytes[i0 + 1] == 35:
        if bytes[i0 + 2] == 120 or bytes[i0 + 2] == 88:
            var val: UInt32 = 0
            var digits = 0
            var i = i0 + 3
            while i < end and digits < 6:
                var c = bytes[i]
                var d: UInt32
                if c >= 48 and c <= 57:
                    d = UInt32(c - 48)
                elif c >= 97 and c <= 102:
                    d = UInt32(c - 97) + 10
                elif c >= 65 and c <= 70:
                    d = UInt32(c - 65) + 10
                else:
                    break
                val = (val << 4) | d
                digits += 1
                i += 1
            if digits == 0 or i >= end or bytes[i] != 59:
                return res^
            var s = String()
            s.append(Codepoint(unsafe_unchecked_codepoint=_scalar_or_replacement(val)))
            res.ok = True
            res.value = s^
            res.length = i + 1 - i0
            return res^
        var val: UInt32 = 0
        var digits = 0
        var i = i0 + 2
        while i < end and digits < 7:
            var c = bytes[i]
            if c < 48 or c > 57:
                break
            val = val * 10 + UInt32(c - 48)
            digits += 1
            i += 1
        if digits == 0 or i >= end or bytes[i] != 59:
            return res^
        var s = String()
        s.append(Codepoint(unsafe_unchecked_codepoint=_scalar_or_replacement(val)))
        res.ok = True
        res.value = s^
        res.length = i + 1 - i0
        return res^
    if not _is_alpha(bytes[i0 + 1]):
        return res^
    var i = i0 + 2
    var limit = i0 + min(n, 33)
    while i < limit and _is_alnum(bytes[i]):
        i += 1
    if i - i0 < 3 or i >= end or bytes[i] != 59:
        return res^
    var v = _lookup_named(bytes, i0 + 1, i)
    if not v:
        return res^
    res.ok = True
    res.value = v.take()
    res.length = i + 1 - i0
    return res^
