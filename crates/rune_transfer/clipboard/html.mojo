# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/html.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strips active content from HTML that came from another app, and packs/unpacks Windows
`CF_HTML` (`HTML Format`).

A small tokenizer, not a parser: it keeps text and ordinary tags and drops anything that can run
code or load something. Where it can't tell, it drops more, never less.

Deviations: strings are handled as UTF-8 byte lists (`List[UInt8]`) with ASCII delimiters, so no
`&str` slicing; the SWAR attribute escaper is kept as upstream. The shared UTF-8 and Unicode
helpers at the bottom are also used by uri_list.mojo.
"""

from std.bit import count_trailing_zeros

comptime MAX_RICH_BYTES = 4 * 1024 * 1024
comptime _SWAR_LO: UInt64 = 0x0101_0101_0101_0101
comptime _SWAR_HI: UInt64 = 0x8080_8080_8080_8080
comptime _SWAR_LO7: UInt64 = 0x7F7F_7F7F_7F7F_7F7F
comptime _REPLACEMENT: Int = 0xFFFD


@fieldwise_init
struct Attr(Copyable, Movable):
    var name: String
    var value: String
    var has_value: Bool


@fieldwise_init
struct Tag(Copyable, Movable):
    var name: String
    var attrs: List[Attr]
    var closed: Bool
    var length: Int

    def write(self, mut out: List[UInt8]):
        out.append(60)
        _push_str(out, self.name)
        for k in range(len(self.attrs)):
            out.append(32)
            _push_str(out, self.attrs[k].name)
            if self.attrs[k].has_value:
                _push_str(out, "=\"")
                _write_attr_value(self.attrs[k].value, out)
                out.append(34)
        if self.closed:
            _push_str(out, " /")
        out.append(62)


# ---------------------------------------------------------------------------
# Byte, UTF-8 and Unicode helpers (shared with uri_list.mojo).
# ---------------------------------------------------------------------------


def is_unicode_whitespace(cp: Int) -> Bool:
    """Rust `char::is_whitespace` (White_Space property)."""
    if cp == 32 or (cp >= 9 and cp <= 13) or cp == 0x85 or cp == 0xA0 or cp == 0x1680:
        return True
    if cp >= 0x2000 and cp <= 0x200A:
        return True
    return cp == 0x2028 or cp == 0x2029 or cp == 0x202F or cp == 0x205F or cp == 0x3000


def is_control_cp(cp: Int) -> Bool:
    """Rust `char::is_control` (general category Cc)."""
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def utf8_decode_at(b: List[UInt8], i: Int) -> Tuple[Int, Int]:
    """Decodes the scalar starting at byte `i` of valid UTF-8; returns (codepoint, byte length)."""
    var c = Int(b[i])
    if c < 0x80:
        return (c, 1)
    var n = 4
    var cp = c & 0x07
    if c < 0xE0:
        n = 2
        cp = c & 0x1F
    elif c < 0xF0:
        n = 3
        cp = c & 0x0F
    for k in range(1, n):
        if i + k < len(b):
            cp = (cp << 6) | (Int(b[i + k]) & 0x3F)
    return (cp, n)


def push_utf8(mut out: List[UInt8], cp: Int):
    """Appends the UTF-8 encoding of a scalar value."""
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


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _string_of(b: List[UInt8], lo: Int, hi: Int) -> String:
    var part = _sub(b, lo, hi)
    return String(StringSpan(unsafe_from_utf8=part))


def _sub(b: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(lo, hi):
        out.append(b[k])
    return out^


def _push_range(mut out: List[UInt8], b: List[UInt8], lo: Int, hi: Int):
    for k in range(lo, hi):
        out.append(b[k])


def _push_str(mut out: List[UInt8], s: String):
    out.extend(s.as_bytes())


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _fold(cp: Int) -> UInt8:
    """ASCII lowercase; non-ASCII scalars map to 0x80 (disjoint from ASCII tokens)."""
    if cp < 128:
        return _lower(UInt8(cp))
    return 0x80


def _is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def _is_alnum(b: UInt8) -> Bool:
    return _is_alpha(b) or _is_digit(b)


def _is_name_char(b: UInt8) -> Bool:
    return _is_alnum(b) or b == 45 or b == 58 or b == 95


def _at(b: List[UInt8], i: Int) -> UInt8:
    if i < len(b):
        return b[i]
    return 0


def _is_char_boundary(b: List[UInt8], i: Int) -> Bool:
    return i == 0 or i >= len(b) or (b[i] & 0xC0) != 0x80


def _clamp_utf8_end(b: List[UInt8], max: Int) -> Int:
    if len(b) <= max:
        return len(b)
    var end = max
    while end > 0 and not _is_char_boundary(b, end):
        end -= 1
    return end


def _find_byte(b: List[UInt8], start: Int, byte: UInt8) -> Int:
    var i = start
    while i < len(b):
        if b[i] == byte:
            return i
        i += 1
    return -1


def _find_bytes(b: List[UInt8], start: Int, needle: String) -> Int:
    var nb = needle.as_bytes()
    var m = len(nb)
    var i = start
    while i + m <= len(b):
        var ok = True
        for k in range(m):
            if b[i + k] != nb[k]:
                ok = False
                break
        if ok:
            return i
        i += 1
    return -1


def _starts_with_at(b: List[UInt8], pos: Int, s: String) -> Bool:
    var nb = s.as_bytes()
    if pos + len(nb) > len(b):
        return False
    for k in range(len(nb)):
        if b[pos + k] != nb[k]:
            return False
    return True


def _starts_with_ci_at(b: List[UInt8], pos: Int, s: String) -> Bool:
    var nb = s.as_bytes()
    if pos + len(nb) > len(b):
        return False
    for k in range(len(nb)):
        if _lower(b[pos + k]) != _lower(nb[k]):
            return False
    return True


def _eq_ci_range(b: List[UInt8], lo: Int, hi: Int, s: String) -> Bool:
    var nb = s.as_bytes()
    if hi - lo != len(nb):
        return False
    for k in range(len(nb)):
        if _lower(b[lo + k]) != _lower(nb[k]):
            return False
    return True


def _trim_unicode_range(b: List[UInt8], lo: Int, hi: Int) -> Tuple[Int, Int]:
    """Rust `str::trim` over the byte range [lo, hi)."""
    var l = lo
    var h = hi
    while l < h:
        var t = utf8_decode_at(b, l)
        if is_unicode_whitespace(t[0]):
            l += t[1]
        else:
            break
    while h > l:
        var k = h - 1
        while k > l and (b[k] & 0xC0) == 0x80:
            k -= 1
        var t = utf8_decode_at(b, k)
        if is_unicode_whitespace(t[0]):
            h = k
        else:
            break
    return (l, h)


def _ascii_lower_string(b: List[UInt8], lo: Int, hi: Int) -> String:
    var out = List[UInt8]()
    for k in range(lo, hi):
        out.append(_lower(b[k]))
    return String(StringSpan(unsafe_from_utf8=out))


# ---------------------------------------------------------------------------
# Element and attribute policy.
# ---------------------------------------------------------------------------


def is_drop_with_content(name: String) -> Bool:
    """Elements dropped with everything inside them."""
    return (
        name == "script" or name == "iframe" or name == "object" or name == "applet"
        or name == "noscript" or name == "noembed" or name == "noframes" or name == "template"
        or name == "frameset" or name == "svg" or name == "math" or name == "xml"
        or name == "portal" or name == "fencedframe"
    )


def is_drop_tag(name: String) -> Bool:
    """Elements dropped on their own; their content (if any) is sanitised as ordinary markup."""
    return (
        name == "base" or name == "link" or name == "meta" or name == "embed" or name == "frame"
        or name == "param" or name == "form" or name == "title" or name == "textarea"
        or name == "xmp" or name == "plaintext" or name == "listing"
    )


def is_url_attribute(name: String) -> Bool:
    """Attributes that hold a URL (or, for `srcset`, a list of them)."""
    return (
        name == "href" or name == "src" or name == "xlink:href" or name == "background"
        or name == "poster" or name == "cite" or name == "longdesc" or name == "lowsrc"
        or name == "dynsrc" or name == "data" or name == "codebase" or name == "ping"
        or name == "srcset" or name == "manifest" or name == "icon" or name == "profile"
        or name == "classid" or name == "archive"
    )


def is_drop_attribute(name: String) -> Bool:
    return name == "srcdoc" or name == "http-equiv" or name == "action" or name == "formaction"


def _dropped(name: String) -> Bool:
    return is_drop_with_content(name) or is_drop_tag(name)


def _keep_attribute(name: String, has_value: Bool, value: String) -> Bool:
    var nb = name.as_bytes()
    if len(nb) == 0:
        return False
    for k in range(len(nb)):
        var c = nb[k]
        if not (_is_alnum(c) or c == 45 or c == 58 or c == 95 or c == 46):
            return False
    if name.startswith("on") or is_drop_attribute(name):
        return False
    var vb = _bytes_of(value) if has_value else List[UInt8]()
    if name == "style":
        if not _css_is_inert(vb):
            return False
        var amp = _find_byte(vb, 0, 38) >= 0
        if not amp:
            return True
        return _css_is_inert(_decode_entities(vb))
    if name == "srcset":
        return _srcset_is_safe(vb)
    if is_url_attribute(name):
        return _url_is_safe(vb, name == "src")
    return True


# ---------------------------------------------------------------------------
# Entities, URLs, CSS and srcset.
# ---------------------------------------------------------------------------


def _named_entity(lower: String) -> Int:
    """Code point for a named reference, or -1."""
    if lower == "colon":
        return 58
    if lower == "tab":
        return 9
    if lower == "newline":
        return 10
    if lower == "lpar":
        return 40
    if lower == "rpar":
        return 41
    if lower == "sol":
        return 47
    if lower == "bsol":
        return 92
    if lower == "amp":
        return 38
    if lower == "lt" or lower == "nvlt":
        return 60
    if lower == "gt" or lower == "nvgt":
        return 62
    if lower == "quot":
        return 34
    if lower == "apos":
        return 39
    if lower == "nbsp":
        return 32
    if lower == "num":
        return 35
    if lower == "period":
        return 46
    if lower == "commat":
        return 64
    if lower == "semi":
        return 59
    if lower == "equals":
        return 61
    if lower == "grave":
        return 96
    if lower == "plus":
        return 43
    if lower == "comma":
        return 44
    if lower == "dollar":
        return 36
    return -1


def _decode_entities(s: List[UInt8]) -> List[UInt8]:
    """Numeric references (including arbitrarily many leading zeros) and the named ones that can
    hide a scheme, delimiter or CSS function."""
    var n = len(s)
    var out = List[UInt8]()
    var i = 0
    while i < n:
        if s[i] != 38:
            out.append(s[i])
            i += 1
            continue
        var j = i + 1
        while j < n and (_is_alnum(s[j]) or s[j] == 35):
            j += 1
        var body_lo = i + 1
        var body_len = j - body_lo
        var cp = -1
        var used = 0
        if body_len > 0 and s[body_lo] == 35:
            var num_lo = body_lo + 1
            var radix = 10
            var digits_lo = num_lo
            var prefix_len = 1
            if num_lo < j and (s[num_lo] == 120 or s[num_lo] == 88):
                radix = 16
                digits_lo = num_lo + 1
                prefix_len = 2
            var digits_hi = digits_lo
            while digits_hi < j and _digit_value(s[digits_hi], radix) >= 0:
                digits_hi += 1
            var digit_len = digits_hi - digits_lo
            if digit_len > 0:
                var v = 0
                var bad = False
                for k in range(digits_lo, digits_hi):
                    if not bad:
                        v = v * radix + _digit_value(s[k], radix)
                        if v > 0x10FFFF:
                            bad = True
                if bad or v == 0 or (v >= 0xD800 and v <= 0xDFFF):
                    cp = _REPLACEMENT
                else:
                    cp = v
                used = prefix_len + digit_len
        elif body_len > 0:
            if body_len <= 7:
                cp = _named_entity(_ascii_lower_string(s, body_lo, j))
                used = body_len
        if cp >= 0:
            push_utf8(out, cp)
            i = body_lo + used
            if i < n and s[i] == 59:
                i += 1
        else:
            out.append(38)
            i += 1
    return out^


def _digit_value(b: UInt8, radix: Int) -> Int:
    var v = -1
    if b >= 48 and b <= 57:
        v = Int(b) - 48
    elif b >= 97 and b <= 102:
        v = Int(b) - 87
    elif b >= 65 and b <= 70:
        v = Int(b) - 55
    if v >= 0 and v < radix:
        return v
    return -1


def _url_is_safe(raw: List[UInt8], image: Bool) -> Bool:
    """A relative URL, or one whose scheme is web, mail, phone or an attachment; `image` also
    allows raster `data:` images."""
    var d = _decode_entities(raw)
    var p = 0
    var prefix = List[UInt8]()
    var total = 0
    var saw_rel = False
    var saw_colon = False
    while True:
        var nxt = _next_kept(d, p)
        if nxt[0] < 0:
            break
        p = nxt[1]
        var b = _fold(nxt[0])
        if b == 58:
            saw_colon = True
            break
        if b == 38:
            return False
        if b == 47 or b == 63 or b == 35:
            saw_rel = True
        if total < 16:
            prefix.append(b)
        total += 1
    if not saw_colon or saw_rel:
        var proto = total >= 2 and (
            (prefix[0] == 47 and prefix[1] == 47) or (prefix[0] == 92 and prefix[1] == 92)
        )
        return not proto
    if total > 16:
        return False
    if _list_is(prefix, "http") or _list_is(prefix, "https") or _list_is(prefix, "mailto"):
        return True
    if _list_is(prefix, "tel") or _list_is(prefix, "cid"):
        return True
    if _list_is(prefix, "data") and image:
        var rest = List[UInt8]()
        while len(rest) < 16:
            var nxt = _next_kept(d, p)
            if nxt[0] < 0:
                break
            p = nxt[1]
            rest.append(_fold(nxt[0]))
        return _image_data_ok(rest)
    return False


def _list_is(b: List[UInt8], s: String) -> Bool:
    var nb = s.as_bytes()
    if len(b) != len(nb):
        return False
    for k in range(len(nb)):
        if b[k] != nb[k]:
            return False
    return True


def _image_data_ok(rest: List[UInt8]) -> Bool:
    """`image/png|jpg|gif|jpeg|webp` followed by `;` or `,`, after folding."""
    if len(rest) < 6 or not _list_starts(rest, 0, "image/"):
        return False
    var sub = _sub(rest, 6, len(rest))
    var names = List[String]()
    names.append("png")
    names.append("jpg")
    names.append("gif")
    names.append("jpeg")
    names.append("webp")
    for k in range(len(names)):
        if _list_starts(sub, 0, names[k]):
            var after = names[k].byte_length()
            if after < len(sub):
                return sub[after] == 59 or sub[after] == 44
            return False
    return False


def _list_starts(b: List[UInt8], pos: Int, s: String) -> Bool:
    return _starts_with_at(b, pos, s)


def _next_kept(d: List[UInt8], p: Int) -> Tuple[Int, Int]:
    """Next scalar that is neither a control nor whitespace, as (codepoint or -1, next position)."""
    var q = p
    while q < len(d):
        var t = utf8_decode_at(d, q)
        q += t[1]
        if is_control_cp(t[0]) or is_unicode_whitespace(t[0]):
            continue
        return (t[0], q)
    return (-1, q)


def _find_ws_or_comma(d: List[UInt8], from_pos: Int) -> Int:
    var q = from_pos
    while q < len(d):
        var t = utf8_decode_at(d, q)
        if is_unicode_whitespace(t[0]) or t[0] == 44:
            return q
        q += t[1]
    return -1


def _srcset_is_safe(raw: List[UInt8]) -> Bool:
    """Validates an `img`/`source` `srcset` list, where a `data:image/...;base64,...` candidate
    itself contains a comma before its payload."""
    var decoded = _decode_entities(raw)
    var range_ = _trim_unicode_range(decoded, 0, len(decoded))
    var d = _sub(decoded, range_[0], range_[1])
    var n = len(d)
    if n == 0:
        return False
    var p = 0
    while True:
        while p < n:
            var t = utf8_decode_at(d, p)
            if is_unicode_whitespace(t[0]) or t[0] == 44:
                p += t[1]
            else:
                break
        if p >= n:
            break
        var url_end: Int
        if _starts_with_ci_at(d, p, "data:"):
            var comma = _find_byte(d, p, 44)
            var after = comma + 1 if comma >= 0 else p
            var stop = _find_ws_or_comma(d, after)
            url_end = stop if stop >= 0 else n
        else:
            var stop = _find_ws_or_comma(d, p)
            url_end = stop if stop >= 0 else n
        if not _url_is_safe(_sub(d, p, url_end), True):
            return False
        p = url_end
        var comma2 = _find_byte(d, p, 44)
        if comma2 < 0:
            break
        p = comma2 + 1
    return True


def _css_tokens_clean(css: List[UInt8]) -> Bool:
    """No imports, loads, bindings or scripts; nothing a CSS escape could hide. Rejecting `<`
    also covers `</`."""
    var plain = List[UInt8]()
    var p = 0
    while p < len(css):
        var t = utf8_decode_at(css, p)
        p += t[1]
        if is_unicode_whitespace(t[0]) or is_control_cp(t[0]):
            continue
        var b = _fold(t[0])
        if b == 60 or b == 92:
            return False
        plain.append(b)
    for i in range(len(plain)):
        var b = plain[i]
        var tail = String("")
        if b == 101:
            tail = "xpression("
        elif b == 106:
            tail = "avascript:"
        elif b == 118:
            tail = "bscript:"
        elif b == 100:
            tail = "ata:"
        elif b == 64:
            tail = "import"
        elif b == 117:
            tail = "rl("
        elif b == 105:
            tail = "mage-set("
        elif b == 98:
            tail = "ehavior:"
        elif b == 45:
            tail = "moz-binding"
        if tail != "" and _starts_with_at(plain, i + 1, tail):
            return False
    return True


def _strip_css_comments(css: List[UInt8]) -> Tuple[Bool, List[UInt8]]:
    var out = List[UInt8]()
    var p = 0
    while True:
        var start = _find_bytes(css, p, "/*")
        if start < 0:
            break
        _push_range(out, css, p, start)
        var end = _find_bytes(css, start + 2, "*/")
        if end < 0:
            return (False, out^)
        p = end + 2
    _push_range(out, css, p, len(css))
    return (True, out^)


def _css_is_inert(css: List[UInt8]) -> Bool:
    """Checked both before and after stripping `/* ... */` comments so neither `ex/**/pression(`
    nor a `"/*"` inside a CSS string literal can smuggle `@import` or `url(`."""
    if _find_bytes(css, 0, "/*") < 0:
        return _css_tokens_clean(css)
    var stripped = _strip_css_comments(css)
    if not stripped[0]:
        return False
    return _css_tokens_clean(css) and _css_tokens_clean(stripped[1])


# ---------------------------------------------------------------------------
# Tokenizer.
# ---------------------------------------------------------------------------


def _comment_end(html: List[UInt8], lt: Int) -> Int:
    """Byte length of an HTML5 comment starting at `lt` (`<!--`), including abrupt `<!-->` /
    `<!--->` and `--!>` closers; -1 when it never ends."""
    if _starts_with_at(html, lt, "<!-->"):
        return 5
    if _starts_with_at(html, lt, "<!--->"):
        return 6
    var n = len(html)
    var j = lt + 4
    while j + 2 < n:
        if html[j] == 45 and html[j + 1] == 45:
            if html[j + 2] == 62:
                return j - lt + 3
            if html[j + 2] == 33 and j + 3 < n and html[j + 3] == 62:
                return j - lt + 4
        j += 1
    return -1


def _until_close(html: List[UInt8], start: Int, name: String) -> Optional[Tuple[Int, Int]]:
    """The text before `</name`, and the byte length through that end tag's `>`, both relative to
    `start`."""
    var n = len(html)
    var nb = name.as_bytes()
    var j = start
    while True:
        var at = _find_byte(html, j, 60)
        if at < 0:
            return None
        var after_name = at + 2 + len(nb)
        if at + 1 < n and html[at + 1] == 47 and after_name <= n:
            if _eq_ci_range(html, at + 2, after_name, name):
                var boundary: UInt8 = 62
                if after_name < n:
                    boundary = html[after_name]
                if not (_is_alnum(boundary) or boundary == 45 or boundary == 58 or boundary == 95):
                    var end = _find_byte(html, after_name, 62)
                    if end < 0:
                        return None
                    return Optional[Tuple[Int, Int]]((at - start, end + 1 - start))
        j = at + 1


def _parse_tag(html: List[UInt8], start: Int) -> Optional[Tag]:
    """A tag starting at its name; `None` when it never ends."""
    var n = len(html)
    var i = start
    while i < n and _is_name_char(html[i]):
        i += 1
    var name = _ascii_lower_string(html, start, i)
    var attrs = List[Attr]()
    var closed = False
    while True:
        while i < n and (_is_ascii_ws(html[i]) or html[i] == 47):
            closed = html[i] == 47
            i += 1
        if i >= n:
            return None
        if html[i] == 62:
            return Optional[Tag](Tag(name, attrs^, closed, i + 1 - start))
        closed = False
        var attr_start = i
        while i < n and not _is_ascii_ws(html[i]) and html[i] != 47 and html[i] != 62 and html[i] != 61:
            i += 1
        if i == attr_start:
            i += 1
        var attr_name = _ascii_lower_string(html, attr_start, i)
        while i < n and _is_ascii_ws(html[i]):
            i += 1
        var has_value = False
        var value = String("")
        if i < n and html[i] == 61:
            i += 1
            while i < n and _is_ascii_ws(html[i]):
                i += 1
            if i < n and (html[i] == 34 or html[i] == 39):
                var q = html[i]
                var end = _find_byte(html, i + 1, q)
                if end < 0:
                    return None
                value = _string_of(html, i + 1, end)
                has_value = True
                i = end + 1
            else:
                var vs = i
                while i < n and not _is_ascii_ws(html[i]) and html[i] != 62:
                    i += 1
                value = _string_of(html, vs, i)
                has_value = True
        if _keep_attribute(attr_name, has_value, value):
            attrs.append(Attr(attr_name, value, has_value))


def _write_attr_value(value: String, mut out: List[UInt8]):
    """Escapes `"`, `<` and `>` eight bytes at a time (SWAR), then the tail byte by byte."""
    var b = _bytes_of(value)
    var n = len(b)
    var last = 0
    var chunks = n // 8
    for ci in range(chunks):
        var w: UInt64 = 0
        for k in range(8):
            w = w | (UInt64(b[ci * 8 + k]) << UInt64(8 * k))
        var mask = eq_byte(w, 34) | eq_byte(w, 60) | eq_byte(w, 62)
        while mask != 0:
            var idx = ci * 8 + (Int(count_trailing_zeros(mask)) >> 3)
            _push_range(out, b, last, idx)
            _push_str(out, _escape(b[idx]))
            last = idx + 1
            mask = mask & (mask - 1)
    for ti in range(chunks * 8, n):
        var c = b[ti]
        if c == 34 or c == 60 or c == 62:
            _push_range(out, b, last, ti)
            _push_str(out, _escape(c))
            last = ti + 1
    _push_range(out, b, last, n)


def _escape(b: UInt8) -> String:
    if b == 34:
        return "&quot;"
    if b == 60:
        return "&lt;"
    return "&gt;"


def eq_byte(w: UInt64, b: UInt8) -> UInt64:
    """Sets bit 7 of each byte lane iff that lane equals `b` (carry-free across lanes)."""
    var x = w ^ (UInt64(b) * _SWAR_LO)
    return ~(((x & _SWAR_LO7) + _SWAR_LO7) | x) & _SWAR_HI


def url_is_safe(raw: String, image: Bool) -> Bool:
    return _url_is_safe(_bytes_of(raw), image)


def css_tokens_clean(css: String) -> Bool:
    return _css_tokens_clean(_bytes_of(css))


def css_is_inert(css: String) -> Bool:
    return _css_is_inert(_bytes_of(css))


def write_attr_value(value: String) -> String:
    var out = List[UInt8]()
    _write_attr_value(value, out)
    return String(StringSpan(unsafe_from_utf8=out))


def sanitize_html(raw: String) -> String:
    """HTML from outside the app with scripts, event handlers, frames, embeds, forms, raw-text
    elements, `javascript:` and other non-web URLs, and CSS that imports or loads anything
    removed. Comments, doctypes and processing instructions go too."""
    var src = _bytes_of(raw)
    var cap = _clamp_utf8_end(src, MAX_RICH_BYTES)
    # Strip NULs before tokenizing so `<scr\0ipt>`, `on\0error` or `u\0rl(` can't reassemble.
    var html = List[UInt8]()
    for k in range(cap):
        if src[k] != 0:
            html.append(src[k])
    var n = len(html)
    var out = List[UInt8]()
    var i = 0
    while True:
        var lt = _find_byte(html, i, 60)
        if lt < 0:
            break
        _push_range(out, html, i, lt)
        var at1 = _at(html, lt + 1)
        var at2 = _at(html, lt + 2)
        if _starts_with_at(html, lt, "<!--"):
            var end = _comment_end(html, lt)
            if end < 0:
                return String(StringSpan(unsafe_from_utf8=out))
            i = lt + end
        elif _starts_with_ci_at(html, lt, "<![cdata["):
            var close = _find_bytes(html, lt + 9, "]]>")
            if close < 0:
                return String(StringSpan(unsafe_from_utf8=out))
            i = close + 3
        elif _starts_with_at(html, lt, "<!") or _starts_with_at(html, lt, "<?") or (at1 == 47 and not _is_alpha(at2)):
            var gt = _find_byte(html, lt, 62)
            if gt < 0:
                return String(StringSpan(unsafe_from_utf8=out))
            i = gt + 1
        elif at1 == 47:
            var parsed = _parse_tag(html, lt + 2)
            if not Bool(parsed):
                return String(StringSpan(unsafe_from_utf8=out))
            var tag = parsed.value().copy()
            i = lt + 2 + tag.length
            if not _dropped(tag.name) and tag.name != "style":
                _push_str(out, "</")
                _push_str(out, tag.name)
                out.append(62)
        elif _is_alpha(at1):
            var parsed = _parse_tag(html, lt + 1)
            if not Bool(parsed):
                return String(StringSpan(unsafe_from_utf8=out))
            var tag = parsed.value().copy()
            i = lt + 1 + tag.length
            if is_drop_with_content(tag.name) or tag.name == "style":
                var closing = _until_close(html, i, tag.name)
                if not Bool(closing):
                    return String(StringSpan(unsafe_from_utf8=out))
                var parts = closing.value()
                var inner = _sub(html, i, i + parts[0])
                if tag.name == "style" and not tag.closed and _css_is_inert(inner):
                    var has_amp = _find_byte(inner, 0, 38) >= 0
                    if not has_amp or _css_is_inert(_decode_entities(inner)):
                        tag.write(out)
                        _push_range(out, inner, 0, len(inner))
                        _push_str(out, "</style>")
                i += parts[1]
            elif not is_drop_tag(tag.name):
                tag.write(out)
        else:
            _push_str(out, "&lt;")
            i = lt + 1
    _push_range(out, html, i, n)
    return String(StringSpan(unsafe_from_utf8=out))


# ---------------------------------------------------------------------------
# Windows CF_HTML (`HTML Format`).
# ---------------------------------------------------------------------------


def _utf8_scan(b: List[UInt8], lo: Int, hi: Int) -> Tuple[Int, Int]:
    """(status, index): status 0 valid, 1 invalid at index, 2 truncated at index."""
    var i = lo
    while i < hi:
        var c = Int(b[i])
        if c < 0x80:
            i += 1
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
            return (1, i)
        for k in range(1, need + 1):
            if i + k >= hi:
                return (2, i)
            var d = Int(b[i + k])
            var l = lo2 if k == 1 else 0x80
            var h = hi2 if k == 1 else 0xBF
            if d < l or d > h:
                return (1, i)
        i += need + 1
    return (0, hi)


def _parse_offset(b: List[UInt8], lo: Int, hi: Int) -> Optional[Int]:
    """Digits only (after Unicode trim), no sign; overflow reads as absent."""
    var r = _trim_unicode_range(b, lo, hi)
    if r[1] <= r[0] or r[1] - r[0] > 18:
        return None
    var v = 0
    for k in range(r[0], r[1]):
        if not _is_digit(b[k]):
            return None
        v = v * 10 + (Int(b[k]) - 48)
    return Optional[Int](v)


def _parse_signed_offset(b: List[UInt8], lo: Int, hi: Int) -> Optional[Int]:
    """Rust `i64` parse then `usize::try_from`: optional sign, digits; negatives other than -0 are
    absent."""
    var r = _trim_unicode_range(b, lo, hi)
    var l = r[0]
    var neg = False
    if l < r[1] and (b[l] == 43 or b[l] == 45):
        neg = b[l] == 45
        l += 1
    if l >= r[1] or r[1] - l > 18:
        return None
    var v = 0
    for k in range(l, r[1]):
        if not _is_digit(b[k]):
            return None
        v = v * 10 + (Int(b[k]) - 48)
    if neg and v != 0:
        return None
    return Optional[Int](v)


def is_cf_html(html: String) -> Bool:
    """Whether `html` already begins with a valid `CF_HTML` header using CRLF or LF endings whose
    `StartHTML`, `EndHTML`, `StartFragment` and `EndFragment` values are non-decreasing UTF-8 byte
    offsets within `html`."""
    var h = _bytes_of(html)
    var n = len(h)
    if n == 0:
        return False
    var nl0 = _find_byte(h, 0, 10)
    var first_end = nl0 + 1 if nl0 >= 0 else n
    var first = _string_of(h, 0, first_end)
    if (
        first != "Version:0.9\r\n" and first != "Version:0.9\n"
        and first != "Version:1.0\r\n" and first != "Version:1.0\n"
    ):
        return False
    var start_html = Optional[Int]()
    var end_html = Optional[Int]()
    var start_frag = Optional[Int]()
    var end_frag = Optional[Int]()
    var header_end = first_end
    var pos = first_end
    while pos < n:
        var nl = _find_byte(h, pos, 10)
        if nl < 0:
            break
        var line_end = nl + 1
        var tl_end = nl
        if nl - 1 >= pos and h[nl - 1] == 13:
            tl_end = nl - 1
        if tl_end == pos or h[pos] == 60:
            break
        var colon = _find_byte(h, pos, 58)
        if colon < 0 or colon >= tl_end:
            break
        var key = _string_of(h, pos, colon)
        if key == "StartHTML" or key == "EndHTML" or key == "StartFragment" or key == "EndFragment":
            var off = _parse_offset(h, colon + 1, tl_end)
            if not Bool(off):
                return False
            if key == "StartHTML":
                if Bool(start_html):
                    return False
                start_html = off
            elif key == "EndHTML":
                if Bool(end_html):
                    return False
                end_html = off
            elif key == "StartFragment":
                if Bool(start_frag):
                    return False
                start_frag = off
            else:
                if Bool(end_frag):
                    return False
                end_frag = off
        elif key != "StartSelection" and key != "EndSelection" and key != "SourceURL":
            break
        header_end += line_end - pos
        pos = line_end
    if not (Bool(start_html) and Bool(end_html) and Bool(start_frag) and Bool(end_frag)):
        return False
    var sh = start_html.value()
    var eh = end_html.value()
    var sf = start_frag.value()
    var ef = end_frag.value()
    return (
        header_end <= sh and sh <= sf and sf <= ef and ef <= eh and eh <= n
        and _is_char_boundary(h, sh) and _is_char_boundary(h, sf)
        and _is_char_boundary(h, ef) and _is_char_boundary(h, eh)
    )


def _pad10(v: Int) -> String:
    var digits = List[UInt8]()
    var x = v
    for _ in range(10):
        digits.append(UInt8(48 + x % 10))
        x = x // 10
    var out = List[UInt8]()
    for k in range(10):
        out.append(digits[9 - k])
    return String(StringSpan(unsafe_from_utf8=out))


def pack_cf_html(fragment: String) -> String:
    """Packs an HTML fragment into a Windows `CF_HTML` (`HTML Format`) payload whose header offsets
    are UTF-8 byte offsets from the start of the payload, including the header. Inputs that already
    begin with a valid `CF_HTML` header are returned verbatim."""
    if is_cf_html(fragment):
        return fragment
    var prefix = "<html>\r\n<body>\r\n<!--StartFragment-->"
    var suffix = "<!--EndFragment-->\r\n</body>\r\n</html>"
    var start_html = 105
    var start_frag = start_html + len(prefix.as_bytes())
    var end_frag = start_frag + len(fragment.as_bytes())
    var end_html = end_frag + len(suffix.as_bytes())
    return (
        "Version:0.9\r\nStartHTML:" + _pad10(start_html)
        + "\r\nEndHTML:" + _pad10(end_html)
        + "\r\nStartFragment:" + _pad10(start_frag)
        + "\r\nEndFragment:" + _pad10(end_frag)
        + "\r\n" + prefix + fragment + suffix
    )


def unpack_cf_html(raw: List[UInt8]) -> Optional[String]:
    """Extracts the HTML fragment (or document) from a Windows `CF_HTML` (`HTML Format`) buffer.
    Tolerates `-1` offsets, `0000000000` offsets, trailing NUL padding, fragment marker comments,
    and out-of-bounds offsets from other apps."""
    var max_env = MAX_RICH_BYTES * 2
    var raw_n = len(raw)
    var scan_len = raw_n if raw_n < max_env + 1 else max_env + 1
    var nul_or_end = scan_len
    for k in range(scan_len):
        if raw[k] == 0:
            nul_or_end = k
            break
    if nul_or_end == 0:
        return None
    var text: List[UInt8]
    if nul_or_end > max_env:
        var st = _utf8_scan(raw, 0, max_env)
        if st[0] == 0:
            text = _sub(raw, 0, max_env)
        elif st[0] == 2:
            var valid = st[1]
            var tail_end = raw_n if raw_n < valid + 4 else valid + 4
            var ts = _utf8_scan(raw, valid, tail_end)
            var starts_valid = ts[0] == 0 or ts[1] - valid > 0
            if not starts_valid:
                return None
            text = _sub(raw, 0, valid)
        else:
            return None
    else:
        if _utf8_scan(raw, 0, nul_or_end)[0] != 0:
            return None
        text = _sub(raw, 0, nul_or_end)
    var tn = len(text)
    if tn == 0:
        return None

    var start_html = Optional[Int]()
    var end_html = Optional[Int]()
    var start_frag = Optional[Int]()
    var end_frag = Optional[Int]()
    var header_end = 0
    var saw_header = False
    var pos = 0
    while pos < tn:
        var nl = _find_byte(text, pos, 10)
        var line_end = nl + 1 if nl >= 0 else tn
        var te = line_end
        while te > pos and (text[te - 1] == 13 or text[te - 1] == 10):
            te -= 1
        if te > pos and text[pos] == 60:
            break
        var colon = _find_byte(text, pos, 58)
        if colon < 0 or colon >= te:
            break
        saw_header = True
        header_end += line_end - pos
        var kr = _trim_unicode_range(text, pos, colon)
        var key = _string_of(text, kr[0], kr[1])
        var offset = _parse_signed_offset(text, colon + 1, te)
        if key == "StartHTML":
            start_html = offset
        elif key == "EndHTML":
            end_html = offset
        elif key == "StartFragment":
            start_frag = offset
        elif key == "EndFragment":
            end_frag = offset
        pos = line_end

    var sf = start_frag.value() if Bool(start_frag) else 0
    var ef = end_frag.value() if Bool(end_frag) else 0
    var sh = start_html.value() if Bool(start_html) else 0
    var eh = end_html.value() if Bool(end_html) else 0
    if Bool(start_frag) and Bool(end_frag) and _slice_ok(text, header_end, sf, ef):
        if ef > sf:
            return _clamp_to_string(_sub(text, sf, ef))
    var start_mark = "<!--StartFragment-->"
    var end_mark = "<!--EndFragment-->"
    var sm = _find_bytes(text, 0, start_mark)
    if sm >= 0:
        var s = sm + len(start_mark.as_bytes())
        var em = _find_bytes(text, s, end_mark)
        if em >= 0:
            return _clamp_to_string(_sub(text, s, em))
    if Bool(start_html) and Bool(end_html) and _slice_ok(text, header_end, sh, eh):
        if eh > sh:
            return _clamp_to_string(_sub(text, sh, eh))
    var body_lo = header_end if saw_header else 0
    var br = _trim_unicode_range(text, body_lo, tn)
    if br[1] > br[0]:
        return _clamp_to_string(_sub(text, br[0], br[1]))
    return None


def _slice_ok(text: List[UInt8], header_end: Int, s: Int, e: Int) -> Bool:
    return (
        s >= header_end and s <= e and e <= len(text)
        and _is_char_boundary(text, s) and _is_char_boundary(text, e)
    )


def _clamp_to_string(part: List[UInt8]) -> String:
    var end = _clamp_utf8_end(part, MAX_RICH_BYTES)
    return String(StringSpan(unsafe_from_utf8=_sub(part, 0, end)))


def declare_utf8(html: String) -> String:
    """Browsers and WebKit read pasteboard HTML without a charset declaration as Latin-1; prepend
    `<meta charset="utf-8">` when absent in the first 1 KiB."""
    var b = _bytes_of(html)
    var head = 1024 if len(b) > 1024 else len(b)
    for start in range(head):
        if start + 7 <= head and _eq_ci_range(b, start, start + 7, "charset"):
            return html
    return "<meta charset=\"utf-8\">" + html
