# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/edit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Span-tracking TOML document supporting surgical, format-preserving edits.

Paths are List[String]; Option<usize>/Option<(usize,usize)> use -1 / Optional. Byte-slice work
uses Span[UInt8]; Rust's String::replace_range on the removal paths is `erase`/`replace_range`
over a List[UInt8]."""

from rune_toml.toml_error import TSpan, TomlError, TomlErrorKind
from rune_toml.toml_parser import ParseOptions, parse_indexed
from rune_toml.toml_span import InlineTableSpan, SpanIndex
from rune_toml.toml_value import Value, ValueKind, values_identical
from rune_toml.toml_writer import format_kv_line, format_table_section, format_value, validate_value, write_dotted_key

comptime Bytes = Span[mut=False, UInt8, _]


def text(b: Bytes, s: Int, e: Int) -> String:
    return String(unsafe_from_utf8=b[s:e])


def is_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9


def skip_ws(bytes: Bytes, start: Int, limit: Int) -> Int:
    var i = start
    while i < limit and is_ws(bytes[i]):
        i += 1
    return i


def is_blank_line(bytes: Bytes, start: Int, end: Int) -> Bool:
    for i in range(start, end):
        var b = bytes[i]
        if not (b == 32 or b == 9 or b == 13 or b == 10):
            return False
    return True


def next_line_end(bytes: Bytes, start: Int, limit: Int) -> Int:
    for i in range(start, limit):
        if bytes[i] == 10:
            return i + 1
    return limit


def line_end_before(bytes: Bytes, start: Int, limit: Int) -> Int:
    var i = start
    while i < limit and bytes[i] != 13 and bytes[i] != 10:
        i += 1
    return i


def rposition_nl(bytes: Bytes, start: Int, end: Int) -> Int:
    """Absolute index of the last '\\n' in [start, end), or -1."""
    var i = end - 1
    while i >= start:
        if bytes[i] == 10:
            return i
        i -= 1
    return -1


def starts_with_at(bytes: Bytes, at: Int, limit: Int, pat: String) -> Bool:
    var p = pat.as_bytes()
    if at + len(p) > limit:
        return False
    for i in range(len(p)):
        if bytes[at + i] != p[i]:
            return False
    return True


def contains_hash_or_nl(bytes: Bytes, start: Int, end: Int) -> Bool:
    for i in range(start, end):
        if bytes[i] == 35 or bytes[i] == 10:
            return True
    return False


def find_comma_uncommented(bytes: Bytes, start: Int, end: Int) -> Int:
    var i = start
    while i < end:
        if bytes[i] == 44:
            return i
        if bytes[i] == 35:
            i = next_line_end(bytes, i + 1, end)
        else:
            i += 1
    return -1


def find_same_line_comma(bytes: Bytes, start: Int, limit: Int) -> Int:
    var i = skip_ws(bytes, start, limit)
    if i < limit and bytes[i] == 44:
        return i
    return -1


def consume_tail(bytes: Bytes, start: Int, limit: Int, include_eol: Bool) -> Int:
    var i = skip_ws(bytes, start, limit)
    if i < limit and bytes[i] == 44:
        i = skip_ws(bytes, i + 1, limit)
    if i < limit and bytes[i] == 35:
        i = line_end_before(bytes, i, limit)
    if include_eol and starts_with_at(bytes, i, limit, "\r\n"):
        return i + 2
    if include_eol and starts_with_at(bytes, i, limit, "\n"):
        return i + 1
    return i


def inline_sole_removal_range(bytes: Bytes, close: Int, curr: TSpan) -> Tuple[Int, Int]:
    var nl = rposition_nl(bytes, 1, curr.start)
    if nl >= 0:
        return (nl + 1, consume_tail(bytes, curr.end, close, True))
    return (1, consume_tail(bytes, curr.end, close, False))


def inline_last_removal_range(bytes: Bytes, prev_end: Int, curr: TSpan, close: Int) -> Tuple[Int, Int]:
    var nl = rposition_nl(bytes, prev_end, curr.start)
    if nl >= 0:
        return (nl + 1, consume_tail(bytes, curr.end, close, True))
    var comma = find_same_line_comma(bytes, curr.end, close)
    if comma >= 0:
        var end = skip_ws(bytes, comma + 1, close)
        if end < close and bytes[end] == 35:
            end = line_end_before(bytes, end, close)
        return (curr.start, end)
    var start = find_comma_uncommented(bytes, prev_end, curr.start)
    if start < 0:
        start = prev_end
    var after = skip_ws(bytes, curr.end, close)
    var end2 = curr.end
    if after < close and bytes[after] == 35:
        end2 = line_end_before(bytes, after, close)
    return (start, end2)


def trailing_comma_range(bytes: Bytes, after_end: Int, close: Int) -> Optional[Tuple[Int, Int]]:
    var comma = find_comma_uncommented(bytes, after_end, close)
    if comma < 0:
        return None
    var after = skip_ws(bytes, comma + 1, close)
    var ends_line = after == close or starts_with_at(bytes, after, close, "\n") or starts_with_at(bytes, after, close, "\r\n")
    if ends_line:
        var nl = rposition_nl(bytes, after_end, comma)
        var line_start = nl + 1 if nl >= 0 else after_end
        var all_ws = True
        for i in range(line_start, comma):
            if not is_ws(bytes[i]):
                all_ws = False
        if all_ws:
            var eol_end = after
            if starts_with_at(bytes, after, close, "\r\n"):
                eol_end = after + 2
            elif starts_with_at(bytes, after, close, "\n"):
                eol_end = after + 1
            return (line_start, eol_end)
    return (comma, after)


def erase_range(mut t: List[UInt8], a: Int, b: Int):
    var out = List[UInt8](capacity=len(t))
    for i in range(len(t)):
        if i < a or i >= b:
            out.append(t[i])
    t = out^


def splice_inline_group(source: Bytes, it: InlineTableSpan, positions: List[Int]) -> String:
    var open = it.open_brace
    var table = List[UInt8](source[open : it.close_brace + 1])
    var close = it.close_brace - open
    var prev_removed = len(it.entries)
    var next_kept = -1
    var pi = len(positions) - 1
    while pi >= 0:
        var pos = positions[pi]
        pi -= 1
        var next_start: Int
        if pos + 1 < prev_removed:
            next_start = it.entries[pos + 1].start - open
        else:
            next_start = next_kept
        var curr = TSpan(it.entries[pos].start - open, it.entries[pos].end - open)
        if next_start >= 0:
            erase_range(table, curr.start, next_start)
            close -= next_start - curr.start
        elif pos == 0 and not contains_hash_or_nl(table, 1, close):
            table = List[UInt8]()
            table.append(123)
            table.append(125)
            close = 1
        else:
            var r: Tuple[Int, Int]
            if pos > 0:
                r = inline_last_removal_range(table, it.entries[pos - 1].end - open, curr, close)
            else:
                r = inline_sole_removal_range(table, close, curr)
            var tc = trailing_comma_range(table, r[1], close)
            if tc:
                var t2 = tc.value().copy()
                erase_range(table, t2[0], t2[1])
                close -= t2[1] - t2[0]
            erase_range(table, r[0], r[1])
            close -= r[1] - r[0]
        next_kept = curr.start if next_start >= 0 else -1
        prev_removed = pos
    return String(unsafe_from_utf8=table)


def inline_empty_insert_edit(source: Bytes, open: Int, close: Int, pair: String, eol: String) -> Tuple[Int, Int, String]:
    var nl = rposition_nl(source, open + 1, close)
    if nl < 0:
        return (close, close, String(eol, "    ", pair, eol))
    var close_line = nl + 1
    var pos = next_line_end(source, open + 1, close_line)
    var has_indent = False
    var comment_indent = String()
    while pos < close_line:
        var end = next_line_end(source, pos, close_line)
        var ws = skip_ws(source, pos, end)
        if ws < end and source[ws] == 35:
            comment_indent = text(source, pos, ws)
            has_indent = True
        pos = end
    if has_indent:
        return (close_line, close_line, String(comment_indent, pair, eol))
    return (close_line, close_line, String(text(source, close_line, close), "    ", pair, eol))


def inline_append_edit(source: Bytes, it: InlineTableSpan, pair: String, eol: String) -> Tuple[Int, Int, String]:
    var last = it.entries[len(it.entries) - 1].copy()
    var trailing_comma = find_same_line_comma(source, last.end, it.close_brace)
    var has_nl = False
    for i in range(it.open_brace, it.close_brace + 1):
        if source[i] == 10:
            has_nl = True
    if not has_nl:
        if trailing_comma >= 0:
            return (trailing_comma + 1, trailing_comma + 1, String(" ", pair, ","))
        return (last.end, last.end, String(", ", pair))
    var indent = String("    ")
    var nl = rposition_nl(source, it.open_brace, last.start)
    if nl >= 0:
        var line = nl + 1
        indent = text(source, line, skip_ws(source, line, last.start))
    if trailing_comma >= 0:
        var end = line_end_before(source, trailing_comma + 1, it.close_brace)
        return (end, end, String(eol, indent, pair, ","))
    var end2 = line_end_before(source, last.end, it.close_brace)
    return (last.end, end2, String(",", text(source, last.end, end2), eol, indent, pair))


def root_insert_pos(source: Bytes, index: SpanIndex) -> Tuple[Int, Bool]:
    var limit = len(source)
    if len(index.sections) > 1 and index.sections[1].has_header_line:
        limit = index.sections[1].header_line.start
    var pos = 0
    var saw_comment = False
    while pos < limit:
        var end = next_line_end(source, pos, limit)
        if is_blank_line(source, pos, end):
            if saw_comment:
                var next_blank = end < limit and is_blank_line(source, end, next_line_end(source, end, limit))
                return (end, end < len(source) and not next_blank)
        else:
            saw_comment = True
        pos = end
    if saw_comment:
        return (limit, False)
    return (0, False)


def detect_eol(source: String) -> String:
    var b = source.as_bytes()
    for i in range(len(b) - 1):
        if b[i] == 13 and b[i + 1] == 10:
            return "\r\n"
    return "\n"


def ends_with(source: Bytes, end: Int, pat: String) -> Bool:
    """source[..end] ends with pat."""
    var p = pat.as_bytes()
    if end < len(p):
        return False
    for i in range(len(p)):
        if source[end - len(p) + i] != p[i]:
            return False
    return True


def prepend_eol_if_needed(source: Bytes, insert_at: Int, eol: String, line: String) -> String:
    if insert_at > 0 and source[insert_at - 1] != 10:
        return String(eol, line)
    return line


def push_section_sep(mut out: String, source: Bytes, eol: String):
    var n = len(source)
    if n == 0 or ends_with(source, n, "\r\n\r\n") or ends_with(source, n, "\n\n"):
        return
    if ends_with(source, n, "\n"):
        out += eol
    else:
        out += eol
        out += eol


def expand_section_removal(source: Bytes, start_in: Int, end_in: Int) -> Tuple[Int, Int]:
    var start = start_in
    var end = end_in
    var n = len(source)
    var preceded_by_blank = start == 0 or ends_with(source, start, "\r\n\r\n") or ends_with(source, start, "\n\n")
    if preceded_by_blank:
        if starts_with_at(source, end, n, "\r\n"):
            end += 2
        elif starts_with_at(source, end, n, "\n"):
            end += 1
    if end == n:
        if ends_with(source, start, "\r\n\r\n"):
            start -= 2
        elif ends_with(source, start, "\n\n"):
            start -= 1
    return (start, end)


def sort_ranges(mut r: List[Tuple[Int, Int]]):
    """Stable insertion sort by start."""
    for i in range(1, len(r)):
        var j = i
        while j > 0 and r[j - 1][0] > r[j][0]:
            var tmp = r[j - 1]
            r[j - 1] = r[j]
            r[j] = tmp
            j -= 1


def merge_adjacent(var ranges: List[Tuple[Int, Int]]) -> List[Tuple[Int, Int]]:
    sort_ranges(ranges)
    var merged = List[Tuple[Int, Int]]()
    for r in ranges:
        if len(merged) > 0 and r[0] <= merged[len(merged) - 1][1]:
            var last = merged[len(merged) - 1]
            merged[len(merged) - 1] = (last[0], max(last[1], r[1]))
        else:
            merged.append(r)
    return merged^


def remove_ranges(source: Bytes, var ranges: List[Tuple[Int, Int]]) -> String:
    sort_ranges(ranges)
    var out = List[UInt8]()
    var cursor = 0
    for r in ranges:
        if r[0] > cursor:
            for i in range(cursor, r[0]):
                out.append(source[i])
        if r[1] > cursor:
            cursor = r[1]
    if cursor < len(source):
        for i in range(cursor, len(source)):
            out.append(source[i])
    return String(unsafe_from_utf8=out)


struct DocumentMut(Copyable):
    var source: String
    var root: Value
    var index: SpanIndex

    def __init__(out self) raises TomlError:
        var r = parse_indexed("", ParseOptions.default())
        self.source = String()
        self.root = r[0].copy()
        self.index = r[1].copy()

    @staticmethod
    def parse(input: String) raises TomlError -> Self:
        var r = parse_indexed(input, ParseOptions.default())
        var d = Self()
        d.source = input
        d.root = r[0].copy()
        d.index = r[1].copy()
        return d^

    def as_str(self) -> String:
        return self.source

    def as_value(self) -> Value:
        return self.root.copy()

    def get(self, path: List[String]) -> Optional[Value]:
        return self.root.get_path(path)

    def get_key(self, key: String) -> Optional[Value]:
        return self.root.get(key)

    def contains(self, path: List[String]) -> Bool:
        return Bool(self.root.get_path(path))

    def set(mut self, path: List[String], var value: Value) raises TomlError -> Bool:
        return self.set_inner(path, value^, False)[0]

    def set_inline(mut self, path: List[String], var value: Value) raises TomlError -> Bool:
        return self.set_inner(path, value^, True)[0]

    def insert(mut self, path: List[String], var value: Value) raises TomlError -> Optional[Value]:
        return self.set_inner(path, value^, False)[1].copy()

    def insert_inline(mut self, path: List[String], var value: Value) raises TomlError -> Optional[Value]:
        return self.set_inner(path, value^, True)[1].copy()

    def remove(mut self, path: List[String]) raises TomlError -> Optional[Value]:
        if len(path) == 0:
            raise TomlError.synthetic(TomlErrorKind.InvalidPath)
        var prev_o = self.root.get_path(path)
        if not prev_o:
            return None
        var prev = prev_o.take()

        var entry_idx = self.find_entry(path)
        if entry_idx >= 0:
            var pi_idx = self.index.entries[entry_idx].parent_inline_idx
            var pi_pos = self.index.entries[entry_idx].parent_inline_pos
            var has_line = self.index.entries[entry_idx].has_line_span
            var line_span = self.index.entries[entry_idx].line_span.copy()
            if pi_idx >= 0:
                self.remove_inline_positions(pi_idx, [pi_pos])
                return prev^
            if has_line:
                self.apply_replace(line_span.start, line_span.end, "")
                return prev^

        var parent = List[String](path[: len(path) - 1])
        var it_idx = self.find_enclosing_inline(parent)
        if it_idx >= 0:
            var positions = List[Int]()
            for e in self.index.entries:
                if e.parent_inline_idx == it_idx and self.index.path_starts_with(e.path, path):
                    positions.append(e.parent_inline_pos)
            if len(positions) > 0:
                self.remove_inline_positions(it_idx, positions)
                return prev^

        var removed_sections = List[Int]()
        var raw_sections = List[Tuple[Int, Int]]()
        for idx in range(len(self.index.sections)):
            ref sec = self.index.sections[idx]
            if sec.has_header_line and self.index.path_starts_with(sec.path, path):
                removed_sections.append(idx)
                raw_sections.append((sec.header_line.start, sec.last_entry_end))
        var ranges = List[Tuple[Int, Int]]()
        var sb = self.source.as_bytes()
        for r in merge_adjacent(raw_sections^):
            ranges.append(expand_section_removal(sb, r[0], r[1]))
        for e in self.index.entries:
            if e.has_line_span and self.index.path_starts_with(e.path, path):
                var in_removed = False
                if e.section_idx >= 0:
                    for rs in removed_sections:
                        if rs == e.section_idx:
                            in_removed = True
                if not in_removed:
                    ranges.append((e.line_span.start, e.line_span.end))
        if len(ranges) == 0:
            raise TomlError.synthetic(TomlErrorKind.UnsupportedEdit)
        var nxt = remove_ranges(sb, ranges^)
        var parsed: Tuple[Value, SpanIndex]
        try:
            parsed = parse_indexed(nxt, ParseOptions.default())
        except:
            raise TomlError.synthetic(TomlErrorKind.UnsupportedEdit)
        if parsed[0].get_path(path):
            raise TomlError.synthetic(TomlErrorKind.UnsupportedEdit)
        self.source = nxt^
        self.root = parsed[0].copy()
        self.index = parsed[1].copy()
        return prev^

    def set_inner(mut self, path: List[String], var value: Value, inline: Bool) raises TomlError -> Tuple[Bool, Optional[Value]]:
        if len(path) == 0:
            raise TomlError.synthetic(TomlErrorKind.InvalidPath)
        validate_value(value)
        var existing = self.root.get_path(path)
        if existing:
            var ex = existing.take()
            if values_identical(ex, value):
                return (False, Optional[Value](ex^))
            var prev = ex.copy()
            var entry_idx = self.find_entry(path)
            if entry_idx >= 0:
                var in_inline = self.index.entries[entry_idx].parent_inline_idx >= 0
                var val_span = self.index.entries[entry_idx].val_span.copy()
                var keep_inline = inline or in_inline or value.kind != ValueKind.Table or self.find_inline_table(path) >= 0
                if keep_inline:
                    var formatted = format_value(value)
                    self.apply_replace(val_span.start, val_span.end, formatted)
                    return (True, Optional[Value](prev^))
            var staged = self.copy()
            _ = staged.remove(path)
            staged.insert_new(path, value^, inline)
            self = staged^
            return (True, Optional[Value](prev^))
        self.insert_new(path, value^, inline)
        return (True, Optional[Value](None))

    def insert_new(mut self, path: List[String], var value: Value, inline: Bool) raises TomlError:
        for depth in range(1, len(path)):
            var anc = self.root.get_path(List[String](path[:depth]))
            if anc and anc.value().kind != ValueKind.Table:
                raise TomlError.synthetic(TomlErrorKind.NotATable)
        var eol = detect_eol(self.source)
        var parent = List[String](path[: len(path) - 1])
        var leaf = path[len(path) - 1]
        var sb = List[UInt8](self.source.as_bytes())

        var it_idx = self.find_enclosing_inline(parent)
        if it_idx >= 0:
            ref it = self.index.inline_tables[it_idx]
            var rel = List[String](path[self.index.path_len(it.path) :])
            var pair = String()
            write_dotted_key(pair, rel)
            pair += " = "
            pair += format_value(value)
            if len(it.entries) == 0:
                var open = it.open_brace
                var close = it.close_brace
                var e: Tuple[Int, Int, String]
                if not contains_hash_or_nl(sb, open + 1, close):
                    e = (open, close + 1, String("{ ", pair, " }"))
                else:
                    e = inline_empty_insert_edit(sb, open, close, pair, eol)
                self.apply_replace(e[0], e[1], e[2])
                return
            var e2 = inline_append_edit(sb, it, pair, eol)
            self.apply_replace(e2[0], e2[1], e2[2])
            return

        if not inline and value.kind == ValueKind.Table:
            var section_text = format_table_section(path, value, eol)
            var block = String()
            push_section_sep(block, sb, eol)
            block += section_text
            var end = len(sb)
            self.apply_replace(end, end, block)
            return

        var sec_idx = self.find_section(parent)
        if sec_idx >= 0:
            var insert_at: Int
            var append_blank = False
            if sec_idx == 0 and self.index.sections[0].last_entry_end == 0 and len(sb) > 0:
                var r = root_insert_pos(sb, self.index)
                insert_at = r[0]
                append_blank = r[1]
            else:
                insert_at = self.index.sections[sec_idx].last_entry_end
            var line = format_kv_line([leaf], value, eol)
            var txt = prepend_eol_if_needed(sb, insert_at, eol, line)
            if append_blank:
                txt += eol
            self.apply_replace(insert_at, insert_at, txt)
            return

        if self.root.get_path(parent):
            var ds = self.find_last_dotted_sibling(parent)
            if ds:
                var d = ds.value().copy()
                var rel2 = List[String](path[d[1] :])
                var line2 = format_kv_line(rel2, value, eol)
                var txt2 = prepend_eol_if_needed(sb, d[0], eol, line2)
                self.apply_replace(d[0], d[0], txt2)
                return

        var block2 = String()
        push_section_sep(block2, sb, eol)
        block2 += "["
        write_dotted_key(block2, parent)
        block2 += "]"
        block2 += eol
        block2 += format_kv_line([leaf], value, eol)
        var end2 = len(sb)
        self.apply_replace(end2, end2, block2)

    def find_entry(self, path: List[String]) -> Int:
        for i in range(len(self.index.entries)):
            if self.index.path_eq(self.index.entries[i].path, path):
                return i
        return -1

    def find_inline_table(self, path: List[String]) -> Int:
        for i in range(len(self.index.inline_tables)):
            if self.index.path_eq(self.index.inline_tables[i].path, path):
                return i
        return -1

    def find_enclosing_inline(self, parent: List[String]) -> Int:
        var best = -1
        var best_len = 0
        for idx in range(len(self.index.inline_tables)):
            ref it = self.index.inline_tables[idx]
            var it_len = self.index.path_len(it.path)
            if not it.path.is_empty() and self.index.path_is_prefix(it.path, parent):
                if best < 0 or it_len > best_len:
                    best = idx
                    best_len = it_len
        return best

    def find_section(self, path: List[String]) -> Int:
        for i in range(len(self.index.sections)):
            if not self.index.sections[i].in_aot and self.index.path_eq(self.index.sections[i].path, path):
                return i
        return -1

    def find_last_dotted_sibling(self, parent: List[String]) -> Optional[Tuple[Int, Int]]:
        var best = Optional[Tuple[Int, Int]](None)
        for e in self.index.entries:
            if not e.has_line_span or e.section_idx < 0:
                continue
            var sec_len = self.index.path_len(self.index.sections[e.section_idx].path)
            if sec_len < len(parent) and self.index.path_starts_with(e.path, parent):
                best = (e.line_span.end, sec_len)
        return best

    def remove_inline_positions(mut self, it_idx: Int, positions: List[Int]) raises TomlError:
        var open = self.index.inline_tables[it_idx].open_brace
        var close = self.index.inline_tables[it_idx].close_brace
        var tbl = splice_inline_group(self.source.as_bytes(), self.index.inline_tables[it_idx], positions)
        self.apply_replace(open, close + 1, tbl)

    def apply_replace(mut self, start: Int, end: Int, replacement: String) raises TomlError:
        var sb = self.source.as_bytes()
        var nxt = String(text(sb, 0, start), replacement, text(sb, end, len(sb)))
        self.commit(nxt^)

    def commit(mut self, var next_source: String) raises TomlError:
        var r = parse_indexed(next_source, ParseOptions.default())
        self.source = next_source^
        self.root = r[0].copy()
        self.index = r[1].copy()
