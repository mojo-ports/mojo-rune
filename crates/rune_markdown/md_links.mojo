# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/links.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline link destination/title parsing and reference link label validation."""

from rune_markdown.md_scan import FailCache
from rune_markdown.md_util import MAX_LABEL_CHARS, is_ascii_punct, is_ascii_ws, utf8_len_at


struct ParsedInlineLink(Copyable, Movable):
    var ok: Bool
    var dest_start: Int
    var dest_end: Int
    var title_start: Int
    var title_end: Int
    var has_title: Bool
    var end: Int

    def __init__(out self):
        self.ok = False
        self.dest_start = 0
        self.dest_end = 0
        self.title_start = 0
        self.title_end = 0
        self.has_title = False
        self.end = 0


def parse_inline_link(bytes: List[UInt8], open_paren: Int, end: Int, mut cache: FailCache) -> ParsedInlineLink:
    """Parses an inline link tail `(dest "title")` at `bytes[open_paren] == '('`."""
    var res = ParsedInlineLink()
    if open_paren < cache.no_close_paren or open_paren >= end or bytes[open_paren] != 40:
        return res^
    var i = open_paren + 1
    while i < end and is_ascii_ws(bytes[i]):
        i += 1
    if i >= end:
        cache.no_close_paren = end
        return res^
    if bytes[i] == 41:
        res.ok = True
        res.dest_start = i
        res.dest_end = i
        res.title_start = i
        res.title_end = i
        res.has_title = False
        res.end = i + 1
        return res^

    var saw_close_paren = False
    var dest_start: Int
    var dest_end: Int
    var after_dest: Int
    if bytes[i] == 60:
        if i < cache.no_link_angle_close or i < cache.no_angle_close:
            return res^
        var saw_escaped_gt = False
        var j = i + 1
        while j < end:
            var b = bytes[j]
            if b == 62:
                break
            if b == 60 or b == 10 or b == 13:
                return res^
            if b == 92 and j + 1 < end and is_ascii_punct(bytes[j + 1]):
                if bytes[j + 1] == 41:
                    saw_close_paren = True
                elif bytes[j + 1] == 62:
                    saw_escaped_gt = True
                j += 2
            elif b == 41:
                saw_close_paren = True
                j += 1
            else:
                j += 1
        if j >= end:
            cache.no_link_angle_close = end
            if not saw_escaped_gt:
                cache.no_angle_close = end
            return res^
        dest_start = i + 1
        dest_end = j
        after_dest = j + 1
    else:
        var j = i
        var parens = 0
        while j < end:
            var b = bytes[j]
            if b <= 0x20 or b == 0x7F:
                break
            if b == 92 and j + 1 < end and is_ascii_punct(bytes[j + 1]):
                if bytes[j + 1] == 41:
                    saw_close_paren = True
                j += 2
            elif b == 40:
                parens += 1
                if parens > 32:
                    return res^
                j += 1
            elif b == 41:
                saw_close_paren = True
                if parens == 0:
                    break
                parens -= 1
                j += 1
            else:
                j += 1
        if j == i or parens != 0:
            return res^
        dest_start = i
        dest_end = j
        after_dest = j

    i = after_dest
    var ws_start = i
    while i < end and is_ascii_ws(bytes[i]):
        i += 1
    var had_ws = i > ws_start
    if i >= end:
        if not saw_close_paren:
            cache.no_close_paren = end
        return res^
    if bytes[i] == 41:
        res.ok = True
        res.dest_start = dest_start
        res.dest_end = dest_end
        res.title_start = i
        res.title_end = i
        res.has_title = False
        res.end = i + 1
        return res^
    if (not had_ws) or not (bytes[i] == 34 or bytes[i] == 39 or bytes[i] == 40):
        return res^

    var open_b = bytes[i]
    var close_b = open_b
    if open_b == 40:
        close_b = 41
    if (
        (close_b == 39 and i < cache.no_single_quote)
        or (close_b == 34 and i < cache.no_double_quote)
        or (close_b == 41 and i < cache.no_close_paren)
    ):
        return res^
    var title_start = i + 1
    var j = title_start
    while j < end:
        var b = bytes[j]
        if b == close_b:
            break
        if open_b == 40 and b == 40:
            return res^
        if b == 92 and j + 1 < end and is_ascii_punct(bytes[j + 1]):
            if bytes[j + 1] == 41:
                saw_close_paren = True
            j += 2
        else:
            if b == 41:
                saw_close_paren = True
            j += 1
    if j >= end:
        if close_b == 39:
            cache.no_single_quote = end
        elif close_b == 34:
            cache.no_double_quote = end
        elif not saw_close_paren:
            cache.no_close_paren = end
        return res^
    var title_end = j
    i = j + 1
    while i < end and is_ascii_ws(bytes[i]):
        i += 1
    if i >= end:
        if not saw_close_paren:
            cache.no_close_paren = end
        return res^
    if bytes[i] != 41:
        return res^
    res.ok = True
    res.dest_start = dest_start
    res.dest_end = dest_end
    res.title_start = title_start
    res.title_end = title_end
    res.has_title = True
    res.end = i + 1
    return res^


struct LabelScan(Copyable, Movable):
    var ok: Bool
    var inner_start: Int
    var inner_end: Int
    var total_end: Int

    def __init__(out self):
        self.ok = False
        self.inner_start = 0
        self.inner_end = 0
        self.total_end = 0


def parse_link_label(bytes: List[UInt8], open_bracket: Int, end: Int, mut cache: FailCache) -> LabelScan:
    var res = LabelScan()
    if open_bracket < cache.no_close_bracket or open_bracket >= end or bytes[open_bracket] != 91:
        return res^
    var inner_start = open_bracket + 1
    var i = inner_start
    var chars = 0
    while i < end:
        var b = bytes[i]
        if b == 93:
            res.ok = True
            res.inner_start = inner_start
            res.inner_end = i
            res.total_end = i + 1
            return res^
        if b == 91:
            return res^
        if b == 92 and i + 1 < end and is_ascii_punct(bytes[i + 1]):
            chars += 2
            if chars > MAX_LABEL_CHARS:
                return res^
            i += 2
            continue
        if b < 0x80:
            i += 1
        else:
            i += utf8_len_at(bytes, i)
        chars += 1
        if chars > MAX_LABEL_CHARS:
            return res^
    cache.no_close_bracket = end
    return res^


def is_valid_raw_label(bytes: List[UInt8], start: Int, end: Int) -> Bool:
    """True if `bytes[start..end]` is a valid label body (at most 999 chars, no unescaped
    `[` or `]`)."""
    if end - start > MAX_LABEL_CHARS * 4:
        return False
    var i = start
    var chars = 0
    while i < end:
        var b = bytes[i]
        if b == 91 or b == 93:
            return False
        if b == 92 and i + 1 < end and is_ascii_punct(bytes[i + 1]):
            chars += 2
            if chars > MAX_LABEL_CHARS:
                return False
            i += 2
            continue
        if b < 0x80:
            i += 1
        else:
            i += utf8_len_at(bytes, i)
        chars += 1
        if chars > MAX_LABEL_CHARS:
            return False
    return True


def is_valid_raw_label_str(raw: String) -> Bool:
    var b = List[UInt8](raw.as_bytes())
    return is_valid_raw_label(b, 0, len(b))


struct FootnoteLabel(Copyable, Movable):
    var ok: Bool
    var start: Int
    var end: Int

    def __init__(out self):
        self.ok = False
        self.start = 0
        self.end = 0


def extract_footnote_label(bytes: List[UInt8], start: Int, end: Int) -> FootnoteLabel:
    """Returns the label range if `bytes[start..end]` is `^label` with 1..=999 valid characters."""
    var res = FootnoteLabel()
    if start >= end or bytes[start] != 94:
        return res^
    var ls = start + 1
    if ls >= end or end - ls > MAX_LABEL_CHARS * 4:
        return res^
    var i = ls
    var chars = 0
    while i < end:
        var b = bytes[i]
        if b < 0x80:
            if b == 32 or b == 9 or b == 10 or b == 13 or b == 91 or b == 93 or b == 94:
                return res^
            i += 1
        else:
            i += utf8_len_at(bytes, i)
        chars += 1
        if chars > MAX_LABEL_CHARS:
            return res^
    res.ok = True
    res.start = ls
    res.end = end
    return res^
