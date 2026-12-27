# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/line.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Line splitting, column-aware tab cursor, and CommonMark block-start matchers."""

from rune_markdown.md_types import SpanLine
from rune_markdown.md_util import (
    MAX_LABEL_CHARS,
    find_line_ending,
    is_ascii_digit,
    is_blank_slice,
    is_space_or_tab,
    tab_stop,
    trim_span,
    utf8_len_at,
)


@fieldwise_init
struct RawLine(Copyable, ImplicitlyCopyable):
    """`start..content_end` excludes the line ending; `end` is just after it (or EOF)."""

    var start: Int
    var content_end: Int
    var end: Int


def split_lines(bytes: List[UInt8]) -> List[RawLine]:
    """Splits into CommonMark section 2.1 lines terminated by `\\n`, `\\r\\n` or `\\r`."""
    var lines = List[RawLine]()
    var n = len(bytes)
    var pos = 0
    while pos < n:
        var start = pos
        var j = find_line_ending(bytes, start)
        var content_end = j
        var end: Int
        if j < n:
            if bytes[j] == 13 and j + 1 < n and bytes[j + 1] == 10:
                end = j + 2
            else:
                end = j + 1
        else:
            end = j
        pos = end
        lines.append(RawLine(start, content_end, end))
    return lines^


@fieldwise_init
struct Cursor(Copyable, ImplicitlyCopyable):
    """Position within a line, tracking partial consumption of a tab stop (CommonMark 2.2)."""

    var pos: Int
    var content_end: Int
    var col: Int
    var partial_tab: Int

    @staticmethod
    def from_line(line: RawLine) -> Cursor:
        return Cursor(line.start, line.content_end, 0, 0)

    def is_blank(self, bytes: List[UInt8]) -> Bool:
        return is_blank_slice(bytes, self.pos, self.content_end)

    def indent(self, bytes: List[UInt8]) -> Int:
        var cols = self.partial_tab
        var i = self.pos
        var c = self.col + self.partial_tab
        while i < self.content_end:
            var b = bytes[i]
            if b == 32:
                cols += 1
                c += 1
                i += 1
            elif b == 9:
                var nxt = tab_stop(c)
                cols += nxt - c
                c = nxt
                i += 1
            else:
                break
        return cols

    def skip_spaces_up_to(mut self, bytes: List[UInt8], max_cols: Int) -> Int:
        var skipped = 0
        while skipped < max_cols:
            if self.partial_tab > 0:
                var take = min(self.partial_tab, max_cols - skipped)
                self.partial_tab -= take
                self.col += take
                skipped += take
                continue
            if self.pos >= self.content_end:
                break
            var b = bytes[self.pos]
            if b == 32:
                self.pos += 1
                self.col += 1
                skipped += 1
            elif b == 9:
                var nxt = tab_stop(self.col)
                var width = nxt - self.col
                self.pos += 1
                var want = max_cols - skipped
                if width <= want:
                    self.col = nxt
                    skipped += width
                else:
                    self.col += want
                    self.partial_tab = width - want
                    skipped += want
            else:
                break
        return skipped

    def skip_all_spaces(mut self, bytes: List[UInt8]):
        if self.partial_tab > 0:
            self.col += self.partial_tab
            self.partial_tab = 0
        while self.pos < self.content_end:
            var b = bytes[self.pos]
            if b == 32:
                self.pos += 1
                self.col += 1
            elif b == 9:
                self.col = tab_stop(self.col)
                self.pos += 1
            else:
                break

    def advance_ascii(mut self, count: Int):
        self.pos += count
        self.col += count

    def virtual_spaces(self) -> Int:
        return min(self.partial_tab, 255)


struct FenceOpen(Copyable, Movable):
    var ch: UInt8
    var length: Int
    var indent: Int
    var info_start: Int
    var info_end: Int
    var fence_start: Int
    var ok: Bool

    def __init__(out self):
        self.ch = 0
        self.length = 0
        self.indent = 0
        self.info_start = 0
        self.info_end = 0
        self.fence_start = 0
        self.ok = False


struct ListMarker(Copyable, Movable):
    var ok: Bool
    var ordered: Bool
    var start: Int
    var delimiter: UInt8
    var marker_start: Int
    var padding: Int
    var rest_blank: Bool
    var next: Cursor

    def __init__(out self):
        self.ok = False
        self.ordered = False
        self.start = 0
        self.delimiter = 0
        self.marker_start = 0
        self.padding = 0
        self.rest_blank = False
        self.next = Cursor(0, 0, 0, 0)


def match_blockquote(bytes: List[UInt8], cursor: Cursor) -> Optional[Cursor]:
    if cursor.indent(bytes) > 3:
        return None
    var c = cursor
    c.skip_all_spaces(bytes)
    if c.pos >= c.content_end or bytes[c.pos] != 62:
        return None
    c.advance_ascii(1)
    _ = c.skip_spaces_up_to(bytes, 1)
    return c


def match_thematic_break(bytes: List[UInt8], cursor: Cursor) -> Bool:
    if cursor.indent(bytes) > 3:
        return False
    var c = cursor
    c.skip_all_spaces(bytes)
    if c.pos >= c.content_end:
        return False
    var ch = bytes[c.pos]
    if ch != 42 and ch != 45 and ch != 95:
        return False
    var count = 0
    for k in range(c.pos, c.content_end):
        var b = bytes[k]
        if b == ch:
            count += 1
        elif not is_space_or_tab(b):
            return False
    return count >= 3


struct AtxMatch(Copyable, Movable):
    var ok: Bool
    var level: Int
    var line: SpanLine
    var hash_start: Int

    def __init__(out self):
        self.ok = False
        self.level = 0
        self.line = SpanLine(0, 0, 0)
        self.hash_start = 0


def match_atx_heading(bytes: List[UInt8], cursor: Cursor, nl_end: Int) -> AtxMatch:
    var res = AtxMatch()
    if cursor.indent(bytes) > 3:
        return res^
    var c = cursor
    c.skip_all_spaces(bytes)
    var hash_start = c.pos
    var count = 0
    while c.pos + count < c.content_end and bytes[c.pos + count] == 35:
        count += 1
    if count < 1 or count > 6:
        return res^
    c.advance_ascii(count)
    if c.pos < c.content_end and not is_space_or_tab(bytes[c.pos]):
        return res^
    var st = trim_span(bytes, c.pos, c.content_end)
    var start = st[0]
    var end = st[1]
    var tail = end
    while tail > start and bytes[tail - 1] == 35:
        tail -= 1
    if tail < end and (tail == start or is_space_or_tab(bytes[tail - 1])):
        end = tail
        while end > start and is_space_or_tab(bytes[end - 1]):
            end -= 1
    res.ok = True
    res.level = count
    res.line = SpanLine(start, end, nl_end)
    res.hash_start = hash_start
    return res^


def match_setext_underline(bytes: List[UInt8], cursor: Cursor) -> Int:
    """Returns heading level 1 (`=`) or 2 (`-`), 0 when not an underline."""
    if cursor.indent(bytes) > 3:
        return 0
    var c = cursor
    c.skip_all_spaces(bytes)
    if c.pos >= c.content_end:
        return 0
    var ch = bytes[c.pos]
    var level: Int
    if ch == 61:
        level = 1
    elif ch == 45:
        level = 2
    else:
        return 0
    var i = c.pos
    while i < c.content_end and bytes[i] == ch:
        i += 1
    if is_blank_slice(bytes, i, c.content_end):
        return level
    return 0


def match_code_fence_open(bytes: List[UInt8], cursor: Cursor) -> FenceOpen:
    var res = FenceOpen()
    var indent = cursor.indent(bytes)
    if indent > 3:
        return res^
    var c = cursor
    c.skip_all_spaces(bytes)
    var fence_start = c.pos
    if c.pos >= c.content_end:
        return res^
    var ch = bytes[c.pos]
    if ch != 96 and ch != 126:
        return res^
    var length = 0
    while c.pos + length < c.content_end and bytes[c.pos + length] == ch:
        length += 1
    if length < 3:
        return res^
    var st = trim_span(bytes, c.pos + length, c.content_end)
    if ch == 96:
        for k in range(st[0], st[1]):
            if bytes[k] == 96:
                return res^
    res.ok = True
    res.ch = ch
    res.length = length
    res.indent = indent
    res.info_start = st[0]
    res.info_end = st[1]
    res.fence_start = fence_start
    return res^


def match_code_fence_close(bytes: List[UInt8], cursor: Cursor, fence_char: UInt8, fence_len: Int) -> Bool:
    if cursor.indent(bytes) > 3:
        return False
    var c = cursor
    c.skip_all_spaces(bytes)
    var count = 0
    while c.pos + count < c.content_end and bytes[c.pos + count] == fence_char:
        count += 1
    return count >= fence_len and is_blank_slice(bytes, c.pos + count, c.content_end)


def match_list_marker(bytes: List[UInt8], cursor: Cursor) -> ListMarker:
    var res = ListMarker()
    var base_indent = cursor.indent(bytes)
    if base_indent > 3:
        return res^
    var c = cursor
    c.skip_all_spaces(bytes)
    var marker_start = c.pos
    if c.pos >= c.content_end:
        return res^
    var ordered: Bool
    var start = 0
    var delimiter: UInt8
    var marker_width: Int
    var b0 = bytes[c.pos]
    if b0 == 45 or b0 == 43 or b0 == 42:
        c.advance_ascii(1)
        ordered = False
        delimiter = b0
        marker_width = 1
    elif is_ascii_digit(b0):
        var digits = 0
        var value = 0
        while c.pos + digits < c.content_end and digits < 9 and is_ascii_digit(bytes[c.pos + digits]):
            value = value * 10 + Int(bytes[c.pos + digits] - 48)
            digits += 1
        if digits == 0 or c.pos + digits >= c.content_end:
            return res^
        var delim = bytes[c.pos + digits]
        if delim != 46 and delim != 41:
            return res^
        c.advance_ascii(digits + 1)
        ordered = True
        start = value
        delimiter = delim
        marker_width = digits + 1
    else:
        return res^
    var rest_blank = c.is_blank(bytes)
    if not rest_blank and not is_space_or_tab(bytes[c.pos]):
        return res^
    var spaces = c.indent(bytes)
    var padding: Int
    var consume: Int
    if rest_blank or spaces >= 5:
        padding = base_indent + marker_width + 1
        consume = 1
    else:
        padding = base_indent + marker_width + spaces
        consume = spaces
    if not rest_blank:
        _ = c.skip_spaces_up_to(bytes, consume)
    res.ok = True
    res.ordered = ordered
    res.start = start
    res.delimiter = delimiter
    res.marker_start = marker_start
    res.padding = padding
    res.rest_blank = rest_blank
    res.next = c
    return res^


struct FootnoteMatch(Copyable, Movable):
    var ok: Bool
    var label_start: Int
    var label_end: Int
    var def_start: Int
    var next: Cursor

    def __init__(out self):
        self.ok = False
        self.label_start = 0
        self.label_end = 0
        self.def_start = 0
        self.next = Cursor(0, 0, 0, 0)


def match_footnote_def(bytes: List[UInt8], cursor: Cursor) -> FootnoteMatch:
    var res = FootnoteMatch()
    if cursor.indent(bytes) > 3:
        return res^
    var c = cursor
    c.skip_all_spaces(bytes)
    var def_start = c.pos
    if c.pos + 4 > c.content_end or bytes[c.pos] != 91 or bytes[c.pos + 1] != 94:
        return res^
    var label_start = c.pos + 2
    var i = label_start
    var chars = 0
    while i < c.content_end:
        var b = bytes[i]
        if b == 93:
            break
        if is_space_or_tab(b) or b == 91 or b == 94:
            return res^
        chars += 1
        if chars > MAX_LABEL_CHARS:
            return res^
        i += utf8_len_at(bytes, i)
    if i == label_start or i + 1 >= c.content_end or bytes[i] != 93 or bytes[i + 1] != 58:
        return res^
    var after_colon = i + 2
    c.col += chars + 4
    c.pos = after_colon
    _ = c.skip_spaces_up_to(bytes, 1)
    res.ok = True
    res.label_start = label_start
    res.label_end = i
    res.def_start = def_start
    res.next = c
    return res^
