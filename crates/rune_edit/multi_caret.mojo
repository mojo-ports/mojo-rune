# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/multi_caret.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Multi-caret editing state for plain UTF-8 text."""

from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary
from rune_unicode.utf8 import floor_boundary, utf8_len
from rune_edit.single_line import EditHunk


@fieldwise_init
struct Caret(Copyable, Equatable, ImplicitlyCopyable):
    var anchor: Int
    var focus: Int

    @staticmethod
    def at(index: Int) -> Caret:
        return Caret(index, index)

    def range(self) -> Tuple[Int, Int]:
        return (min(self.anchor, self.focus), max(self.anchor, self.focus))

    def is_empty(self) -> Bool:
        return self.anchor == self.focus


@fieldwise_init
struct CaretSnapshot(Movable):
    var changes: List[EditHunk]
    var before_carets: List[Caret]
    var after_carets: List[Caret]


def _replace_bytes(
    text: String, at: Int, remove_len: Int, insert: String
) -> String:
    var result = (
        String(text[byte=:at]) + insert + String(text[byte = at + remove_len :])
    )
    return result^


def _overlap(left: Caret, right: Caret) -> Bool:
    var a = left.range()
    var b = right.range()
    if a[0] == a[1] and b[0] == b[1]:
        return a[0] == b[0]
    if a[0] < a[1] and b[0] < b[1]:
        return max(a[0], b[0]) < min(a[1], b[1])
    return max(a[0], b[0]) <= min(a[1], b[1])


def _union_primary(primary: Caret, other: Caret) -> Caret:
    var a = primary.range()
    var b = other.range()
    var lo = min(a[0], b[0])
    var hi = max(a[1], b[1])
    return Caret(lo, hi) if primary.anchor <= primary.focus else Caret(hi, lo)


def _hard_line_starts(text: String) -> List[Int]:
    var starts = List[Int]()
    starts.append(0)
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == 10:
            starts.append(i + 1)
    return starts^


def _hard_line_end(text: String, start: Int) -> Int:
    var bytes = text.as_bytes()
    var end = start
    while end < len(bytes) and bytes[end] != 10:
        end += 1
    if end > start and bytes[end - 1] == 13:
        end -= 1
    return end


def _scalar_column(text: String, start: Int, end: Int, at: Int) -> Int:
    var bytes = text.as_bytes()
    var column = 0
    var i = start
    while i < min(end, at):
        column += 1
        i += utf8_len(bytes[i])
    return column


def _at_scalar_column(text: String, start: Int, end: Int, column: Int) -> Int:
    var bytes = text.as_bytes()
    var i = start
    var seen = 0
    while i < end and seen < column:
        i += utf8_len(bytes[i])
        seen += 1
    return i


struct MultiCaretEdit(Movable):
    """Plain text plus a primary selection, disjoint secondary carets, and bounded history.
    """

    var text: String
    var primary: Caret
    var secondary: List[Caret]
    var undo_stack: List[CaretSnapshot]
    var redo_stack: List[CaretSnapshot]

    def __init__(out self, var text: String):
        var end = text.byte_length()
        self.text = text^
        self.primary = Caret.at(end)
        self.secondary = List[Caret]()
        self.undo_stack = List[CaretSnapshot]()
        self.redo_stack = List[CaretSnapshot]()

    def carets(self) -> List[Caret]:
        var out = List[Caret]()
        out.append(self.primary)
        for caret in self.secondary:
            out.append(caret)
        return out^

    def range(self) -> Tuple[Int, Int]:
        return self.primary.range()

    def has_extra_carets(self) -> Bool:
        return len(self.secondary) != 0

    def selected(self) -> String:
        var r = self.primary.range()
        return String(self.text[byte = r[0] : r[1]])

    def selected_all(self) -> String:
        var ranges = List[Tuple[Int, Int]]()
        var all = self.carets()
        for caret in all:
            var r = caret.range()
            if r[0] < r[1]:
                var at = len(ranges)
                while at > 0 and ranges[at - 1][0] > r[0]:
                    at -= 1
                ranges.insert(at, r)
        var out = String()
        for i in range(len(ranges)):
            if i > 0:
                out += "\n"
            out += self.text[byte = ranges[i][0] : ranges[i][1]]
        return out^

    def set_carets(mut self, carets: List[Caret]):
        var bytes = self.text.as_bytes()
        var primary = Caret.at(0)
        if len(carets) > 0:
            primary = Caret(
                floor_boundary(
                    bytes, max(0, min(carets[0].anchor, len(bytes)))
                ),
                floor_boundary(bytes, max(0, min(carets[0].focus, len(bytes)))),
            )
        var secondary = List[Caret]()
        for i in range(1, len(carets)):
            var item = Caret(
                floor_boundary(
                    bytes, max(0, min(carets[i].anchor, len(bytes)))
                ),
                floor_boundary(bytes, max(0, min(carets[i].focus, len(bytes)))),
            )
            var at = len(secondary)
            var start = item.range()[0]
            while at > 0 and secondary[at - 1].range()[0] > start:
                at -= 1
            secondary.insert(at, item)
        self.primary = primary
        self.secondary = secondary^
        self._normalize()

    def add_caret(mut self, index: Int) -> Bool:
        var before = self.carets()
        var at = floor_boundary(
            self.text.as_bytes(), max(0, min(index, self.text.byte_length()))
        )
        var next = before.copy()
        next.append(Caret.at(at))
        self.set_carets(next)
        var after = self.carets()
        if len(after) != len(before):
            return True
        for i in range(len(after)):
            if after[i] != before[i]:
                return True
        return False

    def clear_secondary(mut self):
        self.secondary = List[Caret]()

    def switch_primary(mut self, index: Int) -> Bool:
        """Promote an active secondary caret, keeping the old primary active."""
        var all = self.carets()
        if index <= 0 or index >= len(all):
            return False
        var reordered = List[Caret]()
        reordered.append(all[index])
        reordered.append(all[0])
        for i in range(1, len(all)):
            if i != index:
                reordered.append(all[i])
        self.set_carets(reordered)
        return True

    def remove_collapsed_caret_at(mut self, index: Int) -> Bool:
        """Remove a collapsed caret by byte offset, preserving at least the primary.
        """
        var at = floor_boundary(
            self.text.as_bytes(), max(0, min(index, self.text.byte_length()))
        )
        var all = self.carets()
        if len(all) <= 1:
            return False
        if all[0].is_empty() and all[0].focus == at:
            all[0] = all[len(all) - 1]
            _ = all.pop()
        else:
            var remove = -1
            for i in range(1, len(all)):
                if all[i].is_empty() and all[i].focus == at:
                    remove = i
                    break
            if remove < 0:
                return False
            _ = all.pop(remove)
        self.set_carets(all)
        return True

    def snapshot_carets(self) -> List[Caret]:
        """Copy the primary and secondary caret positions for a later restore.
        """
        return self.carets()

    def restore_carets(mut self, saved: List[Caret]):
        if len(saved) != 0:
            self.set_carets(saved)

    def _add_caret_vertical(mut self, down: Bool) -> Bool:
        var bytes = self.text.as_bytes()
        var at = floor_boundary(
            bytes, max(0, min(self.primary.focus, self.text.byte_length()))
        )
        if (
            at > 0
            and at < len(bytes)
            and bytes[at - 1] == 13
            and bytes[at] == 10
        ):
            at -= 1
        var starts = _hard_line_starts(self.text)
        var row = 0
        for i in range(len(starts)):
            if starts[i] <= at:
                row = i
            else:
                break
        var source_end = _hard_line_end(self.text, starts[row])
        var column = _scalar_column(self.text, starts[row], source_end, at)
        var target_row = row + 1 if down else row - 1
        while 0 <= target_row < len(starts):
            var target_end = _hard_line_end(self.text, starts[target_row])
            if target_end > starts[target_row]:
                var target = _at_scalar_column(
                    self.text, starts[target_row], target_end, column
                )
                if not self.add_caret(target):
                    return False
                var all = self.carets()
                for i in range(1, len(all)):
                    if all[i] == Caret.at(target):
                        _ = self.switch_primary(i)
                        break
                return True
            target_row += 1 if down else -1
        return False

    def add_caret_above(mut self) -> Bool:
        """Add a caret on the previous non-empty hard line at the same scalar column.
        """
        return self._add_caret_vertical(False)

    def add_caret_below(mut self) -> Bool:
        """Add a caret on the next non-empty hard line at the same scalar column.
        """
        return self._add_caret_vertical(True)

    def _normalize(mut self):
        var kept = List[Caret]()
        for candidate in self.secondary:
            var merged = candidate
            var i = 0
            while i < len(kept):
                if _overlap(kept[i], merged):
                    merged = _union_primary(kept[i], merged)
                    _ = kept.pop(i)
                    i = 0
                else:
                    i += 1
            if _overlap(self.primary, merged):
                self.primary = _union_primary(self.primary, merged)
                var changed = True
                while changed:
                    changed = False
                    i = 0
                    while i < len(kept):
                        if _overlap(self.primary, kept[i]):
                            self.primary = _union_primary(self.primary, kept[i])
                            _ = kept.pop(i)
                            changed = True
                            break
                        i += 1
            else:
                kept.append(merged)
        for i in range(1, len(kept)):
            var item = kept[i]
            var at = i
            while at > 0 and kept[at - 1].range()[0] > item.range()[0]:
                kept[at] = kept[at - 1]
                at -= 1
            kept[at] = item
        self.secondary = kept^

    def _save_history(
        mut self, var changes: List[EditHunk], var after_carets: List[Caret]
    ):
        self.undo_stack.append(
            CaretSnapshot(changes^, self.carets(), after_carets^)
        )
        if len(self.undo_stack) > 128:
            _ = self.undo_stack.pop(0)
        self.redo_stack = List[CaretSnapshot]()

    def _replace_all(mut self, replacement: String):
        var sorted = List[Caret]()
        sorted.append(self.primary)
        for i in range(len(self.secondary)):
            sorted.append(self.secondary[i])
        for i in range(1, len(sorted)):
            var item = sorted[i]
            var at = i
            while at > 0 and sorted[at - 1].range()[0] > item.range()[0]:
                sorted[at] = sorted[at - 1]
                at -= 1
            sorted[at] = item

        var result = String()
        var cursor = 0
        var mapped_primary = Caret.at(0)
        var mapped_secondary = List[Caret]()
        var applied = List[Caret]()
        for caret in sorted:
            var r = caret.range()
            if r[0] < cursor:
                continue
            applied.append(caret)
            result += self.text[byte = cursor : r[0]]
            result += replacement
            var destination = result.byte_length()
            if caret == self.primary:
                mapped_primary = Caret.at(destination)
            else:
                mapped_secondary.append(Caret.at(destination))
            cursor = r[1]
        result += self.text[byte=cursor:]
        if result != self.text:
            var changes = List[EditHunk]()
            var edit_index = len(applied)
            while edit_index > 0:
                edit_index -= 1
                var caret = applied[edit_index]
                var r = caret.range()
                changes.append(
                    EditHunk(
                        r[0],
                        String(self.text[byte = r[0] : r[1]]),
                        replacement.copy(),
                    )
                )
            var after_carets = List[Caret]()
            after_carets.append(mapped_primary)
            for caret in mapped_secondary:
                after_carets.append(caret)
            self._save_history(changes^, after_carets^)
            self.text = result^
            self.primary = mapped_primary
            self.secondary = mapped_secondary^
            self._normalize()

    def insert_all(mut self, text: String):
        self._replace_all(text)

    def backspace_all(mut self):
        var all = self.carets()
        for i in range(len(all)):
            if all[i].is_empty() and all[i].focus > 0:
                all[i].anchor = prev_grapheme_boundary(self.text, all[i].focus)
        self.set_carets(all)
        self._replace_all(String())

    def delete_all(mut self):
        var all = self.carets()
        for i in range(len(all)):
            if all[i].is_empty() and all[i].focus < self.text.byte_length():
                all[i].focus = next_grapheme_boundary(self.text, all[i].focus)
        self.set_carets(all)
        self._replace_all(String())

    def move_horizontal(mut self, right: Bool, extend: Bool = False):
        var all = self.carets()
        for i in range(len(all)):
            var caret = all[i]
            var r = caret.range()
            if not extend and r[0] != r[1]:
                var collapsed = r[1] if right else r[0]
                all[i] = Caret.at(collapsed)
            else:
                var target = next_grapheme_boundary(
                    self.text, caret.focus
                ) if right else prev_grapheme_boundary(self.text, caret.focus)
                all[i] = Caret(caret.anchor if extend else target, target)
        self.set_carets(all)

    def history_len(self) -> Tuple[Int, Int]:
        return (len(self.undo_stack), len(self.redo_stack))

    def undo(mut self):
        if len(self.undo_stack) == 0:
            return
        var previous = self.undo_stack.pop()
        var i = len(previous.changes)
        while i > 0:
            i -= 1
            var at = previous.changes[i].at
            var remove_len = previous.changes[i].inserted.byte_length()
            var removed = previous.changes[i].removed.copy()
            self.text = _replace_bytes(self.text, at, remove_len, removed)
        self.set_carets(previous.before_carets)
        self.redo_stack.append(previous^)

    def redo(mut self):
        if len(self.redo_stack) == 0:
            return
        var next = self.redo_stack.pop()
        for i in range(len(next.changes)):
            var at = next.changes[i].at
            var remove_len = next.changes[i].removed.byte_length()
            var inserted = next.changes[i].inserted.copy()
            self.text = _replace_bytes(self.text, at, remove_len, inserted)
        self.set_carets(next.after_carets)
        self.undo_stack.append(next^)
