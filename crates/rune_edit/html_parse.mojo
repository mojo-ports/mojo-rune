# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/parse.rs
# (parse_into, the byte loop, append_pre_text, append_flow_text, split_trailing_slash and
# find_tag_end), crates/rune-edit/src/html/parse/marks.rs (InlineMarks, TagMarks) and
# crates/rune-edit/src/html.rs (decode_entities_cow, extract_attr, is_safe_href,
# parse_style_marks), plus the from_html_inner path of crates/rune-edit/src/document.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.6 of the rich-text port. Deviations, recorded per the port rules:
# - Colour is parsed with color.mojo (parse_css_color, parse_font_color): `style="color:..."`
#   and `<font color>` add a Mark::Color. from_html drops colour (the mask has no colour bit),
#   so its output is unchanged; from_html_with_color keeps it.
# - `<img>` import is exposed as an ordered source-to-id mapping instead of Rust's arbitrary
#   callback (Mojo does not support that callback shape). A matching source imports a pill whose
#   label follows HtmlPill::from_alt; unmatched images are skipped.
# - CSS font-weight numbers accept sign, digits and one decimal point. Exponent forms, inf and
#   nan are not parsed (Rust f32::from_str accepts them).
# - Rust's `InlineMarks` arenas and scratch buffers are plain Lists owned by the parser. The
#   thread-local scratch reuse is performance-only and is not ported.
# - Pill ids from `<span data-pill>` are kept, as in Rust `from_html` (keep_data_pills = true).
# - The caret normalisation skipped by rich_document.mojo (snap_off_rules) is not applied, so
#   from_html leaves the caret at the end of the text, as RichEdit(text) does.
"""HTML fragment parser: text, block kinds, soft breaks and inline marks for the rich editor."""

from std.collections import Dict

from rune_edit.blocks import count_lines
from rune_edit.color import parse_css_color, parse_font_color
from rune_edit.html_export import Block, BlockKind
from rune_edit.history import KIND_OTHER
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark, MarkRange
from rune_edit.rich_document import RichEdit
from rune_unicode.utf8 import cp_at, cp_len, push_cp


# Known tags, indexed like Rust `KnownTag` (declaration order).
comptime K_NONE: Int = -1
comptime K_P: Int = 0
comptime K_DIV: Int = 1
comptime K_SPAN: Int = 2
comptime K_BR: Int = 3
comptime K_IMG: Int = 4
comptime K_HR: Int = 5
comptime K_UL: Int = 6
comptime K_OL: Int = 7
comptime K_LI: Int = 8
comptime K_BLOCKQUOTE: Int = 9
comptime K_PRE: Int = 10
comptime K_H1: Int = 11
comptime K_H6: Int = 16
comptime K_B: Int = 17
comptime K_STRONG: Int = 18
comptime K_I: Int = 19
comptime K_EM: Int = 20
comptime K_U: Int = 21
comptime K_INS: Int = 22
comptime K_S: Int = 23
comptime K_DEL: Int = 24
comptime K_STRIKE: Int = 25
comptime K_A: Int = 26
comptime K_CODE: Int = 27
comptime K_FONT: Int = 28
comptime K_SCRIPT: Int = 29
comptime K_STYLE: Int = 30
comptime K_HEAD: Int = 31
comptime K_AREA: Int = 32
comptime K_BASE: Int = 33
comptime K_COL: Int = 34
comptime K_EMBED: Int = 35
comptime K_INPUT: Int = 36
comptime K_LINK: Int = 37
comptime K_META: Int = 38
comptime K_SOURCE: Int = 39
comptime K_TRACK: Int = 40
comptime K_WBR: Int = 41
comptime KNOWN_TAG_COUNT: Int = 42

comptime MAX_DEPTH: Int = 512
comptime MAX_KNOWN_TAG_LEN: Int = 10
comptime MARK_KIND_COUNT: Int = 8


@fieldwise_init
struct HtmlFragment(Movable):
    """Rust (text, marks, blocks, soft_breaks) before the TextEdit is built."""

    var text: String
    var marks: List[MarkRange]
    var blocks: List[Block]
    var soft_breaks: List[Int]


struct HtmlImageImport(Movable):
    """One `<img src>` mapping for `from_html_with_images` and `parse_html_fragment_with_images`.

    The imported pill label comes from the image's `alt` attribute, with U+FFFC as the fallback.
    """

    var src: String
    var id: String

    def __init__(out self, var src: String, var id: String):
        self.src = src^
        self.id = id^

    def copy(self) -> HtmlImageImport:
        return HtmlImageImport(self.src.copy(), self.id.copy())


struct _TagMarks(Copyable, ImplicitlyCopyable):
    """Rust `TagMarks`: index ranges into the added and suppressed arenas of one open tag."""

    var add_start: Int
    var add_end: Int
    var sup_start: Int
    var sup_end: Int

    def __init__(out self, add_start: Int, add_end: Int, sup_start: Int, sup_end: Int):
        self.add_start = add_start
        self.add_end = add_end
        self.sup_start = sup_start
        self.sup_end = sup_end

    def is_empty(self) -> Bool:
        return self.add_start == self.add_end and self.sup_start == self.sup_end


@fieldwise_init
struct _Frame(Movable):
    """Rust `TagFrame`: a known tag (K_*) or K_NONE with its lower-cased custom name."""

    var known: Int
    var name: String
    var marks: _TagMarks


def _take_all(mut src: List[MarkRange]) -> List[MarkRange]:
    """Moves every element out of `src` in order (MarkRange is Movable only)."""
    var rev = List[MarkRange]()
    while len(src) > 0:
        rev.append(src.pop())
    var out = List[MarkRange]()
    while len(rev) > 0:
        out.append(rev.pop())
    return out^


def _bytes(s: String) -> List[Int]:
    var out = List[Int]()
    for b in s.as_bytes():
        out.append(Int(b))
    return out^


def _ascii_ws(b: Int) -> Bool:
    """Rust u8::is_ascii_whitespace: space, tab, LF, FF, CR (not VT)."""
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _flow_ws(b: Int) -> Bool:
    """Rust is_ascii_flow_ws: space and 0x09..=0x0D."""
    return b == 32 or (9 <= b <= 13)


def _lower_ascii(b: Int) -> Int:
    return b + 32 if 65 <= b <= 90 else b


def _lower_str(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        var v = _lower_ascii(Int(b))
        out += String(chr(v))
    return out^


def _ieq(a: String, b: String) -> Bool:
    var x = _bytes(a)
    var y = _bytes(b)
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        if _lower_ascii(x[i]) != _lower_ascii(y[i]):
            return False
    return True


def _space(cp: UInt32) -> Bool:
    """Rust char::is_whitespace."""
    return (
        9 <= cp <= 13
        or cp == 32
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or 0x2000 <= cp <= 0x200A
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _control(cp: UInt32) -> Bool:
    """Rust char::is_control."""
    return cp < 32 or 0x7F <= cp <= 0x9F


def _trim_ascii(s: String) -> String:
    """Rust trim_ascii: space and bytes 0x09..=0x0D at either edge."""
    var b = _bytes(s)
    var lo = 0
    var hi = len(b)
    while lo < hi and _ascii_ws(b[lo]):
        lo += 1
    while hi > lo and _ascii_ws(b[hi - 1]):
        hi -= 1
    return String(s[byte=lo:hi])


def _trim(s: String) -> String:
    """Rust `str::trim`: Unicode White_Space at either edge."""
    var b = s.as_bytes()
    var lo = 0
    var hi = len(b)
    while lo < hi:
        var cp = cp_at(b, lo)
        if not _space(cp):
            break
        lo += cp_len(cp)
    while hi > lo:
        var start = hi - 1
        while start > lo and (b[start] & 0xC0) == 0x80:
            start -= 1
        var cp = cp_at(b, start)
        if not _space(cp):
            break
        hi = start
    return String(s[byte=lo:hi])


def _tag_ws_at(b: Span[UInt8, _], pos: Int) -> Int:
    """UTF-8 width of a Rust `char::is_whitespace` delimiter, or zero."""
    if pos >= len(b):
        return 0
    if b[pos] < 128:
        return 1 if _space(UInt32(b[pos])) else 0
    var cp = cp_at(b, pos)
    return cp_len(cp) if _space(cp) else 0


def _normal_image_label(alt: Optional[String]) -> String:
    """Rust HtmlPill::from_alt label normalization."""
    if alt is None or alt.value().byte_length() == 0:
        return String("\uFFFC")
    var raw = alt.value()
    var b = raw.as_bytes()
    var out = String()
    var pos = 0
    while pos < len(b):
        var cp = cp_at(b, pos)
        if _control(cp) or cp == 0x2028 or cp == 0x2029:
            out += " "
        else:
            push_cp(out, cp)
        pos += cp_len(cp)
    return String("\uFFFC") if out.byte_length() == 0 else out^


def _starts_at(src: List[Int], pos: Int, pat: String) -> Bool:
    var p = _bytes(pat)
    if pos + len(p) > len(src):
        return False
    for k in range(len(p)):
        if src[pos + k] != p[k]:
            return False
    return True


def _ieq_at(src: List[Int], pos: Int, pat: List[Int]) -> Bool:
    """Rust eq_ignore_ascii_case of src[pos..pos+len(pat)] against `pat` (lower-case ASCII)."""
    if pos + len(pat) > len(src):
        return False
    for k in range(len(pat)):
        if _lower_ascii(src[pos + k]) != _lower_ascii(pat[k]):
            return False
    return True


def _find_byte(src: List[Int], start: Int, byte: Int) -> Int:
    """First index >= start holding `byte`, or len(src)."""
    var pos = start
    while pos < len(src) and src[pos] != byte:
        pos += 1
    return pos


def _find_str(src: List[Int], start: Int, pat: String) -> Int:
    """First index >= start where `pat` starts, or -1."""
    var p = _bytes(pat)
    var pos = start
    while pos + len(p) <= len(src):
        if _starts_at(src, pos, pat):
            return pos
        pos += 1
    return -1


def _entity(name: String) -> Int:
    """Code point of an entity body (text between '&' and ';'), or -1."""
    var bytes = _bytes(name)
    if len(bytes) > 0 and bytes[0] == 35:
        var pos = 1
        var base = 10
        if pos < len(bytes) and _lower_ascii(bytes[pos]) == 120:
            base = 16
            pos += 1
        if pos < len(bytes) and bytes[pos] == 43:
            pos += 1
        if pos == len(bytes):
            return -1
        var value = 0
        while pos < len(bytes):
            var byte = _lower_ascii(bytes[pos])
            var digit = -1
            if 48 <= byte <= 57:
                digit = byte - 48
            elif 97 <= byte <= 102:
                digit = byte - 87
            if digit < 0 or digit >= base:
                return -1
            value = value * base + digit
            if value > 0x10FFFF:
                return -1
            pos += 1
        return -1 if 0xD800 <= value <= 0xDFFF else value

    match name:
        case "amp" | "AMP":
            return 38
        case "lt" | "LT":
            return 60
        case "gt" | "GT":
            return 62
        case "quot" | "QUOT":
            return 34
        case "apos":
            return 39
        case "nbsp" | "NBSP":
            return 0xA0
        case "copy":
            return 0xA9
        case "mdash":
            return 0x2014
        case "ndash":
            return 0x2013
        case "hellip":
            return 0x2026
        case "lsquo":
            return 0x2018
        case "rsquo":
            return 0x2019
        case "ldquo":
            return 0x201C
        case "rdquo":
            return 0x201D
        case "bull":
            return 0x2022
        case "colon":
            return 58
        case "Tab":
            return 9
        case "NewLine":
            return 10
        case _:
            return -1


def _decode(s: String) -> String:
    """Rust decode_entities_cow: decodes named and numeric entities, leaves other '&' alone."""
    var src = _bytes(s)
    var n = len(src)
    var out = String()
    var pos = 0
    while pos < n:
        if src[pos] != 38:
            var nxt = _find_byte(src, pos, 38)
            out += String(s[byte=pos:nxt])
            pos = nxt
            continue
        var window_end = min(n, pos + 34)
        var semi = _find_byte(src, pos + 1, 59)
        var cp = -1
        if semi < window_end:
            cp = _entity(String(s[byte=pos + 1 : semi]))
        if cp < 0:
            out += "&"
            pos += 1
        else:
            push_cp(out, UInt32(cp))
            pos = semi + 1
    return out^


def _known_tag(raw: String) -> Int:
    """Rust KnownTag::from_ascii_ci."""
    var n = _lower_str(raw)
    match n:
        case "p":
            return K_P
        case "a":
            return K_A
        case "b":
            return K_B
        case "i":
            return K_I
        case "s":
            return K_S
        case "u":
            return K_U
        case "br":
            return K_BR
        case "li":
            return K_LI
        case "em":
            return K_EM
        case "hr":
            return K_HR
        case "ul":
            return K_UL
        case "ol":
            return K_OL
        case "h1":
            return K_H1
        case "h2":
            return K_H1 + 1
        case "h3":
            return K_H1 + 2
        case "h4":
            return K_H1 + 3
        case "h5":
            return K_H1 + 4
        case "h6":
            return K_H6
        case "div":
            return K_DIV
        case "img":
            return K_IMG
        case "pre":
            return K_PRE
        case "del":
            return K_DEL
        case "ins":
            return K_INS
        case "col":
            return K_COL
        case "wbr":
            return K_WBR
        case "span":
            return K_SPAN
        case "code":
            return K_CODE
        case "font":
            return K_FONT
        case "head":
            return K_HEAD
        case "link":
            return K_LINK
        case "meta":
            return K_META
        case "area":
            return K_AREA
        case "base":
            return K_BASE
        case "style":
            return K_STYLE
        case "input":
            return K_INPUT
        case "embed":
            return K_EMBED
        case "track":
            return K_TRACK
        case "strong":
            return K_STRONG
        case "script":
            return K_SCRIPT
        case "strike":
            return K_STRIKE
        case "source":
            return K_SOURCE
        case "blockquote":
            return K_BLOCKQUOTE
        case _:
            return K_NONE


def _is_void(k: Int) -> Bool:
    return (
        k == K_AREA or k == K_BASE or k == K_COL or k == K_EMBED or k == K_HR or k == K_IMG
        or k == K_INPUT or k == K_LINK or k == K_META or k == K_SOURCE or k == K_TRACK or k == K_WBR
    )


def _is_block_child(k: Int) -> Bool:
    return (
        k == K_P or k == K_DIV or k == K_UL or k == K_OL or k == K_LI or k == K_BLOCKQUOTE
        or k == K_PRE or (K_H1 <= k <= K_H6) or k == K_HR
    )


def _rawtext_end(k: Int) -> String:
    """Closing-tag prefix for raw text elements, or empty."""
    if k == K_SCRIPT:
        return "</script"
    if k == K_STYLE:
        return "</style"
    if k == K_HEAD:
        return "</head"
    return ""


def _find_tag_end(src: List[Int], start: Int) -> Int:
    """Rust find_tag_end on the bytes from `start` (just after '<'): absolute index of the closing
    '>', ignoring '>' inside quoted values; an unclosed quote falls back to its first '>'."""
    var quote = -1
    var expect_val = False
    var fallback = -1
    var idx = start
    var n = len(src)
    while idx < n:
        if quote >= 0:
            var j = idx
            if fallback < 0:
                while j < n and src[j] != quote and src[j] != 62:
                    j += 1
            else:
                while j < n and src[j] != quote:
                    j += 1
            idx = j
            if idx >= n:
                break
            if src[idx] == quote:
                quote = -1
                expect_val = False
                fallback = -1
            else:
                fallback = idx
        else:
            var b = src[idx]
            if b == 62:
                return idx
            elif b == 61:
                expect_val = True
            elif (b == 34 or b == 39) and expect_val:
                quote = b
                expect_val = False
            elif not _ascii_ws(b):
                expect_val = False
        idx += 1
    return fallback


def _split_trailing_slash(attrs: String) -> Tuple[String, Bool]:
    """Rust split_trailing_slash: drops a final self-closing '/' outside attribute values."""
    var b = _bytes(attrs)
    var n = len(b)
    if n == 0 or b[n - 1] != 47:
        return (attrs, False)
    var i = 0
    var trailing = -1
    while i < n:
        trailing = -1
        while i < n and _ascii_ws(b[i]):
            i += 1
        if i >= n:
            break
        if b[i] == 47:
            var start = i
            while i < n and b[i] == 47:
                i += 1
            if i == n:
                trailing = start
            continue
        while i < n and not _ascii_ws(b[i]) and b[i] != 61 and b[i] != 47:
            i += 1
        while i < n and _ascii_ws(b[i]):
            i += 1
        if i >= n or b[i] != 61:
            continue
        i += 1
        while i < n and _ascii_ws(b[i]):
            i += 1
        if i >= n:
            break
        if b[i] == 34 or b[i] == 39:
            var quote = b[i]
            i += 1
            while i < n and b[i] != quote:
                i += 1
            if i < n:
                i += 1
        else:
            while i < n and not _ascii_ws(b[i]):
                i += 1
    if trailing >= 0:
        return (_trim(String(attrs[byte=0:trailing])), True)
    return (attrs, False)


def _extract_attr(attrs: String, name: String) -> Optional[String]:
    """Rust extract_attr: the decoded value of attribute `name` in a tag tail."""
    if _trim(attrs).byte_length() == 0:
        return None
    var b = _bytes(attrs)
    var n = len(b)
    var i = 0
    while i < n:
        while i < n and _ascii_ws(b[i]):
            i += 1
        var key_start = i
        while i < n and (
            (48 <= b[i] <= 57) or (65 <= b[i] <= 90) or (97 <= b[i] <= 122) or b[i] == 45 or b[i] == 95 or b[i] == 58
        ):
            i += 1
        if i == key_start:
            i += 1
            continue
        var key = String(attrs[byte=key_start:i])
        while i < n and _ascii_ws(b[i]):
            i += 1
        if i >= n or b[i] != 61:
            continue
        i += 1
        while i < n and _ascii_ws(b[i]):
            i += 1
        if i >= n:
            break
        var val: String
        if b[i] == 34 or b[i] == 39:
            var quote = b[i]
            i += 1
            var val_start = i
            while i < n and b[i] != quote:
                i += 1
            val = String(attrs[byte=val_start:i])
            if i < n:
                i += 1
        else:
            var val_start = i
            while i < n and not _ascii_ws(b[i]) and b[i] != 62 and not (b[i] == 47 and i + 1 < n and b[i + 1] == 62):
                i += 1
            val = String(attrs[byte=val_start:i])
        if _ieq(key, name):
            return Optional[String](_decode(val))
    return None


def _is_safe_href(url: String) -> Bool:
    """Rust is_safe_href: only http, https, mailto and tel (or no scheme) pass."""
    var scheme = String()
    var saw_any = False
    var taken = 0
    var sb = url.as_bytes()
    var pos = 0
    while pos < len(sb) and taken < 64:
        var cp = cp_at(sb, pos)
        var width = cp_len(cp)
        pos += width
        if _control(cp) or _space(cp):
            continue
        saw_any = True
        taken += 1
        var c = Int(cp)
        if (48 <= c <= 57) or (65 <= c <= 90) or (97 <= c <= 122) or c == 43 or c == 45 or c == 46:
            if scheme.byte_length() < 7:
                scheme += String(chr(_lower_ascii(c)))
        elif c == 58:
            return scheme == "http" or scheme == "https" or scheme == "mailto" or scheme == "tel"
        else:
            return True
    return saw_any


def _parse_weight(v: String) -> Optional[Float64]:
    """Plain decimal number (optional sign, digits, one point), or None."""
    var b = _bytes(v)
    var i = 0
    var neg = False
    if i < len(b) and (b[i] == 43 or b[i] == 45):
        neg = b[i] == 45
        i += 1
    var value: Float64 = 0.0
    var digits = 0
    while i < len(b) and 48 <= b[i] <= 57:
        value = value * 10.0 + Float64(b[i] - 48)
        digits += 1
        i += 1
    if i < len(b) and b[i] == 46:
        i += 1
        var scale: Float64 = 0.1
        while i < len(b) and 48 <= b[i] <= 57:
            value += Float64(b[i] - 48) * scale
            scale *= 0.1
            digits += 1
            i += 1
    if digits == 0 or i != len(b):
        return None
    return Optional[Float64](-value if neg else value)


def _split_space_first(v: String) -> String:
    """First whitespace-separated token of `v`, or empty."""
    var b = v.as_bytes()
    var lo = 0
    while lo < len(b):
        var width = _tag_ws_at(b, lo)
        if width == 0:
            break
        lo += width
    var hi = lo
    while hi < len(b):
        var width = _tag_ws_at(b, hi)
        if width > 0:
            break
        hi += cp_len(cp_at(b, hi)) if b[hi] >= 128 else 1
    return String(v[byte=lo:hi])


def _parse_style_marks(
    style: String, mut add_on: List[Bool], mut add: List[Mark], remove_in: Int
) -> Int:
    """Rust parse_style_marks. Fills pending adds and returns the combined suppression mask."""
    var remove = remove_in
    var sb = _bytes(style)
    var start = 0
    var pieces = List[String]()
    for k in range(len(sb) + 1):
        if k == len(sb) or sb[k] == 59:
            pieces.append(String(style[byte=start:k]))
            start = k + 1
    for decl in pieces:
        var db = _bytes(decl)
        var colon = -1
        for k in range(len(db)):
            if db[k] == 58:
                colon = k
                break
        if colon < 0:
            continue
        var prop = _trim(String(decl[byte=0:colon]))
        var val = _trim(String(decl[byte=colon + 1 : len(db)]))
        var first = _split_space_first(val)
        if _ieq(prop, "font-weight"):
            var weight = _parse_weight(first)
            var is_bold = _ieq(first, "bold") or _ieq(first, "bolder")
            var bold_num = weight is not None and weight.value() >= 600.0
            if is_bold or bold_num:
                add_on[MARK_BOLD] = True
                add[MARK_BOLD] = Mark(MARK_BOLD)
            elif _ieq(first, "normal") or _ieq(first, "lighter") or (weight is not None and weight.value() < 600.0):
                remove = remove | (1 << MARK_BOLD)
        elif _ieq(prop, "font-style"):
            if _ieq(first, "italic") or _ieq(first, "oblique"):
                add_on[MARK_ITALIC] = True
                add[MARK_ITALIC] = Mark(MARK_ITALIC)
            elif _ieq(first, "normal"):
                remove = remove | (1 << MARK_ITALIC)
        elif _ieq(prop, "text-decoration") or _ieq(prop, "text-decoration-line"):
            var tokens = List[String]()
            var vb = val.as_bytes()
            var tstart = 0
            var k = 0
            while k < len(vb):
                var width = _tag_ws_at(vb, k)
                if width > 0:
                    if k > tstart:
                        tokens.append(String(val[byte=tstart:k]))
                    k += width
                    tstart = k
                else:
                    k += cp_len(cp_at(vb, k)) if vb[k] >= 128 else 1
            if k > tstart:
                tokens.append(String(val[byte=tstart:k]))
            for tok in tokens:
                if _ieq(tok, "underline"):
                    add_on[MARK_UNDERLINE] = True
                    add[MARK_UNDERLINE] = Mark(MARK_UNDERLINE)
                elif _ieq(tok, "line-through"):
                    add_on[MARK_STRIKE] = True
                    add[MARK_STRIKE] = Mark(MARK_STRIKE)
                elif _ieq(tok, "none"):
                    remove = remove | (1 << MARK_UNDERLINE) | (1 << MARK_STRIKE)
        elif _ieq(prop, "color"):
            var hex = parse_css_color(val)
            if hex.byte_length() > 0:
                add_on[MARK_COLOR] = True
                add[MARK_COLOR] = Mark(MARK_COLOR, hex^)
    return remove


struct _HtmlParser(Movable):
    """Rust parse_into state. The InlineMarks fields are kept inline (Rust `marks.rs`)."""

    var html: String
    var src: List[Int]
    var text: String
    var blocks: List[Block]
    var soft_breaks: List[Int]
    var keep_data_pills: Bool
    var image_imports: List[HtmlImageImport]

    # InlineMarks: active[slot] (on, start, mark), finished ranges, pending adds, suppress mask,
    # and the added and suppressed arenas.
    var active_on: List[Bool]
    var active_start: List[Int]
    var active_mark: List[Mark]
    var ranges: List[MarkRange]
    var add_on: List[Bool]
    var add_mark: List[Mark]
    var to_suppress: Int
    var added_arena: List[Mark]
    var sup_slot: List[Int]
    var sup_mark: List[Mark]

    var stack: List[_Frame]
    var known_open: List[Int]
    var custom_open: Dict[String, Int]
    var list_stack: List[BlockKind]
    var in_pre: Int
    var in_quote: Int
    var in_li: Int
    var line_has_block: Bool
    var line_open: Bool
    var line_has_content: Bool
    var deferred_on: Bool
    var deferred_text: Int
    var deferred_blocks: Int

    def __init__(
        out self, var html: String, keep_data_pills: Bool, image_imports: List[HtmlImageImport]
    ):
        self.src = _bytes(html)
        self.html = html^
        self.text = String()
        self.blocks = List[Block]()
        self.blocks.append(Block(BlockKind.Paragraph))
        self.soft_breaks = List[Int]()
        self.keep_data_pills = keep_data_pills
        self.image_imports = List[HtmlImageImport]()
        for i in range(len(image_imports)):
            self.image_imports.append(image_imports[i].copy())
        self.active_on = List[Bool]()
        self.active_start = List[Int]()
        self.active_mark = List[Mark]()
        self.add_on = List[Bool]()
        self.add_mark = List[Mark]()
        for slot in range(MARK_KIND_COUNT):
            self.active_on.append(False)
            self.active_start.append(0)
            self.active_mark.append(Mark(slot))
            self.add_on.append(False)
            self.add_mark.append(Mark(slot))
        self.ranges = List[MarkRange]()
        self.to_suppress = 0
        self.added_arena = List[Mark]()
        self.sup_slot = List[Int]()
        self.sup_mark = List[Mark]()
        self.stack = List[_Frame]()
        self.known_open = List[Int]()
        for _ in range(KNOWN_TAG_COUNT):
            self.known_open.append(0)
        self.custom_open = Dict[String, Int]()
        self.list_stack = List[BlockKind]()
        self.in_pre = 0
        self.in_quote = 0
        self.in_li = 0
        self.line_has_block = False
        self.line_open = False
        self.line_has_content = False
        self.deferred_on = False
        self.deferred_text = 0
        self.deferred_blocks = 0

    # ---- InlineMarks (marks.rs) ----

    def mark_flush(mut self, pos: Int, in_pre: Int):
        if in_pre == 0:
            for slot in range(MARK_KIND_COUNT):
                if self.active_on[slot]:
                    if self.active_start[slot] < pos:
                        self.ranges.append(MarkRange(self.active_start[slot], pos, self.active_mark[slot].copy()))
                    self.active_start[slot] = pos
        else:
            self.mark_restart(pos)

    def mark_restart(mut self, pos: Int):
        for slot in range(MARK_KIND_COUNT):
            if self.active_on[slot]:
                self.active_start[slot] = pos

    def mark_push_pill(mut self, start: Int, end: Int, id: String):
        if start < end:
            self.ranges.append(MarkRange(start, end, Mark(MARK_PILL, id)))

    def mark_open(mut self, tag: Int, attrs: String, pos: Int) -> _TagMarks:
        """Rust InlineMarks::open for an element outside <pre>."""
        self.to_suppress = 0
        var has_attrs = _trim(attrs).byte_length() > 0
        var had_add = False
        var kind = -1
        var value = String()
        if tag == K_B or tag == K_STRONG:
            kind = MARK_BOLD
        elif tag == K_I or tag == K_EM:
            kind = MARK_ITALIC
        elif tag == K_U or tag == K_INS:
            kind = MARK_UNDERLINE
        elif tag == K_S or tag == K_DEL or tag == K_STRIKE:
            kind = MARK_STRIKE
        elif tag == K_CODE:
            kind = MARK_CODE
        elif tag == K_A and has_attrs:
            var href = _extract_attr(attrs, "href")
            if href is not None and _is_safe_href(href.value()):
                kind = MARK_LINK
                value = _trim(href.value())
        elif tag == K_SPAN and has_attrs and self.keep_data_pills:
            var pill = _extract_attr(attrs, "data-pill")
            if pill is not None:
                kind = MARK_PILL
                value = pill.value()
        elif tag == K_FONT and has_attrs:
            var color = _extract_attr(attrs, "color")
            if color is not None:
                var hex = parse_font_color(color.value())
                if hex.byte_length() > 0:
                    kind = MARK_COLOR
                    value = hex^
        if kind >= 0:
            self.add_on[kind] = True
            self.add_mark[kind] = Mark(kind, value.copy())
            had_add = True
        var had_style = False
        if has_attrs:
            var style = _extract_attr(attrs, "style")
            if style is not None:
                had_style = True
                self.to_suppress = _parse_style_marks(style.value(), self.add_on, self.add_mark, self.to_suppress)
                for slot in range(MARK_KIND_COUNT):
                    if (self.to_suppress >> slot) & 1 != 0:
                        self.add_on[slot] = False
        if not had_add and not had_style:
            return _TagMarks(0, 0, 0, 0)

        var added_start = len(self.added_arena)
        var sup_start = len(self.sup_slot)
        for slot in range(MARK_KIND_COUNT):
            if (self.to_suppress >> slot) & 1 == 0:
                continue
            if self.active_on[slot]:
                self.active_on[slot] = False
                if self.active_start[slot] < pos:
                    self.ranges.append(MarkRange(self.active_start[slot], pos, self.active_mark[slot].copy()))
                self.sup_slot.append(slot)
                self.sup_mark.append(self.active_mark[slot].copy())
        for slot in range(MARK_KIND_COUNT):
            if not self.add_on[slot]:
                continue
            self.add_on[slot] = False
            var mark = self.add_mark[slot].copy()
            if self.active_on[slot] and self.active_mark[slot].same(mark):
                continue
            if self.active_on[slot]:
                var old_start = self.active_start[slot]
                var old_mark = self.active_mark[slot].copy()
                self.active_mark[slot] = mark.copy()
                self.active_start[slot] = pos
                if old_start < pos:
                    self.ranges.append(MarkRange(old_start, pos, old_mark.copy()))
                self.sup_slot.append(slot)
                self.sup_mark.append(old_mark^)
            else:
                self.active_on[slot] = True
                self.active_mark[slot] = mark.copy()
                self.active_start[slot] = pos
            self.added_arena.append(mark^)
        return _TagMarks(added_start, len(self.added_arena), sup_start, len(self.sup_slot))

    def mark_close(mut self, tm: _TagMarks, pos: Int, in_pre: Int):
        """Rust InlineMarks::close: undo one open in strict LIFO order."""
        var added_n = tm.add_end - tm.add_start
        for _ in range(added_n):
            var mark = self.added_arena.pop()
            var slot = mark.kind
            if self.active_on[slot] and self.active_mark[slot].same(mark):
                self.active_on[slot] = False
                if in_pre == 0 and self.active_start[slot] < pos:
                    self.ranges.append(MarkRange(self.active_start[slot], pos, self.active_mark[slot].copy()))
        for k in range(tm.sup_start, tm.sup_end):
            var slot = self.sup_slot[k]
            if not self.active_on[slot]:
                self.active_on[slot] = True
                self.active_start[slot] = pos
                self.active_mark[slot] = self.sup_mark[k].copy()
        for _ in range(tm.sup_end - tm.sup_start):
            _ = self.sup_slot.pop()
            _ = self.sup_mark.pop()

    # ---- block and line helpers (parse.rs closures) ----

    def current_default_block(self) -> Block:
        if self.in_pre > 0:
            return Block(BlockKind.Code)
        if self.in_li > 0 and len(self.list_stack) > 0:
            var kind = self.list_stack[len(self.list_stack) - 1]
            return Block(kind, len(self.list_stack) - 1)
        if self.in_quote > 0:
            return Block(BlockKind.Quote)
        return Block(BlockKind.Paragraph)

    def start_new_paragraph(mut self, block: Block):
        if (not self.line_has_block or self.line_open) and not self.line_has_content:
            self.blocks[len(self.blocks) - 1] = block
            self.line_has_block = True
            self.line_open = True
            return
        var pos = self.text.byte_length()
        self.mark_flush(pos, self.in_pre)
        self.text += "\n"
        self.blocks.append(block)
        self.mark_restart(self.text.byte_length())
        self.line_has_block = True
        self.line_open = True
        self.line_has_content = False

    def push_br(mut self):
        self.mark_flush(self.text.byte_length(), self.in_pre)
        var blk = self.blocks[len(self.blocks) - 1]
        self.text += "\n"
        self.blocks.append(blk)
        if self.in_pre == 0:
            self.soft_breaks.append(len(self.blocks) - 1)
        self.mark_restart(self.text.byte_length())

    def deferred_matches(self) -> Bool:
        return self.deferred_on and self.deferred_text == self.text.byte_length() and self.deferred_blocks == len(self.blocks)

    def append_pre_text(mut self, decoded: String):
        """Rust append_pre_text: printable ASCII and tabs, with CR, LF and non-ASCII splitting lines."""
        var sb = decoded.as_bytes()
        var n = len(sb)
        var pos = 0
        while pos < n:
            var run = 0
            while pos + run < n and ((32 <= Int(sb[pos + run]) <= 126) or sb[pos + run] == 9):
                run += 1
            if run > 0:
                self.text += String(decoded[byte=pos : pos + run])
                self.line_has_block = True
                self.line_open = False
                self.line_has_content = True
                pos += run
                if pos >= n:
                    break
            var b = Int(sb[pos])
            if b == 13:
                if not (pos + 1 < n and sb[pos + 1] == 10):
                    self.text += "\n"
                    self.blocks.append(Block(BlockKind.Code))
                    self.line_has_block = True
                    self.line_open = False
                    self.line_has_content = False
                pos += 1
            elif b == 10:
                if self.line_open and not self.line_has_content:
                    self.line_open = False
                else:
                    self.text += "\n"
                    self.blocks.append(Block(BlockKind.Code))
                    self.line_has_block = True
                    self.line_open = False
                    self.line_has_content = False
                pos += 1
            elif b < 128:
                pos += 1
            else:
                var cp = cp_at(sb, pos)
                var width = cp_len(cp)
                if not _control(cp):
                    push_cp(self.text, cp)
                    self.line_has_block = True
                    self.line_open = False
                    self.line_has_content = True
                pos += width

    def append_flow_text(mut self, decoded: String, ws_end: Int) -> Bool:
        """Rust append_flow_text: collapses whitespace to one space, keeps NBSP and printable text."""
        var sb = decoded.as_bytes()
        var n = len(sb)
        var last = self.text.as_bytes()
        var prev_space = self.text.byte_length() == 0 or (
            len(last) > 0 and (last[len(last) - 1] == 10 or last[len(last) - 1] == 32)
        )
        var wrote = False
        if ws_end > 0 and not prev_space:
            self.text += " "
            prev_space = True
            wrote = True
        var pos = ws_end
        while pos < n:
            var run = 0
            while pos + run < n and 33 <= Int(sb[pos + run]) <= 126:
                run += 1
            if run > 0:
                self.text += String(decoded[byte=pos : pos + run])
                prev_space = False
                wrote = True
                pos += run
                if pos >= n:
                    break
            var b = Int(sb[pos])
            if _flow_ws(b):
                if not prev_space:
                    self.text += " "
                    prev_space = True
                    wrote = True
                while pos < n and _flow_ws(Int(sb[pos])):
                    pos += 1
            elif b < 128:
                pos += 1
            else:
                var cp = cp_at(sb, pos)
                var width = cp_len(cp)
                if cp == 0xA0 or (not _space(cp) and not _control(cp)):
                    push_cp(self.text, cp)
                    prev_space = False
                    wrote = True
                elif _space(cp) and not prev_space:
                    self.text += " "
                    prev_space = True
                    wrote = True
                pos += width
        return wrote

    # ---- the byte loop (parse_into) ----

    def parse(mut self):
        var n = len(self.src)
        var i = 0
        while i < n:
            if self.src[i] == 60:
                if _starts_at(self.src, i, "<!--"):
                    var end = _find_str(self.src, i + 4, "-->")
                    if end < 0:
                        break
                    i = end + 3
                    continue
                if _starts_at(self.src, i, "<!") or _starts_at(self.src, i, "<?"):
                    var gt = _find_byte(self.src, i + 2, 62)
                    if gt >= n:
                        break
                    i = gt + 1
                    continue
                var close = _find_tag_end(self.src, i + 1)
                if close < 0:
                    self.text += _decode(String(self.html[byte=i:n]))
                    break
                var raw_tag = _trim(String(self.html[byte=i + 1 : close]))
                i = close + 1
                if raw_tag.byte_length() == 0:
                    continue
                var rb = _bytes(raw_tag)
                var is_closing = rb[0] == 47
                var body: String
                if is_closing:
                    var lo = 0
                    var hi = len(rb)
                    while lo < hi and rb[lo] == 47:
                        lo += 1
                    while hi > lo and rb[hi - 1] == 47:
                        hi -= 1
                    body = _trim(String(raw_tag[byte=lo:hi]))
                else:
                    body = raw_tag.copy()
                var bb = _bytes(body)
                var body_bytes = body.as_bytes()
                var tag_end = 0
                while tag_end < len(bb):
                    var ws_width = _tag_ws_at(body_bytes, tag_end)
                    if ws_width > 0 or bb[tag_end] == 47:
                        break
                    tag_end += cp_len(cp_at(body_bytes, tag_end)) if bb[tag_end] >= 128 else 1
                var raw_name = String(body[byte=0:tag_end])
                var known = _known_tag(raw_name)
                var is_void = _is_void(known)
                var raw_attrs = String(body[byte=tag_end : len(bb)])
                var attrs = raw_attrs.copy()
                var has_trailing = False
                if not is_closing:
                    var split = _split_trailing_slash(raw_attrs)
                    attrs = split[0].copy()
                    has_trailing = split[1]
                var self_closing = is_void or has_trailing

                var pat = _rawtext_end(known)
                if not is_closing and pat.byte_length() > 0:
                    if not self_closing:
                        var pb = _bytes(pat)
                        var limit = max(n - len(pb), 0)
                        var search = i
                        var found = -1
                        while search < limit:
                            search = _find_byte(self.src, search, 60)
                            if search >= limit:
                                break
                            var after = search + len(pb)
                            if _ieq_at(self.src, search, pb) and (
                                self.src[after] == 62 or self.src[after] == 47 or _ascii_ws(self.src[after])
                            ):
                                var gt = _find_byte(self.src, after, 62)
                                if gt < n:
                                    found = gt + 1
                                break
                            search += 1
                        i = found if found >= 0 else n
                    continue

                if not is_closing and known == K_BR:
                    if self.deferred_matches():
                        self.push_br()
                        self.line_has_block = True
                        self.line_open = True
                    self.deferred_on = False
                    if self.in_pre > 0:
                        self.push_br()
                        self.line_has_content = False
                    else:
                        self.deferred_on = True
                        self.deferred_text = self.text.byte_length()
                        self.deferred_blocks = len(self.blocks)
                        self.line_has_block = True
                        self.line_open = True
                        self.line_has_content = True
                    continue

                if not is_closing and known == K_IMG:
                    if self.in_pre == 0 and len(self.image_imports) > 0:
                        var has_active_pill = False
                        if self.active_on[MARK_PILL]:
                            has_active_pill = True
                        if not has_active_pill:
                            var raw_src = _extract_attr(attrs, "src")
                            if raw_src is not None:
                                var src = _trim_ascii(raw_src.value())
                                var found = False
                                var id = String()
                                if src.byte_length() > 0:
                                    for image_index in range(len(self.image_imports)):
                                        if self.image_imports[image_index].src == src:
                                            id = self.image_imports[image_index].id.copy()
                                            found = True
                                            break
                                if found:
                                    var alt = _extract_attr(attrs, "alt")
                                    var label = _normal_image_label(alt)
                                    if not self.line_open:
                                        var blk = self.current_default_block()
                                        if not self.line_has_block:
                                            self.blocks[len(self.blocks) - 1] = blk
                                        else:
                                            self.start_new_paragraph(blk)
                                    if self.deferred_matches():
                                        self.push_br()
                                    self.deferred_on = False
                                    var start = self.text.byte_length()
                                    self.text += label
                                    self.mark_push_pill(start, self.text.byte_length(), id)
                                    self.line_has_block = True
                                    self.line_open = True
                                    self.line_has_content = True
                    continue

                if not is_closing and self_closing:
                    if known == K_HR and self.in_pre == 0:
                        self.deferred_on = False
                        self.start_new_paragraph(Block(BlockKind.Rule))
                        self.line_has_block = True
                        self.line_open = False
                        self.line_has_content = True
                    continue

                if not is_closing and len(self.stack) >= MAX_DEPTH:
                    continue

                if not is_closing:
                    var has_block = False
                    var block = Block(BlockKind.Paragraph)
                    if known == K_UL or known == K_OL:
                        self.list_stack.append(BlockKind.Bullet if known == K_UL else BlockKind.Numbered)
                        if self.line_has_content:
                            self.line_open = False
                    elif known == K_LI:
                        self.in_li += 1
                        has_block = True
                        block = self.current_default_block()
                    elif known == K_BLOCKQUOTE:
                        self.in_quote += 1
                        has_block = True
                        block = self.current_default_block()
                    elif known == K_PRE:
                        self.in_pre += 1
                        has_block = True
                        block = Block(BlockKind.Code)
                    elif known == K_P or known == K_DIV:
                        has_block = True
                        block = self.current_default_block()
                    elif K_H1 <= known <= K_H6:
                        has_block = True
                        if self.in_pre > 0:
                            block = Block(BlockKind.Code)
                        else:
                            block = Block(BlockKind.Heading, known - K_H1 + 1)
                    if has_block:
                        self.start_new_paragraph(block)
                    var tag_marks = _TagMarks(0, 0, 0, 0)
                    if self.in_pre == 0:
                        tag_marks = self.mark_open(known, attrs, self.text.byte_length())
                    var name = String()
                    if known != K_NONE:
                        self.known_open[known] += 1
                    else:
                        name = _lower_str(raw_name)
                        self.custom_open[name] = self.custom_open.get(name, 0) + 1
                    self.stack.append(_Frame(known, name^, tag_marks))
                else:
                    var pos = self.text.byte_length()
                    var frame_idx = -1
                    if known != K_NONE:
                        if self.known_open[known] > 0:
                            for f in range(len(self.stack) - 1, -1, -1):
                                if self.stack[f].known == known:
                                    frame_idx = f
                                    break
                    else:
                        var cname = _lower_str(raw_name)
                        if self.custom_open.get(cname, 0) > 0:
                            for f in range(len(self.stack) - 1, -1, -1):
                                if self.stack[f].known == K_NONE and self.stack[f].name == cname:
                                    frame_idx = f
                                    break
                    if frame_idx >= 0:
                        while len(self.stack) > frame_idx:
                            var frame = self.stack.pop()
                            if frame.known != K_NONE:
                                self.known_open[frame.known] = max(self.known_open[frame.known] - 1, 0)
                            else:
                                var cnt = self.custom_open.get(frame.name, 0)
                                self.custom_open[frame.name] = max(cnt - 1, 0)
                            if not frame.marks.is_empty():
                                self.mark_close(frame.marks, pos, self.in_pre)
                            var k = frame.known
                            if k == K_UL or k == K_OL:
                                _ = self.list_stack.pop()
                                self.line_open = False
                            elif k == K_LI:
                                self.in_li = max(self.in_li - 1, 0)
                                self.line_open = False
                            elif k == K_BLOCKQUOTE:
                                self.in_quote = max(self.in_quote - 1, 0)
                                self.line_open = False
                            elif k == K_PRE:
                                self.in_pre = max(self.in_pre - 1, 0)
                                if self.in_pre == 0:
                                    self.mark_restart(pos)
                                self.line_open = False
                            elif k == K_P or k == K_DIV or (K_H1 <= k <= K_H6):
                                self.line_open = False
            else:
                var next_lt = _find_byte(self.src, i, 60)
                var raw_slice = String(self.html[byte=i:next_lt])
                i = next_lt
                var decoded = _decode(raw_slice)
                if self.in_pre > 0:
                    self.append_pre_text(decoded)
                else:
                    var db = decoded.as_bytes()
                    var ws_end = 0
                    while ws_end < len(db) and _flow_ws(Int(db[ws_end])):
                        ws_end += 1
                    var all_ws = True
                    if ws_end < len(db):
                        var first = Int(db[ws_end])
                        if first < 128:
                            all_ws = False
                        else:
                            var rest_ws = True
                            var p = ws_end
                            while p < len(db):
                                var cp = cp_at(db, p)
                                if not _space(cp):
                                    rest_ws = False
                                    break
                                p += cp_len(cp)
                            all_ws = rest_ws
                    if not self.line_open and all_ws and (not self.line_has_block or self.line_has_content):
                        continue
                    if self.line_open and not self.line_has_content and all_ws and i < n and self.src[i] == 60:
                        # Skip whitespace before a block-level child tag (`<p> <div>`).
                        var html_bytes = self.html.as_bytes()
                        var rest_start = i + 1
                        while rest_start < n:
                            var ws_width = _tag_ws_at(html_bytes, rest_start)
                            if ws_width == 0:
                                break
                            rest_start += ws_width
                        var avail = min(n - rest_start, MAX_KNOWN_TAG_LEN)
                        var name_end = rest_start
                        while name_end < rest_start + avail:
                            var c = self.src[name_end]
                            if _tag_ws_at(html_bytes, name_end) > 0 or c == 62 or c == 47:
                                break
                            name_end += cp_len(cp_at(html_bytes, name_end)) if c >= 128 else 1
                        if name_end < n and (_tag_ws_at(html_bytes, name_end) > 0 or self.src[name_end] == 62 or self.src[name_end] == 47):
                            if _is_block_child(_known_tag(String(self.html[byte=rest_start:name_end]))):
                                continue
                    if not self.line_open and decoded.byte_length() > 0 and (not self.line_has_block or self.line_has_content):
                        var blk = self.current_default_block()
                        if not self.line_has_block:
                            self.blocks[len(self.blocks) - 1] = blk
                            self.line_has_block = True
                            self.line_open = True
                        elif not all_ws:
                            self.start_new_paragraph(blk)
                    if all_ws:
                        if self.deferred_matches():
                            continue
                    else:
                        if self.deferred_matches():
                            self.push_br()
                        self.deferred_on = False
                    if self.append_flow_text(decoded, ws_end):
                        self.line_has_block = True
                        self.line_open = True
                        self.line_has_content = True

    def finish(var self) -> HtmlFragment:
        """Rust InlineMarks::finish plus the trailing-<pre> newline strip, then the parts."""
        self.mark_flush(self.text.byte_length(), self.in_pre)
        var last = len(self.blocks) - 1
        if len(self.blocks) > 1 and self.blocks[last].kind == BlockKind.Code and self.text.byte_length() > 0:
            var tlen = self.text.byte_length()
            var ends_nl = self.text.as_bytes()[tlen - 1] == 10
            var is_soft = False
            for s in self.soft_breaks:
                if s == last:
                    is_soft = True
            if ends_nl and not is_soft:
                var trimmed = String(self.text[byte=0 : tlen - 1])
                self.text = trimmed^
                _ = self.blocks.pop()
        return HtmlFragment(self.text.copy(), _take_all(self.ranges), self.blocks.copy(), self.soft_breaks.copy())


def parse_html_fragment_with_images(
    html: String, image_imports: List[HtmlImageImport], keep_data_pills: Bool = True
) -> HtmlFragment:
    """Parses HTML, importing only `<img>` sources present in `image_imports`."""
    var parser = _HtmlParser(html, keep_data_pills, image_imports)
    parser.parse()
    return parser^.finish()


def parse_html_fragment(html: String, keep_data_pills: Bool = True) -> HtmlFragment:
    """Rust parse_html_with without an image-import mapping: parsed parts before TextEdit."""
    var no_images = List[HtmlImageImport]()
    return parse_html_fragment_with_images(html, no_images, keep_data_pills)


def _from_html_inner(
    html: String, allow_color: Bool, image_imports: List[HtmlImageImport]
) -> RichEdit:
    """Rust from_html_inner with data pills retained and optional image source mappings."""
    var parts = parse_html_fragment_with_images(html, image_imports, True)
    var edit = RichEdit(parts.text.copy())
    edit.rich = True
    edit.blocks.set_dense(parts.blocks)
    edit.soft_breaks = parts.soft_breaks.copy()
    edit.marks = _take_all(parts.marks)
    if allow_color:
        edit.allow_color(True)
    else:
        edit.allowed_marks = None
    edit.sync_invariants()
    return edit^


def from_html(html: String) -> RichEdit:
    """Rust TextEdit::from_html: parse, rich on, colour bit off, blocks and soft breaks synced."""
    var no_images = List[HtmlImageImport]()
    return _from_html_inner(html, False, no_images)


def from_html_with_color(html: String) -> RichEdit:
    """Rust TextEdit::from_html_with_color: as from_html, but the Color bit is allowed, so
    `style="color:..."` and `<font color>` text colours are kept."""
    var no_images = List[HtmlImageImport]()
    return _from_html_inner(html, True, no_images)


def from_html_with_images(html: String, image_imports: List[HtmlImageImport]) -> RichEdit:
    """Rust from_html_with_images using exact trimmed `src` to pill-id mappings.

    Matching images import their `alt` text as a pill label; unmatched images are skipped.
    """
    return _from_html_inner(html, False, image_imports)


def _paste_plain_fallback(mut edit: RichEdit, html: String, plain: String):
    edit.sync_invariants()
    var text = plain.copy()
    if plain.byte_length() == 0:
        var fallback = parse_html_fragment(html, False)
        text = fallback.text.copy()
    var clean = edit.sanitize(text)
    var bounds = edit.range()
    var before_text = edit.text.copy()
    var before = edit._history_meta()
    var first_line = 0
    for i in range(min(bounds[0], edit.text.byte_length())):
        if edit.text.as_bytes()[i] == 10:
            first_line += 1
    var preserve_code = not edit.single_line and edit.blocks.get(first_line).kind == BlockKind.Code
    edit._replace_range_impl(bounds[0], bounds[1], clean^, -1, True, False)
    if preserve_code:
        var blocks = edit.blocks_dense()
        var inserted_lines = count_lines(text)
        for line in range(first_line, min(len(blocks), first_line + inserted_lines)):
            blocks[line] = Block(BlockKind.Code, 0)
        edit.set_blocks(blocks)
    edit.record_change(before_text, before, KIND_OTHER)


def paste_html(mut edit: RichEdit, html: String, plain: String):
    """Rust paste_html routing: plain/code fields use whitespace-preserving plain fallback."""
    if not edit.rich or edit.secure_mode or html.strip().byte_length() == 0:
        _paste_plain_fallback(edit, html, plain)
        return
    edit.sync_invariants()
    var selection = edit.range()
    var line = 0
    for i in range(min(selection[0], edit.text.byte_length())):
        if edit.text.as_bytes()[i] == 10:
            line += 1
    if not edit.single_line and edit.blocks.get(line).kind == BlockKind.Code:
        _paste_plain_fallback(edit, html, plain)
        return

    var fragment = parse_html_fragment(html, False)
    var has_mark = False
    for i in range(len(fragment.marks)):
        if edit.allows_mark(fragment.marks[i].mark):
            has_mark = True
            break
    var has_block = False
    for block in fragment.blocks:
        if block.kind != BlockKind.Paragraph and edit.allows_block(block):
            has_block = True
            break
    var has_rule = False
    for block in fragment.blocks:
        if block.kind == BlockKind.Rule and edit.allows_block(block):
            has_rule = True
            break
    var unformatted = not has_mark and not has_block
    if plain.byte_length() > 0 and ((fragment.text.byte_length() == 0 and not has_rule) or unformatted):
        edit.paste(plain)
        return
    var fragment_text = fragment.text.copy()
    var fragment_marks = List[MarkRange]()
    for i in range(len(fragment.marks)):
        fragment_marks.append(fragment.marks[i].copy())
    var fragment_blocks = fragment.blocks.copy()
    var fragment_soft_breaks = fragment.soft_breaks.copy()
    edit.paste_fragment(fragment_text^, fragment_marks^, fragment_blocks, fragment_soft_breaks)


def paste_html_with_pills(mut edit: RichEdit, html: String, plain: String):
    """Trusted app paste variant: retains `<span data-pill>` ids from this app's own copy."""
    if not edit.rich or edit.secure_mode or html.strip().byte_length() == 0:
        _paste_plain_fallback(edit, html, plain)
        return
    edit.sync_invariants()
    var selection = edit.range()
    var line = 0
    for i in range(min(selection[0], edit.text.byte_length())):
        if edit.text.as_bytes()[i] == 10:
            line += 1
    if not edit.single_line and edit.blocks.get(line).kind == BlockKind.Code:
        _paste_plain_fallback(edit, html, plain)
        return
    var fragment = parse_html_fragment(html, True)
    var has_mark = len(fragment.marks) > 0
    var has_block = False
    for block in fragment.blocks:
        if block.kind != BlockKind.Paragraph and edit.allows_block(block):
            has_block = True
            break
    if plain.byte_length() > 0 and (fragment.text.byte_length() == 0 or (not has_mark and not has_block)):
        edit.paste(plain)
        return
    var fragment_text = fragment.text.copy()
    var fragment_marks = List[MarkRange]()
    for i in range(len(fragment.marks)):
        fragment_marks.append(fragment.marks[i].copy())
    var fragment_blocks = fragment.blocks.copy()
    var fragment_soft_breaks = fragment.soft_breaks.copy()
    edit.paste_fragment(fragment_text^, fragment_marks^, fragment_blocks, fragment_soft_breaks)
