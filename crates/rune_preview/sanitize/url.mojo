# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/sanitize/url.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""URL-scheme, entity-decoding, and inline-CSS danger checks for the HTML sanitizer.

Byte-level port: Rust iterates `chars()`, here `utf8_at` decodes code points where the
char-level behaviour matters (Unicode control and whitespace), and non-ASCII bytes are copied
through unchanged otherwise. Rust `Cow` is not modelled: functions always return a value.
"""
from rune_preview.sanitize.scan import (
    digit_value,
    is_control_cp,
    lower_ascii,
    trim_range,
    utf8_at,
)


def _push_utf8(mut out: List[UInt8], cp: Int):
    if cp < 0x80:
        out.append(UInt8(cp))
    elif cp < 0x800:
        out.append(UInt8(0xC0 | (cp >> 6)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        out.append(UInt8(0xE0 | (cp >> 12)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (cp >> 18)))
        out.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (cp & 0x3F)))


def _char_from_u32(v: Int) -> Int:
    """Rust `char::from_u32`: -1 for negative input, surrogates, and values above U+10FFFF."""
    if v < 0 or v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF):
        return -1
    return v


def _parse_u32(b: Span[mut=False, UInt8, _], start: Int, end: Int, radix: Int) -> Int:
    """Rust `u32::from_str_radix`: optional '+', at least one digit, no overflow. -1 on error."""
    var i = start
    if i < end and b[i] == 43:
        i += 1
    if i >= end:
        return -1
    var v = 0
    while i < end:
        var d = digit_value(b[i], radix)
        if d < 0:
            return -1
        v = v * radix + d
        if v > 0xFFFFFFFF:
            return -1
        i += 1
    return v


def _has_prefix(b: Span[mut=False, UInt8, _], start: Int, end: Int, pre: String) -> Bool:
    var p = pre.as_bytes()
    if end - start < len(p):
        return False
    for k in range(len(p)):
        if b[start + k] != p[k]:
            return False
    return True


def _eq_named_ci(b: Span[mut=False, UInt8, _], start: Int, end: Int, name: String) -> Bool:
    var p = name.as_bytes()
    if end - start != len(p):
        return False
    for k in range(len(p)):
        if lower_ascii(b[start + k]) != lower_ascii(p[k]):
            return False
    return True


def _decode_one_entity(b: Span[mut=False, UInt8, _], start: Int, end: Int) -> Int:
    """Code point for the entity body `b[start:end]` (text between '&' and ';'), or -1."""
    if _has_prefix(b, start, end, "#x") or _has_prefix(b, start, end, "#X"):
        return _char_from_u32(_parse_u32(b, start + 2, end, 16))
    if start < end and b[start] == 35:
        return _char_from_u32(_parse_u32(b, start + 1, end, 10))
    if _eq_named_ci(b, start, end, "colon"):
        return 58
    if _eq_named_ci(b, start, end, "tab"):
        return 9
    if _eq_named_ci(b, start, end, "newline"):
        return 10
    if _eq_named_ci(b, start, end, "amp"):
        return 38
    if _eq_named_ci(b, start, end, "quot"):
        return 34
    if _eq_named_ci(b, start, end, "apos"):
        return 39
    return -1


def _decode_entity_at(b: Span[mut=False, UInt8, _], p: Int) -> Tuple[Int, Int]:
    """Entity starting just after an '&' at byte `p`: (code point, bytes consumed), or (-1, 0).

    Upstream decode_entity_at: a ';' within 12 bytes wins; otherwise a semicolon-less numeric
    reference (`&#106avascript:`) of up to 8 digits is accepted."""
    var semi = -1
    var k = p
    while k < len(b):
        if b[k] == 59:
            semi = k
            break
        k += 1
    if semi >= 0 and semi - p <= 12:
        var cp = _decode_one_entity(b, p, semi)
        if cp >= 0:
            return (cp, semi - p + 1)
    var rest: Int
    var radix: Int
    var pref: Int
    if _has_prefix(b, p, len(b), "#x") or _has_prefix(b, p, len(b), "#X"):
        rest = p + 2
        radix = 16
        pref = 2
    elif p < len(b) and b[p] == 35:
        rest = p + 1
        radix = 10
        pref = 1
    else:
        return (-1, 0)
    var n = 0
    while n < 8 and rest + n < len(b) and digit_value(b[rest + n], radix) >= 0:
        n += 1
    if n == 0:
        return (-1, 0)
    var cp = _char_from_u32(_parse_u32(b, rest, rest + n, radix))
    if cp < 0:
        return (-1, 0)
    return (cp, pref + n)


def _decode_entities_for_scheme(b: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var out = List[UInt8]()
    var i = 0
    while i < len(b):
        if b[i] == 38:
            var r = _decode_entity_at(b, i + 1)
            if r[0] >= 0:
                _push_utf8(out, r[0])
                i += 1 + r[1]
                continue
        out.append(b[i])
        i += 1
    return out^


def _starts_with_list(s: List[UInt8], pat: String) -> Bool:
    var p = pat.as_bytes()
    if len(s) < len(p):
        return False
    for k in range(len(p)):
        if s[k] != p[k]:
            return False
    return True


def _contains_list(s: List[UInt8], pat: String) -> Bool:
    var p = pat.as_bytes()
    if len(p) == 0:
        return True
    var i = 0
    while i + len(p) <= len(s):
        var ok = True
        for k in range(len(p)):
            if s[i + k] != p[k]:
                ok = False
                break
        if ok:
            return True
        i += 1
    return False


def is_url_attr(name: String) -> Bool:
    """URL-bearing attribute names (ASCII case-insensitive)."""
    var n = name.as_bytes()
    var cands = List[String]()
    cands.append("href")
    cands.append("src")
    cands.append("xlink:href")
    cands.append("action")
    cands.append("poster")
    cands.append("background")
    cands.append("data")
    cands.append("cite")
    for cand in cands:
        if _eq_named_ci(n, 0, len(n), cand):
            return True
    return False


def is_dangerous_url_bytes(raw: Span[mut=False, UInt8, _]) -> Bool:
    """True for javascript:, vbscript:, and data: schemes after entity decoding and dropping
    control and ASCII whitespace (so `ja\\tvascript:` and `&#106avascript:` are caught)."""
    var decoded = _decode_entities_for_scheme(raw)
    var prefix = List[UInt8]()
    var i = 0
    var d = Span(decoded)
    while i < len(d):
        var r = utf8_at(d, i)
        i += r[1]
        var cp = r[0]
        # ASCII whitespace is \t \n \x0C \r (all control) plus space.
        if is_control_cp(cp) or cp == 32:
            continue
        if cp >= 0x80:
            break
        prefix.append(lower_ascii(UInt8(cp)))
        if len(prefix) == 11:
            break
    return (
        _starts_with_list(prefix, "javascript:")
        or _starts_with_list(prefix, "vbscript:")
        or _starts_with_list(prefix, "data:")
    )


def is_dangerous_url(raw: String) -> Bool:
    return is_dangerous_url_bytes(raw.as_bytes())


def has_dangerous_css_bytes(raw: Span[mut=False, UInt8, _]) -> Bool:
    """True when the CSS text contains a dangerous primitive once compacted (control, ASCII
    whitespace, and backslashes removed, ASCII lowercased)."""
    var decoded = _decode_entities_for_scheme(raw)
    var d = Span(decoded)
    var compact = List[UInt8]()
    var i = 0
    while i < len(d):
        var r = utf8_at(d, i)
        var cp = r[0]
        var width = r[1]
        var skip = is_control_cp(cp) or cp == 92 or cp == 32
        if not skip:
            if cp < 0x80:
                compact.append(lower_ascii(UInt8(cp)))
            else:
                for k in range(width):
                    compact.append(d[i + k])
        i += width
    return (
        _contains_list(compact, "expression(")
        or _contains_list(compact, "url(")
        or _contains_list(compact, "@import")
        or _contains_list(compact, "javascript:")
        or _contains_list(compact, "vbscript:")
        or _contains_list(compact, "-moz-binding")
        or _contains_list(compact, "behavior:")
        or _contains_list(compact, "/*")
    )


def has_dangerous_css(raw: String) -> Bool:
    return has_dangerous_css_bytes(raw.as_bytes())


def sanitize_inline_style_bytes(raw: Span[mut=False, UInt8, _]) -> List[UInt8]:
    """Keeps the `;`-separated declarations that are non-empty after trimming and not dangerous,
    re-joined with `;` and each trimmed."""
    var out = List[UInt8]()
    var n = len(raw)
    var start = 0
    var k = 0
    while True:
        var at_end = k == n
        if at_end or raw[k] == 59:
            var t = trim_range(raw, start, k)
            if t[1] > t[0]:
                var decl = raw[t[0] : t[1]]
                if not has_dangerous_css_bytes(decl):
                    if len(out) > 0:
                        out.append(59)
                    for j in range(t[0], t[1]):
                        out.append(raw[j])
            if at_end:
                break
            start = k + 1
        k += 1
    return out^


def sanitize_inline_style(raw: String) -> String:
    var out = sanitize_inline_style_bytes(raw.as_bytes())
    return String(unsafe_from_utf8=Span(out))
