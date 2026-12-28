# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/uri_list.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One RFC 2483 `text/uri-list` codec shared by the clipboard, drag and drop, X11 drag sources and
Linux launch `file:` URIs.

`encode` writes absolute local paths as `file://...` lines, percent-encoding `#`, `?`, `%` and
every other unsafe byte. `parse` reads lines separated by CRLF or LF, ignores comments and trailing
NULs, and accepts only local `file://` URIs; a malformed percent escape drops the line.

Deviations: a path is its raw OS bytes (`List[UInt8]`), so non-UTF-8 Unix names survive. Only the
Unix branch of `absolute_path` and `bytes_to_path` is ported (macOS and Linux); the Windows
drive-letter branches are not compiled here.
"""

from rune_transfer.clipboard.html import (
    is_control_cp,
    is_unicode_whitespace,
    push_utf8,
    utf8_decode_at,
)

comptime MAX_URL_BYTES = 16_384
comptime MAX_URL_TITLE_BYTES = 1024


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _string_of(b: List[UInt8], lo: Int, hi: Int) -> String:
    var part = List[UInt8]()
    for k in range(lo, hi):
        part.append(b[k])
    return String(StringSpan(unsafe_from_utf8=part))


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _eq_ci(b: List[UInt8], lo: Int, hi: Int, s: String) -> Bool:
    var nb = s.as_bytes()
    if hi - lo != len(nb):
        return False
    for k in range(len(nb)):
        if _lower(b[lo + k]) != _lower(nb[k]):
            return False
    return True


def _is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _is_alnum(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _push_percent(mut out: List[UInt8], byte: UInt8):
    var hex = "0123456789ABCDEF".as_bytes()
    out.append(37)
    out.append(hex[Int(byte >> 4)])
    out.append(hex[Int(byte & 0x0F)])


def _hex_val(byte: UInt8) -> Int:
    if byte >= 48 and byte <= 57:
        return Int(byte) - 48
    if byte >= 97 and byte <= 102:
        return Int(byte) - 87
    if byte >= 65 and byte <= 70:
        return Int(byte) - 55
    return -1


def _percent_decode(b: List[UInt8], lo: Int, hi: Int) -> Optional[List[UInt8]]:
    var out = List[UInt8]()
    var i = lo
    while i < hi:
        if b[i] == 37:
            if i + 2 >= hi:
                return None
            var h = _hex_val(b[i + 1])
            var l = _hex_val(b[i + 2])
            if h < 0 or l < 0:
                return None
            out.append(UInt8((h << 4) | l))
            i += 3
        else:
            out.append(b[i])
            i += 1
    return out^


def encode(paths: List[List[UInt8]]) -> List[UInt8]:
    """Encodes absolute local paths as an RFC 2483 `text/uri-list` (`file://...\r\n`). Empty,
    relative and NUL-containing paths are skipped."""
    var out = List[UInt8]()
    for k in range(len(paths)):
        var raw = paths[k].copy()
        if len(raw) == 0 or raw[0] != 47:
            continue
        var has_nul = False
        for byte in raw:
            if byte == 0:
                has_nul = True
                break
        if has_nul:
            continue
        out.extend("file://".as_bytes())
        for byte in raw:
            if _is_alnum(byte) or byte == 47 or byte == 45 or byte == 46 or byte == 95 or byte == 126 or byte == 58:
                out.append(byte)
            else:
                _push_percent(out, byte)
        out.extend("\r\n".as_bytes())
    return out^


def _split_lines(b: List[UInt8], lo: Int, hi: Int) -> List[Tuple[Int, Int]]:
    """Segments of [lo, hi) split on LF, with a trailing CR removed and ASCII whitespace trimmed."""
    var lines = List[Tuple[Int, Int]]()
    var start = lo
    for i in range(lo, hi + 1):
        if i == hi or b[i] == 10:
            var s = start
            var e = i
            if e > s and b[e - 1] == 13:
                e -= 1
            while s < e and _is_ascii_ws(b[s]):
                s += 1
            while e > s and _is_ascii_ws(b[e - 1]):
                e -= 1
            lines.append((s, e))
            start = i + 1
    return lines^


def _trim_trailing_nuls(b: List[UInt8]) -> Int:
    var hi = len(b)
    while hi > 0 and b[hi - 1] == 0:
        hi -= 1
    return hi


def parse(bytes: List[UInt8]) -> List[List[UInt8]]:
    """Parses an RFC 2483 `text/uri-list` payload into local filesystem paths. Ignores comment
    lines, blank lines, trailing NULs, non-`file://` schemes, foreign hosts, malformed percent
    escapes and paths containing NUL bytes."""
    var hi = _trim_trailing_nuls(bytes)
    var paths = List[List[UInt8]]()
    for seg in _split_lines(bytes, 0, hi):
        var s = seg[0]
        var e = seg[1]
        if s == e or bytes[s] == 35:
            continue
        var found = file_path(_sub(bytes, s, e))
        if Bool(found):
            paths.append(found.value().copy())
    return paths^


def _sub(b: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(lo, hi):
        out.append(b[k])
    return out^


def file_path(uri: List[UInt8]) -> Optional[List[UInt8]]:
    """A single local `file://` URI as a path; `None` for another scheme, a foreign host, a relative
    path, a malformed percent escape or a NUL byte. A query or fragment after the path is dropped."""
    var n = len(uri)
    if n < 8 or not _eq_ci(uri, 0, 7, "file://"):
        return None
    var slash = -1
    for k in range(7, n):
        if uri[k] == 47:
            slash = k
            break
    if slash < 0:
        return None
    if slash > 7 and not _eq_ci(uri, 7, slash, "localhost"):
        return None
    var end = n
    for k in range(slash, n):
        if uri[k] == 63 or uri[k] == 35:
            end = k
            break
    var decoded = _percent_decode(uri, slash, end)
    if not Bool(decoded):
        return None
    var d = decoded.value().copy()
    if len(d) == 0 or d[0] != 47:
        return None
    for byte in d:
        if byte == 0:
            return None
    return d^


def sanitize_url(raw: String) -> Optional[String]:
    """Validates and trims a non-file URL for native clipboard copy and drag-out.

    Accepts RFC 3986 URIs with a scheme of at least two characters (so Windows drive paths such as
    `C:/...` are never mistaken for links) and a non-empty body, rejecting empty or oversized
    strings, scheme-relative `//...` links, empty-authority forms, control characters, embedded
    whitespace, and local-file or script schemes (`file:`, `javascript:`, `vbscript:`)."""
    var rb = _bytes_of(raw)
    var p = 0
    while p < len(rb):
        var t = utf8_decode_at(rb, p)
        if is_control_cp(t[0]):
            return None
        p += t[1]
    var lo = 0
    var hi = len(rb)
    while lo < hi and rb[lo] == 32:
        lo += 1
    while hi > lo and rb[hi - 1] == 32:
        hi -= 1
    if lo == hi or hi - lo > MAX_URL_BYTES:
        return None
    if rb[lo] == 47 and lo + 1 < hi and rb[lo + 1] == 47:
        return None
    p = lo
    while p < hi:
        var t = utf8_decode_at(rb, p)
        if is_unicode_whitespace(t[0]):
            return None
        p += t[1]
    var colon = -1
    for k in range(lo, hi):
        var c = rb[k]
        if c == 58 or c == 47 or c == 63 or c == 35:
            colon = k
            break
    if colon < 0 or rb[colon] != 58:
        return None
    var scheme_len = colon - lo
    var body_lo = colon + 1
    if scheme_len < 2 or body_lo >= hi:
        return None
    if not _is_alpha(rb[lo]):
        return None
    for k in range(lo, colon):
        var c = rb[k]
        if not (_is_alnum(c) or c == 43 or c == 45 or c == 46):
            return None
    if _eq_ci(rb, lo, colon, "file") or _eq_ci(rb, lo, colon, "javascript") or _eq_ci(rb, lo, colon, "vbscript"):
        return None
    if body_lo + 1 < hi and rb[body_lo] == 47 and rb[body_lo + 1] == 47:
        var after = body_lo + 2
        if after >= hi or rb[after] == 47:
            return None
    return Optional[String](_string_of(rb, lo, hi))


def sanitize_url_title(raw: String) -> Optional[String]:
    """Sanitizes an optional display title for a copied or dragged URL.

    Collapses newlines and tabs into single spaces, strips NUL and other control characters, trims
    trailing whitespace, caps at `MAX_URL_TITLE_BYTES` on a UTF-8 char boundary, and returns `None`
    when empty."""
    var rb = _bytes_of(raw)
    var out = List[UInt8]()
    var prev_space = True
    var p = 0
    while p < len(rb):
        var t = utf8_decode_at(rb, p)
        p += t[1]
        var mapped = t[0]
        if mapped == 13 or mapped == 10 or mapped == 9:
            mapped = 32
        elif is_control_cp(mapped):
            continue
        if mapped == 32:
            if prev_space:
                continue
            prev_space = True
        else:
            prev_space = False
        var width = 1
        if mapped >= 0x10000:
            width = 4
        elif mapped >= 0x800:
            width = 3
        elif mapped >= 0x80:
            width = 2
        if len(out) + width > MAX_URL_TITLE_BYTES:
            break
        push_utf8(out, mapped)
    var end = len(out)
    while end > 0:
        var k = end - 1
        while k > 0 and (out[k] & 0xC0) == 0x80:
            k -= 1
        var t = utf8_decode_at(out, k)
        if is_unicode_whitespace(t[0]):
            end = k
        else:
            break
    if end == 0:
        return None
    return Optional[String](_string_of(out, 0, end))


def percent_encode_non_ascii(url: String) -> String:
    """Percent-encodes non-ASCII UTF-8 bytes while leaving ASCII bytes untouched, so Foundation's
    `NSURL URLWithString:` accepts IRIs with Unicode path or query segments."""
    var rb = _bytes_of(url)
    var ascii = True
    for byte in rb:
        if byte >= 0x80:
            ascii = False
            break
    if ascii:
        return url
    var out = List[UInt8]()
    for byte in rb:
        if byte < 0x80:
            out.append(byte)
        else:
            _push_percent(out, byte)
    return String(StringSpan(unsafe_from_utf8=out))


def encode_url(url: String) -> Optional[List[UInt8]]:
    """Encodes a single non-file URL as an RFC 2483 `text/uri-list` payload (`<url>\r\n`)."""
    var clean = sanitize_url(url)
    if not Bool(clean):
        return None
    var out = _bytes_of(clean.value())
    out.extend("\r\n".as_bytes())
    return Optional[List[UInt8]](out^)


def parse_first_url(bytes: List[UInt8]) -> Optional[String]:
    """Extracts the first valid non-file URL from an RFC 2483 `text/uri-list` payload. Ignores blank
    lines, `#` comments, trailing NULs, local `file://` URIs, and invalid or unsafe URLs."""
    var hi = _trim_trailing_nuls(bytes)
    for seg in _split_lines(bytes, 0, hi):
        var s = seg[0]
        var e = seg[1]
        if s == e or bytes[s] == 35:
            continue
        var text = _sub(bytes, s, e)
        if not _valid_utf8(text):
            continue
        var clean = sanitize_url(String(StringSpan(unsafe_from_utf8=text)))
        if Bool(clean):
            return clean
    return None


def _valid_utf8(b: List[UInt8]) -> Bool:
    var p = 0
    while p < len(b):
        var c = Int(b[p])
        if c < 0x80:
            p += 1
            continue
        var need: Int
        var lo2 = 0x80
        var hi2 = 0xBF
        if c >= 0xC2 and c <= 0xDF:
            need = 1
        elif c == 0xE0:
            need = 2
            lo2 = 0xA0
        elif c >= 0xE1 and c <= 0xEC:
            need = 2
        elif c == 0xED:
            need = 2
            hi2 = 0x9F
        elif c >= 0xEE and c <= 0xEF:
            need = 2
        elif c == 0xF0:
            need = 3
            lo2 = 0x90
        elif c >= 0xF1 and c <= 0xF3:
            need = 3
        elif c == 0xF4:
            need = 3
            hi2 = 0x8F
        else:
            return False
        for k in range(1, need + 1):
            if p + k >= len(b):
                return False
            var d = Int(b[p + k])
            var l = lo2 if k == 1 else 0x80
            var h = hi2 if k == 1 else 0xBF
            if d < l or d > h:
                return False
        p += need + 1
    return True
