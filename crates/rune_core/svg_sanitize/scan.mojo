# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-pass XML prolog, comment, tag, entity validator and attribute escaper for the SVG sanitizer.

Replacement notes:
- Upstream `Scanner` methods become free functions that take the `Scanner` by `mut` reference.
- `SanitizeResult<T>` becomes `SvgFail` (or `Tuple[..., SvgFail]`); `Option<Token>` becomes `eof: Bool`.
- `XML_BYTE_LUT` is a function (`xml_byte_flags`) instead of a 256-entry `static`; the flags are the same.
- Attribute values are owned `String`s (see `scratch.mojo`), so no source ranges are kept.
- Mojo 1.3 has no closures: the quote-dependent scans use one comptime predicate pair per quote byte.
- Document-level errors carry an empty element and attribute name. `SvgFail.to_diagnostic` maps them to
  `Some("")`, which differs from upstream `None`; the caller (mod.mojo) must account for this.
"""

from std.collections import List
from rune_core.svg_sanitize_types import SvgDiagnosticKind
from rune_core.svg_sanitize.values import SvgFail
from rune_core.svg_sanitize.scratch import RawAttrBuf, AttrBuf
from rune_core.svg_sanitize.shared_types_57_13 import (
    Scanner,
    Token,
    TokenKind,
    eq_byte,
    find_swar,
    validate_entities,
)


comptime BIT_WS: UInt8 = 1
comptime BIT_TAG_STOP: UInt8 = 2
comptime BIT_DECL_STOP: UInt8 = 4
comptime BIT_NAME_START: UInt8 = 8
comptime BIT_NAME_CONT: UInt8 = 16


enum AttrFault(Copyable, ImplicitlyCopyable, Equatable):
    case NoEquals
    case Unquoted
    case RawLt
    case Unterminated
    case Duplicate


def xml_byte_flags(b: UInt8) -> UInt8:
    """Rust `XML_BYTE_LUT[b]`: token classification flags for one byte (bytes >= 0x80 have no flags)."""
    var flags: UInt8 = 0
    if b == 0x20 or b == 0x09 or b == 0x0A or b == 0x0C or b == 0x0D:
        flags |= BIT_WS
    if b == 0x2F or b == 0x3C or b == 0x3D or b == 0x3E or b == 0x22 or b == 0x27:
        flags |= BIT_TAG_STOP
    if b == 0x3D or b == 0x22 or b == 0x27 or b == 0x3C or b == 0x3E or b == 0x3F:
        flags |= BIT_DECL_STOP
    var alpha = (b >= 0x41 and b <= 0x5A) or (b >= 0x61 and b <= 0x7A)
    var digit = b >= 0x30 and b <= 0x39
    if alpha or b == 0x5F:
        flags |= BIT_NAME_START
    if alpha or digit or b == 0x2D or b == 0x5F or b == 0x3A or b == 0x2E:
        flags |= BIT_NAME_CONT
    return flags


def _malformed(message: String) -> SvgFail:
    return SvgFail(True, SvgDiagnosticKind.MalformedXml, "", "", message)


def _prolog(message: String) -> SvgFail:
    return SvgFail(True, SvgDiagnosticKind.DisallowedProlog, "", "", message)


def _element_fault(kind: SvgDiagnosticKind, element: String, message: String) -> SvgFail:
    return SvgFail(True, kind, element, "", message)


def _attr_fault(name: String, attr: String, fault: AttrFault) -> SvgFail:
    """Rust `attr_fault`: the MalformedXml diagnostic for attribute `attr` on `<name>`."""
    var message: String
    if fault == AttrFault.NoEquals:
        message = "expected '=' after attribute \"" + attr + "\" on <" + name + ">"
    elif fault == AttrFault.Unquoted:
        message = "attribute \"" + attr + "\" on <" + name + "> must be quoted"
    elif fault == AttrFault.RawLt:
        message = "unescaped '<' in attribute \"" + attr + "\" on <" + name + ">"
    elif fault == AttrFault.Unterminated:
        message = "unterminated attribute \"" + attr + "\" on <" + name + ">"
    else:
        message = "duplicate attribute \"" + attr + "\" on <" + name + ">"
    return SvgFail(True, SvgDiagnosticKind.MalformedXml, name, attr, message)


def _index_of_byte(bytes: Span[UInt8, _], start: Int, target: UInt8) -> Int:
    """First index >= start holding `target`, or -1."""
    for i in range(start, len(bytes)):
        if bytes[i] == target:
            return i
    return -1


def _index_of_seq(bytes: Span[UInt8, _], start: Int, pat: String) -> Int:
    """First index >= start where the bytes of `pat` begin, or -1."""
    var p = pat.as_bytes()
    var m = len(p)
    var j = start
    while j + m <= len(bytes):
        var ok = True
        for k in range(m):
            if bytes[j + k] != p[k]:
                ok = False
                break
        if ok:
            return j
        j += 1
    return -1


def _starts_with(bytes: Span[UInt8, _], pos: Int, lit: String) -> Bool:
    var p = lit.as_bytes()
    if pos + len(p) > len(bytes):
        return False
    for k in range(len(p)):
        if bytes[pos + k] != p[k]:
            return False
    return True


def _is_trim_ws(c: UInt8) -> Bool:
    """ASCII subset of Rust `char::is_whitespace` (U+0009 to U+000D and U+0020)."""
    return c == 0x20 or (c >= 0x09 and c <= 0x0D)


def _has_non_ws(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    """True when `trim()` of the range is not empty. Non-ASCII bytes count as non-space (approximation)."""
    for k in range(start, end):
        if not _is_trim_ws(bytes[k]):
            return True
    return False


def _has_double_dash(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    for k in range(start, end - 1):
        if bytes[k] == 0x2D and bytes[k + 1] == 0x2D:
            return True
    return False


def _ascii_lower(s: String) -> String:
    var out = String()
    for c in s.as_bytes():
        if c >= 0x41 and c <= 0x5A:
            out += String(unsafe_from_utf8=[c + 0x20])
        else:
            out += String(unsafe_from_utf8=[c])
    return out


def skip_ws(bytes: Span[UInt8, _], i: Int) -> Int:
    """Index of the first non-whitespace byte at or after `i`."""
    var pos = min(i, len(bytes))
    while pos < len(bytes) and (xml_byte_flags(bytes[pos]) & BIT_WS) != 0:
        pos += 1
    return pos


def skip_until_mask(bytes: Span[UInt8, _], i: Int, mask: UInt8) -> Int:
    """Index of the first byte at or after `i` whose flags intersect `mask`."""
    var pos = min(i, len(bytes))
    while pos < len(bytes) and (xml_byte_flags(bytes[pos]) & mask) == 0:
        pos += 1
    return pos


def scan_tag_name(bytes: Span[UInt8, _], start: Int) -> Tuple[Int, Bool]:
    """Scans from `start` to the first ASCII whitespace or tag-stop byte; returns `(end, is_valid_xml_name)`."""
    var stop_mask = BIT_WS | BIT_TAG_STOP
    var n = len(bytes)
    var i = min(start, n)
    if i >= n:
        return (i, False)
    var first = xml_byte_flags(bytes[i])
    if (first & stop_mask) != 0:
        return (i, False)
    var valid = (first & BIT_NAME_START) != 0
    i += 1
    while i < n:
        var flags = xml_byte_flags(bytes[i])
        if (flags & stop_mask) != 0:
            break
        valid = valid and ((flags & BIT_NAME_CONT) != 0)
        i += 1
    return (i, valid)


def is_xml_name(s: String) -> Bool:
    var b = s.as_bytes()
    if len(b) == 0:
        return False
    if (xml_byte_flags(b[0]) & BIT_NAME_START) == 0:
        return False
    for k in range(1, len(b)):
        if (xml_byte_flags(b[k]) & BIT_NAME_CONT) == 0:
            return False
    return True


def validate_xml_decl(pi: String) -> SvgFail:
    """Validates a leading `<?xml ...?>` declaration body. Rejects targets such as `xml-stylesheet`."""
    var pb = pi.as_bytes()
    if len(pb) < 3 or not _starts_with(pb, 0, "xml"):
        return _prolog("XML processing instruction is not allowed")
    var ab = pb[3:]
    var n = len(ab)
    if n == 0 or not (ab[0] == 0x20 or (ab[0] >= 0x09 and ab[0] <= 0x0D)):
        return _prolog("XML processing instruction is not allowed")
    var i = 0
    var seen_version = False
    var seen_encoding = False
    var seen_standalone = False
    while True:
        var ws_start = i
        i = skip_ws(ab, i)
        if i >= n:
            break
        if i == ws_start:
            return _prolog("malformed XML declaration")
        var start = i
        i = skip_until_mask(ab, i, BIT_WS | BIT_DECL_STOP)
        var key = String(unsafe_from_utf8=ab[start:i])
        i = skip_ws(ab, i)
        if i >= n or ab[i] != 0x3D:
            return _prolog("malformed XML declaration")
        i = skip_ws(ab, i + 1)
        if i >= n or (ab[i] != 0x22 and ab[i] != 0x27):
            return _prolog("malformed XML declaration attribute")
        var quote = ab[i]
        i += 1
        var val_start = i
        while i < n and ab[i] != quote:
            i += 1
        if i >= n:
            return _malformed("unterminated XML declaration attribute")
        var val = String(unsafe_from_utf8=ab[val_start:i])
        i += 1
        if key == "version" and not seen_version and (val == "1.0" or val == "1.1"):
            seen_version = True
        elif key == "encoding" and not seen_encoding and (
            _ascii_lower(val) == "utf-8" or _ascii_lower(val) == "us-ascii" or _ascii_lower(val) == "ascii"
        ):
            seen_encoding = True
        elif key == "standalone" and not seen_standalone and (val == "yes" or val == "no"):
            seen_standalone = True
        else:
            return _prolog("disallowed XML declaration parameter \"" + key + "\"")
    if not seen_version:
        return _prolog("XML declaration missing version")
    return SvgFail.none()


# Quote-dependent predicates. Mojo 1.3 has no closures, so each quote byte gets its own pair.

def _val_word_dq(w: UInt64) -> UInt64:
    return eq_byte(w, 0x22) | eq_byte(w, 0x3C) | eq_byte(w, 0x26)


def _val_byte_dq(b: UInt8) -> Bool:
    return b == 0x22 or b == 0x3C or b == 0x26


def _val_word_sq(w: UInt64) -> UInt64:
    return eq_byte(w, 0x27) | eq_byte(w, 0x3C) | eq_byte(w, 0x26)


def _val_byte_sq(b: UInt8) -> Bool:
    return b == 0x27 or b == 0x3C or b == 0x26


def _amp_word_dq(w: UInt64) -> UInt64:
    return eq_byte(w, 0x22) | eq_byte(w, 0x3C)


def _amp_byte_dq(b: UInt8) -> Bool:
    return b == 0x22 or b == 0x3C


def _amp_word_sq(w: UInt64) -> UInt64:
    return eq_byte(w, 0x27) | eq_byte(w, 0x3C)


def _amp_byte_sq(b: UInt8) -> Bool:
    return b == 0x27 or b == 0x3C


def _value_stop(bytes: Span[UInt8, _], quote: UInt8) -> Int:
    if quote == 0x22:
        return find_swar[_val_word_dq, _val_byte_dq](bytes)
    return find_swar[_val_word_sq, _val_byte_sq](bytes)


def _amp_stop(bytes: Span[UInt8, _], quote: UInt8) -> Int:
    if quote == 0x22:
        return find_swar[_amp_word_dq, _amp_byte_dq](bytes)
    return find_swar[_amp_word_sq, _amp_byte_sq](bytes)


def walk_entities(raw: String, mut out: String) -> SvgFail:
    """Rust `walk_entities` with `decode_entities_into`'s output: appends the decoded text of `raw` to `out`.

    Only the five predefined XML entities are accepted, each terminated by `;`.
    """
    var b = raw.as_bytes()
    var n = len(b)
    var pos = 0
    while True:
        var amp = _index_of_byte(b, pos, 0x26)  # '&'
        if amp < 0:
            break
        var semi = _index_of_byte(b, amp + 1, 0x3B)  # ';'
        if semi < 0:
            return _malformed("malformed XML entity")
        var ent = String(unsafe_from_utf8=b[amp + 1 : semi])
        var ch: String
        if ent == "amp":
            ch = "&"
        elif ent == "lt":
            ch = "<"
        elif ent == "gt":
            ch = ">"
        elif ent == "quot":
            ch = "\""
        elif ent == "apos":
            ch = "'"
        else:
            return SvgFail(
                True, SvgDiagnosticKind.DisallowedEntity, "", "", "disallowed XML entity &" + ent + ";"
            )
        out += String(unsafe_from_utf8=b[pos:amp])
        out += ch
        pos = semi + 1
    out += String(unsafe_from_utf8=b[pos:n])
    return SvgFail.none()


def decode_entities_into(raw: String, mut out: String) -> SvgFail:
    """Rust `decode_entities_into`: on failure `out` is truncated back to its length on entry."""
    var start = len(out.as_bytes())
    var f = walk_entities(raw, out)
    if f:
        var kept = String(unsafe_from_utf8=out.as_bytes()[:start])
        out = kept^
        return f
    return SvgFail.none()


def scan_open_tag(
    max_attrs: Int,
    bytes: Span[UInt8, _],
    pos: Int,
    mut new_pos: Int,
    mut attrs: RawAttrBuf,
    mut tok: Token,
) -> SvgFail:
    """Rust `Scanner::scan_open_tag`: parses one opening tag at `pos` (which holds '<').

    On success sets `tok`, leaves the decoded attributes in `attrs`, and sets `new_pos` past the tag.
    `new_pos` is an out-parameter because the caller holds `bytes` borrowed from the scanner's source.
    """
    attrs.clear()
    var n = len(bytes)
    var nt = scan_tag_name(bytes, pos + 1)
    var i = nt[0]
    var name_valid = nt[1]
    var name = String(unsafe_from_utf8=bytes[pos + 1 : i])
    if not name_valid:
        return _malformed("invalid opening tag name \"" + name + "\"")
    while True:
        var ws_start = i
        i = skip_ws(bytes, i)
        var saw_ws = i > ws_start
        if i >= n:
            return _element_fault(SvgDiagnosticKind.MalformedXml, name, "unterminated opening tag <" + name + ">")
        if bytes[i] == 0x3E:  # '>'
            new_pos = i + 1
            tok = Token.open(name, False)
            return SvgFail.none()
        if bytes[i] == 0x2F:  # '/'
            if i + 1 >= n or bytes[i + 1] != 0x3E:
                return _element_fault(SvgDiagnosticKind.MalformedXml, name, "malformed self-closing tag <" + name + "/>")
            new_pos = i + 2
            tok = Token.open(name, True)
            return SvgFail.none()
        if not saw_ws:
            return _element_fault(
                SvgDiagnosticKind.MalformedXml, name, "missing whitespace before attribute on <" + name + ">"
            )
        var attr_start = i
        var at = scan_tag_name(bytes, i)
        i = at[0]
        var attr_valid = at[1]
        var attr_name = String(unsafe_from_utf8=bytes[attr_start:i])
        if not attr_valid:
            return _element_fault(
                SvgDiagnosticKind.MalformedXml,
                name,
                "invalid attribute name \"" + attr_name + "\" on <" + name + ">",
            )
        i = skip_ws(bytes, i)
        if i >= n or bytes[i] != 0x3D:  # '='
            return _attr_fault(name, attr_name, AttrFault.NoEquals)
        i = skip_ws(bytes, i + 1)
        if i >= n or (bytes[i] != 0x22 and bytes[i] != 0x27):
            return _attr_fault(name, attr_name, AttrFault.Unquoted)
        var quote = bytes[i]
        var val_start = i + 1
        var hit = val_start + _value_stop(bytes[val_start:], quote)
        if hit >= n:
            return _attr_fault(name, attr_name, AttrFault.Unterminated)
        var delim = bytes[hit]
        var val_end = hit
        var saw_amp = False
        if delim == 0x3C:  # '<'
            return _attr_fault(name, attr_name, AttrFault.RawLt)
        if delim == 0x26:  # '&'
            var after_amp = hit + 1
            var end = after_amp + _amp_stop(bytes[after_amp:], quote)
            if end >= n:
                return _attr_fault(name, attr_name, AttrFault.Unterminated)
            if bytes[end] == 0x3C:
                return _attr_fault(name, attr_name, AttrFault.RawLt)
            val_end = end
            saw_amp = True
        var raw_val = String(unsafe_from_utf8=bytes[val_start:val_end])
        i = val_end + 1
        if attrs.count() >= max_attrs:
            return SvgFail(
                True,
                SvgDiagnosticKind.LimitExceeded,
                name,
                "",
                "too many attributes on <" + name + "> (limit " + String(max_attrs) + ")",
            )
        if attrs.contains_key(attr_name):
            return _attr_fault(name, attr_name, AttrFault.Duplicate)
        var value = String()
        if saw_amp:
            var f = decode_entities_into(raw_val, value)
            if f:
                return f
        else:
            value = raw_val^
        attrs.push(attr_name, value)


def scanner_next_token(
    mut sc: Scanner,
    mut attrs: RawAttrBuf,
    mut tok: Token,
    mut eof: Bool,
) -> SvgFail:
    """Rust `Scanner::next_token_into`: writes the next token into `tok`, or sets `eof` at the end of input.

    For an opening tag, the decoded attributes are written into `attrs`.
    """
    var bytes = sc.src.as_bytes()
    var n = len(bytes)
    var pos = sc.pos
    while True:
        if pos >= n:
            sc.pos = pos
            eof = True
            return SvgFail.none()
        if bytes[pos] != 0x3C:  # not '<': character data up to the next '<'
            var end = _index_of_byte(bytes, pos, 0x3C)
            if end < 0:
                end = n
            if _has_non_ws(bytes, pos, end):
                sc.seen_non_ws_text = True
            tok = Token.text(String(unsafe_from_utf8=bytes[pos:end]))
            sc.pos = end
            eof = False
            return SvgFail.none()
        if _starts_with(bytes, pos, "<!--"):
            var e = _index_of_seq(bytes, pos + 4, "-->")
            if e < 0:
                return _malformed("unterminated XML comment")
            if _has_double_dash(bytes, pos + 4, e) or (e > pos + 4 and bytes[e - 1] == 0x2D):
                return _malformed("XML comment contains disallowed '--'")
            sc.seen_comment = True
            pos = e + 3
            continue
        if _starts_with(bytes, pos, "<!"):
            return _prolog("XML DTD, entity declaration, or CDATA is not allowed")
        if _starts_with(bytes, pos, "<?"):
            var e = _index_of_seq(bytes, pos + 2, "?>")
            if e < 0:
                return _malformed("unterminated processing instruction")
            if sc.seen_xml_decl or sc.seen_comment or sc.seen_markup or sc.seen_non_ws_text:
                return _prolog("XML processing instruction is not allowed")
            var pi = String(unsafe_from_utf8=bytes[pos + 2 : e])
            var f = validate_xml_decl(pi)
            if f:
                return f
            sc.seen_xml_decl = True
            pos = e + 2
            continue
        if _starts_with(bytes, pos, "</"):
            var close = _index_of_byte(bytes, pos, 0x3E)
            if close < 0:
                return _malformed("unterminated closing tag")
            var lt = _index_of_byte(bytes, pos + 2, 0x3C)
            if lt >= 0 and lt < close:
                return _malformed("unexpected '<' in closing tag")
            # Trim ASCII whitespace from both ends of the closing tag name.
            var ta = pos + 2
            var tb = close
            while ta < tb and _is_trim_ws(bytes[ta]):
                ta += 1
            while tb > ta and _is_trim_ws(bytes[tb - 1]):
                tb -= 1
            var name = String(unsafe_from_utf8=bytes[ta:tb])
            if not is_xml_name(name):
                return _malformed("invalid closing tag name \"" + name + "\"")
            sc.seen_markup = True
            sc.pos = close + 1
            tok = Token.close(name)
            eof = False
            return SvgFail.none()
        sc.seen_markup = True
        var next_pos = pos
        var f2 = scan_open_tag(sc.max_attrs, bytes, pos, next_pos, attrs, tok)
        sc.pos = next_pos
        eof = False
        return f2


def escape_xml_attr(mut out: String, val: String):
    """Rust `escape_xml_attr`: writes `val` with the five XML special bytes replaced by entities."""
    var bytes = val.as_bytes()
    var n = len(bytes)
    var start = 0
    while start < n:
        var rel = find_swar[_esc_word, _esc_byte](bytes[start:])
        var hit = start + rel
        if rel > 0:
            out += String(unsafe_from_utf8=bytes[start:hit])
        if hit >= n:
            break
        var c = bytes[hit]
        if c == 0x26:
            out += "&amp;"
        elif c == 0x3C:
            out += "&lt;"
        elif c == 0x3E:
            out += "&gt;"
        elif c == 0x22:
            out += "&quot;"
        else:
            out += "&apos;"
        start = hit + 1


def _esc_word(w: UInt64) -> UInt64:
    return (
        eq_byte(w, 0x26) | eq_byte(w, 0x3C) | eq_byte(w, 0x3E) | eq_byte(w, 0x22) | eq_byte(w, 0x27)
    )


def _esc_byte(b: UInt8) -> Bool:
    return b == 0x26 or b == 0x3C or b == 0x3E or b == 0x22 or b == 0x27


def emit_attr_kv(mut out: String, k: String, v: String):
    out += " "
    out += k
    out += "=\""
    escape_xml_attr(out, v)
    out += "\""


def emit_attr_buf(mut out: String, attrs: AttrBuf):
    for i in range(len(attrs.keys)):
        emit_attr_kv(out, attrs.keys[i], attrs.vals[i])


def emit_attrs(mut out: String, keys: List[String], vals: List[String]):
    """Rust `emit_attrs` (test-only upstream), with the pairs given as two parallel lists."""
    for i in range(len(keys)):
        emit_attr_kv(out, keys[i], vals[i])
