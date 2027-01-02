# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/document.rs
# (constructors, rich flag, allowed-mark mask, pristine state, replace/clear, blocks and soft
# breaks accessors), crates/rune-edit/src/marks.rs (sync_invariants, soft-break part) and the
# rich, allowed_marks, allowed_blocks, blocks, soft_breaks and substitutions fields of
# TextEdit (crates/rune-edit/src/lib.rs).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Parts 46.1 to 46.5 and integrated 46.10 TextEdit state/input. Deviations, recorded here per
# the port rules:
# - Rust's `pub(crate) effective_allowed_marks` is not visible from the public Rust API, so
#   the golden harness cannot observe the mask directly. The mask is checked only through
#   the constants below and the allow_color bit arithmetic, which mirrors format.rs.
# - Rust `Mark::Color` kind order is 7, so its mask bit is 1 << 7 (= 128).
# - Caret selections snap around pills. sync_invariants still skips Rust's snap_off_rules and
#   normalize_carets passes, plus the display-transform branch.
# - Part 46.4: marks are stored and canonicalised by normalize_marks (marks.mojo). The mark
#   operations (toggle, set, active marks, links, colour setters) are part 46.5.
# - Collapsed-caret typing marks are stored here, edited by mark_ops.mojo, and applied to the
#   next typed insertion. Pending typing style is not part of undo metadata.
# - Rich keyboard and command dispatch is layout-free. Up/Down and page commands use document
#   endpoints because RichEdit does not own a text layout; callers needing visual-line navigation
#   route through a layout navigator.
# - Part 46.10 display-transform state: concealed ranges and replacement ranges are stored on
#   RichEdit (canonicalised like display_rich.mojo, which imports this module, so the helpers are
#   copied here). They are not rebased across later edits, and secure mode clears them. The
#   substitution guard uses them to block overlapping rewrites, as Rust apply_substitution does.
# - IME preedit state is retained on RichEdit and commits through one rich-history replacement.
#   Native input-method window geometry is owned by the IME host.
# - Soft breaks are stored as a plain sorted List[Int] (Rust Vec<u32>, which is also
#   canonicalised on sync). Rust clamps to u32; the Mojo values are Int.
"""Rich-text document state, rich marks and blocks, history, pills, and text substitutions."""

from rune_edit.blocks import BlockStore, count_lines, kind_bit
from rune_edit.budget import EditOrigin, InputBudget, fit_prefix
from rune_edit.history import (
    KIND_DELETE,
    KIND_DELETE_RUN,
    KIND_OTHER,
    KIND_TEXT,
    RUN_CLOSED,
    Change,
    HistMeta,
    History,
    Prior,
    change_between,
)
from rune_edit.history_rich import history_json as history_json_value, restore_history
from rune_json.value import Value
from rune_edit.html_export import Block, BlockKind
from rune_edit.caret_motion import line_edge, next_word_in, paragraph_edge, prev_word_in
from rune_edit.commands import EditCmd, EditCmdKind
from rune_edit.ime import Clause, ImeEffectKind, ImeEvent, ImeEventKind, ImeSession
from rune_edit.marks import MARK_BOLD, MARK_CODE, MARK_COLOR, MARK_ITALIC, MARK_PILL, MARK_UNDERLINE, Mark, MarkRange, normalize_marks, same_marks
from rune_edit.single_line import EditOutcome, Key, LastEdit, prev_backspace, text_fingerprint_splice_pair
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
from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary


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


def _canonical_concealed(text: String, ranges: List[Tuple[Int, Int]]) -> List[Tuple[Int, Int]]:
    """Rust canonicalize_concealed (same as display_rich): clamp to char boundaries, drop empty,
    sort, merge touching. Copied here because display_rich imports this module."""
    var n = text.byte_length()
    var kept = List[Tuple[Int, Int]]()
    for r in ranges:
        var s = _floor_char(text, min(r[0], n))
        var e = _floor_char(text, min(r[1], n))
        if s < e:
            kept.append((s, e))
    var ordered = List[Tuple[Int, Int]]()
    for r in kept:
        var pos = len(ordered)
        while pos > 0 and (ordered[pos - 1][0] > r[0] or (ordered[pos - 1][0] == r[0] and ordered[pos - 1][1] > r[1])):
            pos -= 1
        ordered.insert(pos, r)
    var out = List[Tuple[Int, Int]]()
    for r in ordered:
        if len(out) > 0 and r[0] <= out[len(out) - 1][1]:
            var last = out.pop()
            out.append((last[0], max(last[1], r[1])))
        else:
            out.append(r)
    return out^


def _canonical_replacements(
    text: String, replacements: List[Tuple[Int, Int, String]]
) -> List[Tuple[Int, Int, String]]:
    """Clamp ranges to UTF-8 boundaries, stable-sort, and drop later overlaps (as display_rich)."""
    var candidates = List[Tuple[Int, Int, String]]()
    for r in replacements:
        var s = _floor_char(text, min(r[0], text.byte_length()))
        var e = _floor_char(text, min(r[1], text.byte_length()))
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


def _caret_overlap(a: Tuple[Int, Int], b: Tuple[Int, Int]) -> Bool:
    """Rust multi_caret `_overlap`: two collapsed carets meet only at one offset, a collapsed
    caret touches a selection at its edges, and two selections must share a byte (abutting
    selections stay distinct)."""
    var al = min(a[0], a[1])
    var ah = max(a[0], a[1])
    var bl = min(b[0], b[1])
    var bh = max(b[0], b[1])
    if al == ah and bl == bh:
        return al == bl
    if al < ah and bl < bh:
        return max(al, bl) < min(ah, bh)
    return max(al, bl) <= min(ah, bh)


def _caret_union(primary: Tuple[Int, Int], other: Tuple[Int, Int]) -> Tuple[Int, Int]:
    """Union of two carets that keeps the primary's direction."""
    var lo = min(min(primary[0], primary[1]), min(other[0], other[1]))
    var hi = max(max(primary[0], primary[1]), max(other[0], other[1]))
    if primary[0] <= primary[1]:
        return (lo, hi)
    return (hi, lo)


def _same_carets(a: List[Tuple[Int, Int]], b: List[Tuple[Int, Int]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def _is_word_byte(b: UInt8) -> Bool:
    """ASCII alphanumerics, underscore, and every non-ASCII byte count as word characters."""
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b >= 128


def _repeated(text: String, n: Int) -> List[String]:
    var out = List[String]()
    for _ in range(n):
        out.append(text.copy())
    return out^


def _order_by_start(spans: List[Tuple[Int, Int]]) -> List[Int]:
    """Indices of `spans` sorted by ascending low offset (stable)."""
    var order = List[Int]()
    for i in range(len(spans)):
        var pos = len(order)
        while pos > 0 and spans[order[pos - 1]][0] > spans[i][0]:
            pos -= 1
        order.insert(pos, i)
    return order^


def _split_lf(text: String) -> List[String]:
    var out = List[String]()
    var bytes = text.as_bytes()
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 10:
            out.append(String(text[byte=start:i]))
            start = i + 1
    out.append(String(text[byte=start:]))
    return out^


def _line_starts(text: String) -> List[Int]:
    var starts = List[Int]()
    starts.append(0)
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == 10:
            starts.append(i + 1)
    return starts^


def _mid_crlf(text: String, at: Int) -> Bool:
    """True when `at` sits between the CR and LF of a CRLF pair (Rust snap_mid_crlf)."""
    var bytes = text.as_bytes()
    return at > 0 and at < len(bytes) and bytes[at - 1] == 13 and bytes[at] == 10


def _snap_span(text: String, lo: Int, hi: Int) -> Tuple[Int, Int]:
    """Keep carets out of CRLF pairs. A collapsed caret snaps back before its CR. A selection
    edge that falls mid-CRLF widens over the pair: the low edge moves back, the high forward."""
    if lo == hi:
        var at = lo - 1 if _mid_crlf(text, lo) else lo
        return (at, at)
    var a = lo - 1 if _mid_crlf(text, lo) else lo
    var b = hi + 1 if _mid_crlf(text, hi) else hi
    return (a, b)


def _line_text_end(text: String, start: Int) -> Int:
    """End of the hard line beginning at `start`, excluding its line break (a CR directly before
    the LF is part of the break, as in Rust logical_vertical_step's strip_cr)."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    var e = start
    while e < n and bytes[e] != 10:
        e += 1
    if e < n and e > start and bytes[e - 1] == 13:
        e -= 1
    return e


def _covered_overlap(covered: List[Tuple[Int, Int]], s: Int, e: Int) -> Bool:
    """Rust add_next_occurrence overlap test: a collapsed caret blocks any match that touches
    it, a selection blocks only a match that shares a byte with it."""
    for c in covered:
        if c[0] == c[1]:
            if s <= c[0] and c[0] <= e:
                return True
        elif c[1] > s and c[0] < e:
            return True
    return False


def _first_free_match(
    text: String, needle: String, lo: Int, hi: Int, covered: List[Tuple[Int, Int]]
) -> Int:
    """Start of the first non-overlapping match of `needle` lying wholly in [lo, hi) that
    touches no covered caret, or -1."""
    var m = needle.byte_length()
    var at = lo
    while at + m <= hi:
        var found = String(text[byte=at:hi]).find(needle)
        if not found:
            return -1
        var s = at + found.value()
        if not _covered_overlap(covered, s, s + m):
            return s
        at = s + m
    return -1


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
    var typing_armed: Bool
    var typing_anchor: Int
    var typing_focus: Int
    var typing_marks: List[Mark]
    var substitutions: TextSubstitutions
    var replacement_table: List[TextReplacement]
    var quote_style_value: Optional[QuoteStyle]
    var history: History
    var undo_group_depth: Int
    var undo_group_text: String
    var undo_group_meta: HistMeta
    var composition: ImeSession
    var composition_start: Int
    var composition_end: Int
    var secure_mode: Bool
    var single_line: Bool
    var return_inserts_newline: Bool
    var edited: Bool
    var concealed: List[Tuple[Int, Int]]
    var replacements: List[Tuple[Int, Int, String]]
    var input_budget: Optional[InputBudget]
    var extra_carets: List[Tuple[Int, Int]]
    """Secondary carets as (anchor, focus); the primary caret is `anchor`/`focus`."""
    var content_rev: Int
    var _last_edit: Optional[LastEdit]
    var _prev_edit: Optional[LastEdit]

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
        self.typing_armed = False
        self.typing_anchor = 0
        self.typing_focus = 0
        self.typing_marks = List[Mark]()
        self.substitutions = TextSubstitutions.none()
        self.replacement_table = List[TextReplacement]()
        self.quote_style_value = None
        self.history = History()
        self.undo_group_depth = 0
        self.undo_group_text = String("")
        self.undo_group_meta = HistMeta()
        self.composition = ImeSession()
        self.composition_start = 0
        self.composition_end = 0
        self.secure_mode = False
        self.single_line = False
        self.return_inserts_newline = False
        self.edited = False
        self.concealed = List[Tuple[Int, Int]]()
        self.replacements = List[Tuple[Int, Int, String]]()
        self.input_budget = None
        self.extra_carets = List[Tuple[Int, Int]]()
        self.content_rev = 0
        self._last_edit = None
        self._prev_edit = None

    def content_revision(self) -> Int:
        """Monotonic counter bumped each time the text bytes change (edit, undo, redo, replace)."""
        return self.content_rev

    def last_edit(self) -> Optional[LastEdit]:
        """Splice coordinates of the latest single-range text edit, else None. Secure fields
        never publish one."""
        return self._last_edit.copy()

    def prev_edit(self) -> Optional[LastEdit]:
        """Splice coordinates of the edit before `last_edit` when it directly preceded it."""
        return self._prev_edit.copy()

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
        edit._snap_off_rules(False)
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

    def set_concealed(mut self, ranges: List[Tuple[Int, Int]]):
        """Rust concealed setter: hidden ranges, canonicalised; empty while secure."""
        if self.secure_mode:
            self.concealed = List[Tuple[Int, Int]]()
        else:
            self.concealed = _canonical_concealed(self.text, ranges)

    def with_concealed(var self, ranges: List[Tuple[Int, Int]]) -> Self:
        self.set_concealed(ranges)
        return self^

    def concealed_ranges(self) -> List[Tuple[Int, Int]]:
        return self.concealed.copy()

    def set_replacements(mut self, var replacements: List[Tuple[Int, Int, String]]):
        """Rust replacements setter: (start, end, display text), canonicalised; empty while secure."""
        if self.secure_mode:
            self.replacements = List[Tuple[Int, Int, String]]()
        else:
            self.replacements = _canonical_replacements(self.text, replacements)

    def with_replacements(var self, var replacements: List[Tuple[Int, Int, String]]) -> Self:
        self.set_replacements(replacements^)
        return self^

    def replacement_ranges(self) -> List[Tuple[Int, Int, String]]:
        return self.replacements.copy()

    def has_display_transforms(self) -> Bool:
        """Rust has_display_transforms: concealment or replacement is active (never while secure)."""
        return not self.secure_mode and (
            len(_canonical_concealed(self.text, self.concealed)) > 0
            or len(_canonical_replacements(self.text, self.replacements)) > 0
        )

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
        if on:
            self.disarm_typing_style()
            self.extra_carets = List[Tuple[Int, Int]]()
            self.concealed = List[Tuple[Int, Int]]()
            self.replacements = List[Tuple[Int, Int, String]]()

    def set_single_line(mut self, on: Bool):
        self.single_line = on

    def set_return_inserts_newline(mut self, on: Bool):
        self.return_inserts_newline = on

    def is_single_line(self) -> Bool:
        return self.single_line

    def set_input_budget(mut self, budget: Optional[InputBudget]):
        """Rust set_input_budget: length cap for typed, pasted, IME and programmatic input."""
        self.input_budget = budget

    def with_input_budget(var self, budget: InputBudget) -> Self:
        self.input_budget = Optional[InputBudget](budget)
        return self^

    def get_input_budget(self) -> Optional[InputBudget]:
        return self.input_budget

    def _fit_budget(self, a: Int, b: Int, text: String, origin: Int) -> String:
        """Rust fit_with: the longest grapheme-aligned prefix of `text` that fits in place of
        a..b. `origin` 1 is user input, 2 is programmatic. Text already over the cap is not
        shrunk, only prevented from growing."""
        if text.byte_length() == 0 or not self.input_budget:
            return text.copy()
        var budget = self.input_budget.value()
        var who = EditOrigin.User if origin == 1 else EditOrigin.Programmatic
        if not budget.applies_to(who):
            return text.copy()
        var tail = self.text.byte_length() - b
        if a + tail + text.byte_length() <= budget.max():
            return text.copy()
        var kept = budget.measure(String(self.text[byte=:a])) + budget.measure(String(self.text[byte=b:]))
        var room = max(0, budget.max() - kept)
        return fit_prefix(text, room, budget.unit)

    def _budget_rejects(self, a: Int, b: Int, text: String, origin: Int) -> Bool:
        """True when the budget admits none of `text` in place of a..b (full rejection)."""
        return text.byte_length() > 0 and self._fit_budget(a, b, text, origin).byte_length() == 0

    def _fits_all(self, a: Int, b: Int, text: String, origin: Int) -> Bool:
        """Rust fits_all: all of `text` fits in place of a..b without truncation (pills are
        atomic, so they never use the grapheme prefix)."""
        if text.byte_length() == 0 or not self.input_budget:
            return True
        var budget = self.input_budget.value()
        var who = EditOrigin.User if origin == 1 else EditOrigin.Programmatic
        if not budget.applies_to(who):
            return True
        var tail = self.text.byte_length() - b
        if a + tail + text.byte_length() <= budget.max():
            return True
        var kept = budget.measure(String(self.text[byte=:a])) + budget.measure(String(self.text[byte=b:]))
        return kept + budget.measure(text) <= budget.max()

    def sanitize(self, text: String) -> String:
        return sanitize_with(self.single_line, self.secure_mode, text)

    def range(self) -> Tuple[Int, Int]:
        """Rust `range()`: selection as (low, high) byte offsets."""
        var a = _floor_char(self.text, min(self.anchor, self.focus))
        var b = _floor_char(self.text, max(self.anchor, self.focus))
        return (a, b)

    def disarm_typing_style(mut self):
        self.typing_armed = False
        self.typing_anchor = 0
        self.typing_focus = 0
        self.typing_marks = List[Mark]()

    def inherited_marks_at(self, pos: Int) -> List[Mark]:
        """Marks inherited from the byte before `pos`, excluding pills and line starts."""
        var out = List[Mark]()
        var at = min(max(pos, 0), self.text.byte_length())
        if len(self.marks) == 0 or at == 0:
            return out^
        var bytes = self.text.as_bytes()
        if bytes[at - 1] == 10:
            return out^
        var line = 0
        for i in range(at):
            if bytes[i] == 10:
                line += 1
        var block_kind = self.blocks.get(line).kind
        if block_kind == BlockKind.Code or block_kind == BlockKind.Rule:
            return out^
        var seen = 0
        for i in range(len(self.marks)):
            ref mark = self.marks[i]
            if mark.start >= at:
                break
            if at <= mark.end and mark.mark.kind != MARK_PILL:
                var bit = 1 << mark.mark.kind
                if (seen & bit) == 0:
                    seen = seen | bit
                    out.append(mark.mark.copy())
        return out^

    def _insertion_marks(self, start: Int, end: Int) -> List[Mark]:
        if start == end:
            if (
                self.typing_armed and self.typing_anchor == self.anchor
                and self.typing_focus == self.focus
            ):
                var out = List[Mark]()
                for i in range(len(self.typing_marks)):
                    out.append(self.typing_marks[i].copy())
                return out^
            return self.inherited_marks_at(start)
        var out = List[Mark]()
        var line = 0
        var bytes = self.text.as_bytes()
        for i in range(min(start, len(bytes))):
            if bytes[i] == 10:
                line += 1
        var block_kind = self.blocks.get(line).kind
        if block_kind == BlockKind.Code or block_kind == BlockKind.Rule:
            return out^
        for i in range(len(self.marks)):
            ref mark = self.marks[i]
            if mark.start <= start and start < mark.end and mark.mark.kind != MARK_PILL:
                out.append(mark.mark.copy())
        return out^

    def set_selection(mut self, anchor: Int, focus: Int):
        """Rust set_selection: both ends floored to a char boundary, then sync. Pill snapping is
        applied after syncing the current pill marks."""
        var next_anchor = _floor_char(self.text, anchor)
        var next_focus = _floor_char(self.text, focus)
        var forward = next_focus >= self.focus
        if next_anchor != self.anchor or next_focus != self.focus:
            self.break_history_group()
        self.anchor = next_anchor
        self.focus = next_focus
        self.extra_carets = List[Tuple[Int, Int]]()
        self.disarm_typing_style()
        self.sync_invariants()
        self.snap_to_pills()
        self._snap_off_rules(forward)

    def set_caret(mut self, at: Int):
        var i = _floor_char(self.text, at)
        var forward = i >= self.focus
        if i != self.anchor or i != self.focus:
            self.break_history_group()
        self.disarm_typing_style()
        self.anchor = i
        self.focus = i
        self.extra_carets = List[Tuple[Int, Int]]()
        self.snap_to_pills()
        self._snap_off_rules(forward)

    def _line_bounds(self, line: Int) -> Tuple[Int, Int]:
        """Byte start and end (excluding the newline) of 0-based `line`."""
        var bytes = self.text.as_bytes()
        var seen = 0
        var i = 0
        while seen < line and i < len(bytes):
            if bytes[i] == 10:
                seen += 1
            i += 1
        var e = i
        while e < len(bytes) and bytes[e] != 10:
            e += 1
        return (i, e)

    def on_rule(self, i: Int) -> Bool:
        """Whether byte `i` falls on a Rule line."""
        return self.blocks.contains_kind(BlockKind.Rule) and self.blocks.get(self._line_of(i)).kind == BlockKind.Rule

    def out_of_rule(self, i: Int, forward: Bool) -> Int:
        """Move `i` off any Rule line, falling back to the other side (Rust out_of_rule)."""
        if not self.on_rule(i):
            return i
        var line = self._line_of(i)
        var line_count = count_lines(self.text)
        var rule = Block(BlockKind.Rule)
        var after = self.blocks.find_next_not(line, line_count, rule)
        var before = self.blocks.find_prev_not(line, rule)
        if forward:
            if after >= 0:
                return self._line_bounds(after)[0]
            if before >= 0:
                return self._line_bounds(before)[1]
        else:
            if before >= 0:
                return self._line_bounds(before)[1]
            if after >= 0:
                return self._line_bounds(after)[0]
        return i

    def extend_out_of_rule(self, i: Int, forward: Bool) -> Int:
        """Step an extending endpoint over Rule lines, still reaching leading or trailing ones."""
        if not self.on_rule(i):
            return i
        var line = self._line_of(i)
        var rule = Block(BlockKind.Rule)
        if forward:
            var after = self.blocks.find_next_not(line, count_lines(self.text), rule)
            return self._line_bounds(after)[0] if after >= 0 else self.text.byte_length()
        var before = self.blocks.find_prev_not(line, rule)
        return self._line_bounds(before)[1] if before >= 0 else 0

    def _snap_off_rules(mut self, forward: Bool):
        if self.anchor == self.focus and self.on_rule(self.focus):
            var to = self.out_of_rule(self.focus, forward)
            self.anchor = to
            self.focus = to

    def insert_rule(mut self):
        """Insert a horizontal rule at the caret or selection and put the caret on the paragraph
        after it, as one undo step."""
        if self.secure_mode or self.single_line or not self.allows_block(Block(BlockKind.Rule)):
            return
        self.sync_invariants()
        self.clear_secondary_carets()
        self.begin_undo_group()
        var bounds = self.range()
        var pos = bounds[0]
        if bounds[0] < bounds[1]:
            self._replace_range_impl(bounds[0], bounds[1], String(""), bounds[0], False, False)
        var line_idx = self._line_of(pos)
        var lb = self._line_bounds(line_idx)
        var cur_blk = self.blocks.get(line_idx)
        var is_last = lb[1] == self.text.byte_length()
        var rule = Block(BlockKind.Rule)
        self.disarm_typing_style()
        if lb[0] == lb[1] and cur_blk.kind != BlockKind.Rule:
            _ = self.blocks.set(line_idx, rule)
            if is_last:
                self._replace_range_impl(pos, pos, String("\n"), -1, False, False)
                _ = self.blocks.set(line_idx + 1, Block())
            else:
                var next_pos = self.out_of_rule(pos, True)
                self.anchor = next_pos
                self.focus = next_pos
        elif lb[0] == lb[1]:
            self._replace_range_impl(pos, pos, String("\n"), -1, False, False)
            _ = self.blocks.set(line_idx + 1, Block())
        elif pos == lb[0]:
            self._replace_range_impl(pos, pos, String("\n"), -1, False, False)
            _ = self.blocks.set(line_idx + 1, cur_blk)
            _ = self.blocks.set(line_idx, rule)
        else:
            self._replace_range_impl(pos, pos, String("\n\n"), -1, False, False)
            _ = self.blocks.set(line_idx + 1, rule)
            _ = self.blocks.set(line_idx + 2, Block())
        self.sync_invariants()
        self.end_undo_group()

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

    def selected_with_pills(
        self, replacements: List[Tuple[String, String]], mut seen: List[String]
    ) -> String:
        """Rust selected_with_pills with the closure as a table: a pill whose id is a key gets
        the paired text (Some), any other pill keeps its label (None). `seen` collects the ids
        the closure would have been called with. Partly selected pills keep raw bytes."""
        var bounds = self.range()
        var a = bounds[0]
        var b = bounds[1]
        if a == b or self.secure_mode:
            return String("")
        var out = String()
        var at = a
        var rows = self.pills()
        for i in range(len(rows)):
            var ps = rows[i][0]
            var pe = rows[i][1]
            if pe <= a:
                continue
            if ps >= b:
                break
            if ps < at or pe > b:
                continue
            out += self.text[byte=at:ps]
            seen.append(rows[i][2].copy())
            var found = False
            for j in range(len(replacements)):
                if replacements[j][0] == rows[i][2]:
                    out += replacements[j][1]
                    found = True
                    break
            if not found:
                out += self.text[byte=ps:pe]
            at = pe
        out += self.text[byte=at:b]
        return out^

    def _line_of(self, byte: Int) -> Int:
        var line = 0
        var bytes = self.text.as_bytes()
        for i in range(min(byte, len(bytes))):
            if bytes[i] == 10:
                line += 1
        return line

    def selected_line_range(self) -> Tuple[Int, Int]:
        """Line indexes `first..=last` covered by the selection (Rust selected_line_range)."""
        var bounds = self.range()
        var first = self._line_of(bounds[0])
        var last = self._line_of(bounds[1])
        var bytes = self.text.as_bytes()
        if bounds[1] > bounds[0] and bytes[bounds[1] - 1] == 10:
            last = self._line_of(bounds[1] - 1)
        return (first, max(last, first))

    def active_block(self) -> Block:
        """The block of the paragraph at the caret or selection start."""
        if self.blocks.is_empty():
            return Block()
        return self.blocks.get(self.selected_line_range()[0])

    def _commit_block_change(mut self, first: Int, last: Int, block: Block, keep_list_level: Bool):
        self.break_history_group()
        var before_text = self.text.copy()
        var before = self._history_meta()
        var dense = self.blocks_dense()
        for i in range(first, min(last + 1, len(dense))):
            var cur = dense[i]
            if keep_list_level and cur.is_list() and block.is_list() and block.level == 0:
                dense[i] = Block(block.kind, cur.level)
            else:
                dense[i] = block
        self.blocks.set_dense(dense)
        if block.kind == BlockKind.Code:
            self.disarm_typing_style()
        self.sync_invariants()
        self.record_change(before_text, before, KIND_OTHER)

    def set_block(mut self, block: Block):
        """Set the block of every selected paragraph unless the field disallows it. A Rule request
        turns a single empty line into a rule, otherwise it inserts one (insert_rule)."""
        if self.secure_mode or self.single_line or not self.allows_block(block):
            return
        self.sync_invariants()
        var rows = self.selected_line_range()
        if block.kind == BlockKind.Rule:
            if rows[0] == rows[1] and self._line_bounds(rows[0])[0] == self._line_bounds(rows[0])[1]:
                self.break_history_group()
                var before_text = self.text.copy()
                var before = self._history_meta()
                _ = self.blocks.set(rows[0], block)
                self.disarm_typing_style()
                self.sync_invariants()
                self._snap_off_rules(True)
                self.record_change(before_text, before, KIND_OTHER)
            else:
                self.insert_rule()
            return
        self._commit_block_change(rows[0], rows[1], block, False)

    def toggle_block(mut self, block: Block):
        """Reset to Paragraph when every selected line already has this block kind (same heading
        level), else set it, keeping list nesting across Bullet/Numbered switches."""
        if self.secure_mode or self.single_line or not self.allows_block(block):
            return
        self.sync_invariants()
        var rows = self.selected_line_range()
        var all_same = True
        for i in range(rows[0], rows[1] + 1):
            var cur = self.blocks.get(i)
            if cur.kind != block.kind or (block.kind == BlockKind.Heading and cur.level != block.level):
                all_same = False
        if all_same:
            self.set_block(Block())
        elif block.kind == BlockKind.Rule:
            self.insert_rule()
        else:
            self._commit_block_change(rows[0], rows[1], block, True)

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
        # Rust rejects a pill before syncing: the budget check reads raw state only.
        var probe = self.cover_pills(
            _floor_char(self.text, min(start, end)), _floor_char(self.text, max(start, end))
        )
        if not self._fits_all(probe[0], probe[1], clean, 2):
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
        var pill_hashes = (UInt64(0), UInt64(0))
        if not self.secure_mode:
            pill_hashes = text_fingerprint_splice_pair(self.text, a, b, clean)
        self.text = replaced^
        self._bump_rev_splice(pill_hashes[0], pill_hashes[1], a, b - a, ins_len)
        self.marks = next_marks^
        self.marks.append(MarkRange(a, a + ins_len, Mark(MARK_PILL, id^)))
        self.extra_carets = List[Tuple[Int, Int]]()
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
        """Programmatic insert (Rust TextEdit::insert): capped only by AllEdits budgets. With
        secondary carets the text goes in at every caret (budget not applied to that path)."""
        if self.has_extra_carets():
            var spans = self._caret_spans()
            var reps = _repeated(text, len(spans))
            self._multi_replace(spans^, reps^)
            return
        var bounds = self.range()
        self._replace_range_impl(bounds[0], bounds[1], text, -1, True, True, True, 2)

    def paste(mut self, text: String):
        """User paste: sanitized, then capped by the active input budget. With secondary carets
        a line-per-caret paste (one line for each caret, in document order) is distributed, and
        any other paste goes in full at every caret."""
        var clean = self.sanitize(text)
        if self.has_extra_carets():
            var spans = self._caret_spans()
            var n = len(spans)
            var lines = _split_lf(clean)
            var reps = _repeated(clean, n)
            if len(lines) == n:
                var order = _order_by_start(spans)
                for k in range(n):
                    reps[order[k]] = lines[k].copy()
            self._multi_replace(spans^, reps^)
            return
        var bounds = self.range()
        self._replace_range_impl(bounds[0], bounds[1], clean^, -1, True, True, True, 1)

    def carets(self) -> List[Tuple[Int, Int]]:
        """Every caret as (anchor, focus): the primary first, then the secondary carets."""
        var out = List[Tuple[Int, Int]]()
        out.append((self.anchor, self.focus))
        for i in range(len(self.extra_carets)):
            out.append(self.extra_carets[i])
        return out^

    def has_extra_carets(self) -> Bool:
        return len(self.extra_carets) > 0

    def clear_secondary_carets(mut self):
        self.extra_carets = List[Tuple[Int, Int]]()

    def set_carets(mut self, carets: List[Tuple[Int, Int]]):
        """Rust set_carets: the first entry is the primary caret, the rest are secondary. Offsets
        are floored to char boundaries and exact duplicates dropped. Secure fields keep only the
        primary caret. An empty list is a no-op."""
        if len(carets) == 0:
            return
        var a = _floor_char(self.text, carets[0][0])
        var f = _floor_char(self.text, carets[0][1])
        self.anchor = a
        self.focus = f
        var next = List[Tuple[Int, Int]]()
        if not self.secure_mode:
            for i in range(1, len(carets)):
                var c = (_floor_char(self.text, carets[i][0]), _floor_char(self.text, carets[i][1]))
                var dup = c[0] == a and c[1] == f
                for j in range(len(next)):
                    if next[j][0] == c[0] and next[j][1] == c[1]:
                        dup = True
                if not dup:
                    next.append(c)
        self.extra_carets = next^
        self._normalize_carets()
        self.sync_invariants()

    def _normalize_carets(mut self):
        """Rust normalize_carets: secondary carets sorted by low offset, overlapping carets merged
        (a secondary that overlaps the primary grows it, keeping the primary's direction)."""
        if self.secure_mode:
            self.extra_carets = List[Tuple[Int, Int]]()
            return
        var prim = (self.anchor, self.focus)
        var sorted_extra = List[Tuple[Int, Int]]()
        for c in self.extra_carets:
            var pos = len(sorted_extra)
            while pos > 0 and min(sorted_extra[pos - 1][0], sorted_extra[pos - 1][1]) > min(c[0], c[1]):
                pos -= 1
            sorted_extra.insert(pos, c)
        var out = List[Tuple[Int, Int]]()
        for c in sorted_extra:
            if len(out) > 0 and _caret_overlap(out[len(out) - 1], c):
                var last = out.pop()
                out.append((
                    min(min(last[0], last[1]), min(c[0], c[1])),
                    max(max(last[0], last[1]), max(c[0], c[1])),
                ))
            else:
                out.append(c)
        var merged = True
        while merged:
            merged = False
            var j = 0
            while j < len(out):
                if _caret_overlap(prim, out[j]):
                    prim = _caret_union(prim, out[j])
                    _ = out.pop(j)
                    merged = True
                else:
                    j += 1
        self.anchor = prim[0]
        self.focus = prim[1]
        self.extra_carets = out^

    def add_selection(mut self, anchor: Int, focus: Int) -> Bool:
        """Rust add_selection: add a caret (collapsed when anchor == focus). Returns True when the
        caret set changed, including when the new caret merges into an existing one. Ignored in
        secure fields."""
        if self.secure_mode:
            return False
        var before = self.carets()
        var next = (_floor_char(self.text, anchor), _floor_char(self.text, focus))
        self.extra_carets.append(next)
        self._normalize_carets()
        return not _same_carets(before, self.carets())

    def add_caret(mut self, at: Int):
        """Add a collapsed caret at `at`. Ignored in secure fields, at an existing caret, or inside
        an existing selection (use add_selection for the Bool result)."""
        _ = self.add_selection(at, at)

    def _move_all(mut self, kind: Int, extend: Bool):
        """Move every caret: kind 0 left, 1 right, 2 line start, 3 line end. Without extend a
        selection collapses to its near edge (left/right only). Carets that meet merge."""
        var n = self.text.byte_length()
        var out = List[Tuple[Int, Int]]()
        for c in self.carets():
            var lo = min(c[0], c[1])
            var hi = max(c[0], c[1])
            if kind <= 1 and not extend and lo != hi:
                var edge = hi if kind == 1 else lo
                out.append((edge, edge))
                continue
            var target: Int
            if kind == 0:
                target = prev_grapheme_boundary(self.text, c[1]) if c[1] > 0 else 0
            elif kind == 1:
                target = next_grapheme_boundary(self.text, c[1]) if c[1] < n else n
            elif kind == 2:
                target = line_edge(self.text, c[1], False)
            else:
                target = line_edge(self.text, c[1], True)
            out.append((c[0] if extend else target, target))
        self.anchor = out[0][0]
        self.focus = out[0][1]
        var rest = List[Tuple[Int, Int]]()
        for i in range(1, len(out)):
            rest.append(out[i])
        self.extra_carets = rest^
        self._normalize_carets()

    def add_caret_above(mut self) -> Bool:
        """Rust add_caret_above (LF lines): a caret on the line above the topmost caret, at the
        same scalar column and clamped to that line's end. Returns False on the first line."""
        return self._add_caret_vertical(False)

    def add_caret_below(mut self) -> Bool:
        """Rust add_caret_below (LF lines): a caret on the line below the bottommost caret."""
        return self._add_caret_vertical(True)

    def _add_caret_vertical(mut self, down: Bool) -> Bool:
        if self.secure_mode:
            return False
        self.sync_invariants()
        var pivot = self.focus
        for c in self.carets():
            if (down and c[1] > pivot) or (not down and c[1] < pivot):
                pivot = c[1]
        if _mid_crlf(self.text, pivot):
            pivot -= 1
        var bytes = self.text.as_bytes()
        var starts = _line_starts(self.text)
        var line = 0
        for i in range(pivot):
            if bytes[i] == 10:
                line += 1
        var target_line = line + 1 if down else line - 1
        if target_line < 0 or target_line >= len(starts):
            return False
        var ls = starts[line]
        var column = 0
        for i in range(ls, min(pivot, _line_text_end(self.text, ls))):
            if (bytes[i] & 0xC0) != 0x80:
                column += 1
        var ts = starts[target_line]
        var te = _line_text_end(self.text, ts)
        var pos = ts
        var seen = 0
        while pos < te and seen < column:
            pos += 1
            while pos < te and (bytes[pos] & 0xC0) == 0x80:
                pos += 1
            seen += 1
        return self.add_selection(pos, pos)

    def add_next_occurrence(mut self) -> Bool:
        """Rust add_next_occurrence: a collapsed primary selects the word under it. Otherwise
        the next match of the primary selection (searching after the last caret, then wrapping)
        that touches no caret is added. Returns False in secure fields or when nothing fits."""
        if self.secure_mode:
            return False
        self.sync_invariants()
        var bounds = self.range()
        var pa = bounds[0]
        var pb = bounds[1]
        if pa == pb:
            var bytes = self.text.as_bytes()
            var ws = pa
            while ws > 0 and _is_word_byte(bytes[ws - 1]):
                ws -= 1
            var we = pa
            while we < len(bytes) and _is_word_byte(bytes[we]):
                we += 1
            if ws == we:
                return False
            self.anchor = ws
            self.focus = we
            self._normalize_carets()
            return True
        var needle = String(self.text[byte=pa:pb])
        var forward = self.focus >= self.anchor
        var covered = List[Tuple[Int, Int]]()
        for c in self.carets():
            var lo = min(c[0], c[1])
            var hi = max(c[0], c[1])
            var pos = len(covered)
            while pos > 0 and covered[pos - 1][0] > lo:
                pos -= 1
            covered.insert(pos, (lo, hi))
        var start_from = covered[len(covered) - 1][1]
        var found = _first_free_match(self.text, needle, start_from, self.text.byte_length(), covered)
        if found < 0:
            found = _first_free_match(self.text, needle, 0, start_from, covered)
        if found < 0:
            return False
        var m = needle.byte_length()
        if forward:
            return self.add_selection(found, found + m)
        return self.add_selection(found + m, found)

    def _caret_spans(self) -> List[Tuple[Int, Int]]:
        """Each caret's selected span as (low, high), widened over pills, primary first."""
        var out = List[Tuple[Int, Int]]()
        for c in self.carets():
            var lo = _floor_char(self.text, min(c[0], c[1]))
            var hi = _floor_char(self.text, max(c[0], c[1]))
            var snapped = _snap_span(self.text, lo, hi)
            var covered = self.cover_pills(snapped[0], snapped[1])
            out.append((covered[0], covered[1]))
        return out^

    def _delete_spans(self, forward: Bool) -> List[Tuple[Int, Int]]:
        """Each caret's delete span: its selection, or the grapheme before (or after) a collapsed
        caret, widened over pills."""
        var out = List[Tuple[Int, Int]]()
        var n = self.text.byte_length()
        for c in self.carets():
            var lo = _floor_char(self.text, min(c[0], c[1]))
            var hi = _floor_char(self.text, max(c[0], c[1]))
            if lo != hi:
                var widened = _snap_span(self.text, lo, hi)
                lo = widened[0]
                hi = widened[1]
            if lo == hi:
                if forward and hi < n:
                    hi = next_grapheme_boundary(self.text, hi)
                elif not forward and lo > 0:
                    lo = prev_grapheme_boundary(self.text, lo)
            var covered = self.cover_pills(lo, hi)
            out.append((covered[0], covered[1]))
        return out^

    def _multi_replace(
        mut self, var spans: List[Tuple[Int, Int]], var replacements: List[String], kind: Int = KIND_OTHER
    ):
        """Replace every caret span with its replacement (`replacements[i]` belongs to `spans[i]`)
        as one undo step. Overlapping spans and spans sharing a start merge into one edit, which
        takes the replacement of its lowest span. Edits run low to high, each shifted by the
        length change of the edits before it, so every caret lands after its own edit."""
        self.sync_invariants()
        var n = len(spans)
        if n == 0:
            return
        var order = _order_by_start(spans)
        var g_lo = List[Int]()
        var g_hi = List[Int]()
        var g_rep = List[String]()
        var group_of = List[Int]()
        for _ in range(n):
            group_of.append(0)
        for k in range(n):
            var i = order[k]
            var lo = spans[i][0]
            var hi = spans[i][1]
            var last = len(g_lo) - 1
            if last >= 0 and (lo < g_hi[last] or lo == g_lo[last]):
                if hi > g_hi[last]:
                    g_hi[last] = hi
            else:
                g_lo.append(lo)
                g_hi.append(hi)
                g_rep.append(replacements[i].copy())
                last = len(g_lo) - 1
            group_of[i] = last
        var orig_len = self.text.byte_length()
        var landing = List[Int]()
        # One change for every caret edit: typing (KIND_TEXT) joins the open undo run, as Rust does.
        var before_text = self.text.copy()
        var before = self._history_meta()
        var rev_before = self.content_rev
        self.undo_group_depth += 1
        for g in range(len(g_lo)):
            var shift = self.text.byte_length() - orig_len
            self._replace_range_impl(
                g_lo[g] + shift, g_hi[g] + shift, g_rep[g].copy(), -1, False
            )
            landing.append(self.focus)
        self.anchor = landing[group_of[0]]
        self.focus = self.anchor
        var extras = List[Tuple[Int, Int]]()
        if not self.secure_mode:
            for g in range(len(g_lo)):
                if g != group_of[0]:
                    extras.append((landing[g], landing[g]))
        self.extra_carets = extras^
        # Several changed spans are several hunks: no single splice describes the edit.
        if self.content_rev - rev_before > 1:
            self._last_edit = None
            self._prev_edit = None
        self.sync_invariants()
        self.undo_group_depth -= 1
        self.record_change(before_text, before, kind)

    def insert_all(mut self, text: String):
        """Rust insert across all carets: sanitized text replaces every selection in one undo
        step. Does not apply the input budget or inherited typing marks yet."""
        var clean = self.sanitize(text)
        if clean.byte_length() == 0:
            return
        var spans = self._caret_spans()
        var reps = _repeated(clean, len(spans))
        self._multi_replace(spans^, reps^, KIND_TEXT)

    def backspace_all(mut self):
        """Delete the selection, or the grapheme before each collapsed caret, in one undo step."""
        var spans = self._delete_spans(False)
        var reps = _repeated(String(""), len(spans))
        self._multi_replace(spans^, reps^, KIND_DELETE)

    def delete_all(mut self):
        """Delete the selection, or the grapheme after each collapsed caret, in one undo step."""
        var spans = self._delete_spans(True)
        var reps = _repeated(String(""), len(spans))
        self._multi_replace(spans^, reps^, KIND_DELETE)

    def _kill_span_to_end(self, at: Int, paragraph: Bool) -> Tuple[Int, Int]:
        """The span a collapsed caret at `at` kills for Ctrl+K: to the end of its line (or
        paragraph), or the line break there when already at the end. Matches commands.rs
        kill_to_end_range: a line kill at the end removes only a newline (CRLF as one unit)."""
        var n = self.text.byte_length()
        var from_ = _floor_char(self.text, at)
        if _mid_crlf(self.text, from_):
            from_ -= 1
        if from_ >= n:
            return (from_, from_)
        var to = paragraph_edge(self.text, from_, True) if paragraph else line_edge(self.text, from_, True)
        if to > from_:
            return (from_, to)
        var bytes = self.text.as_bytes()
        if bytes[from_] == 13 and from_ + 1 < n and bytes[from_ + 1] == 10:
            return (from_, from_ + 2)
        if paragraph or bytes[from_] == 10:
            var i = from_ + 1
            while i < n and (bytes[i] & 0xC0) == 0x80:
                i += 1
            return (from_, i)
        return (from_, from_)

    def kill_to_end_all(mut self, paragraph: Bool = False):
        """Ctrl+K at every caret as one undo step: each selection is deleted, and each collapsed
        caret kills to the end of its line (or the line break there). Matches multi_caret
        multi_delete_to_end and the single-caret Ctrl+K branch of input.rs."""
        self.sync_invariants()
        self.break_history_group()
        var spans = List[Tuple[Int, Int]]()
        var reps = List[String]()
        var any_delete = False
        for c in self.carets():
            var lo = _floor_char(self.text, min(c[0], c[1]))
            var hi = _floor_char(self.text, max(c[0], c[1]))
            var span = _snap_span(self.text, lo, hi) if lo != hi else self._kill_span_to_end(lo, paragraph)
            if span[0] < span[1]:
                any_delete = True
            var covered = self.cover_pills(span[0], span[1])
            spans.append((covered[0], covered[1]))
            reps.append(String(""))
        if not any_delete:
            return
        self._multi_replace(spans^, reps^, KIND_DELETE_RUN)

    def selected_text(self) -> String:
        """Copy: the text of every non-empty selection in document order, joined by newlines.
        Secure fields copy nothing. Matches multi_caret copy."""
        if self.secure_mode:
            return String("")
        var spans = self._caret_spans()
        var order = _order_by_start(spans)
        var out = String("")
        var first = True
        for k in range(len(order)):
            var s = spans[order[k]]
            if s[0] < s[1]:
                if not first:
                    out += String("\n")
                out += String(self.text[byte=s[0]:s[1]])
                first = False
        return out^

    def cut_selections(mut self) -> String:
        """Cut: copy every non-empty selection, then delete them all as one undo step. Collapsed
        carets stay where they are. Secure fields cut nothing."""
        var copied = self.selected_text()
        if copied.byte_length() == 0:
            return copied^
        self.sync_invariants()
        var spans = self._caret_spans()
        var reps = _repeated(String(""), len(spans))
        self._multi_replace(spans^, reps^, KIND_DELETE_RUN)
        return copied^

    def _delete_range(mut self, start: Int, end: Int):
        var a = min(start, end)
        var b = max(start, end)
        if a == b:
            return
        var covered = self.cover_pills(a, b)
        a = covered[0]
        b = covered[1]
        self._replace_range_impl(a, b, String(""), a, False)

    def _move_horizontal(mut self, right: Bool, extend: Bool, word: Bool = False):
        var bounds = self.range()
        if not extend and bounds[0] != bounds[1]:
            self.set_caret(bounds[1] if right else bounds[0])
            return
        var target = next_grapheme_boundary(self.text, self.focus) if right else prev_grapheme_boundary(self.text, self.focus)
        if word:
            target = next_word_in(self.text, self.focus) if right else prev_word_in(self.text, self.focus)
        target = self.out_of_pill(target, right)
        for pill in self.pills():
            if right and self.focus == pill[0]:
                target = pill[1]
                break
            if not right and self.focus == pill[1]:
                target = pill[0]
                break
        if extend:
            target = self.extend_out_of_rule(target, right)
        self.set_selection(self.anchor if extend else target, target)

    def _set_block_at_line(mut self, line: Int, block: Block):
        var before_text = self.text.copy()
        var before = self._history_meta()
        var dense = self.blocks_dense()
        if line < 0 or line >= len(dense) or dense[line] == block:
            return
        dense[line] = block
        self.blocks.set_dense(dense)
        self.sync_invariants()
        self.break_history_group()
        self.record_change(before_text, before, KIND_OTHER)

    def _insert_line_break(mut self, next_block: Block, soft_break: Bool = False):
        self.sync_invariants()
        var bounds = self.range()
        if self._budget_rejects(bounds[0], bounds[1], String("\n"), 1):
            return
        var line_start = 0
        for i in range(min(bounds[0], self.text.byte_length())):
            if self.text.as_bytes()[i] == 10:
                line_start += 1
        var old_blocks = self.blocks_dense()
        var old_soft_breaks = self.soft_breaks.copy()
        var current_block = self.blocks.get(line_start)
        var removed_lines = count_lines(String(self.text[byte=bounds[0]:bounds[1]])) - 1
        self.begin_undo_group()
        self._replace_range_impl(bounds[0], bounds[1], String("\n"), -1, False)
        var line_delta = 1 - removed_lines
        var new_blocks = List[Block]()
        var line_count = count_lines(self.text)
        for line in range(line_count):
            var block = Block()
            if line < line_start:
                if line < len(old_blocks):
                    block = old_blocks[line]
            elif line == line_start:
                block = current_block
            elif line == line_start + 1:
                block = next_block
            else:
                var old_line = line - line_delta
                if old_line >= 0 and old_line < len(old_blocks):
                    block = old_blocks[old_line]
            if not self.allows_block(block):
                block = Block()
            new_blocks.append(block)
        self.blocks.set_dense(new_blocks)
        var new_soft_breaks = List[Int]()
        for old_break in old_soft_breaks:
            if old_break <= line_start:
                new_soft_breaks.append(old_break)
            elif old_break > line_start + removed_lines:
                new_soft_breaks.append(old_break + line_delta)
        if soft_break:
            new_soft_breaks.append(line_start + 1)
        self.soft_breaks = new_soft_breaks^
        self.sync_invariants()
        self.end_undo_group()

    def format_chord(mut self, chord: UInt32) -> Bool:
        """Apply the plain B/I/U editing chord only in rich mode."""
        if not self.rich:
            return False
        var mark = Mark(MARK_BOLD)
        if chord == 105:
            mark = Mark(MARK_ITALIC)
        elif chord == 117:
            mark = Mark(MARK_UNDERLINE)
        elif chord != 98:
            return False
        if not self.allows_mark(mark):
            return True
        var bounds = self.range()
        if bounds[0] == bounds[1]:
            return True
        var covered = False
        for i in range(len(self.marks)):
            ref existing = self.marks[i]
            if existing.mark.kind == mark.kind and existing.start <= bounds[0] and bounds[1] <= existing.end:
                covered = True
                break
        var next_marks = List[MarkRange]()
        if covered:
            for i in range(len(self.marks)):
                ref existing = self.marks[i]
                if existing.mark.kind != mark.kind or existing.end <= bounds[0] or existing.start >= bounds[1]:
                    next_marks.append(existing.copy())
                else:
                    if existing.start < bounds[0]:
                        next_marks.append(MarkRange(existing.start, bounds[0], existing.mark.copy()))
                    if existing.end > bounds[1]:
                        next_marks.append(MarkRange(bounds[1], existing.end, existing.mark.copy()))
        else:
            for i in range(len(self.marks)):
                next_marks.append(self.marks[i].copy())
            next_marks.append(MarkRange(bounds[0], bounds[1], mark^))
        self.set_marks(next_marks^)
        return True

    def key(mut self, key: Key, shift: Bool = False, alt: Bool = False) -> EditOutcome:
        """Apply a layout-free key to rich text, treating pills as atomic ranges."""
        self.sync_invariants()
        if (key == Key.Enter or key == Key.Escape) and self.composition.is_composing():
            return EditOutcome(False, False)
        if self.has_extra_carets():
            # Secondary carets: Escape collapses them without blurring; navigation and
            # deletion apply to every caret.
            if key == Key.Escape:
                self.clear_secondary_carets()
                return EditOutcome(False, False)
            if key == Key.Left:
                self._move_all(0, shift)
                return EditOutcome(False, False)
            if key == Key.Right:
                self._move_all(1, shift)
                return EditOutcome(False, False)
            if key == Key.Home:
                self._move_all(2, shift)
                return EditOutcome(False, False)
            if key == Key.End:
                self._move_all(3, shift)
                return EditOutcome(False, False)
            if key == Key.Backspace:
                self.backspace_all()
                return EditOutcome(False, False)
            if key == Key.Delete:
                self.delete_all()
                return EditOutcome(False, False)
        if (
            not shift
            and (key == Key.Right or key == Key.Down)
            and self.anchor == self.focus
            and not self.secure_mode
            and not self.single_line
        ):
            var n = self.text.byte_length()
            var last_line = count_lines(self.text) - 1
            var last_block = self.blocks.get(last_line)
            if (last_block.kind == BlockKind.Code or last_block.kind == BlockKind.Quote) and self.focus == n:
                self._insert_line_break(Block())
                return EditOutcome(False, False)
            if last_block.kind == BlockKind.Rule:
                var prev = self.blocks.find_prev_not(last_line + 1, Block(BlockKind.Rule))
                var stop = self._line_bounds(prev)[1] if prev >= 0 else n
                if self.focus == stop or self.focus == n:
                    self.anchor = n
                    self.focus = n
                    self._insert_line_break(Block())
                    return EditOutcome(False, False)
        if key == Key.Left:
            self._move_horizontal(False, shift, alt)
        elif key == Key.Right:
            self._move_horizontal(True, shift, alt)
        elif key == Key.Up:
            self.set_selection(self.anchor if shift else 0, 0)
        elif key == Key.Down:
            var end = self.text.byte_length()
            self.set_selection(self.anchor if shift else end, end)
        elif key == Key.Home:
            var target = line_edge(self.text, self.focus, False)
            self.set_selection(self.anchor if shift else target, target)
        elif key == Key.End:
            var target = line_edge(self.text, self.focus, True)
            self.set_selection(self.anchor if shift else target, target)
        elif key == Key.Backspace:
            var bounds = self.range()
            var start = bounds[0]
            var end = bounds[1]
            if start == end and not alt and self._backspace_block_start(start):
                return EditOutcome(False, False)
            if start == end:
                var found_pill = False
                for pill in self.pills():
                    if pill[1] == start:
                        start = pill[0]
                        found_pill = True
                        break
                if not found_pill and start > 0:
                    start = prev_word_in(self.text, start) if alt else prev_backspace(self.text, start)
            self._delete_range(start, end)
        elif key == Key.Delete:
            var bounds = self.range()
            var start = bounds[0]
            var end = bounds[1]
            if start == end:
                var found_pill = False
                for pill in self.pills():
                    if pill[0] == end:
                        end = pill[1]
                        found_pill = True
                        break
                if not found_pill and end < self.text.byte_length():
                    end = next_word_in(self.text, end) if alt else next_grapheme_boundary(self.text, end)
            self._delete_range(start, end)
        elif key == Key.Enter:
            if self.single_line:
                return EditOutcome(True, False)
            var bounds = self.range()
            var line = 0
            var line_start = 0
            for i in range(min(bounds[0], self.text.byte_length())):
                if self.text.as_bytes()[i] == 10:
                    line += 1
                    line_start = i + 1
            var line_end = line_start
            while line_end < self.text.byte_length() and self.text.as_bytes()[line_end] != 10:
                line_end += 1
            var current_block = self.blocks.get(line)
            var empty_line = bounds[0] == bounds[1] and line_start == line_end
            if shift or alt:
                var next_block = current_block if current_block.kind != BlockKind.Rule else Block()
                self._insert_line_break(next_block, shift and self.rich and current_block.kind != BlockKind.Rule)
            elif (
                current_block.kind == BlockKind.Code
                or current_block.kind == BlockKind.Quote
                or current_block.kind == BlockKind.Bullet
                or current_block.kind == BlockKind.Numbered
            ):
                var next_is_code = self.blocks.get(line + 1).kind == BlockKind.Code
                if empty_line and not (current_block.kind == BlockKind.Code and next_is_code):
                    self._set_block_at_line(line, Block())
                else:
                    self._insert_line_break(current_block)
            elif current_block.kind == BlockKind.Heading:
                if empty_line:
                    self._set_block_at_line(line, Block())
                else:
                    self._insert_line_break(Block())
            elif current_block.kind == BlockKind.Rule:
                self._insert_line_break(Block())
            elif self.return_inserts_newline:
                self._insert_line_break(Block())
            else:
                return EditOutcome(True, False)
        elif key == Key.Tab:
            if self.rich and not self.secure_mode and not self.single_line and not alt:
                var line = 0
                for i in range(min(self.focus, self.text.byte_length())):
                    if self.text.as_bytes()[i] == 10:
                        line += 1
                var block = self.blocks.get(line)
                if block.kind == BlockKind.Code and not shift:
                    self.key_text(String("\t"))
                elif block.kind == BlockKind.Bullet or block.kind == BlockKind.Numbered:
                    if shift:
                        if block.level == 0:
                            self._set_block_at_line(line, Block())
                        else:
                            self._set_block_at_line(line, Block(block.kind, block.level - 1))
                    elif block.level < 3:
                        self._set_block_at_line(line, Block(block.kind, block.level + 1))
        elif key == Key.Escape:
            return EditOutcome(False, True)
        return EditOutcome(False, False)

    def _backspace_block_start(mut self, at: Int) -> Bool:
        """Rust Backspace at the start of a non-paragraph block: unwrap or outdent it instead of
        deleting. Rule lines are not handled (Rule caret support is not ported). True if handled."""
        var line_idx = self._line_of(at)
        var blk = self.blocks.get(line_idx)
        if blk.kind == BlockKind.Paragraph or blk.kind == BlockKind.Rule:
            return False
        var bytes = self.text.as_bytes()
        var seen = 0
        var i = 0
        while seen < line_idx and i < len(bytes):
            if bytes[i] == 10:
                seen += 1
            i += 1
        var line_start = i
        var line_end = line_start
        while line_end < len(bytes) and bytes[line_end] != 10:
            line_end += 1
        if at != line_start:
            return False
        for j in range(len(self.soft_breaks)):
            if self.soft_breaks[j] == line_idx:
                return False
        if blk.is_list():
            if blk.level > 0:
                self.set_block(Block(blk.kind, blk.level - 1))
            else:
                self.set_block(Block())
        elif blk.kind == BlockKind.Heading:
            self.set_block(Block())
        elif at == 0 or line_start == line_end:
            self.set_block(Block())
        else:
            self._delete_range(prev_backspace(self.text, at), at)
        return True

    def key_text(mut self, text: String):
        """Insert sanitized typed scalars, then run the configured text substitutions. With
        secondary carets each scalar goes in at every caret and substitutions do not run."""
        self.sync_invariants()
        if self.has_extra_carets():
            for scalar in text.codepoints():
                var typed_clean = self.sanitize(String(scalar))
                if typed_clean.byte_length() > 0:
                    self.insert_all(typed_clean)
            return
        for scalar in text.codepoints():
            var typed = scalar.to_u32()
            var clean = self.sanitize(String(scalar))
            if clean.byte_length() == 0:
                continue
            var bounds = self.range()
            # Rust fits typed input against the raw selection, then covers pills.
            var fitted = self._fit_budget(bounds[0], bounds[1], clean, 1)
            if fitted.byte_length() == 0:
                continue
            var covered = self.cover_pills(bounds[0], bounds[1])
            var start = covered[0]
            var end = covered[1]
            var inserted_len = fitted.byte_length()
            self._replace_range_impl(start, end, fitted^, -1, False, True, False, 0)
            var insert_end = self.focus
            var insert_start = insert_end - inserted_len
            _ = self.try_substitute_after_typed(typed, insert_start, insert_end)

    def apply_command(
        mut self,
        command: EditCmd,
        mut kill_buffer: String,
        read_only: Bool = False,
        macos: Bool = False,
    ) -> EditOutcome:
        """Apply the layout-free editing commands that operate on RichEdit state."""
        self.sync_invariants()
        var kind = command.kind
        var extend = command.extend
        var n = self.text.byte_length()
        var target: Int
        if read_only and not command.is_read_only_safe():
            return EditOutcome(False, False)
        if kind == EditCmdKind.MoveForward or kind == EditCmdKind.MoveRight:
            _ = self.key(Key.Right, extend)
        elif kind == EditCmdKind.MoveBackward or kind == EditCmdKind.MoveLeft:
            _ = self.key(Key.Left, extend)
        elif kind == EditCmdKind.MoveWordForward or kind == EditCmdKind.MoveWordRight:
            var bounds = self.range()
            if not extend and bounds[0] != bounds[1]:
                self.set_caret(bounds[1])
            else:
                target = next_word_in(self.text, self.focus, macos)
                self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveWordBackward or kind == EditCmdKind.MoveWordLeft:
            var bounds = self.range()
            if not extend and bounds[0] != bounds[1]:
                self.set_caret(bounds[0])
            else:
                target = prev_word_in(self.text, self.focus)
                self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveToBeginningOfLine or kind == EditCmdKind.MoveToLeftEndOfLine:
            target = line_edge(self.text, self.focus, False)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveToEndOfLine or kind == EditCmdKind.MoveToRightEndOfLine:
            target = line_edge(self.text, self.focus, True)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveToBeginningOfParagraph:
            target = paragraph_edge(self.text, self.focus, False)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveToEndOfParagraph:
            target = paragraph_edge(self.text, self.focus, True)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveParagraphBackward:
            target = paragraph_edge(self.text, self.focus, False)
            if target == self.focus and target > 0:
                target = paragraph_edge(self.text, target - 1, False)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveParagraphForward:
            target = paragraph_edge(self.text, self.focus, True)
            if target == self.focus and target < n:
                target += 1
                target = line_edge(self.text, target, True)
            self.set_selection(self.anchor if extend else target, target)
        elif kind == EditCmdKind.MoveToBeginningOfDocument or kind == EditCmdKind.MoveUp or kind == EditCmdKind.PageUp:
            self.set_selection(self.anchor if extend else 0, 0)
        elif kind == EditCmdKind.MoveToEndOfDocument or kind == EditCmdKind.MoveDown or kind == EditCmdKind.PageDown:
            self.set_selection(self.anchor if extend else n, n)
        elif kind == EditCmdKind.DeleteBackward:
            _ = self.key(Key.Backspace)
        elif kind == EditCmdKind.DeleteForward:
            _ = self.key(Key.Delete)
        elif kind == EditCmdKind.DeleteWordBackward:
            var bounds = self.range()
            var start = bounds[0] if bounds[0] != bounds[1] else prev_word_in(self.text, bounds[0])
            self._delete_range(start, bounds[1])
        elif kind == EditCmdKind.DeleteWordForward:
            var bounds = self.range()
            var end = bounds[1] if bounds[0] != bounds[1] else next_word_in(self.text, bounds[1], macos)
            self._delete_range(bounds[0], end)
        elif (kind == EditCmdKind.DeleteToEndOfLine or kind == EditCmdKind.DeleteToEndOfParagraph) and self.has_extra_carets():
            self.kill_to_end_all(kind == EditCmdKind.DeleteToEndOfParagraph)
        elif kind == EditCmdKind.DeleteToBeginningOfLine or kind == EditCmdKind.DeleteToBeginningOfParagraph:
            var bounds = self.range()
            var start = line_edge(self.text, bounds[0], False) if kind == EditCmdKind.DeleteToBeginningOfLine else paragraph_edge(self.text, bounds[0], False)
            self._delete_range(start, bounds[1])
        elif kind == EditCmdKind.DeleteToEndOfLine or kind == EditCmdKind.DeleteToEndOfParagraph:
            var bounds = self.range()
            var end = line_edge(self.text, bounds[1], True) if kind == EditCmdKind.DeleteToEndOfLine else paragraph_edge(self.text, bounds[1], True)
            if bounds[0] == bounds[1] and end == bounds[1] and end < n:
                end += 1
            self._delete_range(bounds[0], end)
        elif kind == EditCmdKind.Yank:
            if kill_buffer.byte_length() > 0:
                self.paste(kill_buffer.copy())
        elif kind == EditCmdKind.SelectAll:
            self.set_selection(0, n)
        elif kind == EditCmdKind.SelectLine or kind == EditCmdKind.SelectParagraph:
            var start = line_edge(self.text, self.focus, False) if kind == EditCmdKind.SelectLine else paragraph_edge(self.text, self.focus, False)
            var end = line_edge(self.text, self.focus, True) if kind == EditCmdKind.SelectLine else paragraph_edge(self.text, self.focus, True)
            self.set_selection(start, end)
        elif kind == EditCmdKind.SelectWord:
            var start = prev_word_in(self.text, self.focus)
            var end = next_word_in(self.text, self.focus, macos)
            self.set_selection(start, end)
        elif kind == EditCmdKind.Transpose:
            if self.anchor == self.focus and self.focus > 0 and self.focus < n:
                var start = prev_grapheme_boundary(self.text, self.focus)
                var end = next_grapheme_boundary(self.text, self.focus)
                var swapped = String(self.text[byte=self.focus:end]) + String(self.text[byte=start:self.focus])
                self._replace_range_impl(start, end, swapped^, start + swapped.byte_length(), True)
        elif kind == EditCmdKind.InsertNewline or kind == EditCmdKind.InsertNewlineIgnoringFieldEditor or kind == EditCmdKind.InsertLineBreak:
            _ = self.key(Key.Enter)
        elif kind == EditCmdKind.InsertTab:
            self.key_text(String("\t"))
        elif kind == EditCmdKind.InsertBacktab:
            pass
        return EditOutcome(False, False)

    def ime(mut self, event: ImeEvent):
        """Track IME preedit without changing text; commit through rich replacement/history."""
        if self.secure_mode:
            var cancel = ImeEvent.information(ImeEventKind.Cancel)
            _ = self.composition.step(cancel)
            self.composition_start = self.focus
            self.composition_end = self.focus
            return
        self.sync_invariants()
        var was_composing = self.composition.is_composing()
        if event.kind == ImeEventKind.Preedit and not was_composing:
            var bounds = self.range()
            var covered = self.cover_pills(bounds[0], bounds[1])
            self.composition_start = covered[0]
            self.composition_end = covered[1]
        elif event.kind == ImeEventKind.Commit and not was_composing:
            var bounds = self.range()
            var covered = self.cover_pills(bounds[0], bounds[1])
            self.composition_start = covered[0]
            self.composition_end = covered[1]
        var effect = self.composition.step(event)
        if effect.kind == ImeEffectKind.Commit:
            var clean = self.sanitize(effect.text)
            if self.has_extra_carets():
                # Commit replaces the text at every caret, as one undo step.
                self.insert_all(clean.copy())
            else:
                self._replace_range_impl(
                    self.composition_start, self.composition_end, clean^, -1, False
                )
            self.composition_start = self.focus
            self.composition_end = self.focus
        elif effect.kind == ImeEffectKind.Select:
            self.set_selection(effect.start, effect.end)
        elif event.kind == ImeEventKind.Cancel or event.kind == ImeEventKind.Disabled:
            self.composition_start = self.focus
            self.composition_end = self.focus

    def preedit_text(self) -> Optional[String]:
        return self.composition.preedit()

    def preedit_cursor(self) -> Optional[Tuple[Int, Int]]:
        return self.composition.cursor()

    def preedit_clauses(self) -> List[Clause]:
        return self.composition.clauses()

    def paste_fragment(
        mut self,
        var fragment_text: String,
        var fragment_marks: List[MarkRange],
        fragment_blocks: List[Block],
        fragment_soft_breaks: List[Int],
    ):
        """Splice parsed rich parts as one undoable edit, shifting existing metadata. A rich paste
        edits one range, so secondary carets are dropped."""
        self.clear_secondary_carets()
        if self.single_line:
            self.paste(fragment_text)
            return
        var fit_bounds = self.range()
        if self._fit_budget(fit_bounds[0], fit_bounds[1], fragment_text, 1).byte_length() != fragment_text.byte_length():
            # Rust paste_html: an over-budget rich paste falls back to truncated plain text.
            self.paste(fragment_text)
            return
        self.sync_invariants()
        var bounds = self.range()
        var covered = self.cover_pills(bounds[0], bounds[1])
        var a = covered[0]
        var b = covered[1]
        var before_text = self.text.copy()
        var before = self._history_meta()
        var old_blocks = self.blocks_dense()
        var old_soft_breaks = self.soft_breaks.copy()
        var line_start = 0
        for i in range(min(a, self.text.byte_length())):
            if self.text.as_bytes()[i] == 10:
                line_start += 1
        var removed_lines = count_lines(String(self.text[byte=a:b])) - 1
        var fragment_lines = count_lines(fragment_text)
        self._replace_range_impl(a, b, fragment_text, -1, False, False)

        var new_count = count_lines(self.text)
        var line_delta = fragment_lines - 1 - removed_lines
        var new_blocks = List[Block]()
        for line in range(new_count):
            var block = Block()
            if line < line_start:
                if line < len(old_blocks):
                    block = old_blocks[line]
            elif line < line_start + fragment_lines and len(fragment_blocks) > 0:
                var fi = line - line_start
                if fi < len(fragment_blocks):
                    block = fragment_blocks[fi]
            else:
                var old_line = line - line_delta
                if old_line >= 0 and old_line < len(old_blocks):
                    block = old_blocks[old_line]
            if not self.allows_block(block):
                block = Block()
            new_blocks.append(block)
        self.blocks.set_dense(new_blocks)

        var new_soft = List[Int]()
        for old_break in old_soft_breaks:
            if old_break <= line_start:
                new_soft.append(old_break)
            elif old_break > line_start + removed_lines:
                new_soft.append(old_break + line_delta)
        for frag_break in fragment_soft_breaks:
            new_soft.append(line_start + frag_break)
        self.soft_breaks = new_soft^

        for i in range(len(fragment_marks)):
            ref mark = fragment_marks[i]
            if mark.start < mark.end:
                self.marks.append(MarkRange(a + mark.start, a + mark.end, mark.mark.copy()))
        self.sync_invariants()
        self.break_history_group()
        self.record_change(before_text, before, KIND_OTHER)

    def _bump_rev_splice(mut self, prev_hash: UInt64, new_hash: UInt64, at: Int, removed: Int, inserted: Int):
        """Rust bump_splice: one range changed. The revision moves, `last_edit` names the splice,
        and `prev_edit` keeps the previous edit only when it ended at this edit's `prev_hash`.
        `prev_hash` and `new_hash` are the fingerprints before and after the splice, computed by
        the caller (see text_fingerprint_splice_pair). Secure fields move the revision but never
        hash or publish coordinates."""
        var prev_rev = self.content_rev
        self.content_rev = prev_rev + 1
        if self.secure_mode:
            self._last_edit = None
            self._prev_edit = None
            return
        self._prev_edit = None
        if self._last_edit:
            var last = self._last_edit.value()
            if last.new_rev == prev_rev and last.new_hash == prev_hash:
                self._prev_edit = Optional[LastEdit](last)
        self._last_edit = Optional[LastEdit](
            LastEdit(prev_rev, prev_rev + 1, prev_hash, new_hash, at, removed, inserted)
        )

    def _bump_rev_full(mut self):
        """Rust bump: the text changed with no splice coordinates."""
        self.content_rev += 1
        self._last_edit = None
        self._prev_edit = None

    def _apply_change_text(mut self, change: Change, reverse: Bool):
        """Apply a history change to the text and move the revision like Rust `restore`. One hunk
        is a splice at its offset (the revision moves only when its bytes change). Several hunks
        bump with no coordinates."""
        if len(change.extra) > 0:
            self.text = change.apply(self.text, reverse)
            self._bump_rev_full()
            return
        var from_text = change.inserted.copy() if reverse else change.removed.copy()
        var to_text = change.removed.copy() if reverse else change.inserted.copy()
        if from_text == to_text:
            self.text = change.apply(self.text, reverse)
            return
        var prev_hash = UInt64(0)
        var new_hash = UInt64(0)
        if not self.secure_mode:
            # One hunk is text[:at] + to_text + text[at + from_len:] (leads_to checked from_text),
            # so both fingerprints come from a single shared-prefix pass.
            var pair = text_fingerprint_splice_pair(
                self.text, change.at, change.at + from_text.byte_length(), to_text
            )
            prev_hash = pair[0]
            new_hash = pair[1]
        self.text = change.apply(self.text, reverse)
        self._bump_rev_splice(prev_hash, new_hash, change.at, from_text.byte_length(), to_text.byte_length())

    def _replace_range_impl(
        mut self,
        start: Int,
        end: Int,
        var replacement: String,
        caret_after: Int,
        standalone: Bool,
        record: Bool = True,
        inherit_marks: Bool = False,
        origin: Int = 1,
    ):
        """`origin` selects the input budget: 1 user, 2 programmatic, 0 none (already fitted)."""
        self.sync_invariants()
        var a = _floor_char(self.text, min(start, end))
        var b = _floor_char(self.text, max(start, end))
        if origin > 0 and replacement.byte_length() > 0:
            # Rust replace_with_origin: a full rejection changes nothing, not even the selection.
            replacement = self._fit_budget(a, b, replacement, origin)
            if replacement.byte_length() == 0:
                return
        var covered = self.cover_pills(a, b)
        a = covered[0]
        b = covered[1]
        var inserted_marks = List[Mark]()
        if inherit_marks and replacement.byte_length() > 0:
            inserted_marks = self._insertion_marks(a, b)
        if self.text[byte=a:b] == replacement:
            self.anchor = a + replacement.byte_length()
            self.focus = self.anchor
            return
        # A text change is one caret's edit: secondary carets are dropped unless a multi-caret
        # path (`_multi_replace`) records new ones after its own edits.
        self.extra_carets = List[Tuple[Int, Int]]()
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
            elif a == b and mark.start < a and mark.end > a:
                next_marks.append(MarkRange(mark.start, a, mark.mark.copy()))
                next_marks.append(MarkRange(a + ins_len, mark.end + delta, mark.mark.copy()))
            elif mark.start <= a and mark.end >= b and not (
                mark.mark.kind == MARK_PILL and mark.start == a and mark.end == b
            ):
                next_marks.append(MarkRange(mark.start, mark.end + delta, mark.mark.copy()))
            else:
                if mark.start < a:
                    next_marks.append(MarkRange(mark.start, a, mark.mark.copy()))
                if mark.end > b:
                    next_marks.append(MarkRange(a + ins_len, mark.end + delta, mark.mark.copy()))
        if inherit_marks and ins_len > 0:
            for i in range(len(inserted_marks)):
                ref mark = inserted_marks[i]
                if mark.kind != MARK_PILL:
                    next_marks.append(MarkRange(a, a + ins_len, mark.copy()))
        # Rust splice_blocks: lines a..b merge into the line that starts at `a` and keep its block,
        # and each added newline opens a line that is Code after Code and Paragraph otherwise.
        var removed_nl = count_lines(String(self.text[byte=a:b])) - 1
        var added_nl = count_lines(replacement) - 1
        if removed_nl > 0 or added_nl > 0:
            var line_a = 0
            for i in range(a):
                if self.text.as_bytes()[i] == 10:
                    line_a += 1
            var merged = self.blocks.get(line_a)
            var next_block = Block(BlockKind.Code) if merged.kind == BlockKind.Code else Block()
            _ = self.blocks.splice_lines(line_a, line_a + removed_nl, merged, added_nl, next_block)
        var next_text = String(self.text[byte=:a])
        next_text += replacement
        next_text += self.text[byte=b:]
        var splice_hashes = (UInt64(0), UInt64(0))
        if not self.secure_mode:
            splice_hashes = text_fingerprint_splice_pair(self.text, a, b, replacement)
        self.text = next_text^
        self._bump_rev_splice(splice_hashes[0], splice_hashes[1], a, b - a, ins_len)
        self.marks = next_marks^
        var caret = a + ins_len if caret_after < 0 else min(max(caret_after, 0), self.text.byte_length())
        self.anchor = _floor_char(self.text, caret)
        self.focus = self.anchor
        self.edited = True
        self.sync_invariants()
        if standalone:
            self.break_history_group()
        if record:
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

    def _substitution_blocked(self, a: Int, b: Int) -> Bool:
        """Rust `apply_substitution` guard: a replaced range may not touch a pill or code, and
        may not need a grown pill range (`cover_pills` must leave it unchanged)."""
        var lo = min(a, b)
        var hi = max(a, b)
        if self.range_intersects_pill(lo, hi) or self.range_intersects_code(lo, hi):
            return True
        if self.has_display_transforms():
            # Rust: concealed delimiters and replacement ranges that overlap the edit block it.
            for r in _canonical_concealed(self.text, self.concealed):
                if r[0] < hi and lo < r[1]:
                    return True
            for r in _canonical_replacements(self.text, self.replacements):
                if r[0] < hi and lo < r[1]:
                    return True
        var covered = self.cover_pills(lo, hi)
        return covered[0] != lo or covered[1] != hi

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
            if self._substitution_blocked(start, insert_end):
                return False
            if not self._fits_all(start, insert_end, replacement, 1):
                return False
            self._replace_range_impl(start, insert_end, replacement, start + replacement.byte_length(), True)
            return True
        if word_found and word_with.byte_length() > 0:
            if self._substitution_blocked(word_start, insert_start):
                return False
            if not self._fits_all(word_start, insert_start, word_with, 1):
                return False
            var boundary_len = insert_end - insert_start
            self._replace_range_impl(
                word_start, insert_start, word_with,
                word_start + word_with.byte_length() + boundary_len, True,
            )
            return True
        if self.substitutions.smart_dashes and typed == 45:
            var dash = smart_dash_match(before, insert_start)
            if dash[0]:
                if self._substitution_blocked(dash[1], insert_end):
                    return False
                if not self._fits_all(dash[1], insert_end, dash[2], 1):
                    return False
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
        if not self._fits_all(first_space, insert_end, String(". "), 1):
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
        self.sync_invariants()

    def allow_marks(mut self, allowed: List[Mark]):
        """Keep only listed mark kinds, with Pills always allowed like Rust TextEdit."""
        var bits = 1 << MARK_PILL
        for i in range(len(allowed)):
            bits = bits | (1 << allowed[i].kind)
        self.allowed_marks = Optional[Int](bits)
        self.sync_invariants()

    def allow_blocks(mut self, allowed: List[Block]):
        """Keep only listed block kinds; Paragraph is always retained."""
        var bits = kind_bit(Block())
        for block in allowed:
            bits = bits | kind_bit(block)
        self.allowed_blocks = Optional[Int](bits)
        self.sync_invariants()

    def allows_block(self, block: Block) -> Bool:
        if not self.allowed_blocks:
            return True
        return (self.allowed_blocks.value() & kind_bit(block)) != 0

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

    def history_json(self, max_steps: Int, max_bytes: Int) -> Optional[Value]:
        """Rust `history_json`: the stored undo and redo steps as a JSON value. None for a secure
        field or an empty history."""
        if self.secure_mode:
            return None
        return history_json_value(self.text, self.history, max_steps, max_bytes)

    def restore_history_json(mut self, v: Value) -> Bool:
        """Rust `restore_history_json`: installs the stored steps when they fit the document as it
        is now. Secure fields and open undo groups refuse. False leaves the history alone."""
        if self.secure_mode or self.undo_group_depth > 0:
            return False
        var restored = History()
        if not restore_history(v, self.text, self._history_meta(), restored):
            return False
        self.history = restored^
        return True

    def clear_history(mut self):
        self.history = History()
        if self.undo_group_depth > 0:
            self.undo_group_text = self.text.copy()
            self.undo_group_meta = self._history_meta()

    def begin_undo_group(mut self):
        if self.undo_group_depth == 0:
            self.break_history_group()
            self.undo_group_text = self.text.copy()
            self.undo_group_meta = self._history_meta()
        self.undo_group_depth += 1

    def end_undo_group(mut self):
        if self.undo_group_depth == 0:
            return
        self.undo_group_depth -= 1
        if self.undo_group_depth != 0:
            return
        var before_text = self.undo_group_text.copy()
        var before = self.undo_group_meta.copy()
        self.undo_group_text = String("")
        self.undo_group_meta = HistMeta()
        self.break_history_group()
        self.record_change(before_text, before, KIND_OTHER)

    def _history_meta(self) -> HistMeta:
        var meta = HistMeta()
        meta.anchor = self.anchor
        meta.focus = self.focus
        for i in range(len(self.marks)):
            meta.marks.append(self.marks[i].copy())
        meta.secondary = self.extra_carets.copy()
        meta.blocks = self.blocks_dense()
        meta.soft_breaks = self.soft_breaks.copy()
        return meta^

    def record_change(mut self, before_text: String, before: HistMeta, kind: Int = KIND_OTHER):
        """Record a completed text/attribute edit in the shared 46.9 history value."""
        self.sync_invariants()
        if self.undo_group_depth > 0:
            return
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
        self.extra_carets = meta.secondary.copy()
        self.sync_invariants()

    def break_history_group(mut self):
        self.history.run = RUN_CLOSED

    def undo(mut self):
        if self.secure_mode or self.undo_group_depth > 0 or len(self.history.undo) == 0:
            return
        var change = self.history.undo.pop()
        if not change.leads_to(self.text, True):
            self.clear_history()
            return
        self._apply_change_text(change, True)
        self._restore_history_meta(change.before)
        self.history.run = RUN_CLOSED
        self.history.redo.append(change^)

    def redo(mut self):
        if self.secure_mode or self.undo_group_depth > 0 or len(self.history.redo) == 0:
            return
        var change = self.history.redo.pop()
        if not change.leads_to(self.text, False):
            self.clear_history()
            return
        self._apply_change_text(change, False)
        self._restore_history_meta(change.after)
        self.history.run = RUN_CLOSED
        self.history.undo.append(change^)

    def mark_edited(mut self):
        self.edited = True

    def replace_text(mut self, var text: String):
        """Rust `replace_text`: caret to end, edited tag cleared, blocks and soft breaks dropped.
        Rich flag and mask are kept."""
        self.text = text^
        self._bump_rev_full()
        self.anchor = self.text.byte_length()
        self.focus = self.anchor
        self.edited = False
        self.blocks.clear()
        self.soft_breaks = List[Int]()
        self.marks = List[MarkRange]()
        self.extra_carets = List[Tuple[Int, Int]]()
        self.disarm_typing_style()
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
        self.anchor = _floor_char(self.text, self.anchor)
        self.focus = _floor_char(self.text, self.focus)
        var line_count = count_lines(self.text)
        _ = self.blocks.sync(line_count, self.allowed_blocks, self.text)
        self._sync_soft_breaks(line_count)
        if len(self.marks) > 0:
            var canonical = normalize_marks(
                self.text, self.marks, self.effective_allowed_marks(), self.blocks.runs
            )
            if not same_marks(canonical, self.marks):
                self.marks = canonical^
        if self.secure_mode and self.typing_armed:
            self.disarm_typing_style()
        elif self.typing_armed:
            if self.typing_anchor != self.anchor or self.typing_focus != self.focus:
                self.disarm_typing_style()
            else:
                var line = 0
                var bytes = self.text.as_bytes()
                for i in range(min(self.anchor, len(bytes))):
                    if bytes[i] == 10:
                        line += 1
                var kind = self.blocks.get(line).kind
                if kind == BlockKind.Code or kind == BlockKind.Rule:
                    self.disarm_typing_style()
                else:
                    var kept = List[Mark]()
                    var allowed = self.effective_allowed_marks()
                    for i in range(len(self.typing_marks)):
                        ref mark = self.typing_marks[i]
                        if ((allowed >> mark.kind) & 1) != 0 and not (
                            kind == BlockKind.Heading and mark.kind == MARK_BOLD
                        ):
                            kept.append(mark.copy())
                    self.typing_marks = kept^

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
