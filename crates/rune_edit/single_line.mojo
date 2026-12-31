# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain, non-secure single-line editing without a layout or active composition.

Selection and replacement also follow rune-edit/src/lib.rs and replace.rs.
Text and selection indices use UTF-8 bytes, with indices clamped to scalar boundaries.
"""
from rune_unicode.grapheme import next_grapheme_boundary, prev_grapheme_boundary
from rune_unicode.lookup import lookup
from rune_unicode.utf8 import cp_at, floor_boundary, prev_cp_start, utf8_len
from rune_edit.budget import (
    BudgetScope,
    EditOrigin,
    InputBudget,
    LengthUnit,
    chars,
    fit_prefix,
)


enum Key(Copyable, ImplicitlyCopyable):
    case Left
    case Right
    case Up
    case Down
    case Home
    case End
    case Backspace
    case Delete
    case Enter
    case Escape
    case Tab


@fieldwise_init
struct EditHunk(Copyable, Movable):
    """One replacement, addressed in the document state immediately before it.
    """

    var at: Int
    var removed: String
    var inserted: String


@fieldwise_init
struct EditSnapshot(Copyable, Movable):
    """One undo step as a sequence of changed ranges, never a document copy."""

    var changes: List[EditHunk]
    var anchor: Int
    var focus: Int
    var after_anchor: Int
    var after_focus: Int
    var before_secondary: List[Tuple[Int, Int]]
    var after_secondary: List[Tuple[Int, Int]]
    var cost: Int


def _caret_range(caret: Tuple[Int, Int]) -> Tuple[Int, Int]:
    return (min(caret[0], caret[1]), max(caret[0], caret[1]))


def _carets_overlap(left: Tuple[Int, Int], right: Tuple[Int, Int]) -> Bool:
    var a = _caret_range(left)
    var b = _caret_range(right)
    if a[0] == a[1] and b[0] == b[1]:
        return a[0] == b[0]
    if a[0] < a[1] and b[0] < b[1]:
        return max(a[0], b[0]) < min(a[1], b[1])
    return max(a[0], b[0]) <= min(a[1], b[1])


def _union_carets(
    primary: Tuple[Int, Int], other: Tuple[Int, Int]
) -> Tuple[Int, Int]:
    var a = _caret_range(primary)
    var b = _caret_range(other)
    var start = min(a[0], b[0])
    var end = max(a[1], b[1])
    return (start, end) if primary[0] <= primary[1] else (end, start)


@fieldwise_init
struct ImePreeditState(Copyable, Movable):
    var text: String
    var cursor_start: Int
    var cursor_end: Int
    var has_cursor: Bool


@fieldwise_init
struct EditOutcome(Copyable, ImplicitlyCopyable):
    var submit: Bool
    var blur: Bool


def sanitize_single_line(text: String) -> String:
    """Drop LF, CR, line separator and paragraph separator."""
    var bytes = text.as_bytes()
    var start = 0
    var i = 0
    var clean = String()
    while i < len(bytes):
        var cp = cp_at(bytes, i)
        var step = utf8_len(bytes[i])
        if cp == 10 or cp == 13 or cp == 0x2028 or cp == 0x2029:
            clean += text[byte=start:i]
            start = i + step
        i += step
    if start == 0:
        return text.copy()
    clean += text[byte=start:]
    return clean^


def prev_backspace(text: String, at: Int) -> Int:
    """Delete one scalar except for CRLF and emoji sequences."""
    var bytes = text.as_bytes()
    var end = floor_boundary(bytes, max(0, at))
    if end == 0:
        return 0
    if bytes[end - 1] < 0x80:
        if end >= 2 and bytes[end - 2] == 13 and bytes[end - 1] == 10:
            return end - 2
        return end - 1
    var start = prev_grapheme_boundary(text, end)
    var i = start
    var pictographic = False
    var zwj = False
    while i < end:
        var cp = cp_at(bytes, i)
        if (
            cp == 0xFE0F
            or cp == 0x20E3
            or 0x1F3FB <= cp <= 0x1F3FF
            or 0x1F1E6 <= cp <= 0x1F1FF
            or 0xE0020 <= cp <= 0xE007F
        ):
            return start
        zwj = zwj or cp == 0x200D
        pictographic = pictographic or lookup(cp).is_extended_pictographic()
        i += utf8_len(bytes[i])
    return start if zwj and pictographic else prev_cp_start(bytes, end)


def changed_byte_cost(before: String, after: String) -> Int:
    """Count the changed UTF-8 hunk, trimming common prefix and suffix like Rust history.
    """
    var old = before.as_bytes()
    var new = after.as_bytes()
    var prefix = 0
    while (
        prefix < len(old) and prefix < len(new) and old[prefix] == new[prefix]
    ):
        prefix += 1
    prefix = min(floor_boundary(old, prefix), floor_boundary(new, prefix))
    var suffix = 0
    while (
        suffix < len(old) - prefix
        and suffix < len(new) - prefix
        and old[len(old) - suffix - 1] == new[len(new) - suffix - 1]
    ):
        suffix += 1
    while suffix > 0 and (
        floor_boundary(old, len(old) - suffix) != len(old) - suffix
        or floor_boundary(new, len(new) - suffix) != len(new) - suffix
    ):
        suffix -= 1
    var removed = len(old) - prefix - suffix
    var inserted = len(new) - prefix - suffix
    return max(1, removed + inserted)


def _replace_bytes(
    text: String, at: Int, remove_len: Int, insert: String
) -> String:
    var result = (
        String(text[byte=:at]) + insert + String(text[byte = at + remove_len :])
    )
    return result^


struct TextEdit(Copyable, Movable):
    var text: String
    var anchor: Int
    var focus: Int
    var secondary: List[Tuple[Int, Int]]
    var input_budget: Optional[InputBudget]
    var undo_stack: List[EditSnapshot]
    var redo_stack: List[EditSnapshot]
    var history_run: Int
    var line_home_end: Bool
    var composition: Optional[ImePreeditState]

    def __init__(out self, var text: String):
        self.anchor = text.byte_length()
        self.focus = self.anchor
        self.secondary = List[Tuple[Int, Int]]()
        self.text = text^
        self.input_budget = None
        self.undo_stack = List[EditSnapshot]()
        self.redo_stack = List[EditSnapshot]()
        self.history_run = 0
        self.line_home_end = False
        self.composition = None

    def set_line_home_end(mut self, enabled: Bool):
        self.line_home_end = enabled

    def replace_text(mut self, text: String):
        """Replace the document and discard undo history, preserving the active input budget.
        """
        self.text = text.copy()
        self.anchor = self.text.byte_length()
        self.focus = self.anchor
        self.secondary = List[Tuple[Int, Int]]()
        self.clear_history()
        self.composition = None

    def preedit_text(self) -> Optional[String]:
        if self.composition:
            return Optional[String](self.composition.value().text.copy())
        return None

    def preedit_cursor(self) -> Optional[Tuple[Int, Int]]:
        if self.composition and self.composition.value().has_cursor:
            ref state = self.composition.value()
            return Optional[Tuple[Int, Int]](
                (state.cursor_start, state.cursor_end)
            )
        return None

    def ime_preedit(
        mut self, text: String, cursor: Optional[Tuple[Int, Int]] = None
    ):
        if text.byte_length() == 0:
            self.composition = None
            return
        var start = 0
        var end = 0
        var has_cursor = False
        if cursor:
            var bytes = text.as_bytes()
            var raw = cursor.value()
            start = floor_boundary(bytes, min(max(0, raw[0]), len(bytes)))
            end = floor_boundary(bytes, min(max(0, raw[1]), len(bytes)))
            if end < start:
                var swap = start
                start = end
                end = swap
            has_cursor = True
        self.composition = Optional[ImePreeditState](
            ImePreeditState(text.copy(), start, end, has_cursor)
        )

    def cancel_composition(mut self):
        self.composition = None

    def ime_commit(mut self, text: String):
        self.composition = None
        self.commit_composed(text)

    def clear_history(mut self):
        self.undo_stack = List[EditSnapshot]()
        self.redo_stack = List[EditSnapshot]()
        self.history_run = 0

    def history_len(self) -> Tuple[Int, Int]:
        return (len(self.undo_stack), len(self.redo_stack))

    def history_capacity(self) -> Int:
        return 128

    def break_history_group(mut self):
        self.history_run = 0

    def _trim_history(mut self):
        var bytes = 0
        for i in range(len(self.undo_stack)):
            bytes += self.undo_stack[i].cost
        while bytes > 1_048_576 and len(self.undo_stack) > 1:
            bytes -= self.undo_stack[0].cost
            _ = self.undo_stack.pop(0)

    def undo(mut self):
        self.history_run = 0
        if self.composition:
            self.composition = None
            return
        if len(self.undo_stack) == 0:
            return
        var snapshot = self.undo_stack.pop()
        var i = len(snapshot.changes)
        while i > 0:
            i -= 1
            var at = snapshot.changes[i].at
            var remove_len = snapshot.changes[i].inserted.byte_length()
            var restored = snapshot.changes[i].removed.copy()
            self.text = _replace_bytes(self.text, at, remove_len, restored)
        self.anchor = snapshot.anchor
        self.focus = snapshot.focus
        self.secondary = snapshot.before_secondary.copy()
        self.redo_stack.append(snapshot^)

    def redo(mut self):
        self.history_run = 0
        if self.composition:
            self.composition = None
            return
        if len(self.redo_stack) == 0:
            return
        var snapshot = self.redo_stack.pop()
        for i in range(len(snapshot.changes)):
            var at = snapshot.changes[i].at
            var remove_len = snapshot.changes[i].removed.byte_length()
            var inserted = snapshot.changes[i].inserted.copy()
            self.text = _replace_bytes(self.text, at, remove_len, inserted)
        self.anchor = snapshot.after_anchor
        self.focus = snapshot.after_focus
        self.secondary = snapshot.after_secondary.copy()
        self.undo_stack.append(snapshot^)

    def set_input_budget(mut self, budget: Optional[InputBudget]):
        self.input_budget = budget

    def with_input_budget(var self, budget: InputBudget) -> Self:
        self.input_budget = Optional[InputBudget](budget)
        return self^

    def get_input_budget(self) -> Optional[InputBudget]:
        return self.input_budget

    def set_max_len(mut self, max_len: Optional[Int]):
        if max_len:
            self.input_budget = Optional[InputBudget](chars(max_len.value()))
        else:
            self.input_budget = None

    def max_len(self) -> Optional[Int]:
        if self.input_budget:
            var budget = self.input_budget.value()
            if (
                budget.unit == LengthUnit.Chars
                and budget.scope == BudgetScope.AllEdits
            ):
                return Optional[Int](budget.max())
        return None

    def range(self) -> Tuple[Int, Int]:
        var bytes = self.text.as_bytes()
        return (
            floor_boundary(bytes, max(0, min(self.anchor, self.focus))),
            floor_boundary(bytes, max(0, max(self.anchor, self.focus))),
        )

    def set_caret(mut self, byte: Int):
        self.set_selection(byte, byte)

    def set_selection(mut self, anchor: Int, focus: Int):
        var bytes = self.text.as_bytes()
        var next_anchor = floor_boundary(bytes, max(0, anchor))
        var next_focus = floor_boundary(bytes, max(0, focus))
        if (
            next_anchor != self.anchor
            or next_focus != self.focus
            or len(self.secondary) != 0
        ):
            self.history_run = 0
        self.anchor = next_anchor
        self.focus = next_focus
        self.secondary = List[Tuple[Int, Int]]()

    def carets(self) -> List[Tuple[Int, Int]]:
        var out = List[Tuple[Int, Int]]()
        out.append((self.anchor, self.focus))
        for caret in self.secondary:
            out.append((caret[0], caret[1]))
        return out^

    def snapshot_carets(self) -> List[Tuple[Int, Int]]:
        return self.carets()

    def restore_carets(mut self, saved: List[Tuple[Int, Int]]):
        if len(saved) != 0:
            self.set_carets(saved)

    def set_carets(mut self, carets: List[Tuple[Int, Int]]):
        if len(carets) == 0:
            return
        var bytes = self.text.as_bytes()
        self.anchor = floor_boundary(
            bytes, min(len(bytes), max(0, carets[0][0]))
        )
        self.focus = floor_boundary(
            bytes, min(len(bytes), max(0, carets[0][1]))
        )
        var candidates = List[Tuple[Int, Int]]()
        for i in range(1, len(carets)):
            var a = floor_boundary(bytes, min(len(bytes), max(0, carets[i][0])))
            var f = floor_boundary(bytes, min(len(bytes), max(0, carets[i][1])))
            var item = (a, f)
            var at = len(candidates)
            while at > 0 and _caret_range(candidates[at - 1])[0] > min(a, f):
                at -= 1
            candidates.insert(at, item)

        var kept = List[Tuple[Int, Int]]()
        for candidate in candidates:
            var merged = candidate
            var i = 0
            while i < len(kept):
                if _carets_overlap(kept[i], merged):
                    merged = _union_carets(kept[i], merged)
                    _ = kept.pop(i)
                    i = 0
                else:
                    i += 1
            if _carets_overlap((self.anchor, self.focus), merged):
                var primary = _union_carets((self.anchor, self.focus), merged)
                self.anchor = primary[0]
                self.focus = primary[1]
                var changed = True
                while changed:
                    changed = False
                    i = 0
                    while i < len(kept):
                        if _carets_overlap((self.anchor, self.focus), kept[i]):
                            primary = _union_carets(
                                (self.anchor, self.focus), kept[i]
                            )
                            self.anchor = primary[0]
                            self.focus = primary[1]
                            _ = kept.pop(i)
                            changed = True
                            break
                        i += 1
            else:
                kept.append(merged)
        for i in range(1, len(kept)):
            var item = kept[i]
            var at = i
            while (
                at > 0 and _caret_range(kept[at - 1])[0] > _caret_range(item)[0]
            ):
                kept[at] = kept[at - 1]
                at -= 1
            kept[at] = item
        self.secondary = kept^
        self.history_run = 0

    def add_caret(mut self, byte: Int) -> Bool:
        var before = self.carets()
        var all = self.carets()
        all.append((byte, byte))
        self.set_carets(all)
        var after = self.carets()
        if len(after) != len(before):
            return True
        for i in range(len(after)):
            if after[i] != before[i]:
                return True
        return False

    def switch_primary(mut self, index: Int) -> Bool:
        var all = self.carets()
        if index <= 0 or index >= len(all):
            return False
        var reordered = List[Tuple[Int, Int]]()
        reordered.append(all[index])
        reordered.append(all[0])
        for i in range(1, len(all)):
            if i != index:
                reordered.append(all[i])
        self.set_carets(reordered)
        return True

    def clear_secondary(mut self):
        self.secondary = List[Tuple[Int, Int]]()
        self.history_run = 0

    def remove_collapsed_caret_at(mut self, byte: Int) -> Bool:
        var at = floor_boundary(self.text.as_bytes(), max(0, byte))
        if len(self.secondary) == 0:
            return False
        if self.anchor == self.focus and self.focus == at:
            var promoted = self.secondary.pop()
            self.anchor = promoted[0]
            self.focus = promoted[1]
            self.history_run = 0
            return True
        for i in range(len(self.secondary)):
            if self.secondary[i][0] == at and self.secondary[i][1] == at:
                _ = self.secondary.pop(i)
                self.history_run = 0
                return True
        return False

    def selected(self) -> String:
        var bounds = self.range()
        return String(self.text[byte = bounds[0] : bounds[1]])

    def _replace_all(
        mut self,
        text: String,
        origin: EditOrigin,
        history_kind: Int,
        var editing_carets: List[Tuple[Int, Int]],
    ):
        """Replace disjoint primary/secondary ranges in one history step."""
        if len(editing_carets) == 0:
            return
        self.composition = None
        if history_kind == 0:
            self.history_run = 0
        var entries = List[Tuple[Int, Int, Bool]]()
        for i in range(len(editing_carets)):
            var bounds = (
                min(editing_carets[i][0], editing_carets[i][1]),
                max(editing_carets[i][0], editing_carets[i][1]),
            )
            entries.append((bounds[0], bounds[1], i == 0))
        for i in range(1, len(entries)):
            var item = entries[i]
            var at = i
            while at > 0 and entries[at - 1][0] > item[0]:
                entries[at] = entries[at - 1]
                at -= 1
            entries[at] = item

        var accepted = text.copy()
        if self.input_budget:
            var budget = self.input_budget.value()
            if budget.applies_to(origin):
                var retained = String()
                var scan = 0
                for entry in entries:
                    retained += self.text[byte = scan : entry[0]]
                    scan = entry[1]
                retained += self.text[byte=scan:]
                var room = max(0, budget.max() - budget.measure(retained))
                accepted = fit_prefix(text, room // len(entries), budget.unit)

        var result = String()
        var cursor = 0
        var primary_after = 0
        var secondary_after = List[Tuple[Int, Int]]()
        var removed = List[String]()
        for entry in entries:
            result += self.text[byte = cursor : entry[0]]
            result += accepted
            var target = result.byte_length()
            if entry[2]:
                primary_after = target
            else:
                secondary_after.append((target, target))
            removed.append(String(self.text[byte = entry[0] : entry[1]]))
            cursor = entry[1]
        result += self.text[byte=cursor:]

        if result != self.text:
            var changes = List[EditHunk]()
            var cost = 0
            var i = len(entries)
            while i > 0:
                i -= 1
                var old = removed[i]
                changes.append(
                    EditHunk(entries[i][0], old.copy(), accepted.copy())
                )
                cost += changed_byte_cost(old, accepted)
            var all_collapsed = self.anchor == self.focus
            for caret in self.secondary:
                all_collapsed = all_collapsed and caret[0] == caret[1]
            var joins_open_run = all_collapsed and (
                (history_kind == 1 and self.history_run != 0)
                or (history_kind == 2 and self.history_run == 2)
            )
            if joins_open_run and len(self.undo_stack) != 0:
                var undo_at = len(self.undo_stack) - 1
                for i in range(len(changes)):
                    ref change = changes[i]
                    self.undo_stack[undo_at].changes.append(
                        EditHunk(
                            change.at,
                            change.removed.copy(),
                            change.inserted.copy(),
                        )
                    )
                self.undo_stack[undo_at].cost += cost
                self.undo_stack[undo_at].after_anchor = primary_after
                self.undo_stack[undo_at].after_focus = primary_after
                self.undo_stack[
                    undo_at
                ].after_secondary = secondary_after.copy()
                self._trim_history()
            else:
                self.undo_stack.append(
                    EditSnapshot(
                        changes^,
                        self.anchor,
                        self.focus,
                        primary_after,
                        primary_after,
                        self.secondary.copy(),
                        secondary_after.copy(),
                        cost,
                    )
                )
                if len(self.undo_stack) > self.history_capacity():
                    _ = self.undo_stack.pop(0)
                self._trim_history()
            self.redo_stack = List[EditSnapshot]()
            self.text = result^
            self.history_run = history_kind

        self.anchor = primary_after
        self.focus = primary_after
        self.secondary = secondary_after^

    def _erase_all(mut self, backward: Bool):
        var all = self.carets()
        var bytes = self.text.as_bytes()
        for i in range(len(all)):
            var start = min(all[i][0], all[i][1])
            var end = max(all[i][0], all[i][1])
            if start == end:
                if backward and start > 0:
                    start = prev_backspace(self.text, start)
                elif not backward and end < len(bytes):
                    end = next_grapheme_boundary(self.text, end)
            all[i] = (start, end)
        self._replace_all("", EditOrigin.User, 2, all^)

    def _replace(
        mut self,
        start: Int,
        end: Int,
        text: String,
        origin: EditOrigin,
        history_kind: Int = 0,
    ):
        self.composition = None
        if history_kind == 0:
            self.history_run = 0
        var accepted = text.copy()
        if self.input_budget:
            var budget = self.input_budget.value()
            if budget.applies_to(origin):
                var retained = (
                    String(self.text[byte=:start]) + self.text[byte=end:]
                )
                var used = budget.measure(retained)
                var room = max(0, budget.max() - used)
                accepted = fit_prefix(text, room, budget.unit)
        if self.text[byte=start:end] != accepted:
            var joins_open_run = self.anchor == self.focus and (
                (history_kind == 1 and self.history_run != 0)
                or (history_kind == 2 and self.history_run == 2)
            )
            if not joins_open_run:
                var removed = String(self.text[byte=start:end])
                var change_cost = changed_byte_cost(removed, accepted)
                var changes = List[EditHunk]()
                changes.append(EditHunk(start, removed.copy(), accepted.copy()))
                self.undo_stack.append(
                    EditSnapshot(
                        changes^,
                        self.anchor,
                        self.focus,
                        start + accepted.byte_length(),
                        start + accepted.byte_length(),
                        self.secondary.copy(),
                        self.secondary.copy(),
                        change_cost,
                    )
                )
                if len(self.undo_stack) > 128:
                    _ = self.undo_stack.pop(0)
                self._trim_history()
            else:
                var removed = String(self.text[byte=start:end])
                var entry = len(self.undo_stack) - 1
                self.undo_stack[entry].changes.append(
                    EditHunk(start, removed.copy(), accepted.copy())
                )
                self.undo_stack[entry].cost += changed_byte_cost(
                    removed, accepted
                )
            self.redo_stack = List[EditSnapshot]()
            var replaced = (
                String(self.text[byte=:start]) + accepted + self.text[byte=end:]
            )
            self.text = replaced^
            self.history_run = history_kind
            if joins_open_run and len(self.undo_stack) > 0:
                self.undo_stack[len(self.undo_stack) - 1].after_anchor = (
                    start + accepted.byte_length()
                )
                self.undo_stack[len(self.undo_stack) - 1].after_focus = (
                    start + accepted.byte_length()
                )
        self.anchor = start + accepted.byte_length()
        self.focus = self.anchor

    def insert(mut self, text: String):
        """Replace the selection with programmatic text."""
        if len(self.secondary) != 0:
            var all = self.carets()
            self._replace_all(text, EditOrigin.Programmatic, 0, all^)
            return
        var bounds = self.range()
        self._replace(bounds[0], bounds[1], text, EditOrigin.Programmatic)

    def insert_user(mut self, text: String):
        """Replace the selection with user-origin text without single-line sanitizing.
        """
        if len(self.secondary) != 0:
            var all = self.carets()
            self._replace_all(text, EditOrigin.User, 0, all^)
            return
        var bounds = self.range()
        self._replace(bounds[0], bounds[1], text, EditOrigin.User)

    def insert_typed(mut self, text: String):
        """Insert user text as a coalescible typing or line-break history run.
        """
        if len(self.secondary) != 0:
            var all = self.carets()
            self._replace_all(text, EditOrigin.User, 1, all^)
            return
        var bounds = self.range()
        self._replace(bounds[0], bounds[1], text, EditOrigin.User, 1)

    def paste(mut self, text: String):
        self.insert_user(sanitize_single_line(text))

    def commit_composed(mut self, text: String):
        var clean = sanitize_single_line(text)
        if clean.byte_length() != 0:
            self.insert_typed(clean)

    def key_text(mut self, text: String):
        var bytes = text.as_bytes()
        var i = 0
        while i < len(bytes):
            var cp = cp_at(bytes, i)
            if cp == 9 or (cp >= 32 and not (0x7F <= cp <= 0x9F)):
                self.commit_composed(text)
                return
            i += utf8_len(bytes[i])

    def _move_h(mut self, right: Bool, extend: Bool):
        var all = self.carets()
        for i in range(len(all)):
            var caret = all[i]
            var bounds = _caret_range(caret)
            if not extend and bounds[0] != bounds[1]:
                var target = bounds[1] if right else bounds[0]
                all[i] = (target, target)
            else:
                var focus = max(0, caret[1])
                var target = next_grapheme_boundary(
                    self.text, focus
                ) if right else prev_grapheme_boundary(self.text, focus)
                all[i] = (caret[0] if extend else target, target)
        self.set_carets(all)

    def _line_edge_at(self, focus: Int, end: Bool) -> Int:
        # Programmatically supplied text may contain line breaks.
        if not self.line_home_end:
            return self.text.byte_length() if end else 0
        var bytes = self.text.as_bytes()
        var i = floor_boundary(bytes, max(0, focus))
        if 0 < i < len(bytes) and bytes[i - 1] == 13 and bytes[i] == 10:
            i -= 1
        if end:
            while i < len(bytes) and bytes[i] != 10:
                i += 1
            if 0 < i < len(bytes) and bytes[i - 1] == 13:
                i -= 1
        else:
            while i > 0 and bytes[i - 1] != 10:
                i -= 1
        return i

    def _line_edge(self, end: Bool) -> Int:
        return self._line_edge_at(self.focus, end)

    def _move_edge(mut self, end: Bool, extend: Bool):
        var all = self.carets()
        for i in range(len(all)):
            var caret = all[i]
            var target = self._line_edge_at(caret[1], end)
            all[i] = (caret[0] if extend else target, target)
        self.set_carets(all)

    def key(mut self, key: Key, shift: Bool = False) -> EditOutcome:
        """Apply a key in the layout-free, non-Mac path, with optional Shift."""
        if (
            key == Key.Left
            or key == Key.Right
            or key == Key.Home
            or key == Key.End
            or key == Key.Tab
            or key == Key.Escape
        ):
            self.history_run = 0
        match key:
            case Key.Left:
                self._move_h(False, shift)
            case Key.Right:
                self._move_h(True, shift)
            case Key.Up:
                var all = self.carets()
                for i in range(len(all)):
                    all[i] = (all[i][0] if shift else 0, 0)
                self.set_carets(all)
            case Key.Down:
                var end = self.text.byte_length()
                var all = self.carets()
                for i in range(len(all)):
                    all[i] = (all[i][0] if shift else end, end)
                self.set_carets(all)
            case Key.Home:
                self._move_edge(False, shift)
            case Key.End:
                self._move_edge(True, shift)
            case Key.Backspace:
                if len(self.secondary) != 0:
                    self._erase_all(True)
                    return EditOutcome(False, False)
                var bounds = self.range()
                var start = bounds[0]
                if start != bounds[1] or start > 0:
                    if start == bounds[1]:
                        start = prev_backspace(self.text, start)
                    self._replace(start, bounds[1], "", EditOrigin.User, 2)
            case Key.Delete:
                if len(self.secondary) != 0:
                    self._erase_all(False)
                    return EditOutcome(False, False)
                var bounds = self.range()
                var end = bounds[1]
                if bounds[0] != end or end < self.text.byte_length():
                    if bounds[0] == end:
                        end = next_grapheme_boundary(self.text, end)
                    self._replace(bounds[0], end, "", EditOrigin.User, 2)
            case Key.Enter:
                return EditOutcome(True, False)
            case Key.Escape:
                return EditOutcome(False, True)
            case Key.Tab:
                pass
        return EditOutcome(False, False)
