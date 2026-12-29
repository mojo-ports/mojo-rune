# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks.rs (has_mark,
# range_has_mark, mark_matches, selection_all_headings, prepare_mark, set_mark, remove_mark,
# toggle_mark, set_link, set_color), crates/rune-edit/src/marks/block.rs (selected_line_range)
# and the line helpers in crates/rune-edit/src/lib.rs (line_of_byte, line_range).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Part 46.5 of the rich-text port. Deviations, recorded per the port rules:
# - Pill snapping (snap_to_pills in set_selection) and undo history are not ported. The golden
#   uses no pill marks, so snapping is a no-op in Rust as well.
# - range_has_mark for Bold on a document with headings uses the reference walk from
#   marks/has_mark_tests.rs (reference_range_has_bold), not the linear-time walk in marks.rs.
#   The Mojo walk visits each LF line once; upstream's test asserts the two are equal.
# - Free functions over RichEdit, not methods, to keep marks.mojo and rich_document.mojo free of
#   import cycles. Every change goes through RichEdit.set_marks (which runs the same sync).
"""Selection-based inline mark operations: query, set, remove, toggle, link and colour."""

from rune_edit.html_export import BlockKind
from rune_edit.marks import (
    MARK_BOLD,
    MARK_COLOR,
    MARK_LINK,
    MARK_PILL,
    Mark,
    MarkRange,
    normalize_hex,
)
from rune_edit.rich_document import RichEdit


def _line_of_byte(text: String, byte: Int) -> Int:
    var bytes = text.as_bytes()
    var target = min(max(byte, 0), len(bytes))
    var n = 0
    for i in range(target):
        if bytes[i] == 10:
            n += 1
    return n


def _line_range(text: String, line_idx: Int) -> Tuple[Int, Int]:
    """Byte range of 0-based line `line_idx`, excluding the LF. Past the last line: (len, len)."""
    var bytes = text.as_bytes()
    var cur = 0
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 10:
            if cur == line_idx:
                return (start, i)
            start = i + 1
            cur += 1
    if cur == line_idx:
        return (start, len(bytes))
    return (len(bytes), len(bytes))


def _selected_line_range(edit: RichEdit) -> Tuple[Int, Int]:
    var rng = edit.range()
    var a = rng[0]
    var b = rng[1]
    var first = _line_of_byte(edit.text, a)
    var last = _line_of_byte(edit.text, b)
    var bytes = edit.text.as_bytes()
    if b > a and bytes[b - 1] == 10:
        last = _line_of_byte(edit.text, b - 1)
    return (first, max(last, first))


def _selection_all_headings(edit: RichEdit) -> Bool:
    if edit.blocks.is_empty():
        return False
    var lines = _selected_line_range(edit)
    for i in range(lines[0], lines[1] + 1):
        if edit.blocks.get(i).kind != BlockKind.Heading:
            return False
    return True


def mark_matches(present: Mark, query: Mark) -> Bool:
    """Rust mark_matches: an empty Link or Color query matches any of that kind."""
    if present.kind == MARK_LINK and query.kind == MARK_LINK and query.value.byte_length() == 0:
        return True
    if present.kind == MARK_COLOR and query.kind == MARK_COLOR:
        if query.value.byte_length() == 0:
            return True
        if present.value == query.value:
            return True
        var norm = normalize_hex(query.value)
        return norm and norm.value() == present.value
    return present.same(query)


def _reference_range_has_bold(edit: RichEdit, a: Int, b: Int) -> Bool:
    """Rust reference_range_has_bold: one forward walk over the LF lines covering a..b."""
    var bytes = edit.text.as_bytes()
    var first = _line_of_byte(edit.text, a)
    var last = _line_of_byte(edit.text, b - 1)
    # Start byte of line `first`, then walk forward one line at a time (linear overall).
    var line_start = 0
    var cur = 0
    for i in range(len(bytes)):
        if cur == first:
            break
        if bytes[i] == 10:
            cur += 1
            line_start = i + 1
    for idx in range(first, last + 1):
        var line_end = line_start
        while line_end < len(bytes) and bytes[line_end] != 10:
            line_end += 1
        if edit.blocks.get(idx).kind != BlockKind.Heading:
            var sub_s = max(line_start, a)
            var sub_e = min(line_end, b)
            if sub_s < sub_e:
                var covered = False
                for i in range(len(edit.marks)):
                    ref m = edit.marks[i]
                    if m.mark.kind == MARK_BOLD and m.start <= sub_s and sub_e <= m.end:
                        covered = True
                        break
                if not covered:
                    return False
        line_start = line_end + 1
    return edit.allows_mark(Mark(MARK_BOLD))


def range_has_mark(edit: RichEdit, a: Int, b: Int, mark: Mark) -> Bool:
    """Whether `mark` covers the whole selection `a..b`."""
    if a >= b:
        return False
    if mark.kind == MARK_BOLD and edit.blocks.contains_kind(BlockKind.Heading):
        return _reference_range_has_bold(edit, a, b)
    for i in range(len(edit.marks)):
        ref m = edit.marks[i]
        if m.start <= a and mark_matches(m.mark, mark) and b <= m.end:
            return True
    return False


def _active_caret_marks(edit: RichEdit, at: Int) -> List[Mark]:
    var out = List[Mark]()
    var line = _line_of_byte(edit.text, at)
    var kind = edit.blocks.get(line).kind
    if kind == BlockKind.Code or kind == BlockKind.Rule:
        return out^
    if (
        edit.typing_armed and edit.typing_anchor == edit.anchor
        and edit.typing_focus == edit.focus
    ):
        for i in range(len(edit.typing_marks)):
            out.append(edit.typing_marks[i].copy())
    else:
        out = edit.inherited_marks_at(at)
    var heading_bold = kind == BlockKind.Heading and edit.allows_mark(Mark(MARK_BOLD))
    var has_bold = False
    for i in range(len(out)):
        if out[i].kind == MARK_BOLD:
            has_bold = True
            break
    if heading_bold and not has_bold:
        var with_bold = List[Mark]()
        with_bold.append(Mark(MARK_BOLD))
        for i in range(len(out)):
            with_bold.append(out[i].copy())
        out = with_bold^
    return out^


def _edit_typing_style(mut edit: RichEdit, mark: Mark, operation: Int):
    var line = _line_of_byte(edit.text, edit.anchor)
    var block_kind = edit.blocks.get(line).kind
    if block_kind == BlockKind.Code or block_kind == BlockKind.Rule:
        return
    var active = _active_caret_marks(edit, edit.anchor)
    if block_kind == BlockKind.Heading:
        var without_bold = List[Mark]()
        for i in range(len(active)):
            if active[i].kind != MARK_BOLD:
                without_bold.append(active[i].copy())
        active = without_bold^
    var found = -1
    for i in range(len(active)):
        if active[i].same_kind(mark):
            found = i
            break
    if operation == 0:
        if found >= 0:
            active[found] = mark.copy()
        else:
            active.append(mark.copy())
    elif operation == 1:
        var kept = List[Mark]()
        for i in range(len(active)):
            if not active[i].same_kind(mark):
                kept.append(active[i].copy())
        active = kept^
    else:
        var empty_query = (
            (mark.kind == MARK_LINK or mark.kind == MARK_COLOR)
            and mark.value.byte_length() == 0
        )
        var empty_color = mark.kind == MARK_COLOR and mark.value.byte_length() == 0
        if found >= 0:
            var remove_current = active[found].same(mark) or empty_query
            var toggled = List[Mark]()
            for i in range(len(active)):
                if i == found:
                    if not remove_current:
                        toggled.append(mark.copy())
                else:
                    toggled.append(active[i].copy())
            active = toggled^
        elif not empty_color and mark.kind != MARK_LINK and mark.kind != MARK_PILL:
            active.append(mark.copy())
        elif mark.kind == MARK_LINK and mark.value.byte_length() > 0:
            active.append(mark.copy())
    edit.typing_armed = True
    edit.typing_anchor = edit.anchor
    edit.typing_focus = edit.focus
    edit.typing_marks = active^


def has_mark(edit: RichEdit, mark: Mark) -> Bool:
    """Whether a mark is active at a caret or covers the whole non-empty selection."""
    var rng = edit.range()
    if rng[0] == rng[1]:
        var active = _active_caret_marks(edit, rng[0])
        for i in range(len(active)):
            if mark_matches(active[i], mark):
                return True
        return False
    return range_has_mark(edit, rng[0], rng[1], mark)


def active_marks(edit: RichEdit) -> List[Mark]:
    """Rust active_marks: caret typing/inherited marks or marks covering the selection."""
    var out = List[Mark]()
    var rng = edit.range()
    var a = rng[0]
    var b = rng[1]
    if a == b:
        return _active_caret_marks(edit, a)
    var has_heading_bold = (
        edit.allows_mark(Mark(MARK_BOLD))
        and edit.blocks.contains_kind(BlockKind.Heading)
        and range_has_mark(edit, a, b, Mark(MARK_BOLD))
    )
    if len(edit.marks) == 0 and not has_heading_bold:
        return out^
    if has_heading_bold:
        out.append(Mark(MARK_BOLD))
    for i in range(len(edit.marks)):
        ref m = edit.marks[i]
        if m.start <= a and b <= m.end:
            var dup = False
            for j in range(len(out)):
                if out[j].same(m.mark):
                    dup = True
                    break
            if not dup:
                out.append(m.mark.copy())
    return out^


def active_color(edit: RichEdit) -> Optional[String]:
    """Active color at the caret or the hex covering the whole non-empty selection."""
    var rng = edit.range()
    var a = rng[0]
    var b = rng[1]
    if a == b:
        var active = _active_caret_marks(edit, a)
        for i in range(len(active)):
            if active[i].kind == MARK_COLOR:
                return Optional[String](active[i].value.copy())
        return None
    for i in range(len(edit.marks)):
        ref m = edit.marks[i]
        if m.mark.kind == MARK_COLOR and m.start <= a and b <= m.end:
            return Optional[String](m.mark.value.copy())
    return None


def _prepare(mut edit: RichEdit, mark: Mark, allow_empty_color: Bool) -> Optional[Mark]:
    """Rust prepare_mark: secure gate, allowed-kind check, colour normalisation, then the
    all-headings check."""
    if edit.secure_mode or not edit.allows_mark(mark):
        return None
    var out = mark.copy()
    if out.kind == MARK_COLOR and not (allow_empty_color and out.value.byte_length() == 0):
        var norm = normalize_hex(out.value)
        if not norm:
            return None
        out.value = norm.value().copy()
    edit.sync_invariants()
    if out.kind == MARK_BOLD and _selection_all_headings(edit):
        return None
    return Optional[Mark](out^)


def set_mark(mut edit: RichEdit, mark: Mark):
    """Rust set_mark on a non-empty selection: append the range, dropping overlapped pills first."""
    var prepared = _prepare(edit, mark, False)
    if not prepared:
        return
    var p = prepared.value().copy()
    var rng = edit.range()
    var a = rng[0]
    var b = rng[1]
    if a == b:
        if p.kind != MARK_PILL:
            _edit_typing_style(edit, p, 0)
        return
    var out = List[MarkRange]()
    for i in range(len(edit.marks)):
        ref m = edit.marks[i]
        if p.kind == MARK_PILL and m.mark.kind == MARK_PILL and not (m.end <= a or m.start >= b):
            continue
        out.append(m.copy())
    out.append(MarkRange(a, b, p^))
    edit.set_marks(out^)


def remove_mark(mut edit: RichEdit, mark: Mark):
    """Rust remove_mark: clip every range of the same kind to the outside of the selection."""
    edit.sync_invariants()
    if mark.kind == MARK_BOLD and _selection_all_headings(edit):
        return
    var rng = edit.range()
    var a = rng[0]
    var b = rng[1]
    if a == b:
        _edit_typing_style(edit, mark, 1)
        return
    var out = List[MarkRange]()
    for i in range(len(edit.marks)):
        ref m = edit.marks[i]
        if m.mark.kind != mark.kind or m.end <= a or m.start >= b:
            out.append(m.copy())
        elif m.mark.kind != MARK_PILL:
            if m.start < a:
                out.append(MarkRange(m.start, a, m.mark.copy()))
            if m.end > b:
                out.append(MarkRange(b, m.end, m.mark.copy()))
    edit.set_marks(out^)


def toggle_mark(mut edit: RichEdit, mark: Mark):
    """Rust toggle_mark on a non-empty selection: remove when fully covered, else set."""
    var prepared = _prepare(edit, mark, True)
    if not prepared:
        return
    var p = prepared.value().copy()
    var empty_color = p.kind == MARK_COLOR and p.value.byte_length() == 0
    var rng = edit.range()
    if rng[0] == rng[1]:
        if p.kind != MARK_PILL:
            _edit_typing_style(edit, p, 2)
        return
    if range_has_mark(edit, rng[0], rng[1], p):
        remove_mark(edit, p)
    elif not empty_color:
        set_mark(edit, p)


def set_link(mut edit: RichEdit, url: Optional[String]):
    """Rust set_link: a non-empty trimmed URL sets a link; None or blank removes links."""
    if url:
        var trimmed = url.value().strip()
        if trimmed.byte_length() > 0:
            set_mark(edit, Mark(MARK_LINK, String(trimmed)))
            return
    remove_mark(edit, Mark(MARK_LINK, String("")))


def set_color(mut edit: RichEdit, color: Optional[String]):
    """Rust set_color: None or blank removes colours; a valid #rgb or #rrggbb sets one."""
    if not color:
        remove_mark(edit, Mark(MARK_COLOR, String("")))
        return
    var trimmed = color.value().strip()
    if trimmed.byte_length() == 0:
        remove_mark(edit, Mark(MARK_COLOR, String("")))
        return
    var norm = normalize_hex(String(trimmed))
    if norm:
        set_mark(edit, Mark(MARK_COLOR, norm.value().copy()))
