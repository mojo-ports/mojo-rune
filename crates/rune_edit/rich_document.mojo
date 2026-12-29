# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/document.rs
# (constructors, rich flag, allowed-mark mask, pristine state, replace/clear, blocks and soft
# breaks accessors), crates/rune-edit/src/marks.rs (sync_invariants, soft-break part) and the
# rich, allowed_marks, allowed_blocks, blocks, soft_breaks and substitutions fields of
# TextEdit (crates/rune-edit/src/lib.rs).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Parts 46.1 to 46.4 and the TextEdit state needed by part 46.10. Deviations, recorded here per
# the port rules:
# - `allowed_blocks` is stored and passed to block sync, but no setter is ported yet
#   (allow_blocks lives in format.rs, later part).
# - Rust's `pub(crate) effective_allowed_marks` is not visible from the public Rust API, so
#   the golden harness cannot observe the mask directly. The mask is checked only through
#   the constants below and the allow_color bit arithmetic, which mirrors format.rs.
# - Rust `Mark::Color` kind order is 7, so its mask bit is 1 << 7 (= 128).
# - Caret selections snap around pills. sync_invariants still skips Rust's snap_off_rules and
#   normalize_carets passes, plus the display-transform branch.
# - Part 46.4: marks are stored and canonicalised by normalize_marks (marks.mojo). The mark
#   operations (toggle, set, active marks, links, colour setters) are part 46.5.
# - The 46.10 state includes undo/redo metadata, substitutions, quote style, replacement table,
#   secure mode, and single-line sanitization. Input key/IME/layout dispatch remains outside this
#   value-level port.
# - Soft breaks are stored as a plain sorted List[Int] (Rust Vec<u32>, which is also
#   canonicalised on sync). Rust clamps to u32; the Mojo values are Int.
"""Rich-text document state, rich marks and blocks, history, pills, and text substitutions."""

from rune_edit.blocks import BlockStore, count_lines
from rune_edit.history import (
    KIND_OTHER,
    KIND_TEXT,
    RUN_CLOSED,
    Change,
    HistMeta,
    History,
    Prior,
    change_between,
)
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MARK_CODE, MARK_COLOR, MARK_PILL, Mark, MarkRange, normalize_marks, same_marks
from rune_edit.substitutions import (
    QuoteStyle,
    TextReplacement,
    TextSubstitutions,
    has_period_preceding_char,
    is_opening_quote_context,
    is_replacement_boundary,
    match_text_replacement,
    sanitize_with,
    smart_dash_match,
)


comptime DEFAULT_ALLOWED_MARKS: Int = 0x7F
"""Bold, Italic, Underline, Strike, Code, Link and Pill (kind orders 0 to 6)."""

comptime COLOR_MARK_BIT: Int = 1 << 7
"""Mark::Color (kind order 7). Off by default so pasted ink colours stay out."""


def _floor_char(text: String, idx: Int) -> Int:
    """Rust floor_char_boundary: clamp to len, then step back to a UTF-8 char start."""
    var bytes = text.as_bytes()
    if idx >= len(bytes):
        return len(bytes)
    var i = max(idx, 0)
    while i > 0 and (bytes[i] & 0xC0) == 0x80:
        i -= 1
    return i


def _sorted_unique(lines: List[Int]) -> List[Int]:
    """Ascending copy of `lines` with duplicates removed (Rust sort_u32 + dedup)."""
    var out = List[Int]()
    for v in lines:
        var pos = len(out)
        while pos > 0 and out[pos - 1] > v:
            pos -= 1
        if pos > 0 and out[pos - 1] == v:
            continue
        out.insert(pos, v)
    return out^


def _sanitize_pill_label(text: String) -> String:
    """Rust pill label flattening: controls and Unicode hard separators become spaces."""
    var out = String()
    for c in text.codepoints():
        var cp = c.to_u32()
        if cp <= 0x1F or (cp >= 0x7F and cp <= 0x9F) or cp == 0x2028 or cp == 0x2029:
            out += " "
        else:
            out += String(c)
    return out^


struct RichEdit(Movable):
    var text: String
    var anchor: Int
    var focus: Int
    var rich: Bool
    var allowed_marks: Optional[Int]
    var allowed_blocks: Optional[Int]
    var blocks: BlockStore
    var soft_breaks: List[Int]
    var marks: List[MarkRange]
    var substitutions: TextSubstitutions
    var replacement_table: List[TextReplacement]
    var quote_style_value: Optional[QuoteStyle]
    var history: History
    var secure_mode: Bool
    var single_line: Bool
    var edited: Bool

    def __init__(out self, var text: String):
        self.anchor = text.byte_length()
        self.focus = self.anchor
        self.text = text^
        self.rich = False
        self.allowed_marks = None
        self.allowed_blocks = None
        self.blocks = BlockStore()
        self.soft_breaks = List[Int]()
        self.marks = List[MarkRange]()
        self.substitutions = TextSubstitutions.none()
        self.replacement_table = List[TextReplacement]()
        self.quote_style_value = None
        self.history = History()
        self.secure_mode = False
        self.single_line = False
        self.edited = False

    @staticmethod
    def from_parts(var text: String, var marks: List[MarkRange], blocks: List[Block]) -> RichEdit:
        """Rust TextEdit::from_parts: rich on, colour allowed when any mark is a Color, blocks
        set, then marks and soft breaks synced. Caret at end."""
        var edit = RichEdit(text^)
        edit.rich = True
        for mi in range(len(marks)):
            if marks[mi].mark.kind == MARK_COLOR:
                edit.allow_color(True)
        edit.marks = marks^
        edit.blocks.set_dense(blocks)
        edit.sync_invariants()
        return edit^

    def set_marks(mut self, var marks: List[MarkRange]):
        """Rust set_marks: replace the inline marks, then sync."""
        var before_text = self.text.copy()
        var before = self._history_meta()
        self.marks = marks^
        self.sync_invariants()
        self.record_change(before_text, before, KIND_OTHER)

    def mark_count(self) -> Int:
        return len(self.marks)

    def set_substitutions(mut self, var substitutions: TextSubstitutions):
        self.substitutions = substitutions^

    def with_substitutions(var self, var substitutions: TextSubstitutions) -> Self:
        self.substitutions = substitutions^
        return self^

    def set_text_replacements(mut self, var replacements: List[TextReplacement]):
        self.replacement_table = replacements^

    def with_text_replacements(var self, var replacements: List[TextReplacement]) -> Self:
        self.replacement_table = replacements^
        return self^

    def text_replacements(self) -> List[TextReplacement]:
        var out = List[TextReplacement]()
        for i in range(len(self.replacement_table)):
            out.append(TextReplacement.new(
                self.replacement_table[i].replace.copy(),
                self.replacement_table[i].with_text.copy(),
            ))
        return out^

    def set_quote_style(mut self, var style: Optional[QuoteStyle]):
        self.quote_style_value = style^

    def quote_style(self) -> Optional[QuoteStyle]:
        if self.quote_style_value:
            ref style = self.quote_style_value.value()
            return Optional[QuoteStyle](QuoteStyle(
                style.double_open.copy(), style.double_close.copy(),
                style.single_open.copy(), style.single_close.copy(),
            ))
        return None

    def set_secure(mut self, on: Bool):
        self.secure_mode = on

    def set_single_line(mut self, on: Bool):
        self.single_line = on

    def is_single_line(self) -> Bool:
        return self.single_line

    def sanitize(self, text: String) -> String:
        return sanitize_with(self.single_line, self.secure_mode, text)

    def range(self) -> Tuple[Int, Int]:
        """Rust `range()`: selection as (low, high) byte offsets."""
        return (min(self.anchor, self.focus), max(self.anchor, self.focus))

    def set_selection(mut self, anchor: Int, focus: Int):
        """Rust set_selection: both ends floored to a char boundary, then sync. Pill snapping is
        applied after syncing the current pill marks."""
        var next_anchor = _floor_char(self.text, anchor)
        var next_focus = _floor_char(self.text, focus)
        if next_anchor != self.anchor or next_focus != self.focus:
            self.break_history_group()
        self.anchor = next_anchor
        self.focus = next_focus
        self.sync_invariants()
        self.snap_to_pills()

    def set_caret(mut self, at: Int):
        var i = _floor_char(self.text, at)
        if i != self.anchor or i != self.focus:
            self.break_history_group()
        self.anchor = i
        self.focus = i
        self.snap_to_pills()

    def pills(self) -> List[Tuple[Int, Int, String]]:
        """Valid pill marks as `(start, end, id)` rows, skipping stale direct-text ranges."""
        var out = List[Tuple[Int, Int, String]]()
        var bytes = self.text.as_bytes()
        var last_end = 0
        for mark_i in range(len(self.marks)):
            ref mark = self.marks[mark_i]
            if mark.mark.kind != MARK_PILL:
                continue
            var a = mark.start
            var b = mark.end
            if a < 0 or b > len(bytes) or a >= b:
                continue
            if _floor_char(self.text, a) != a or _floor_char(self.text, b) != b:
                continue
            var has_nl = False
            for i in range(a, b):
                if bytes[i] == 10:
                    has_nl = True
            if has_nl or a < last_end:
                continue
            var line = 0
            for i in range(a):
                if bytes[i] == 10:
                    line += 1
            if self.blocks.get(line).kind == BlockKind.Code:
                continue
            out.append((a, b, mark.mark.value.copy()))
            last_end = b
        return out^

    def pill_around(self, i: Int) -> Optional[Tuple[Int, Int]]:
        for pill in self.pills():
            if pill[0] < i and i < pill[1]:
                return Optional[Tuple[Int, Int]]((pill[0], pill[1]))
        return None

    def range_intersects_pill(self, a: Int, b: Int) -> Bool:
        var lo = min(a, b)
        var hi = max(a, b)
        if lo >= hi:
            return False
        for pill in self.pills():
            if pill[0] < hi and lo < pill[1]:
                return True
        return False

    def out_of_pill(self, i: Int, forward: Bool) -> Int:
        var p = self.pill_around(i)
        if p:
            return p.value()[1] if forward else p.value()[0]
        return i

    def cover_pills(self, a: Int, b: Int) -> Tuple[Int, Int]:
        if a == b:
            var i = self.out_of_pill(a, True)
            return (i, i)
        return (self.out_of_pill(a, False), self.out_of_pill(b, True))

    def snap_to_pills(mut self):
        if self.anchor == self.focus:
            var p = self.pill_around(self.focus)
            if p:
                var s = p.value()[0]
                var e = p.value()[1]
                var to = s if self.focus - s < e - self.focus else e
                self.anchor = to
                self.focus = to
            return
        var forward = self.focus > self.anchor
        self.anchor = self.out_of_pill(self.anchor, not forward)
        self.focus = self.out_of_pill(self.focus, forward)

    def insert_pill(mut self, var id: String, label: String):
        var bounds = self.range()
        self.replace_with_pill(bounds[0], bounds[1], id^, label)

    def replace_with_pill(mut self, start: Int, end: Int, var id: String, label: String):
        """Replace a range with a sanitized atomic pill label and record one undo step."""
        if self.secure_mode:
            return
        var clean = _sanitize_pill_label(label)
        if clean.byte_length() == 0:
            return
        self.sync_invariants()
        var a = _floor_char(self.text, min(start, end))
        var b = _floor_char(self.text, max(start, end))
        var covered = self.cover_pills(a, b)
        a = covered[0]
        b = covered[1]
        var before_text = self.text.copy()
        var before = self._history_meta()
        var ins_len = clean.byte_length()
        var delta = ins_len - (b - a)
        var next_marks = List[MarkRange]()
        for i in range(len(self.marks)):
            ref mark = self.marks[i]
            if mark.end <= a:
                next_marks.append(mark.copy())
            elif mark.start >= b:
                next_marks.append(MarkRange(mark.start + delta, mark.end + delta, mark.mark.copy()))
            elif mark.start <= a and mark.end >= b and not (
                mark.mark.kind == MARK_PILL and mark.start == a and mark.end == b
            ):
                next_marks.append(MarkRange(mark.start, mark.end + delta, mark.mark.copy()))
            else:
                if mark.start < a:
                    next_marks.append(MarkRange(mark.start, a, mark.mark.copy()))
                if mark.end > b:
                    next_marks.append(MarkRange(a + ins_len, mark.end + delta, mark.mark.copy()))
        var replaced = String(self.text[byte=:a]) + clean + self.text[byte=b:]
        self.text = replaced^
        self.marks = next_marks^
        self.marks.append(MarkRange(a, a + ins_len, Mark(MARK_PILL, id^)))
        self.anchor = a + ins_len
        self.focus = self.anchor
        self.edited = True
        self.sync_invariants()
        self.break_history_group()
        self.record_change(before_text, before, KIND_OTHER)

    def replace_range(mut self, start: Int, end: Int, var replacement: String):
        """Replace a text range, growing through pills and recording text plus rich metadata."""
        self._replace_range_impl(start, end, replacement, -1, True)

    def insert(mut self, var text: String):
        var bounds = self.range()
        self._replace_range_impl(bounds[0], bounds[1], text, -1, True)

    def paste(mut self, text: String):
        var clean = self.sanitize(text)
        self.insert(clean^)

    def _replace_range_impl(
        mut self, start: Int, end: Int, var replacement: String, caret_after: Int, standalone: Bool
    ):
        self.sync_invariants()
        var a = _floor_char(self.text, min(start, end))
        var b = _floor_char(self.text, max(start, end))
        var covered = self.cover_pills(a, b)
        a = covered[0]
        b = covered[1]
        if self.text[byte=a:b] == replacement:
            self.anchor = a + replacement.byte_length()
            self.focus = self.anchor
            return
        var before_text = self.text.copy()
        var before = self._history_meta()
        var ins_len = replacement.byte_length()
        var delta = ins_len - (b - a)
        var next_marks = List[MarkRange]()
        for i in range(len(self.marks)):
            ref mark = self.marks[i]
            if mark.end <= a:
                next_marks.append(mark.copy())
            elif mark.start >= b:
                next_marks.append(MarkRange(mark.start + delta, mark.end + delta, mark.mark.copy()))
            elif mark.start <= a and mark.end >= b and not (
                mark.mark.kind == MARK_PILL and mark.start == a and mark.end == b
            ):
                next_marks.append(MarkRange(mark.start, mark.end + delta, mark.mark.copy()))
            else:
                if mark.start < a:
                    next_marks.append(MarkRange(mark.start, a, mark.mark.copy()))
                if mark.end > b:
                    next_marks.append(MarkRange(a + ins_len, mark.end + delta, mark.mark.copy()))
        var next_text = String(self.text[byte=:a])
        next_text += replacement
        next_text += self.text[byte=b:]
        self.text = next_text^
        self.marks = next_marks^
        var caret = a + ins_len if caret_after < 0 else min(max(caret_after, 0), self.text.byte_length())
        self.anchor = _floor_char(self.text, caret)
        self.focus = self.anchor
        self.edited = True
        self.sync_invariants()
        if standalone:
            self.break_history_group()
        self.record_change(before_text, before, KIND_OTHER if standalone else KIND_TEXT)

    def range_intersects_code(self, start: Int, end: Int) -> Bool:
        var a = min(start, end)
        var b = max(start, end)
        if self.blocks.contains_kind(BlockKind.Code):
            var line_a = 0
            var bytes = self.text.as_bytes()
            for i in range(min(a, len(bytes))):
                if bytes[i] == 10:
                    line_a += 1
            var line_b = line_a
            for i in range(min(b, len(bytes))):
                if bytes[i] == 10:
                    line_b += 1
            for line in range(line_a, line_b + 1):
                if self.blocks.get(line).kind == BlockKind.Code:
                    return True
        for i in range(len(self.marks)):
            ref mark = self.marks[i]
            if mark.mark.kind == MARK_CODE:
                if a == b and mark.start <= a and a <= mark.end:
                    return True
                if a < b and mark.start < b and a < mark.end:
                    return True
        return False

    def _resolve_quote(self, typed: UInt32, opening: Bool) -> String:
        if self.quote_style_value:
            ref style = self.quote_style_value.value()
            if typed == 34:
                return style.double_quote(opening).copy()
            if typed == 39:
                return style.single_quote(opening).copy()
        if typed == 34:
            return String("\u201c") if opening else String("\u201d")
        return String("\u2018") if opening else String("\u2019")

    def try_substitute_after_typed(mut self, typed: UInt32, insert_start: Int, insert_end: Int) -> Bool:
        if (
            self.secure_mode
            or not self.substitutions.any()
            or insert_start < 0
            or insert_start > insert_end
            or insert_end > self.text.byte_length()
            or _floor_char(self.text, insert_start) != insert_start
            or _floor_char(self.text, insert_end) != insert_end
            or self.range_intersects_code(insert_start, insert_start)
        ):
            return False
        var before = String(self.text[byte=:insert_start])
        var word_found = False
        var word_start = 0
        var word_with = String("")
        if self.substitutions.text_replacement and is_replacement_boundary(typed):
            var matched = match_text_replacement(before, self.replacement_table)
            word_found = matched[0]
            word_start = matched[1]
            if word_found:
                word_with = self.sanitize(matched[2])
        if self.substitutions.smart_quotes and (typed == 34 or typed == 39):
            var opening = is_opening_quote_context(word_with) if word_found else is_opening_quote_context(before)
            var curly = self._resolve_quote(typed, opening)
            var replacement = word_with + curly if word_found and word_with.byte_length() > 0 else curly
            var start = word_start if word_found and word_with.byte_length() > 0 else insert_start
            self._replace_range_impl(start, insert_end, replacement, start + replacement.byte_length(), True)
            return True
        if word_found and word_with.byte_length() > 0:
            var boundary_len = insert_end - insert_start
            self._replace_range_impl(
                word_start, insert_start, word_with,
                word_start + word_with.byte_length() + boundary_len, True,
            )
            return True
        if self.substitutions.smart_dashes and typed == 45:
            var dash = smart_dash_match(before, insert_start)
            if dash[0]:
                self._replace_range_impl(dash[1], insert_end, dash[2], dash[1] + dash[2].byte_length(), True)
                return True
        return False

    def can_arm_double_space_period(self, space_start: Int) -> Bool:
        return (
            not self.secure_mode
            and self.substitutions.smart_period
            and self.anchor == self.focus
            and self.focus == space_start + 1
            and space_start >= 0
            and space_start < self.text.byte_length()
            and self.text.as_bytes()[space_start] == 32
            and has_period_preceding_char(self.text, space_start)
            and not self.range_intersects_code(space_start, space_start)
        )

    def try_substitute_double_space_period(mut self, insert_start: Int, insert_end: Int) -> Bool:
        if (
            self.secure_mode
            or not self.substitutions.smart_period
            or insert_start < 1
            or insert_end != insert_start + 1
            or self.anchor != insert_end
            or self.focus != insert_end
            or self.text.as_bytes()[insert_start] != 32
        ):
            return False
        var first_space = insert_start - 1
        if (
            not has_period_preceding_char(self.text, first_space)
            or self.range_intersects_code(first_space, first_space)
            or self.range_intersects_code(first_space, insert_end)
        ):
            return False
        self._replace_range_impl(first_space, insert_end, String(". "), insert_end, True)
        return True

    def rich_on(var self) -> Self:
        """Rust `rich(mut self) -> Self`: turn rich editing on and return the field."""
        self.rich = True
        return self^

    def is_rich(self) -> Bool:
        return self.rich

    def allow_color(mut self, on: Bool):
        """Rust `allow_color`: set or clear the Color bit in the allowed-mark mask."""
        var bits = self.allowed_marks.or_else(DEFAULT_ALLOWED_MARKS)
        if on:
            bits = bits | COLOR_MARK_BIT
        else:
            bits = bits & ~COLOR_MARK_BIT
        self.allowed_marks = Optional[Int](bits)

    def effective_allowed_marks(self) -> Int:
        return self.allowed_marks.or_else(DEFAULT_ALLOWED_MARKS)

    def allows_mark(self, mark: Mark) -> Bool:
        """Rust allows_mark: the mark's kind bit is set in the effective mask."""
        return (self.effective_allowed_marks() >> mark.kind) & 1 != 0

    def is_pristine(self) -> Bool:
        """Non-empty text that the app set and the user has not edited since."""
        return self.text.byte_length() != 0 and not self.edited

    def has_history(self) -> Bool:
        return len(self.history.undo) > 0 or len(self.history.redo) > 0

    def history_len(self) -> Tuple[Int, Int]:
        """Rust `TextEdit::history_len`: (undo steps, redo steps)."""
        return (len(self.history.undo), len(self.history.redo))

    def clear_history(mut self):
        self.history = History()

    def _history_meta(self) -> HistMeta:
        var meta = HistMeta()
        meta.anchor = self.anchor
        meta.focus = self.focus
        for i in range(len(self.marks)):
            meta.marks.append(self.marks[i].copy())
        meta.blocks = self.blocks_dense()
        meta.soft_breaks = self.soft_breaks.copy()
        return meta^

    def record_change(mut self, before_text: String, before: HistMeta, kind: Int = KIND_OTHER):
        """Record a completed text/attribute edit in the shared 46.9 history value."""
        self.sync_invariants()
        var after = self._history_meta()
        if before_text == self.text and before.same(after):
            return
        var leads = True
        var joins = False
        if len(self.history.undo) > 0:
            ref last = self.history.undo[len(self.history.undo) - 1]
            leads = last.leads_to(before_text, True)
            joins = leads and last.after.same(before)
        var change = change_between(before_text.copy(), self.text.copy(), before.copy(), after^)
        var prior = Prior(leads, joins, before_text.byte_length() == 0, before.anchor == before.focus)
        self.history.push_change(self.rich, change^, prior, kind, self.text.copy())

    def _restore_history_meta(mut self, meta: HistMeta):
        self.anchor = meta.anchor
        self.focus = meta.focus
        self.marks = List[MarkRange]()
        for i in range(len(meta.marks)):
            self.marks.append(meta.marks[i].copy())
        self.blocks.set_dense(meta.blocks.copy())
        self.soft_breaks = meta.soft_breaks.copy()
        self.sync_invariants()

    def break_history_group(mut self):
        self.history.run = RUN_CLOSED

    def undo(mut self):
        if self.secure_mode or len(self.history.undo) == 0:
            return
        var change = self.history.undo.pop()
        if not change.leads_to(self.text, True):
            self.clear_history()
            return
        self.text = change.apply(self.text, True)
        self._restore_history_meta(change.before)
        self.history.run = RUN_CLOSED
        self.history.redo.append(change^)

    def redo(mut self):
        if self.secure_mode or len(self.history.redo) == 0:
            return
        var change = self.history.redo.pop()
        if not change.leads_to(self.text, False):
            self.clear_history()
            return
        self.text = change.apply(self.text, False)
        self._restore_history_meta(change.after)
        self.history.run = RUN_CLOSED
        self.history.undo.append(change^)

    def mark_edited(mut self):
        self.edited = True

    def replace_text(mut self, var text: String):
        """Rust `replace_text`: caret to end, edited tag cleared, blocks and soft breaks dropped.
        Rich flag and mask are kept."""
        self.text = text^
        self.anchor = self.text.byte_length()
        self.focus = self.anchor
        self.edited = False
        self.blocks.clear()
        self.soft_breaks = List[Int]()
        self.marks = List[MarkRange]()
        self.clear_history()

    def clear(mut self):
        self.replace_text(String(""))

    def blocks_dense(self) -> List[Block]:
        """One block per LF-delimited line of `text` (Rust TextEdit::blocks)."""
        return self.blocks.to_dense(count_lines(self.text))

    def set_blocks(mut self, blocks: List[Block]):
        """Rust set_blocks: replace the per-line blocks, then sync."""
        self.blocks.set_dense(blocks)
        self.sync_invariants()

    def set_soft_breaks(mut self, lines: List[Int]):
        """Rust set_soft_breaks: replace the soft breaks, then sync."""
        self.soft_breaks = lines.copy()
        self.sync_invariants()

    def with_soft_breaks(var self, lines: List[Int]) -> Self:
        self.set_soft_breaks(lines)
        return self^

    def sync_invariants(mut self):
        """Rust sync_invariants for blocks and soft breaks (see the header for what is skipped)."""
        var line_count = count_lines(self.text)
        _ = self.blocks.sync(line_count, self.allowed_blocks, self.text)
        self._sync_soft_breaks(line_count)
        if len(self.marks) > 0:
            var canonical = normalize_marks(
                self.text, self.marks, self.effective_allowed_marks(), self.blocks.runs
            )
            if not same_marks(canonical, self.marks):
                self.marks = canonical^

    def _sync_soft_breaks(mut self, line_count: Int):
        if len(self.soft_breaks) == 0:
            return
        var canonical = True
        for i in range(len(self.soft_breaks)):
            if not self._soft_break_valid(self.soft_breaks[i], line_count):
                canonical = False
            if i > 0 and self.soft_breaks[i - 1] >= self.soft_breaks[i]:
                canonical = False
        if canonical:
            return
        var kept = List[Int]()
        for v in _sorted_unique(self.soft_breaks):
            if self._soft_break_valid(v, line_count):
                kept.append(v)
        self.soft_breaks = kept^

    def _soft_break_valid(self, idx: Int, line_count: Int) -> Bool:
        return (
            idx > 0
            and idx < line_count
            and self.blocks.get(idx).kind != BlockKind.Rule
            and self.blocks.get(idx - 1).kind != BlockKind.Rule
        )
