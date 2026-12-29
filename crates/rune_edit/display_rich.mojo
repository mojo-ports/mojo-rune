# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/display_map/mod.rs
# (DisplayMap, DisplaySpan, canonicalize_concealed, from_concealed, from_replacements, build),
# crates/rune-edit/src/display_map/offsets.rs (model/display offset mapping, map_range,
# for_each_mapped_range, replacement_at_display) and crates/rune-edit/src/display.rs (the
# display text, display_pills, display_soft_breaks, display_blocks, remap_lines,
# map_range_to_display, and rich_display_specs).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.8 of the rich-text port. Deviations, recorded per the port rules:
# - `RichEdit` comes from part 46.1 and has no composition, secure, concealed or replacement
#   state. `DisplayState` owns those explicit display inputs and projects the RichEdit through
#   them; it does not mutate or extend the shared RichEdit type.
# - Certified preedit hashing, display-map caching, display_to_model_stepping, nav.rs caret
#   helpers, and transform rebasing across edits are not ported (they depend on history/caret
#   state or are cache-only optimizations).
# - Rust `DisplayMap` takes `Range<usize>` pairs; here they are (start, end) tuples. Replacement
#   input is (start, end, display_len) triples.
# - Rust u32 offsets in map_range and display_soft_breaks are Int here.
# - Rust partition_point is replaced by a linear scan over the same monotone predicate. The
#   result is identical; it is a speed-only deviation.
# - The Rust build sorts with an unstable sort keyed on (start, end, is_preedit, dlen > 0).
#   The stable insertion sort preserves the same order for the canonical, non-overlapping inputs
#   exposed by DisplayState.
# - The free display_* functions retain the no-preedit, no-transform RichEdit fast path for the
#   original golden. Full observable projections of later display state live on DisplayState.
"""DisplayMap (model/display byte mapping) and the rich display accessors for RichEdit."""

from rune_core.color import Color, oklch, oklcha, parse_hex
from rune_core.tok import TextStyle
from rune_edit.blocks import count_lines
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_LINK, MARK_PILL, MARK_STRIKE, MARK_UNDERLINE, Mark
from rune_edit.rich_document import RichEdit
from rune_edit.secret import multiline_secret_mask
from rune_text_types.tt_span import Link, Span


@fieldwise_init
struct DisplaySpan(Copyable, ImplicitlyCopyable):
    """Rust `DisplaySpan`: model byte range and its display byte range (`display` empty when
    concealed)."""

    var model_start: Int
    var model_end: Int
    var display_start: Int
    var display_end: Int

    def is_concealed(self) -> Bool:
        return self.model_start < self.model_end and self.display_start == self.display_end

    def is_replacement(self) -> Bool:
        return self.model_start < self.model_end and self.display_start < self.display_end


def _floor_utf8(text: String, idx: Int) -> Int:
    """Rust floor_char_boundary: clamp to len, then step back to a UTF-8 char start."""
    var bytes = text.as_bytes()
    if idx >= len(bytes):
        return len(bytes)
    var i = max(idx, 0)
    while i > 0 and (bytes[i] & 0xC0) == 0x80:
        i -= 1
    return i


def _canonicalize_concealed(text: String, ranges: List[Tuple[Int, Int]]) -> List[Tuple[Int, Int]]:
    """Rust canonicalize_concealed: clamp to char boundaries, drop empty, sort, merge touching."""
    var n = text.byte_length()
    var kept = List[Tuple[Int, Int]]()
    for r in ranges:
        var s = _floor_utf8(text, min(r[0], n))
        var e = _floor_utf8(text, min(r[1], n))
        if s < e:
            kept.append((s, e))
    var ordered = List[Tuple[Int, Int]]()
    for r in kept:
        var pos = len(ordered)
        while pos > 0 and (ordered[pos - 1][0] > r[0] or (ordered[pos - 1][0] == r[0] and ordered[pos - 1][1] > r[1])):
            pos -= 1
        ordered.insert(pos, r)
    var merged = List[Tuple[Int, Int]]()
    for r in ordered:
        var k = len(merged)
        if k > 0 and r[0] <= merged[k - 1][1]:
            merged[k - 1] = (merged[k - 1][0], max(merged[k - 1][1], r[1]))
        else:
            merged.append(r)
    return merged^


def _pred_model(span: DisplaySpan, m: Int, end: Bool) -> Bool:
    """partition_point predicate of model_to_display_inner."""
    if end:
        return span.model_end <= m
    return span.model_end < m or (span.model_end == m and span.model_start < m)


def _pred_display(span: DisplaySpan, d: Int, start: Bool) -> Bool:
    """partition_point predicate of display_to_model_inner."""
    if start:
        return span.display_end < d or (span.display_end == d and span.display_start < d)
    return span.display_end <= d


struct _Segments(Movable):
    """Rust push_segment: merges touching display segments, emits in order."""

    var out: List[Tuple[Int, Int]]
    var has: Bool
    var ps: Int
    var pe: Int

    def __init__(out self):
        self.out = List[Tuple[Int, Int]]()
        self.has = False
        self.ps = 0
        self.pe = 0

    def push(mut self, ds: Int, de: Int):
        if ds >= de:
            return
        if self.has and self.pe == ds:
            self.pe = de
        elif self.has:
            self.out.append((self.ps, self.pe))
            self.ps = ds
            self.pe = de
        else:
            self.has = True
            self.ps = ds
            self.pe = de

    def finish(mut self) -> List[Tuple[Int, Int]]:
        if self.has:
            self.out.append((self.ps, self.pe))
            self.has = False
        return self.out.copy()


struct DisplayMap(Movable):
    """Rust `DisplayMap` without the preedit span (see the header)."""

    var model_len: Int
    var display_len: Int
    var spans: List[DisplaySpan]

    def __init__(out self, model_len: Int, display_len: Int, var spans: List[DisplaySpan]):
        self.model_len = model_len
        self.display_len = display_len
        self.spans = spans^

    @staticmethod
    def identity(length: Int) -> DisplayMap:
        """Rust `DisplayMap::identity`: no spans, offsets map 1 to 1."""
        return DisplayMap(length, length, List[DisplaySpan]())

    @staticmethod
    def from_concealed(text: String, ranges: List[Tuple[Int, Int]]) -> DisplayMap:
        """Rust `DisplayMap::from_concealed`: hidden ranges with zero display width."""
        var canon = _canonicalize_concealed(text, ranges)
        var model_len = text.byte_length()
        if len(canon) == 0:
            return DisplayMap.identity(model_len)
        var spans = List[DisplaySpan]()
        var model_pos = 0
        var disp_pos = 0
        for r in canon:
            disp_pos += r[0] - model_pos
            spans.append(DisplaySpan(r[0], r[1], disp_pos, disp_pos))
            model_pos = r[1]
        var display_len = disp_pos + (model_len - model_pos)
        return DisplayMap(model_len, display_len, spans^)

    @staticmethod
    def from_replacements(model_len: Int, replacements: List[Tuple[Int, Int, Int]]) -> DisplayMap:
        """Rust `DisplayMap::from_replacements` (no preedit): (model start, model end, display len)."""
        if len(replacements) == 0:
            return DisplayMap.identity(model_len)
        var sorted_r = List[Tuple[Int, Int, Int]]()
        for rep in replacements:
            var s = min(rep[0], model_len)
            var e = min(rep[1], model_len)
            if s > e or (s == e and rep[2] == 0):
                continue
            var pos = len(sorted_r)
            while pos > 0 and (sorted_r[pos - 1][0] > s or (sorted_r[pos - 1][0] == s and sorted_r[pos - 1][1] > e)):
                pos -= 1
            sorted_r.insert(pos, (s, e, rep[2]))
        if len(sorted_r) == 0:
            return DisplayMap.identity(model_len)
        var spans = List[DisplaySpan]()
        var model_pos = 0
        var disp_pos = 0
        for r in sorted_r:
            var rs = r[0]
            var re = r[1]
            var dlen = r[2]
            var k = len(spans)
            if dlen == 0 and k > 0 and spans[k - 1].is_concealed() and rs <= spans[k - 1].model_end:
                if re > spans[k - 1].model_end:
                    spans[k - 1].model_end = re
                    model_pos = re
                continue
            if rs < model_pos:
                if re <= model_pos and dlen == 0:
                    continue
                var trimmed_start = model_pos
                var trimmed_end = max(re, trimmed_start)
                if trimmed_start == trimmed_end and dlen == 0:
                    continue
                var d_start = disp_pos
                var d_end = d_start + dlen
                spans.append(DisplaySpan(trimmed_start, trimmed_end, d_start, d_end))
                model_pos = trimmed_end
                disp_pos = d_end
                continue
            disp_pos += rs - model_pos
            var d_start = disp_pos
            var d_end = d_start + dlen
            spans.append(DisplaySpan(rs, re, d_start, d_end))
            model_pos = re
            disp_pos = d_end
        var display_len = disp_pos + (model_len - model_pos)
        return DisplayMap(model_len, display_len, spans^)

    def is_identity(self) -> Bool:
        return len(self.spans) == 0

    def _model_to_display_inner(self, model_byte: Int, end: Bool) -> Int:
        var m = min(model_byte, self.model_len)
        var n = len(self.spans)
        if n == 0:
            return m
        var idx = 0
        while idx < n and _pred_model(self.spans[idx], m, end):
            idx += 1
        if idx < n:
            var span = self.spans[idx]
            if m > span.model_start and m < span.model_end:
                return span.display_end if end else span.display_start
            if m == span.model_start and span.model_start == span.model_end:
                return span.display_end if end else span.display_start
        if idx > 0:
            var prev = self.spans[idx - 1]
            return prev.display_end + (m - prev.model_end)
        return m

    def model_to_display(self, model_byte: Int) -> Int:
        return self._model_to_display_inner(model_byte, False)

    def model_to_display_end(self, model_byte: Int) -> Int:
        return self._model_to_display_inner(model_byte, True)

    def _display_to_model_inner(self, display_byte: Int, start: Bool) -> Int:
        var d = min(display_byte, self.display_len)
        var n = len(self.spans)
        if n == 0:
            return d
        var idx = 0
        while idx < n and _pred_display(self.spans[idx], d, start):
            idx += 1
        if idx < n:
            var span = self.spans[idx]
            if d > span.display_start and d < span.display_end:
                return span.model_start if start else span.model_end
            if d == span.display_start and span.display_start == span.display_end:
                return span.model_start if start else span.model_end
        if idx > 0:
            var prev = self.spans[idx - 1]
            return prev.model_end + (d - prev.display_end)
        return d

    def display_to_model(self, display_byte: Int) -> Int:
        return self._display_to_model_inner(display_byte, False)

    def display_to_model_start(self, display_byte: Int) -> Int:
        return self._display_to_model_inner(display_byte, True)

    def display_to_model_nearest(self, display_byte: Int) -> Int:
        var d = min(display_byte, self.display_len)
        var n = len(self.spans)
        if n == 0:
            return d
        var idx = 0
        while idx < n and self.spans[idx].display_end <= d:
            idx += 1
        if idx < n:
            var span = self.spans[idx]
            if d > span.display_start and d < span.display_end:
                if d - span.display_start < span.display_end - d:
                    return span.model_start
                return span.model_end
        return self._display_to_model_inner(d, False)

    def replacement_at_display(self, display_byte: Int) -> Optional[Tuple[Int, Int]]:
        """Model range of the replacement span whose display bytes contain `display_byte`."""
        var n = len(self.spans)
        if n == 0 or display_byte >= self.display_len:
            return None
        var idx = 0
        while idx < n and self.spans[idx].display_end <= display_byte:
            idx += 1
        if idx >= n:
            return None
        var span = self.spans[idx]
        if span.is_replacement() and span.display_start <= display_byte and display_byte < span.display_end:
            return Optional[Tuple[Int, Int]]((span.model_start, span.model_end))
        return None

    def map_range(self, start: Int, end: Int) -> List[Tuple[Int, Int]]:
        """Rust map_range: visible display segments for model range start..end, merged."""
        var seg = _Segments()
        var s = min(start, self.model_len)
        var e = min(end, self.model_len)
        if s >= e:
            return seg.finish()
        var n = len(self.spans)
        if n == 0:
            seg.push(s, e)
            return seg.finish()
        var first = 0
        while first < n:
            var sp = self.spans[first]
            var skip = sp.model_end <= s and not (sp.model_start == sp.model_end and sp.model_start == s)
            if not skip:
                break
            first += 1
        var cur = s
        for idx in range(first, n):
            var sp = self.spans[idx]
            if sp.model_start >= e:
                break
            if sp.model_start > cur:
                var seg_end = min(sp.model_start, e)
                var ds = self.model_to_display_end(cur)
                seg.push(ds, ds + (seg_end - cur))
            if sp.is_replacement() and sp.model_start < e and sp.model_end > s:
                seg.push(sp.display_start, sp.display_end)
            if sp.model_end > cur:
                cur = min(sp.model_end, e)
            if cur >= e:
                break
        if cur < e:
            var ds = self.model_to_display_end(cur)
            seg.push(ds, ds + (e - cur))
        return seg.finish()


def display_text(edit: RichEdit) -> String:
    """Rust `display().0` with no preedit and no transforms: the model text itself."""
    return String(edit.text)


def display_map(edit: RichEdit) -> DisplayMap:
    """Rust `display_map()` for a field without transforms or preedit: identity."""
    return DisplayMap.identity(edit.text.byte_length())


def map_range_to_display(edit: RichEdit, start: Int, end: Int) -> List[Tuple[Int, Int]]:
    """Rust map_range_to_display, no-preedit and no-transform branch."""
    var out = List[Tuple[Int, Int]]()
    if start >= end:
        return out^
    var s = _floor_utf8(edit.text, start)
    var e = _floor_utf8(edit.text, end)
    if s >= e:
        return out^
    out.append((s, e))
    return out^


def display_pills(edit: RichEdit) -> List[Tuple[Int, Int, String]]:
    """Rust display_pills, no-preedit and no-transform branch: pill ranges with their ids."""
    var out = List[Tuple[Int, Int, String]]()
    var n = edit.text.byte_length()
    for i in range(len(edit.marks)):
        var m = edit.marks[i].copy()
        if m.mark.kind != MARK_PILL:
            continue
        var s = _floor_utf8(edit.text, min(m.start, n))
        var e = _floor_utf8(edit.text, min(m.end, n))
        if s < e and e - s == m.end - m.start:
            out.append((s, e, m.mark.value.copy()))
    return out^


def display_soft_breaks(edit: RichEdit) -> List[Int]:
    """Rust display_soft_breaks, no-preedit and no-transform branch: the canonical stored list."""
    return edit.soft_breaks.copy()


def display_blocks(edit: RichEdit) -> List[Block]:
    """Rust display_blocks, no-preedit and no-transform branch: one block per display line."""
    var line_count = count_lines(edit.text)
    if edit.blocks.is_empty():
        return List[Block](length=line_count, fill=Block())
    return edit.blocks.to_dense(line_count)


struct RichStyle(Copyable):
    """Visual palette used by `rich_display_specs`, matching the Rust default palette."""

    var code_fg: Optional[Color]
    var code_bg: Color
    var code_block_bg: Color
    var link: Color
    var quote_bar: Color
    var marker: Optional[Color]

    def __init__(out self):
        self.code_fg = None
        self.code_bg = oklcha(Float32(0.55), Float32(0.02), Float32(260.0), Float32(0.16))
        self.code_block_bg = oklcha(Float32(0.5), Float32(0.02), Float32(260.0), Float32(0.12))
        self.link = oklch(Float32(0.68), Float32(0.16), Float32(250.0))
        self.quote_bar = oklcha(Float32(0.6), Float32(0.04), Float32(255.0), Float32(0.45))
        self.marker = None


def _canonical_replacements(
    text: String, replacements: List[Tuple[Int, Int, String]]
) -> List[Tuple[Int, Int, String]]:
    """Clamp ranges to UTF-8 boundaries, stable-sort, and drop later overlaps."""
    var candidates = List[Tuple[Int, Int, String]]()
    for r in replacements:
        var s = _floor_utf8(text, min(r[0], text.byte_length()))
        var e = _floor_utf8(text, min(r[1], text.byte_length()))
        if s < e:
            var pos = len(candidates)
            while pos > 0 and (
                candidates[pos - 1][0] > s
                or (candidates[pos - 1][0] == s and candidates[pos - 1][1] > e)
            ):
                pos -= 1
            candidates.insert(pos, (s, e, r[2].copy()))
    var out = List[Tuple[Int, Int, String]]()
    var last_end = 0
    for r in candidates:
        if len(out) == 0 or r[0] >= last_end:
            out.append((r[0], r[1], r[2].copy()))
            last_end = r[1]
    return out^


def _line_of_byte(text: String, byte: Int) -> Int:
    var bytes = text.as_bytes()
    var end = min(max(byte, 0), len(bytes))
    var lines = 0
    for i in range(end):
        if bytes[i] == 10:
            lines += 1
    return lines


def _line_start(text: String, line: Int) -> Int:
    if line <= 0:
        return 0
    var bytes = text.as_bytes()
    var seen = 0
    for i in range(len(bytes)):
        if bytes[i] == 10:
            seen += 1
            if seen == line:
                return i + 1
    return len(bytes)


def _line_end(text: String, line: Int) -> Int:
    var start = _line_start(text, line)
    var bytes = text.as_bytes()
    for i in range(start, len(bytes)):
        if bytes[i] == 10:
            return i
    return len(bytes)


def _push_transform(mut out: List[Tuple[Int, Int, String]], start: Int, end: Int, var rep: String):
    """Rust push_merged: an empty entry touching a previous empty entry extends it."""
    var n = len(out)
    if rep.byte_length() == 0 and n > 0 and out[n - 1][2].byte_length() == 0 and start <= out[n - 1][1]:
        var prev = out[n - 1]
        out[n - 1] = (prev[0], max(prev[1], end), String())
    else:
        out.append((start, end, rep^))


struct DisplayState(Movable):
    """Display projection around the 46.1 `RichEdit` value.

    `RichEdit` does not own the later TextEdit composition, secure, concealment, or replacement
    fields. Callers provide those inputs here so display behavior can be tested and consumed
    without mutating the shared document type.
    """

    var edit: RichEdit
    var preedit_on: Bool
    var preedit_text: String
    var preedit_marks: List[Mark]
    var concealed: List[Tuple[Int, Int]]
    var replacements: List[Tuple[Int, Int, String]]
    var secure: Bool
    var revealed: Bool
    var multiline: Bool

    def __init__(out self, var edit: RichEdit):
        self.edit = edit^
        self.preedit_on = False
        self.preedit_text = String()
        self.preedit_marks = List[Mark]()
        self.concealed = List[Tuple[Int, Int]]()
        self.replacements = List[Tuple[Int, Int, String]]()
        self.secure = False
        self.revealed = False
        self.multiline = False

    def set_preedit(mut self, var text: String):
        self.preedit_on = True
        self.preedit_text = text^
        self.preedit_marks = List[Mark]()

    def set_preedit_marks(mut self, var marks: List[Mark]):
        self.preedit_marks = List[Mark]()
        var rev = List[Mark]()
        while len(marks) > 0:
            rev.append(marks.pop())
        while len(rev) > 0:
            self.preedit_marks.append(rev.pop())

    def clear_preedit(mut self):
        self.preedit_on = False
        self.preedit_text = String()
        self.preedit_marks = List[Mark]()

    def set_concealed(mut self, ranges: List[Tuple[Int, Int]]):
        if self.secure:
            self.concealed = List[Tuple[Int, Int]]()
        else:
            self.concealed = _canonicalize_concealed(self.edit.text, ranges)

    def set_replacements(mut self, replacements: List[Tuple[Int, Int, String]]):
        if self.secure:
            self.replacements = List[Tuple[Int, Int, String]]()
        else:
            self.replacements = _canonical_replacements(self.edit.text, replacements)

    def set_secure(mut self, secure: Bool, multiline: Bool = False):
        self.secure = secure
        self.multiline = multiline
        if secure:
            self.revealed = False
            self.clear_preedit()
            self.concealed = List[Tuple[Int, Int]]()
            self.replacements = List[Tuple[Int, Int, String]]()

    def set_revealed(mut self, revealed: Bool):
        self.revealed = revealed

    def has_display_transforms(self) -> Bool:
        return not self.secure and (
            len(_canonicalize_concealed(self.edit.text, self.concealed)) > 0
            or len(_canonical_replacements(self.edit.text, self.replacements)) > 0
        )

    def is_direct_display(self) -> Bool:
        return not self.secure and not self.has_display_transforms() and not self.preedit_on

    def active_transforms(self) -> List[Tuple[Int, Int, String]]:
        var out = List[Tuple[Int, Int, String]]()
        if self.secure:
            return out^
        var hidden = _canonicalize_concealed(self.edit.text, self.concealed)
        var replaced = _canonical_replacements(self.edit.text, self.replacements)
        var ci = 0
        var ri = 0
        # Mirrors Rust merge_canonical_transforms: every push, from either pointer, goes through
        # _push_transform so touching empty entries merge.
        while ci < len(hidden) and ri < len(replaced):
            var c = hidden[ci]
            var r = replaced[ri]
            if c[1] <= r[0]:
                _push_transform(out, c[0], c[1], String())
                ci += 1
            elif r[1] <= c[0]:
                _push_transform(out, r[0], r[1], r[2].copy())
                ri += 1
            else:
                # Concealment wins over an overlapping replacement.
                ri += 1
        while ci < len(hidden):
            var c = hidden[ci]
            _push_transform(out, c[0], c[1], String())
            ci += 1
        while ri < len(replaced):
            var r = replaced[ri]
            _push_transform(out, r[0], r[1], r[2].copy())
            ri += 1
        return out^

    def display_plain(self) -> String:
        var out = String()
        var cur = 0
        for r in self.active_transforms():
            if r[0] > cur:
                out += String(self.edit.text[byte=cur : r[0]])
            out += r[2]
            cur = r[1]
        if cur < self.edit.text.byte_length():
            out += String(self.edit.text[byte=cur : self.edit.text.byte_length()])
        return out^

    def _push_visible_slice(self, mut out: String, start: Int, end: Int):
        var cur = start
        for r in self.active_transforms():
            if r[1] <= start:
                continue
            if r[0] >= end:
                break
            if r[0] >= start and r[1] <= end:
                if r[0] > cur:
                    out += String(self.edit.text[byte=cur : r[0]])
                out += r[2]
                cur = r[1]
            elif r[2].byte_length() == 0:
                if r[0] > cur:
                    out += String(self.edit.text[byte=cur : min(r[0], end)])
                cur = min(r[1], end)
            if cur >= end:
                break
        if cur < end:
            out += String(self.edit.text[byte=cur : end])

    def masked_display(self) -> String:
        if self.revealed:
            return self.edit.text.copy()
        if self.edit.text.byte_length() == 0:
            return String()
        if self.multiline:
            return multiline_secret_mask()
        var count = 0
        for byte in self.edit.text.as_bytes():
            if byte < 0x80 or byte >= 0xC0:
                count += 1
        var out = String()
        for _ in range(count):
            out += "•"
        return out^

    def display(self) -> Tuple[String, Optional[Tuple[Int, Int]]]:
        if self.secure:
            return (self.masked_display(), None)
        var a = min(self.edit.anchor, self.edit.focus)
        var b = max(self.edit.anchor, self.edit.focus)
        if not self.has_display_transforms():
            if self.preedit_on:
                var out = String(self.edit.text[byte=0 : a]) + self.preedit_text
                out += String(self.edit.text[byte=b : self.edit.text.byte_length()])
                return (out^, Optional[Tuple[Int, Int]]((a, a + self.preedit_text.byte_length())))
            return (self.edit.text.copy(), None)
        if self.preedit_on:
            var out = String()
            self._push_visible_slice(out, 0, a)
            var pre_start = out.byte_length()
            out += self.preedit_text
            var pre_end = out.byte_length()
            self._push_visible_slice(out, b, self.edit.text.byte_length())
            return (out^, Optional[Tuple[Int, Int]]((pre_start, pre_end)))
        return (self.display_plain(), None)

    def display_preedit_start(self) -> Int:
        var a = min(self.edit.anchor, self.edit.focus)
        if not self.has_display_transforms():
            return a
        var disp = 0
        var cur = 0
        for r in self.active_transforms():
            if r[1] <= a:
                disp += (r[0] - cur) + r[2].byte_length()
                cur = r[1]
            elif r[0] < a:
                if r[2].byte_length() == 0:
                    disp += r[0] - cur
                    cur = a
                break
            else:
                break
        return disp + (a - cur)

    def display_map(self) -> DisplayMap:
        if self.secure:
            return DisplayMap.identity(self.edit.text.byte_length())
        var a = min(self.edit.anchor, self.edit.focus)
        var b = max(self.edit.anchor, self.edit.focus)
        var raw = self.active_transforms()
        var reps = List[Tuple[Int, Int, Int]]()
        for r in raw:
            if not self.preedit_on or r[1] <= a or r[0] >= b:
                reps.append((r[0], r[1], r[2].byte_length()))
            elif r[2].byte_length() == 0:
                if r[0] < a:
                    reps.append((r[0], a, 0))
                if r[1] > b:
                    reps.append((b, r[1], 0))
        if self.preedit_on:
            reps.append((a, b, self.preedit_text.byte_length()))
        return DisplayMap.from_replacements(self.edit.text.byte_length(), reps)

    def map_range_to_display(self, start: Int, end: Int) -> List[Tuple[Int, Int]]:
        var out = List[Tuple[Int, Int]]()
        if self.secure or start >= end:
            return out^
        var s = _floor_utf8(self.edit.text, start)
        var e = _floor_utf8(self.edit.text, end)
        if s >= e:
            return out^
        if self.has_display_transforms():
            return self.display_map().map_range(s, e)
        if not self.preedit_on:
            out.append((s, e))
            return out^
        var a = min(self.edit.anchor, self.edit.focus)
        var b = max(self.edit.anchor, self.edit.focus)
        var removed = b - a
        var inserted = self.preedit_text.byte_length()
        if e <= a:
            out.append((s, e))
        elif s >= b:
            out.append((s - removed + inserted, e - removed + inserted))
        else:
            if s < a:
                out.append((s, a))
            if e > b:
                out.append((a + inserted, e - removed + inserted))
        return out^

    def display_pills(self) -> List[Tuple[Int, Int, String]]:
        var out = List[Tuple[Int, Int, String]]()
        if self.secure:
            return out^
        var map = self.display_map()
        for i in range(len(self.edit.marks)):
            var mark = self.edit.marks[i].copy()
            if mark.mark.kind != MARK_PILL:
                continue
            var s = _floor_utf8(self.edit.text, mark.start)
            var e = _floor_utf8(self.edit.text, mark.end)
            if s >= e:
                continue
            var mapped = map.map_range(s, e)
            if len(mapped) == 1 and mapped[0][1] - mapped[0][0] == mark.end - mark.start:
                out.append((mapped[0][0], mapped[0][1], mark.mark.value.copy()))
        return out^

    def display_blocks(self) -> List[Block]:
        var disp = self.display()
        var text = disp[0]
        var pre = disp[1]
        var line_count = count_lines(text)
        var model_blocks = self.edit.blocks_dense()
        if self.secure:
            return List[Block](length=line_count, fill=Block())
        if not self.has_display_transforms():
            if not self.preedit_on:
                return model_blocks^
            var a = min(self.edit.anchor, self.edit.focus)
            var b = max(self.edit.anchor, self.edit.focus)
            var line_a = _line_of_byte(self.edit.text, a)
            var line_b = max(_line_of_byte(self.edit.text, b), line_a)
            var model_lines = count_lines(self.edit.text)
            var inserted = count_lines(self.preedit_text)
            if line_a >= model_lines or (line_a == line_b and inserted == 1):
                return model_blocks^
            var range_a_empty = _line_start(self.edit.text, line_a) == _line_end(self.edit.text, line_a)
            var takes_b = line_a < line_b and range_a_empty and a == _line_start(self.edit.text, line_a) and b == _line_start(self.edit.text, line_b)
            var merged = line_b if takes_b else line_a
            var base = model_blocks[merged] if merged < len(model_blocks) else Block()
            var continuation = Block(BlockKind.Code) if base.kind == BlockKind.Code else Block()
            var out = List[Block]()
            for line in range(min(line_a, len(model_blocks))):
                out.append(model_blocks[line])
            out.append(base)
            for _ in range(inserted - 1):
                out.append(continuation)
            for line in range(min(line_b + 1, len(model_blocks)), len(model_blocks)):
                out.append(model_blocks[line])
            while len(out) < line_count:
                out.append(continuation)
            while len(out) > line_count:
                _ = out.pop()
            return out^

        var map = self.display_map()
        var a = min(self.edit.anchor, self.edit.focus)
        var b = max(self.edit.anchor, self.edit.focus)
        var line_a = _line_of_byte(self.edit.text, a)
        var line_b = max(_line_of_byte(self.edit.text, b), line_a)
        var line_start = 0
        var out = List[Block]()
        var display_line = 0
        for i in range(text.byte_length() + 1):
            if i == text.byte_length() or text.as_bytes()[i] == 10:
                var model_offset = map.display_to_model(line_start)
                var continuation = pre and pre.value()[0] < line_start and line_start <= pre.value()[1]
                if continuation:
                    model_offset = a
                var model_line = _line_of_byte(self.edit.text, model_offset)
                var takes_b = False
                if pre and line_a < line_b:
                    takes_b = _line_start(self.edit.text, line_a) == _line_end(self.edit.text, line_a) and a == _line_start(self.edit.text, line_a) and b == _line_start(self.edit.text, line_b)
                if takes_b and model_line == line_a:
                    model_line = line_b
                var blk = model_blocks[model_line] if model_line < len(model_blocks) else Block()
                if continuation and blk.kind != BlockKind.Code:
                    blk = Block()
                out.append(blk)
                display_line += 1
                line_start = i + 1
        return out^

    def display_soft_breaks(self) -> List[Int]:
        var out = List[Int]()
        if self.soft_breaks_empty() or self.secure:
            return out^
        var soft = List[Int]()
        var model_lines = count_lines(self.edit.text)
        for idx in self.edit.soft_breaks:
            if idx > 0 and idx < model_lines:
                var pos = len(soft)
                while pos > 0 and soft[pos - 1] > idx:
                    pos -= 1
                if pos == 0 or soft[pos - 1] != idx:
                    soft.insert(pos, idx)
        if len(soft) == 0 or (not self.has_display_transforms() and not self.preedit_on):
            return soft^
        var disp = self.display()
        var text = disp[0]
        var pre = disp[1]
        var map = self.display_map()
        var display_line = 0
        for i in range(text.byte_length()):
            if text.as_bytes()[i] != 10:
                continue
            display_line += 1
            if pre and pre.value()[0] <= i and i < pre.value()[1]:
                continue
            if map.replacement_at_display(i):
                continue
            var model_nl = map.display_to_model(i)
            if model_nl >= self.edit.text.byte_length() or self.edit.text.as_bytes()[model_nl] != 10:
                continue
            var model_line = _line_of_byte(self.edit.text, model_nl + 1)
            for soft_idx in soft:
                if soft_idx == model_line:
                    out.append(display_line)
                    break
        return out^

    def soft_breaks_empty(self) -> Bool:
        return len(self.edit.soft_breaks) == 0

    def remap_lines[T: ImplicitlyCopyable](self, items: List[T], default: T) -> List[T]:
        if len(items) == 0 or self.secure:
            return List[T]()
        var disp = self.display()
        var text = disp[0]
        var pre = disp[1]
        if self.has_display_transforms():
            var map = self.display_map()
            var out = List[T]()
            var line_start = 0
            for i in range(text.byte_length() + 1):
                if i == text.byte_length() or text.as_bytes()[i] == 10:
                    var model_offset = map.display_to_model(line_start)
                    if pre and pre.value()[0] < line_start and line_start <= pre.value()[1]:
                        model_offset = min(self.edit.anchor, self.edit.focus)
                    var model_line = _line_of_byte(self.edit.text, model_offset)
                    out.append(items[model_line] if model_line < len(items) else default)
                    line_start = i + 1
            return out^
        if not self.preedit_on:
            return items.copy()
        var a = min(self.edit.anchor, self.edit.focus)
        var b = max(self.edit.anchor, self.edit.focus)
        var line_a = _line_of_byte(self.edit.text, a)
        var line_b = _line_of_byte(self.edit.text, b)
        var inserted = count_lines(self.preedit_text)
        if (line_a == line_b and inserted == 1) or line_a >= len(items):
            return items.copy()
        var out = List[T]()
        for i in range(line_a + 1):
            out.append(items[i])
        for _ in range(max(inserted - 1, 0)):
            out.append(items[line_a])
        for i in range(line_b + 1, len(items)):
            out.append(items[i])
        return out^

    def rich_display_specs(
        self, base_style: TextStyle, style: RichStyle, dense_blocks: Bool = True
    ) -> Tuple[List[Span], List[Tuple[UInt32, UInt32, Optional[Color]]], List[Link], List[Block]]:
        var spans = List[Span]()
        var strikes = List[Tuple[UInt32, UInt32, Optional[Color]]]()
        var links = List[Link]()
        var blocks = List[Block]()
        if self.secure:
            return (spans^, strikes^, links^, blocks^)
        var disp = self.display()
        var text = disp[0]
        var pre = disp[1]
        var model_blocks = self.edit.blocks_dense()
        if len(model_blocks) > 0 or dense_blocks:
            blocks = self.display_blocks()
            var line_start = 0
            var line_idx = 0
            for i in range(text.byte_length() + 1):
                if i == text.byte_length() or text.as_bytes()[i] == 10:
                    var line_end = i
                    if line_start < line_end and line_idx < len(blocks):
                        var block = blocks[line_idx]
                        var span = Span(line_start, line_end)
                        if block.kind == BlockKind.Code:
                            span.mono = True
                            span.color = style.code_fg
                        elif block.kind == BlockKind.Heading:
                            var weight = min(max(base_style.weight + Float32(250.0), Float32(600.0)), Float32(900.0))
                            span.weight = Optional[Float32](weight)
                            var scale: Float32 = Float32(0.92)
                            if block.level == 1:
                                scale = Float32(1.5)
                            elif block.level == 2:
                                scale = Float32(1.3)
                            elif block.level == 3:
                                scale = Float32(1.15)
                            elif block.level == 4:
                                scale = Float32(1.05)
                            elif block.level == 5:
                                scale = Float32(1.0)
                            var size = base_style.size * scale
                            span.size = Optional[Float32](Float32(Int(size + Float32(0.5))))
                        if span.mono or span.weight:
                            spans.append(span^)
                    line_start = i + 1
                    line_idx += 1
        elif dense_blocks:
            blocks = List[Block](length=count_lines(text), fill=Block())
        if len(self.edit.marks) > 0:
            var map = self.display_map()
            for pass_idx in range(2):
                for i in range(len(self.edit.marks)):
                    var mr = self.edit.marks[i].copy()
                    if (pass_idx == 0 and mr.mark.kind == MARK_LINK) or (pass_idx == 1 and mr.mark.kind != MARK_LINK):
                        continue
                    var model_start = _floor_utf8(self.edit.text, mr.start)
                    var model_end = _floor_utf8(self.edit.text, mr.end)
                    for r in map.map_range(model_start, model_end):
                        if r[0] >= r[1]:
                            continue
                        var span = Span(r[0], r[1])
                        if mr.mark.kind == MARK_BOLD:
                            span.weight = Optional[Float32](min(max(base_style.weight + Float32(250.0), Float32(600.0)), Float32(900.0)))
                            spans.append(span^)
                        elif mr.mark.kind == MARK_ITALIC:
                            span.italic = True
                            spans.append(span^)
                        elif mr.mark.kind == MARK_UNDERLINE:
                            span.underline = Optional[Color](Color.TRANSPARENT())
                            spans.append(span^)
                        elif mr.mark.kind == MARK_STRIKE:
                            strikes.append((UInt32(r[0]), UInt32(r[1]), Optional[Color]()))
                        elif mr.mark.kind == MARK_CODE:
                            span.mono = True
                            span.color = style.code_fg
                            span.bg = Optional[Color](style.code_bg)
                            span.bg_pad = Float32(2.0)
                            spans.append(span^)
                        elif mr.mark.kind == MARK_COLOR:
                            var color = parse_hex(mr.mark.value)
                            if color:
                                span.color = color
                                spans.append(span^)
                        elif mr.mark.kind == MARK_LINK:
                            span.color = Optional[Color](style.link)
                            span.underline = Optional[Color](style.link.alpha(Float32(0.65)))
                            spans.append(span^)
                            links.append(Link(r[0], r[1], mr.mark.value.copy()))
        if pre and pre.value()[0] < pre.value()[1]:
            var ps = pre.value()[0]
            var pe = pre.value()[1]
            for mark_idx in range(len(self.preedit_marks)):
                var mark = self.preedit_marks[mark_idx].copy()
                var span = Span(ps, pe)
                if mark.kind == MARK_BOLD:
                    span.weight = Optional[Float32](min(max(base_style.weight + Float32(250.0), Float32(600.0)), Float32(900.0)))
                    spans.append(span^)
                elif mark.kind == MARK_ITALIC:
                    span.italic = True
                    spans.append(span^)
                elif mark.kind == MARK_UNDERLINE:
                    span.underline = Optional[Color](Color.TRANSPARENT())
                    spans.append(span^)
                elif mark.kind == MARK_STRIKE:
                    strikes.append((UInt32(ps), UInt32(pe), Optional[Color]()))
                elif mark.kind == MARK_CODE:
                    span.mono = True
                    span.color = style.code_fg
                    span.bg = Optional[Color](style.code_bg)
                    span.bg_pad = Float32(2.0)
                    spans.append(span^)
                elif mark.kind == MARK_COLOR:
                    var color = parse_hex(mark.value)
                    if color:
                        span.color = color
                        spans.append(span^)
                elif mark.kind == MARK_LINK:
                    span.color = Optional[Color](style.link)
                    span.underline = Optional[Color](style.link.alpha(Float32(0.65)))
                    spans.append(span^)
                    links.append(Link(ps, pe, mark.value.copy()))
        if not dense_blocks and len(blocks) > 0:
            var all_paragraph = True
            for block in blocks:
                if block.kind != BlockKind.Paragraph:
                    all_paragraph = False
            if all_paragraph:
                blocks = List[Block]()
        return (spans^, strikes^, links^, blocks^)

    def rich_display_specs_for_el(
        self, base_style: TextStyle, style: RichStyle
    ) -> Tuple[List[Span], List[Tuple[UInt32, UInt32, Optional[Color]]], List[Link], List[Block]]:
        return self.rich_display_specs(base_style, style, False)
