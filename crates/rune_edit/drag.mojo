# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/drag.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain-text selection drag, copy, move and external drop operations."""

from rune_edit.budget import EditOrigin
from rune_edit.replace import TextReplacement, apply_replacements
from rune_edit.single_line import (
    EditHunk,
    EditSnapshot,
    TextEdit,
    changed_byte_cost,
)
from rune_unicode.utf8 import floor_boundary


@fieldwise_init
struct DraggedSlice(Movable):
    var plain: String

    def is_empty(self) -> Bool:
        return self.plain.byte_length() == 0


def extract_drag_slice(
    edit: TextEdit, secure: Bool = False
) -> Optional[DraggedSlice]:
    """Copy the current non-empty selection into a plain, non-secure drag payload.
    """
    if secure:
        return None
    var bounds = edit.range()
    if bounds[0] == bounds[1]:
        return None
    return Optional[DraggedSlice](
        DraggedSlice(String(edit.text[byte = bounds[0] : bounds[1]]))
    )


def _commit_dragged_text(
    mut edit: TextEdit,
    var next: String,
    start: Int,
    end: Int,
    replacements: List[TextReplacement],
):
    var order = List[Int]()
    for i in range(len(replacements)):
        var at = len(order)
        while (
            at > 0 and replacements[order[at - 1]].start < replacements[i].start
        ):
            at -= 1
        order.insert(at, i)
    var working = edit.text.copy()
    var changes = List[EditHunk]()
    var cost = 0
    for i in order:
        ref replacement = replacements[i]
        var removed = String(
            working[byte = replacement.start : replacement.end]
        )
        changes.append(
            EditHunk(replacement.start, removed.copy(), replacement.text.copy())
        )
        cost += changed_byte_cost(removed, replacement.text)
        var updated = (
            String(working[byte = : replacement.start])
            + replacement.text
            + String(working[byte = replacement.end :])
        )
        working = updated^
    edit.undo_stack.append(
        EditSnapshot(
            changes^,
            edit.anchor,
            edit.focus,
            start,
            end,
            edit.secondary.copy(),
            List[Tuple[Int, Int]](),
            cost,
        )
    )
    if len(edit.undo_stack) > edit.history_capacity():
        _ = edit.undo_stack.pop(0)
    edit._trim_history()
    edit.redo_stack = List[EditSnapshot]()
    edit.text = next^
    edit.anchor = start
    edit.focus = end
    edit.secondary = List[Tuple[Int, Int]]()
    edit.history_run = 0


def drag_selection_to(
    mut edit: TextEdit, dst: Int, copy: Bool = False, secure: Bool = False
) -> Bool:
    """Copy or move the primary selection atomically; secure and internal drops are no-ops.
    """
    if secure:
        return False
    var source = edit.range()
    var src_start = source[0]
    var src_end = source[1]
    if src_start == src_end:
        return False
    var bytes = edit.text.as_bytes()
    var at = floor_boundary(bytes, max(0, min(dst, len(bytes))))
    if at > 0 and at < len(bytes) and bytes[at - 1] == 13 and bytes[at] == 10:
        at -= 1
    if src_start <= at <= src_end:
        return False

    var payload = String(edit.text[byte=src_start:src_end])
    var replacements = List[TextReplacement]()
    var inserted_at = at
    if copy:
        replacements.append(TextReplacement(at, at, payload.copy()))
    else:
        if at < src_start:
            replacements.append(TextReplacement(at, at, payload.copy()))
            replacements.append(TextReplacement(src_start, src_end, ""))
        else:
            replacements.append(TextReplacement(src_start, src_end, ""))
            replacements.append(TextReplacement(at, at, payload.copy()))
            inserted_at = at - (src_end - src_start)

    var next_value = apply_replacements(edit.text, replacements)
    if not next_value:
        return False
    var next = next_value.value()
    var budget = edit.get_input_budget()
    if budget and budget.value().applies_to(EditOrigin.User):
        if budget.value().measure(next) > budget.value().max():
            return False
    if next == edit.text:
        return False
    _commit_dragged_text(
        edit,
        next^,
        inserted_at,
        inserted_at + payload.byte_length(),
        replacements,
    )
    return True


def delete_drag_source(
    mut edit: TextEdit,
    expected_start: Int,
    expected_end: Int,
    secure: Bool = False,
) -> Bool:
    """Delete an unchanged selected source after a cross-field drag has completed.
    """
    if secure:
        return False
    var current = edit.range()
    if (
        current[0] != expected_start
        or current[1] != expected_end
        or current[0] == current[1]
    ):
        return False
    var replacements = List[TextReplacement]()
    replacements.append(TextReplacement(current[0], current[1], ""))
    var next = apply_replacements(edit.text, replacements)
    if not next:
        return False
    var next_text = next.take()
    _commit_dragged_text(edit, next_text^, current[0], current[0], replacements)
    return True


def insert_text_at(mut edit: TextEdit, dst: Int, text: String) -> Bool:
    """Insert external plain text at a clamped scalar boundary and select the result.
    """
    var bytes = edit.text.as_bytes()
    var at = floor_boundary(bytes, max(0, min(dst, len(bytes))))
    if at > 0 and at < len(bytes) and bytes[at - 1] == 13 and bytes[at] == 10:
        at -= 1
    edit.set_caret(at)
    edit.insert_user(text)
    if edit.focus == at:
        return False
    var end = edit.focus
    edit.anchor = at
    edit.focus = end
    return True
