# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/document.rs
# (constructors, rich flag, allowed-mark mask, pristine state, replace/clear, blocks and soft
# breaks accessors), crates/rune-edit/src/marks.rs (sync_invariants, soft-break part) and the
# rich, allowed_marks, allowed_blocks, blocks, soft_breaks and substitutions fields of
# TextEdit (crates/rune-edit/src/lib.rs).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Parts 46.1 to 46.4 of the rich-text port. Deviations, recorded here per the port rules:
# - `substitutions` is held as an opaque Int placeholder (0 = TextSubstitutions::NONE)
#   until part 46.10 supplies the real struct.
# - `allowed_blocks` is stored and passed to block sync, but no setter is ported yet
#   (allow_blocks lives in format.rs, later part).
# - Rust's `pub(crate) effective_allowed_marks` is not visible from the public Rust API, so
#   the golden harness cannot observe the mask directly. The mask is checked only through
#   the constants below and the allow_color bit arithmetic, which mirrors format.rs.
# - Rust `Mark::Color` kind order is 7, so its mask bit is 1 << 7 (= 128).
# - sync_invariants skips the caret normalisation (snap_off_rules, normalize_carets) and
#   the display-transform and secure branches. Caret placement moves in a later part.
# - Part 46.4: marks are stored and canonicalised by normalize_marks (marks.mojo). The mark
#   operations (toggle, set, active marks, links, colour setters) are part 46.5.
# - Soft breaks are stored as a plain sorted List[Int] (Rust Vec<u32>, which is also
#   canonicalised on sync). Rust clamps to u32; the Mojo values are Int.
"""Rich-text document state: flags, mask, pristine tag, replace and clear, blocks and soft breaks."""

from rune_edit.blocks import BlockStore, count_lines
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MARK_COLOR, Mark, MarkRange, normalize_marks, same_marks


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
    var substitutions: Int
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
        self.substitutions = 0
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
        self.marks = marks^
        self.sync_invariants()

    def mark_count(self) -> Int:
        return len(self.marks)

    def range(self) -> Tuple[Int, Int]:
        """Rust `range()`: selection as (low, high) byte offsets."""
        return (min(self.anchor, self.focus), max(self.anchor, self.focus))

    def set_selection(mut self, anchor: Int, focus: Int):
        """Rust set_selection: both ends floored to a char boundary, then sync. Pill snapping is
        not ported (no-op without pill marks; see the header)."""
        self.anchor = _floor_char(self.text, anchor)
        self.focus = _floor_char(self.text, focus)
        self.sync_invariants()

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
