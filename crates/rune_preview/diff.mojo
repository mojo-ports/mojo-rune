# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/diff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic static HTML/CSS extraction and per-viewport diff stats.

Upstream `pub use super::sanitize::strip_script_tags` is not repeated here: import it from
rune_preview.sanitize.mod. Rust BTreeMap iteration (sorted keys) is modelled by sorting the
Dict keys, which keeps the first-12 sample order identical to upstream.
"""
from std.collections import Optional
from rune_preview.manifest import MAX_SAMPLE_CHANGES, ViewportDiffStats
from rune_preview.sanitize.mod import sanitize_html_fragment, strip_script_tags
from rune_preview.sanitize.scan import (
    find_bytes,
    find_closing_tag_span_ci,
    find_tag_end,
    is_ascii_alpha,
    is_ws_cp,
    starts_with_tag_ci,
    trim_range,
    utf8_at,
)


comptime MAX_SAMPLE_CHARS: Int = 160


@fieldwise_init
struct ViewportDiffInput(Copyable, Movable):
    """Inputs for `compute_viewport_diff`. Baseline fields are None when no baseline exists."""

    var width_px: UInt32
    var head_html: String
    var head_css: String
    var head_nodes: Int
    var baseline_html: Optional[String]
    var baseline_css: Optional[String]
    var baseline_nodes: Optional[Int]


def _sub(s: String, start: Int, end: Int) -> String:
    """Byte range [start, end) of `s`; callers pass ASCII-delimited boundaries only."""
    return String(unsafe_from_utf8=s.as_bytes()[start:end])


def _push_range(mut dst: List[UInt8], b: Span[mut=False, UInt8, _], s: Int, e: Int):
    for j in range(s, e):
        dst.append(b[j])


def _to_string(buf: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(buf))


def count_html_elements(html: String) -> Int:
    """Opening HTML elements in `html`, skipping comments, doctypes, and closing tags."""
    var b = html.as_bytes()
    var i = 0
    var count = 0
    while i < len(b):
        if b[i] != 60:
            i += 1
            continue
        if i + 4 <= len(b) and _starts_comment(b, i):
            var e = find_bytes(b, i + 4, "-->")
            if e >= 0:
                i = e + 3
                continue
            break
        if i + 1 >= len(b):
            break
        if is_ascii_alpha(b[i + 1]):
            count += 1
        var e = find_tag_end(b, i + 1)
        if e < 0:
            break
        i = e + 1
    return count


def _starts_comment(b: Span[mut=False, UInt8, _], i: Int) -> Bool:
    return b[i + 1] == 33 and b[i + 2] == 45 and b[i + 3] == 45


def _extract_body_inner(html: String) -> Tuple[Bool, String]:
    """Inner text of the first `<body>` (trimmed). (False, "") when there is none or the
    opening tag is unterminated, matching upstream's `?` on find_tag_end."""
    var b = html.as_bytes()
    var i = 0
    while i < len(b):
        if b[i] == 60 and starts_with_tag_ci(b, i + 1, "body"):
            var open_end = find_tag_end(b, i + 1)
            if open_end < 0:
                return (False, String(""))
            var start = open_end + 1
            var span = find_closing_tag_span_ci(b, start, "body")
            var end = span[0] if span[0] >= 0 else len(b)
            var t = trim_range(b, start, end)
            return (True, _sub(html, t[0], t[1]))
        i += 1
    return (False, String(""))


def split_exported_html(raw_html: String) -> Tuple[String, String]:
    """Splits a standalone exported page into (body_html, css).

    Extracts every `<style ...>...</style>` into `css`, isolates `<body>...</body>` when present,
    and sanitizes the resulting body fragment to a fixed point."""
    var cleaned = strip_script_tags(raw_html)
    var b = cleaned.as_bytes()
    var css = List[UInt8]()
    var without = List[UInt8]()
    var cursor = 0
    var i = 0
    while i < len(b):
        if b[i] == 60 and starts_with_tag_ci(b, i + 1, "style"):
            _push_range(without, b, cursor, i)
            var open_end = find_tag_end(b, i + 1)
            if open_end < 0:
                cursor = len(b)
                break
            var content_start = open_end + 1
            var span = find_closing_tag_span_ci(b, content_start, "style")
            if span[0] >= 0:
                var t = trim_range(b, content_start, span[0])
                if t[1] > t[0]:
                    if len(css) > 0:
                        css.append(10)
                    _push_range(css, b, t[0], t[1])
                cursor = span[1]
                i = span[1]
            else:
                cursor = len(b)
                break
        else:
            i += 1
    if cursor < len(b):
        _push_range(without, b, cursor, len(b))
    var without_s = _to_string(without)
    var body: String
    var found = _extract_body_inner(without_s)
    if found[0]:
        body = found[1]
    else:
        var wb = without_s.as_bytes()
        var t = trim_range(wb, 0, len(wb))
        body = _sub(without_s, t[0], t[1])
    return (sanitize_html_fragment(body), _to_string(css))


def _flush_text_token(mut buf: List[UInt8], mut tokens: List[String]):
    """Collapses whitespace runs (Unicode whitespace) to one space, decodes basic entities,
    and appends the token when non-empty. Clears `buf` either way."""
    var collapsed = List[UInt8]()
    var have = False
    var i = 0
    while i < len(buf):
        var r = utf8_at(Span(buf), i)
        if is_ws_cp(r[0]):
            i += r[1]
            continue
        if have:
            collapsed.append(32)
        have = True
        while i < len(buf):
            var w = utf8_at(Span(buf), i)
            if is_ws_cp(w[0]):
                break
            for j in range(i, i + w[1]):
                collapsed.append(buf[j])
            i += w[1]
    buf.clear()
    if not have:
        return
    var decoded = _decode_basic_entities(collapsed)
    if len(decoded) > 0:
        tokens.append(_to_string(decoded))


def _entity_at(s: List[UInt8], i: Int) -> Tuple[Int, UInt8]:
    """Basic entity starting at `i` (which holds '&'): (length, decoded byte), or (0, 0)."""
    var names = List[String]()
    names.append("&quot;")
    names.append("&#39;")
    names.append("&apos;")
    names.append("&lt;")
    names.append("&gt;")
    names.append("&amp;")
    var chars = List[UInt8]()
    chars.append(34)
    chars.append(39)
    chars.append(39)
    chars.append(60)
    chars.append(62)
    chars.append(38)
    for k in range(len(names)):
        var p = names[k].as_bytes()
        if i + len(p) <= len(s):
            var ok = True
            for j in range(len(p)):
                if s[i + j] != p[j]:
                    ok = False
                    break
            if ok:
                return (len(p), chars[k])
    return (0, 0)


def _decode_basic_entities(s: List[UInt8]) -> List[UInt8]:
    """One left-to-right pass: no decoded byte can start a new entity (`&amp;lt;` -> `&lt;`)."""
    var out = List[UInt8]()
    var i = 0
    while i < len(s):
        if s[i] == 38:
            var e = _entity_at(s, i)
            if e[0] > 0:
                out.append(e[1])
                i += e[0]
                continue
        out.append(s[i])
        i += 1
    return out^


def extract_visible_text_tokens(html: String) -> List[String]:
    """Trimmed, whitespace-collapsed, entity-decoded visible text runs of an HTML fragment."""
    var cleaned = strip_script_tags(html)
    var b = cleaned.as_bytes()
    var tokens = List[String]()
    var buf = List[UInt8]()
    var i = 0
    while i < len(b):
        if b[i] == 60:
            _flush_text_token(buf, tokens)
            if i + 4 <= len(b) and _starts_comment(b, i):
                var e = find_bytes(b, i + 4, "-->")
                if e >= 0:
                    i = e + 3
                    continue
                break
            if starts_with_tag_ci(b, i + 1, "style"):
                var after = len(b)
                var fe = find_tag_end(b, i + 1)
                if fe >= 0:
                    after = fe + 1
                var ce = find_closing_tag_span_ci(b, after, "style")
                i = ce[1] if ce[0] >= 0 else len(b)
                continue
            var e = find_tag_end(b, i + 1)
            if e >= 0:
                i = e + 1
                continue
            break
        buf.append(b[i])
        i += 1
    _flush_text_token(buf, tokens)
    return tokens^


def _saturating_delta(head: UInt64, base: UInt64) -> Int64:
    if head >= base:
        var d = head - base
        if d > 9223372036854775807:
            return 9223372036854775807
        return Int64(d)
    var d = base - head
    # Rust: i64::try_from(diff).map_or(i64::MIN, |d| -d)
    if d >= 9223372036854775808:
        return -9223372036854775807 - 1
    return -Int64(d)


def _split_markup_units(html: String) -> List[String]:
    """Pieces ending at each '>' or newline, trimmed, empty pieces dropped (tail included)."""
    var b = html.as_bytes()
    var out = List[String]()
    var start = 0
    for idx in range(len(b)):
        if b[idx] == 62 or b[idx] == 10:
            var t = trim_range(b, start, idx + 1)
            if t[1] > t[0]:
                out.append(_sub(html, t[0], t[1]))
            start = idx + 1
    if start < len(b):
        var t = trim_range(b, start, len(b))
        if t[1] > t[0]:
            out.append(_sub(html, t[0], t[1]))
    return out^


def _sorted_keys(counts: Dict[String, Int]) -> List[String]:
    """Dict keys in ascending byte order (upstream BTreeMap order)."""
    var keys = List[String]()
    for k in counts.keys():
        keys.append(k)
    for i in range(1, len(keys)):
        var j = i
        while j > 0 and keys[j] < keys[j - 1]:
            var tmp = keys[j]
            keys[j] = keys[j - 1]
            keys[j - 1] = tmp
            j -= 1
    return keys^


def _multiset_delta(base: List[String], head: List[String]) -> Tuple[Int, Int]:
    var counts = Dict[String, Int]()
    for item in base:
        counts[item] = counts.get(item, 0) - 1
    for item in head:
        counts[item] = counts.get(item, 0) + 1
    var added = 0
    var removed = 0
    for k in counts.keys():
        var delta = counts.get(k, 0)
        if delta > 0:
            added += delta
        elif delta < 0:
            removed += -delta
    return (added, removed)


def _truncate_chars(s: String, max_chars: Int) -> String:
    """`s` cut to `max_chars` code points with a trailing U+2026, unchanged when it fits."""
    var b = s.as_bytes()
    if len(b) <= max_chars:
        return s
    var count = 0
    var i = 0
    while i < len(b):
        if count == max_chars:
            return _sub(s, 0, i) + "…"
        i += utf8_at(b, i)[1]
        count += 1
    return s


def _diff_text_samples(base: List[String], head: List[String]) -> Tuple[Int, Int, List[String]]:
    var counts = Dict[String, Int]()
    for item in base:
        counts[item] = counts.get(item, 0) - 1
    for item in head:
        counts[item] = counts.get(item, 0) + 1
    var added = 0
    var removed = 0
    var samples = List[String]()
    for token in _sorted_keys(counts):
        var delta = counts.get(token, 0)
        if delta > 0:
            added += delta
            if len(samples) < MAX_SAMPLE_CHANGES:
                samples.append("+ " + _truncate_chars(token, MAX_SAMPLE_CHARS))
        elif delta < 0:
            removed += -delta
            if len(samples) < MAX_SAMPLE_CHANGES:
                samples.append("- " + _truncate_chars(token, MAX_SAMPLE_CHARS))
    return (added, removed, samples^)


def compute_viewport_diff(input: ViewportDiffInput) -> ViewportDiffStats:
    """Deterministic O(N log N) static diff statistics for one viewport width."""
    var head_html_bytes = UInt64(len(input.head_html.as_bytes()))
    var head_css_bytes = UInt64(len(input.head_css.as_bytes()))
    var head_nodes = input.head_nodes

    var has_bh = Bool(input.baseline_html)
    var has_bc = Bool(input.baseline_css)
    var base_html = String(input.baseline_html.value()) if has_bh else String("")
    var base_css = String(input.baseline_css.value()) if has_bc else String("")

    if not has_bh and not has_bc:
        var head_units = _split_markup_units(input.head_html)
        var head_text = extract_visible_text_tokens(input.head_html)
        return ViewportDiffStats(
            input.width_px,
            head_nodes,
            0,
            _saturating_delta(UInt64(head_nodes), 0),
            head_html_bytes,
            0,
            _saturating_delta(head_html_bytes, 0),
            head_css_bytes,
            0,
            _saturating_delta(head_css_bytes, 0),
            False,
            False,
            len(head_units),
            0,
            len(head_text),
            0,
            List[String](),
        )

    var base_nodes: Int
    if input.baseline_nodes:
        base_nodes = input.baseline_nodes.value()
    elif has_bh:
        base_nodes = count_html_elements(base_html)
    else:
        base_nodes = 0

    var baseline_html_bytes = UInt64(len(base_html.as_bytes()))
    var baseline_css_bytes = UInt64(len(base_css.as_bytes()))
    var html_identical = input.head_html == base_html
    var css_identical = input.head_css == base_css

    var added_lines = 0
    var removed_lines = 0
    if not html_identical:
        var d = _multiset_delta(_split_markup_units(base_html), _split_markup_units(input.head_html))
        added_lines = d[0]
        removed_lines = d[1]

    var text_added = 0
    var text_removed = 0
    var sample_changes = List[String]()
    if not html_identical:
        var base_text = extract_visible_text_tokens(base_html)
        var head_text = extract_visible_text_tokens(input.head_html)
        var d = _diff_text_samples(base_text, head_text)
        text_added = d[0]
        text_removed = d[1]
        sample_changes = d[2].copy()

    return ViewportDiffStats(
        input.width_px,
        head_nodes,
        base_nodes,
        _saturating_delta(UInt64(head_nodes), UInt64(base_nodes)),
        head_html_bytes,
        baseline_html_bytes,
        _saturating_delta(head_html_bytes, baseline_html_bytes),
        head_css_bytes,
        baseline_css_bytes,
        _saturating_delta(head_css_bytes, baseline_css_bytes),
        html_identical,
        css_identical,
        added_lines,
        removed_lines,
        text_added,
        text_removed,
        sample_changes^,
    )
