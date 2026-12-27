# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/html.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CommonMark section 4.6 HTML block start/end matchers and reusable HTML tag scanners.

Functions take `(bytes, start, end)` windows instead of slices; `start` plays the role of Rust's
slice index 0 and every returned length/offset is relative to `start` unless stated otherwise.
"""

from rune_markdown.md_util import (
    eq_ignore_ascii_case_lit,
    find_byte,
    find_bytes,
    is_ascii_alnum,
    is_ascii_alpha,
    is_ascii_ws,
    starts_with,
    to_ascii_lower,
)

comptime TYPE6_TAGS = "address article aside base basefont blockquote body caption center col colgroup dd details dialog dir div dl dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hr html iframe legend li link main menu menuitem nav noframes ol optgroup option p param search section summary table tbody td tfoot th thead title tr track ul"


def _is_html_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13


def _is_attr_name_start(b: UInt8) -> Bool:
    return is_ascii_alpha(b) or b == 95 or b == 58


def _is_attr_name_cont(b: UInt8) -> Bool:
    return is_ascii_alnum(b) or b == 95 or b == 46 or b == 58 or b == 45


def _is_unquoted_attr_byte(b: UInt8) -> Bool:
    if is_ascii_ws(b):
        return False
    return not (b == 34 or b == 39 or b == 61 or b == 60 or b == 62 or b == 96)


def scan_tag_name(bytes: List[UInt8], start: Int, end: Int) -> Int:
    """End offset of a tag name starting at `start`, or -1 when `bytes[start]` is not a letter."""
    if start >= end or not is_ascii_alpha(bytes[start]):
        return -1
    var i = start + 1
    while i < end and (is_ascii_alnum(bytes[i]) or bytes[i] == 45):
        i += 1
    return i


def _name_eq_ci(bytes: List[UInt8], s: Int, e: Int, lit: StringLiteral) -> Bool:
    return eq_ignore_ascii_case_lit(bytes, s, e, lit)


def _is_type1_tag(bytes: List[UInt8], s: Int, e: Int) -> Bool:
    return (
        _name_eq_ci(bytes, s, e, "pre")
        or _name_eq_ci(bytes, s, e, "script")
        or _name_eq_ci(bytes, s, e, "style")
        or _name_eq_ci(bytes, s, e, "textarea")
    )


def _is_type6_tag(bytes: List[UInt8], s: Int, e: Int) -> Bool:
    var n = e - s
    if n == 0 or n > 10:
        return False
    var tags = TYPE6_TAGS.as_bytes()
    var total = len(tags)
    var p = 0
    while p < total:
        var q = p
        while q < total and tags[q] != 32:
            q += 1
        if q - p == n:
            var ok = True
            for k in range(n):
                if to_ascii_lower(bytes[s + k]) != tags[p + k]:
                    ok = False
                    break
            if ok:
                return True
        p = q + 1
    return False


def _is_type6_boundary(bytes: List[UInt8], idx: Int, end: Int) -> Bool:
    if idx >= end:
        return True
    var b = bytes[idx]
    if b == 32 or b == 9 or b == 62:
        return True
    if b == 47:
        return idx + 1 < end and bytes[idx + 1] == 62
    return False


def match_start(bytes: List[UInt8], start: Int, end: Int, allow_type7: Bool) -> Int:
    """Matches the start of an HTML block (types 1-7) at `bytes[start..end]`; 0 when none."""
    if end - start < 2 or bytes[start] != 60:
        return 0
    if starts_with(bytes, start, end, "<!--"):
        return 2
    if starts_with(bytes, start, end, "<?"):
        return 3
    if starts_with(bytes, start, end, "<![CDATA["):
        return 5
    if end - start >= 3 and bytes[start + 1] == 33 and is_ascii_alpha(bytes[start + 2]):
        return 4
    var closing = bytes[start + 1] == 47
    var name_start = start + (2 if closing else 1)
    var name_end = scan_tag_name(bytes, name_start, end)
    if name_end < 0:
        return 0
    var t1 = _is_type1_tag(bytes, name_start, name_end)
    if not closing and t1:
        var ok = name_end >= end or bytes[name_end] == 32 or bytes[name_end] == 9 or bytes[name_end] == 62
        if ok:
            return 1
    if _is_type6_tag(bytes, name_start, name_end) and _is_type6_boundary(bytes, name_end, end):
        return 6
    if allow_type7 and (closing or not t1):
        var length: Int
        if closing:
            length = scan_close_tag(bytes, start, end)
        else:
            var r = scan_open_tag_cached(bytes, start, end, False, False)
            length = r.length if r.kind == TagScanKind.Matched else -1
        if length < 0:
            return 0
        var all_ws = True
        for k in range(start + length, end):
            if bytes[k] != 32 and bytes[k] != 9:
                all_ws = False
                break
        if all_ws:
            return 7
    return 0


def _contains_type1_close(bytes: List[UInt8], start: Int, end: Int) -> Bool:
    var n = end - start
    var limit = start + (n - 4 if n > 4 else 0)
    var pos = start
    while pos < limit:
        var i = find_byte(bytes, 60, pos, limit)
        if i < 0:
            return False
        if bytes[i + 1] == 47:
            var r = i + 2
            if (
                _starts_ci(bytes, r, end, "pre>")
                or _starts_ci(bytes, r, end, "style>")
                or _starts_ci(bytes, r, end, "script>")
                or _starts_ci(bytes, r, end, "textarea>")
            ):
                return True
        pos = i + 1
    return False


def _starts_ci(bytes: List[UInt8], at: Int, end: Int, lower_needle: StringLiteral) -> Bool:
    var p = lower_needle.as_bytes()
    if end - at < len(p):
        return False
    for k in range(len(p)):
        if to_ascii_lower(bytes[at + k]) != p[k]:
            return False
    return True


def matches_end(kind: Int, bytes: List[UInt8], start: Int, end: Int) -> Bool:
    """True if the line `bytes[start..end]` terminates an HTML block of `kind` (1-5)."""
    if kind == 1:
        return _contains_type1_close(bytes, start, end)
    if kind == 2:
        return find_bytes(bytes, start, end, "-->") >= 0
    if kind == 3:
        return find_bytes(bytes, start, end, "?>") >= 0
    if kind == 4:
        return find_byte(bytes, 62, start, end) >= 0
    if kind == 5:
        return find_bytes(bytes, start, end, "]]>") >= 0
    return False


enum TagScanKind(Copyable, ImplicitlyCopyable, Equatable):
    case Matched
    case NoMatch
    case EofAngle
    case EofSingleQuote
    case EofDoubleQuote


@fieldwise_init
struct TagScan(Copyable, ImplicitlyCopyable):
    var kind: TagScanKind
    # Matched: length from `start`.
    var length: Int
    # EofAngle: whether a `>` was seen inside a quoted value.
    var saw_gt_in_quote: Bool


def _ts(kind: TagScanKind) -> TagScan:
    return TagScan(kind, 0, False)


def scan_open_tag_cached(
    bytes: List[UInt8], start: Int, end: Int, no_single_quote: Bool, no_double_quote: Bool
) -> TagScan:
    """Scans an HTML open tag at `bytes[start] == '<'`; lengths are relative to `start`."""
    if start >= end or bytes[start] != 60:
        return _ts(TagScanKind.NoMatch)
    var i = scan_tag_name(bytes, start + 1, end)
    if i < 0:
        return _ts(TagScanKind.NoMatch)
    var saw_gt_in_quote = False
    while True:
        var ws_start = i
        while i < end and _is_html_ws(bytes[i]):
            i += 1
        var had_ws = i > ws_start
        if i >= end:
            return TagScan(TagScanKind.EofAngle, 0, saw_gt_in_quote)
        if bytes[i] == 62:
            return TagScan(TagScanKind.Matched, i + 1 - start, False)
        if bytes[i] == 47:
            if i + 1 < end and bytes[i + 1] == 62:
                return TagScan(TagScanKind.Matched, i + 2 - start, False)
            return _ts(TagScanKind.NoMatch)
        if not had_ws or not _is_attr_name_start(bytes[i]):
            return _ts(TagScanKind.NoMatch)
        i += 1
        while i < end and _is_attr_name_cont(bytes[i]):
            i += 1
        var before_eq = i
        while i < end and _is_html_ws(bytes[i]):
            i += 1
        if i >= end or bytes[i] != 61:
            i = before_eq
            continue
        i += 1
        while i < end and _is_html_ws(bytes[i]):
            i += 1
        if i >= end:
            return TagScan(TagScanKind.EofAngle, 0, saw_gt_in_quote)
        var quote = bytes[i]
        if quote == 39 or quote == 34:
            if (quote == 39 and no_single_quote) or (quote == 34 and no_double_quote):
                return _ts(TagScanKind.NoMatch)
            i += 1
            # find the closing quote, tracking whether a `>` precedes it
            var found = -1
            var found_gt = saw_gt_in_quote
            var j = i
            while j < end:
                if bytes[j] == quote:
                    found = j
                    break
                if bytes[j] == 62:
                    found_gt = True
                j += 1
            if found < 0:
                if quote == 39:
                    return _ts(TagScanKind.EofSingleQuote)
                return _ts(TagScanKind.EofDoubleQuote)
            saw_gt_in_quote = found_gt
            i = found + 1
        else:
            var val_start = i
            while i < end and _is_unquoted_attr_byte(bytes[i]):
                i += 1
            if i == val_start:
                return _ts(TagScanKind.NoMatch)


def scan_close_tag(bytes: List[UInt8], start: Int, end: Int) -> Int:
    """Length of a closing tag `</name ws* >` at `start`, or -1."""
    if end - start < 4 or bytes[start] != 60 or bytes[start + 1] != 47:
        return -1
    var i = scan_tag_name(bytes, start + 2, end)
    if i < 0:
        return -1
    while i < end and _is_html_ws(bytes[i]):
        i += 1
    if i < end and bytes[i] == 62:
        return i + 1 - start
    return -1
