# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/sanitize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fixed-point HTML snapshot sanitization, inline `<style>` escaping, and SVG still validation.

Upstream declares `mod scan; mod url;` and re-exports from them. Those submodules are ported
as sanitize/scan.mojo and sanitize/url.mojo; import them from there (Mojo has no `pub use`).

Conventions: scanners work on byte offsets and use -1 for Rust `None`. A tag's name is an
index range [ns, ne) into the source bytes. Passes build a List[UInt8] and convert once.
Rust `Result<(), String>` becomes `raises` with the same message text. One exception:
the UTF-8 error from `std::str::from_utf8` is reported without its byte-position detail.
"""
from rune_preview.sanitize.scan import (
    eq_ci_range,
    find_bytes,
    find_closing_tag_end_ci,
    find_closing_tag_delim,
    find_tag_end,
    is_ascii_ws,
    is_ascii_alnum,
    local_tag_start,
    scan_tag_end,
    scan_tag_name_end,
    trim_range,
    utf8_at,
)
from rune_preview.sanitize.url import (
    has_dangerous_css_bytes,
    is_dangerous_url_bytes,
    is_url_attr,
    sanitize_inline_style_bytes,
)


comptime MAX_SANITIZE_PASSES: Int = 16


def _container_tags() -> List[String]:
    """Paired container tags whose entire subtree (and any unclosed tail) is stripped."""
    var t = List[String]()
    t.append("script")
    t.append("style")
    t.append("iframe")
    t.append("object")
    t.append("applet")
    t.append("template")
    t.append("foreignobject")
    t.append("noscript")
    t.append("handler")
    t.append("listener")
    t.append("animate")
    t.append("animatemotion")
    t.append("animatetransform")
    t.append("set")
    return t^


def _void_tags() -> List[String]:
    """Standalone / void dangerous tags stripped whenever encountered."""
    var t = List[String]()
    t.append("embed")
    t.append("meta")
    t.append("base")
    t.append("link")
    t.append("use")
    return t^


struct _Attr(Copyable, Movable):
    """One parsed attribute. Name is [ns, ne); value is [vs, ve) when `has_val`."""

    var ns: Int
    var ne: Int
    var has_val: Bool
    var vs: Int
    var ve: Int

    def __init__(out self, ns: Int, ne: Int, has_val: Bool, vs: Int, ve: Int):
        self.ns = ns
        self.ne = ne
        self.has_val = has_val
        self.vs = vs
        self.ve = ve


def _ci_at(b: Span[mut=False, UInt8, _], s: Int, pat: String) -> Bool:
    """True when `b` holds `pat` (ASCII case-insensitive) starting at `s`."""
    var n = len(pat.as_bytes())
    if s < 0 or s + n > len(b):
        return False
    return eq_ci_range(b, s, s + n, pat)


def _has_at(b: Span[mut=False, UInt8, _], s: Int, pat: String) -> Bool:
    """True when `b` holds `pat` exactly at `s`."""
    var p = pat.as_bytes()
    if s < 0 or s + len(p) > len(b):
        return False
    for k in range(len(p)):
        if b[s + k] != p[k]:
            return False
    return True


def _push_range(mut dst: List[UInt8], b: Span[mut=False, UInt8, _], s: Int, e: Int):
    for j in range(s, e):
        dst.append(b[j])


def _push_str(mut dst: List[UInt8], s: String):
    for c in s.as_bytes():
        dst.append(c)


def _to_string(dst: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(dst))


def _remove_nul(s: String) -> String:
    var dst = List[UInt8]()
    for c in s.as_bytes():
        if c != 0:
            dst.append(c)
    return _to_string(dst)


def _replace_lt(s: String) -> String:
    var dst = List[UInt8]()
    for c in s.as_bytes():
        if c == 60:
            _push_str(dst, "&lt;")
        else:
            dst.append(c)
    return _to_string(dst)


def _find_container(b: Span[mut=False, UInt8, _], ns: Int, ne: Int) -> Int:
    """Index into the container list when the local name at [ns, ne) is a container, else -1."""
    var lo = local_tag_start(b, ns, ne)
    var cands = _container_tags()
    for k in range(len(cands)):
        if eq_ci_range(b, lo, ne, cands[k]):
            return k
    return -1


def _is_disallowed_tag(b: Span[mut=False, UInt8, _], ns: Int, ne: Int) -> Bool:
    if _find_container(b, ns, ne) >= 0:
        return True
    var lo = local_tag_start(b, ns, ne)
    var voids = _void_tags()
    for k in range(len(voids)):
        if eq_ci_range(b, lo, ne, voids[k]):
            return True
    return False


def _scan_tag_at(b: Span[mut=False, UInt8, _], lt: Int) -> Tuple[Bool, Int, Int]:
    """(closing, name start, name end); name end is -1 when no tag name follows `<`."""
    var closing = lt + 1 < len(b) and b[lt + 1] == 47
    var start = lt + 1 + (1 if closing else 0)
    var end = scan_tag_name_end(b, start)
    if end > start:
        return (closing, start, end)
    return (closing, start, -1)


def _find_tag_delim(b: Span[mut=False, UInt8, _], ne: Int, closing: Bool) -> Int:
    if closing:
        return find_closing_tag_delim(b, ne)
    return scan_tag_end(b, ne, True)


def _skip_tag_after(b: Span[mut=False, UInt8, _], ne: Int, closing: Bool) -> Int:
    var d = _find_tag_delim(b, ne, closing)
    if d < 0:
        return len(b)
    if b[d] == 62:
        return d + 1
    return d


def _skip_container_end(b: Span[mut=False, UInt8, _], ne: Int, tag: String) -> Int:
    var search_from = _skip_tag_after(b, ne, False)
    var e = find_closing_tag_end_ci(b, search_from, tag)
    if e < 0:
        return len(b)
    return e


def _strip_single_container_pass(html: String, tag: String) -> String:
    var b = html.as_bytes()
    var dst = List[UInt8]()
    var cursor = 0
    var i = 0
    while i < len(b):
        if b[i] == 60:
            var sc = _scan_tag_at(b, i)
            if sc[2] >= 0 and eq_ci_range(b, local_tag_start(b, sc[1], sc[2]), sc[2], tag):
                _push_range(dst, b, cursor, i)
                var nxt: Int
                if sc[0]:
                    nxt = _skip_tag_after(b, sc[2], True)
                else:
                    nxt = _skip_container_end(b, sc[2], tag)
                cursor = nxt
                i = nxt
                continue
        i += 1
    _push_range(dst, b, cursor, len(b))
    return _to_string(dst)


def _parse_attrs(b: Span[mut=False, UInt8, _], s0: Int, e0: Int) -> Tuple[List[_Attr], Bool]:
    """Attributes in [s0, e0) and whether a `/` was seen (self-closing), mirroring upstream
    parse_attrs including its forward-progress guard for malformed input."""
    var attrs = List[_Attr]()
    var self_closing = False
    var i = s0
    while i < e0:
        var iter_start = i
        while i < e0 and is_ascii_ws(b[i]):
            i += 1
        if i >= e0:
            break
        if b[i] == 47:
            self_closing = True
            i += 1
            continue
        var name_start = i
        while i < e0 and not is_ascii_ws(b[i]) and b[i] != 61 and b[i] != 47 and b[i] != 62:
            i += 1
        var name_end = i
        while i < e0 and is_ascii_ws(b[i]):
            i += 1
        var has_val = False
        var vs = 0
        var ve = 0
        if i < e0 and b[i] == 61:
            i += 1
            while i < e0 and is_ascii_ws(b[i]):
                i += 1
            if i >= e0:
                has_val = True
                vs = i
                ve = i
            elif b[i] == 34 or b[i] == 39:
                var quote = b[i]
                i += 1
                vs = i
                while i < e0 and b[i] != quote:
                    i += 1
                ve = i
                has_val = True
                if i < e0:
                    i += 1
            else:
                vs = i
                while i < e0 and not is_ascii_ws(b[i]) and b[i] != 62:
                    if b[i] == 47 and i + 1 == e0:
                        break
                    i += 1
                ve = i
                has_val = True
        if name_end > name_start:
            var ok = True
            for j in range(name_start, name_end):
                var c = b[j]
                if not (is_ascii_alnum(c) or c == 45 or c == 95 or c == 58):
                    ok = False
                    break
            if ok:
                attrs.append(_Attr(name_start, name_end, has_val, vs, ve))
        if i == iter_start:
            i += utf8_at(b, i)[1]
    return (attrs^, self_closing)


def _starts_with_on(b: Span[mut=False, UInt8, _], ns: Int, ne: Int) -> Bool:
    return ne - ns >= 2 and eq_ci_range(b, ns, ns + 2, "on")


def _is_disallowed_attr(b: Span[mut=False, UInt8, _], ns: Int, ne: Int) -> Bool:
    return eq_ci_range(b, ns, ne, "srcdoc") or eq_ci_range(b, ns, ne, "formaction")


def _is_url_attr_span(b: Span[mut=False, UInt8, _], ns: Int, ne: Int) -> Bool:
    return is_url_attr(String(unsafe_from_utf8=b[ns:ne]))


def _push_idem(mut dst: List[UInt8], val: Span[mut=False, UInt8, _]):
    """Escapes `"`, `<`, `>` and drops NUL. Multi-byte UTF-8 passes through unchanged."""
    for c in val:
        if c == 34:
            _push_str(dst, "&quot;")
        elif c == 60:
            _push_str(dst, "&lt;")
        elif c == 62:
            _push_str(dst, "&gt;")
        elif c == 0:
            pass
        else:
            dst.append(c)


def _write_sanitized_open_tag(
    mut dst: List[UInt8],
    b: Span[mut=False, UInt8, _],
    ts: Int,
    te: Int,
    as_: Int,
    ae: Int,
):
    var parsed = _parse_attrs(b, as_, ae)
    dst.append(60)
    _push_range(dst, b, ts, te)
    for a in parsed[0]:
        if _starts_with_on(b, a.ns, a.ne) or _is_disallowed_attr(b, a.ns, a.ne):
            continue
        if (
            _is_url_attr_span(b, a.ns, a.ne)
            and a.has_val
            and is_dangerous_url_bytes(b[a.vs : a.ve])
        ):
            continue
        if eq_ci_range(b, a.ns, a.ne, "style"):
            if not a.has_val:
                continue
            var cleaned = sanitize_inline_style_bytes(b[a.vs : a.ve])
            if len(cleaned) == 0:
                continue
            dst.append(32)
            _push_range(dst, b, a.ns, a.ne)
            _push_str(dst, "=\"")
            for c in cleaned:
                dst.append(c)
            dst.append(34)
        else:
            dst.append(32)
            _push_range(dst, b, a.ns, a.ne)
            if a.has_val:
                _push_str(dst, "=\"")
                _push_idem(dst, b[a.vs : a.ve])
                dst.append(34)
    if parsed[1]:
        _push_str(dst, " /")
    dst.append(62)


def _sanitize_pass(html: String) -> String:
    var b = html.as_bytes()
    var dst = List[UInt8]()
    var cursor = 0
    var i = 0
    while i < len(b):
        if b[i] != 60:
            i += 1
            continue
        if _has_at(b, i, "<!--"):
            _push_range(dst, b, cursor, i)
            var e = find_bytes(b, i + 4, "-->")
            var nxt = len(b) if e < 0 else e + 3
            cursor = nxt
            i = nxt
            continue
        var sc = _scan_tag_at(b, i)
        if sc[2] < 0:
            i += 1
            continue
        var closing = sc[0]
        var ns = sc[1]
        var ne = sc[2]
        if not closing:
            var cont = _find_container(b, ns, ne)
            if cont >= 0:
                _push_range(dst, b, cursor, i)
                var cands = _container_tags()
                var nxt = _skip_container_end(b, ne, cands[cont])
                cursor = nxt
                i = nxt
                continue
        if _is_disallowed_tag(b, ns, ne):
            _push_range(dst, b, cursor, i)
            var nxt = _skip_tag_after(b, ne, False)
            cursor = nxt
            i = nxt
            continue
        var tag_end = _find_tag_delim(b, ne, closing)
        if tag_end < 0 or b[tag_end] != 62:
            # Unfinished tag reaching EOF or interrupted by another `<`: escape the outer `<`.
            _push_range(dst, b, cursor, i)
            _push_str(dst, "&lt;")
            cursor = i + 1
            i += 1
            continue
        _push_range(dst, b, cursor, i)
        if closing:
            # Always emit canonical `</name>`, dropping any trailing junk or attributes.
            _push_str(dst, "</")
            _push_range(dst, b, ns, ne)
            dst.append(62)
        else:
            _write_sanitized_open_tag(dst, b, ns, ne, ne, tag_end)
        cursor = tag_end + 1
        i = tag_end + 1
    _push_range(dst, b, cursor, len(b))
    return _to_string(dst)


def _fixed_point(raw: String, container: Bool, tag: String) -> String:
    """Runs a pass to a fixed point (at most MAX_SANITIZE_PASSES). `container` selects the
    single-container strip pass for `tag`; otherwise the full sanitize pass."""
    var cur = _remove_nul(raw)
    for _ in range(MAX_SANITIZE_PASSES):
        var nxt: String
        if container:
            nxt = _strip_single_container_pass(cur, tag)
        else:
            nxt = _sanitize_pass(cur)
        if nxt == cur:
            return nxt
        cur = nxt^
    # Fail closed if adversarial nesting did not converge.
    return _replace_lt(cur)


def strip_script_tags(html: String) -> String:
    """Strips `<script ...>...</script>` blocks (case-insensitive) to a fixed point."""
    return _fixed_point(html, True, "script")


def sanitize_html_fragment(raw: String) -> String:
    """Sanitizes an untrusted HTML snapshot fragment to a fixed point.

    Strips active or embedded elements (script, style, meta, base, link, iframe, object,
    embed, applet, template, foreignObject, noscript, SVG animation/use/handler), HTML
    comments, `on*=` attributes, `srcdoc` / `formaction`, and javascript:/vbscript:/data:
    URLs. Keeps inline `style` declarations after removing dangerous CSS primitives."""
    return _fixed_point(raw, False, "")


def escape_style_text(css: String) -> String:
    """Escapes `</style` (any ASCII case) inside inline CSS so it cannot end the style block."""
    var clean = _remove_nul(css)
    var b = clean.as_bytes()
    var dst = List[UInt8]()
    var i = 0
    while i < len(b):
        if b[i] == 60 and i + 1 < len(b) and b[i + 1] == 47 and _ci_at(b, i + 2, "style"):
            dst.append(60)
            dst.append(92)
            dst.append(47)
            i += 2
        else:
            dst.append(b[i])
            i += 1
    return _to_string(dst)


def _contains_xml_decl_ci(b: Span[mut=False, UInt8, _]) -> Bool:
    var i = 0
    while i < len(b):
        var pos = -1
        for j in range(i, len(b)):
            if b[j] == 60:
                pos = j
                break
        if pos < 0:
            return False
        if pos + 1 < len(b) and b[pos + 1] == 33:
            if _ci_at(b, pos + 2, "doctype") or _ci_at(b, pos + 2, "entity"):
                return True
        i = pos + 1
    return False


def _only_bom_and_ws(b: Span[mut=False, UInt8, _], end: Int) -> Bool:
    """Rust `text[..end].trim_start_matches('\\u{feff}').trim().is_empty()`."""
    var start = 0
    while start + 3 <= end and b[start] == 0xEF and b[start + 1] == 0xBB and b[start + 2] == 0xBF:
        start += 3
    var t = trim_range(b, start, end)
    return t[0] >= t[1]


def _find_unsafe_attr(b: Span[mut=False, UInt8, _], s: Int, e: Int) -> String:
    """Reason string for the first disallowed attribute in [s, e), or "" when none."""
    var parsed = _parse_attrs(b, s, e)
    for a in parsed[0]:
        var name = String(unsafe_from_utf8=b[a.ns : a.ne])
        if _starts_with_on(b, a.ns, a.ne):
            return "disallowed event attribute '" + name + "'"
        if _is_disallowed_attr(b, a.ns, a.ne):
            return "disallowed attribute '" + name + "'"
        if (
            _is_url_attr_span(b, a.ns, a.ne)
            and a.has_val
            and is_dangerous_url_bytes(b[a.vs : a.ve])
        ):
            return "disallowed URL scheme in '" + name + "'"
        if eq_ci_range(b, a.ns, a.ne, "style") and a.has_val:
            if has_dangerous_css_bytes(b[a.vs : a.ve]):
                return "disallowed CSS construct in 'style'"
    return ""


def validate_svg_still(data: Span[mut=False, UInt8, _]) raises:
    """Rejects SVG stills that are invalid UTF-8 or contain DTDs/entities, active elements,
    `on*=` event handlers, or dangerous URL schemes (javascript:, vbscript:, data:)."""
    var text: String
    try:
        text = String(from_utf8=data)
    except:
        raise Error("SVG still must be valid UTF-8")
    var b = text.as_bytes()
    for c in b:
        if c == 0:
            raise Error("SVG still must not contain NUL bytes")
    if _contains_xml_decl_ci(b):
        raise Error("SVG still must not contain DOCTYPE or ENTITY declarations")
    var i = 0
    while i < len(b):
        if b[i] != 60:
            i += 1
            continue
        if _has_at(b, i, "<!--"):
            var e = find_bytes(b, i + 4, "-->")
            if e < 0:
                raise Error("SVG still contains an unclosed HTML/XML comment")
            i = e + 3
            continue
        if i + 1 < len(b) and b[i + 1] == 63:
            var is_leading_xml_decl = (
                _only_bom_and_ws(b, i)
                and _ci_at(b, i + 2, "xml")
                and i + 5 < len(b)
                and is_ascii_ws(b[i + 5])
            )
            if not is_leading_xml_decl:
                raise Error("SVG still contains a disallowed XML processing instruction")
            var e = find_bytes(b, i + 2, "?>")
            if e < 0:
                raise Error("SVG still contains an unclosed XML declaration")
            i = e + 2
            continue
        if i + 1 < len(b) and b[i + 1] == 33:
            var e = find_tag_end(b, i + 1)
            if e < 0:
                raise Error("SVG still contains an unclosed XML declaration")
            i = e + 1
            continue
        var sc = _scan_tag_at(b, i)
        if sc[2] < 0:
            i += 1
            continue
        var closing = sc[0]
        var ns = sc[1]
        var ne = sc[2]
        if _is_disallowed_tag(b, ns, ne):
            var tag_name = String(unsafe_from_utf8=b[ns:ne])
            raise Error("SVG still contains disallowed element <" + tag_name + ">")
        var tag_end = _find_tag_delim(b, ne, closing)
        if tag_end < 0:
            raise Error("SVG still contains a malformed or unclosed tag")
        if b[tag_end] != 62:
            raise Error("SVG still contains nested `<` inside a tag")
        if not closing:
            var reason = _find_unsafe_attr(b, ne, tag_end)
            if reason != "":
                raise Error("SVG still rejected: " + reason)
        i = tag_end + 1
