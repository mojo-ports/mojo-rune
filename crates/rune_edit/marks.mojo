# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/model.rs (Mark,
# MarkRange), crates/rune-edit/src/marks/normalize.rs (normalize_marks, the strip and merge
# passes, resolve_overlapping_marks) and crates/rune-edit/src/html/color.rs (normalize_hex).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.4 of the rich-text port. Deviations, recorded per the port rules:
# - Mark is one struct with a kind index (Rust kind_order 0..=7) and a value string for
#   Link (URL), Pill (id) and Color (lowercase #rrggbb). Rust's enum variants map to kinds
#   Bold 0, Italic 1, Underline 2, Strike 3, Code 4, Link 5, Pill 6, Color 7.
# - Marks are Movable, not Copyable; call .copy() where Rust clones.
# - normalize_marks is a pure function over a list and returns the canonical list. Rust does
#   it in place with thread-local scratch buffers. Those buffers and the epoch and hook
#   bookkeeping are performance-only and are not ported.
# - The canonical-form fast path (marks_are_canonical) is not ported. Rust returns early
#   when the marks are already canonical. The full pass is idempotent, so the result is the
#   same. Speed-only deviation.
# - resolve_overlapping_marks uses a linear scan for the top active mark instead of a lazy
#   max-heap. The top is the same (maximum of (orig, local) among active entries), so the
#   output is the same, but the cost is O(events * marks) rather than O(M log M).
# - Strip passes run on byte offsets of LF lines (as in Rust) and use the BlockRun list
#   from blocks.mojo.
"""Inline marks: kinds, ranges, hex colour normalisation and canonical normalisation."""

from rune_edit.blocks import BlockRun
from rune_edit.html_export import BlockKind


comptime MARK_BOLD: Int = 0
comptime MARK_ITALIC: Int = 1
comptime MARK_UNDERLINE: Int = 2
comptime MARK_STRIKE: Int = 3
comptime MARK_CODE: Int = 4
comptime MARK_LINK: Int = 5
comptime MARK_PILL: Int = 6
comptime MARK_COLOR: Int = 7


struct Mark(Movable):
    """Rust `Mark`: `kind` is the kind order (0..=7); `value` is the URL, pill id or colour hex."""

    var kind: Int
    var value: String

    def __init__(out self, kind: Int, var value: String = String("")):
        self.kind = kind
        self.value = value^

    def copy(self) -> Mark:
        return Mark(self.kind, self.value.copy())

    def same(self, other: Mark) -> Bool:
        """Rust `PartialEq` on Mark: same kind and same value."""
        return self.kind == other.kind and self.value == other.value

    def same_kind(self, other: Mark) -> Bool:
        return self.kind == other.kind


struct MarkRange(Movable):
    """Rust `MarkRange`: byte range `start..end` carrying a mark."""

    var start: Int
    var end: Int
    var mark: Mark

    def __init__(out self, start: Int, end: Int, var mark: Mark):
        self.start = start
        self.end = end
        self.mark = mark^

    def copy(self) -> MarkRange:
        return MarkRange(self.start, self.end, self.mark.copy())


def same_marks(a: List[MarkRange], b: List[MarkRange]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].start != b[i].start or a[i].end != b[i].end or not a[i].mark.same(b[i].mark):
            return False
    return True


def normalize_hex(raw: String) -> Optional[String]:
    """Rust normalize_hex: trim, require `#`, 3 or 6 hex digits, lowercase, expand 3 to 6."""
    var s = raw.strip()
    var bytes = s.as_bytes()
    if len(bytes) == 0 or bytes[0] != 35:
        return None
    var digits = List[UInt8]()
    for i in range(1, len(bytes)):
        digits.append(bytes[i])
    for d in digits:
        var is_hex = (d >= 48 and d <= 57) or (d >= 97 and d <= 102) or (d >= 65 and d <= 70)
        if not is_hex:
            return None
    if len(digits) != 3 and len(digits) != 6:
        return None
    var repeat = 2 if len(digits) == 3 else 1
    var out = String("#")
    for d in digits:
        var lower = d + 32 if d >= 65 and d <= 90 else d
        for _ in range(repeat):
            out += String(chr(Int(lower)))
    return Optional[String](out)


def _floor_boundary(bytes: Span[UInt8, _], idx: Int) -> Int:
    """Rust floor_char_boundary on UTF-8 bytes: clamp to len, then step back to a char start."""
    if idx >= len(bytes):
        return len(bytes)
    var i = idx
    while i > 0 and (bytes[i] & 0xC0) == 0x80:
        i -= 1
    return i


struct _Frag(Movable):
    """Work item: one piece of an input mark, with its original index for overlap tie-breaks."""

    var orig: Int
    var start: Int
    var end: Int
    var mark: Mark

    def __init__(out self, orig: Int, start: Int, end: Int, var mark: Mark):
        self.orig = orig
        self.start = start
        self.end = end
        self.mark = mark^


def _key_less(a: _Frag, b: _Frag) -> Bool:
    """Rust sort key (kind, start, end, orig)."""
    if a.mark.kind != b.mark.kind:
        return a.mark.kind < b.mark.kind
    if a.start != b.start:
        return a.start < b.start
    if a.end != b.end:
        return a.end < b.end
    return a.orig < b.orig


def _strip_ranges(runs: List[BlockRun], text: String, mut out_all: List[Tuple[Int, Int]], mut out_bold: List[Tuple[Int, Int]]):
    """Line byte ranges for Code and Rule (both lists) and Heading (bold only) lines."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    var stop_line = 0
    for r in runs:
        if r.block.kind == BlockKind.Code or r.block.kind == BlockKind.Rule or r.block.kind == BlockKind.Heading:
            stop_line = r.end
    var line_start = 0
    var idx = 0
    var ri = 0
    while idx < stop_line:
        while ri < len(runs) and runs[ri].end <= idx:
            ri += 1
        var kind = BlockKind.Paragraph
        if ri < len(runs) and runs[ri].start <= idx:
            kind = runs[ri].block.kind
        var nl = -1
        for j in range(line_start, n):
            if bytes[j] == 10:
                nl = j
                break
        var line_end = n
        if nl >= 0:
            line_end = nl + 1
        if kind == BlockKind.Code or kind == BlockKind.Rule:
            out_all.append((line_start, line_end))
            out_bold.append((line_start, line_end))
        elif kind == BlockKind.Heading:
            out_bold.append((line_start, line_end))
        if nl < 0:
            break
        line_start = nl + 1
        idx += 1


def _pill_has_newline(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    for i in range(start, end):
        if bytes[i] == 10:
            return True
    return False


def normalize_marks(text: String, marks: List[MarkRange], allowed: Int, runs: List[BlockRun]) -> List[MarkRange]:
    """Rust normalize_marks: filter by the allowed-kind mask, clamp, normalise colours, strip
    marks from Code and Rule lines (and Bold from Heading lines), then sort, resolve overlaps and
    merge into canonical disjoint ranges."""
    var out = List[MarkRange]()
    if len(marks) == 0:
        return out^
    var bytes = text.as_bytes()
    var len_text = len(bytes)
    var has_strip = False
    for r in runs:
        if r.block.kind == BlockKind.Code or r.block.kind == BlockKind.Rule or r.block.kind == BlockKind.Heading:
            has_strip = True

    # 1. Filter, clamp and normalise colours.
    var work = List[_Frag]()
    for mi in range(len(marks)):
        ref m = marks[mi]
        var k = m.mark.kind
        if (allowed >> k) & 1 == 0:
            continue
        var start = _floor_boundary(bytes, m.start)
        var end = _floor_boundary(bytes, m.end)
        if start >= end or end > len_text:
            continue
        var value = m.mark.value.copy()
        if k == MARK_COLOR:
            var norm = normalize_hex(m.mark.value)
            if not norm:
                continue
            value = norm.value().copy()
        work.append(_Frag(len(work), start, end, Mark(k, value^)))
    if len(work) == 0:
        return out^

    # 2. Strip Code and Rule lines (all marks) and Heading lines (Bold only).
    if has_strip:
        var strip_all = List[Tuple[Int, Int]]()
        var strip_bold = List[Tuple[Int, Int]]()
        _strip_ranges(runs, text, strip_all, strip_bold)
        if len(strip_bold) > 0:
            var aux = List[_Frag]()
            for fi in range(len(work)):
                ref f = work[fi]
                var excluded_is_bold = f.mark.kind == MARK_BOLD
                var start = f.start
                for i in range(len(strip_bold) if excluded_is_bold else len(strip_all)):
                    var cr_start = strip_bold[i][0] if excluded_is_bold else strip_all[i][0]
                    var cr_end = strip_bold[i][1] if excluded_is_bold else strip_all[i][1]
                    if cr_end <= start:
                        continue
                    if cr_start >= f.end:
                        break
                    if start < cr_start:
                        aux.append(_Frag(f.orig, start, cr_start, f.mark.copy()))
                    start = max(start, cr_end)
                if start < f.end:
                    aux.append(_Frag(f.orig, start, f.end, f.mark.copy()))
            work = aux^
            if len(work) == 0:
                return out^

    # 3. Sort by (kind, start, end, orig) with insertion sort on indices.
    var perm = List[Int]()
    for i in range(len(work)):
        var pos = len(perm)
        while pos > 0 and _key_less(work[i], work[perm[pos - 1]]):
            pos -= 1
        perm.insert(pos, i)

    # 4. Per kind: pills, overlapping links and colours, or coalesced booleans and disjoint runs.
    var run_start = 0
    while run_start < len(perm):
        var kind = work[perm[run_start]].mark.kind
        var run_end = run_start + 1
        while run_end < len(perm) and work[perm[run_end]].mark.kind == kind:
            run_end += 1
        var overlap = False
        for j in range(run_start, run_end - 1):
            if work[perm[j + 1]].start < work[perm[j]].end:
                overlap = True
        if kind == MARK_PILL:
            var end = 0
            for j in range(run_start, run_end):
                ref f = work[perm[j]]
                if f.start >= end and not _pill_has_newline(bytes, f.start, f.end):
                    end = f.end
                    out.append(MarkRange(f.start, f.end, f.mark.copy()))
        elif (kind == MARK_LINK or kind == MARK_COLOR) and overlap:
            _resolve_overlapping(work, perm, run_start, run_end, out)
        else:
            var cur_start = work[perm[run_start]].start
            var cur_end = work[perm[run_start]].end
            var cur_mark = work[perm[run_start]].mark.copy()
            for j in range(run_start + 1, run_end):
                ref f = work[perm[j]]
                if f.mark.same(cur_mark) and f.start <= cur_end:
                    cur_end = max(cur_end, f.end)
                else:
                    out.append(MarkRange(cur_start, cur_end, cur_mark^))
                    cur_start = f.start
                    cur_end = f.end
                    cur_mark = f.mark.copy()
            out.append(MarkRange(cur_start, cur_end, cur_mark^))
        run_start = run_end

    # 5. Sort the merged output by (start, end, kind) and keep it canonical.
    var sorted_out = List[MarkRange]()
    for oi in range(len(out)):
        ref m = out[oi]
        var pos = len(sorted_out)
        while pos > 0 and _range_less(m, sorted_out[pos - 1]):
            pos -= 1
        sorted_out.insert(pos, m.copy())
    return sorted_out^


def _range_less(a: MarkRange, b: MarkRange) -> Bool:
    if a.start != b.start:
        return a.start < b.start
    if a.end != b.end:
        return a.end < b.end
    return a.mark.kind < b.mark.kind


def _resolve_overlapping(
    work: List[_Frag],
    perm: List[Int],
    run_start: Int,
    run_end: Int,
    mut out: List[MarkRange],
):
    """Rust resolve_overlapping_marks for one kind run. The later original entry wins where
    ranges overlap. Adjacent equal values merge into one range."""
    var n = run_end - run_start
    # Events are (position, is_start, local). Insertion sort by position keeps the sweep order.
    var ev_pos = List[Int]()
    var ev_start = List[Bool]()
    var ev_local = List[Int]()
    for local in range(n):
        ref f = work[perm[run_start + local]]
        if f.start < f.end:
            var pos = len(ev_pos)
            while pos > 0 and ev_pos[pos - 1] > f.start:
                pos -= 1
            ev_pos.insert(pos, f.start)
            ev_start.insert(pos, True)
            ev_local.insert(pos, local)
            var pos2 = len(ev_pos)
            while pos2 > 0 and ev_pos[pos2 - 1] > f.end:
                pos2 -= 1
            ev_pos.insert(pos2, f.end)
            ev_start.insert(pos2, False)
            ev_local.insert(pos2, local)
    if len(ev_pos) == 0:
        return
    var active = List[Bool](length=n, fill=False)
    var last_top = -1
    var prev_pos = ev_pos[0]
    var ei = 0
    while ei < len(ev_pos):
        var pos = ev_pos[ei]
        if pos > prev_pos:
            var top = -1
            for local in range(n):
                if active[local]:
                    if top < 0:
                        top = local
                    else:
                        ref a = work[perm[run_start + local]]
                        ref b = work[perm[run_start + top]]
                        if a.orig > b.orig or (a.orig == b.orig and local > top):
                            top = local
            if top >= 0:
                var extends = last_top >= 0 and (
                    last_top == top
                    or work[perm[run_start + last_top]].mark.same(work[perm[run_start + top]].mark)
                )
                if extends and len(out) > 0:
                    out[len(out) - 1].end = pos
                else:
                    out.append(
                        MarkRange(prev_pos, pos, work[perm[run_start + top]].mark.copy())
                    )
                last_top = top
            else:
                last_top = -1
        while ei < len(ev_pos) and ev_pos[ei] == pos:
            active[ev_local[ei]] = ev_start[ei]
            ei += 1
        prev_pos = pos
