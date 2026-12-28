# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/amend.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Undo-aware post-edit text shaping for plain `TextEdit` buffers."""

from rune_edit.single_line import EditSnapshot, TextEdit, changed_byte_cost
from rune_unicode.utf8 import floor_boundary, utf8_len


def _count_chars[
    o: ImmOrigin
](bytes: Span[UInt8, o], start: Int, end: Int) -> Int:
    var count = 0
    var i = start
    while i < end:
        count += 1
        i += utf8_len(bytes[i])
    return count


def _boundary_after_chars[
    o: ImmOrigin
](bytes: Span[UInt8, o], start: Int, end: Int, count: Int) -> Int:
    var i = start
    var seen = 0
    while i < end and seen < count:
        i += utf8_len(bytes[i])
        seen += 1
    return i


def _map_offset[
    o: ImmOrigin, n: ImmOrigin
](
    old: Span[UInt8, o],
    new: Span[UInt8, n],
    pre: Int,
    old_mid: Int,
    new_mid: Int,
    pos: Int,
) -> Int:
    var at = floor_boundary(old, max(0, min(pos, len(old))))
    var old_end = pre + old_mid
    if at <= pre:
        return at
    if at >= old_end:
        return at - old_mid + new_mid
    var chars = _count_chars(old, pre, at)
    return _boundary_after_chars(new, pre, pre + new_mid, chars)


def amend_text(mut edit: TextEdit, next: String):
    """Remap selection across a shaped text update and preserve undo history.

    When a typing run is still open, the amended bytes become part of that same undo step.
    Otherwise the amendment adds one programmatic undo step. An unchanged value is a no-op.
    """
    if edit.text == next:
        return

    var old = edit.text.copy()
    var old_bytes = old.as_bytes()
    var new_bytes = next.as_bytes()
    var pre = 0
    while (
        pre < len(old_bytes)
        and pre < len(new_bytes)
        and old_bytes[pre] == new_bytes[pre]
    ):
        pre += 1
    pre = min(floor_boundary(old_bytes, pre), floor_boundary(new_bytes, pre))

    var suffix = 0
    while (
        suffix < len(old_bytes) - pre
        and suffix < len(new_bytes) - pre
        and old_bytes[len(old_bytes) - suffix - 1]
        == new_bytes[len(new_bytes) - suffix - 1]
    ):
        suffix += 1
    while suffix > 0 and (
        floor_boundary(old_bytes, len(old_bytes) - suffix)
        != len(old_bytes) - suffix
        or floor_boundary(new_bytes, len(new_bytes) - suffix)
        != len(new_bytes) - suffix
    ):
        suffix -= 1

    var old_mid = len(old_bytes) - pre - suffix
    var new_mid = len(new_bytes) - pre - suffix
    var mapped_anchor = _map_offset(
        old_bytes, new_bytes, pre, old_mid, new_mid, edit.anchor
    )
    var mapped_focus = _map_offset(
        old_bytes, new_bytes, pre, old_mid, new_mid, edit.focus
    )
    var joins_open_run = edit.history_run != 0 and len(edit.undo_stack) != 0
    if joins_open_run:
        edit.undo_stack[len(edit.undo_stack) - 1].after_anchor = mapped_anchor
        edit.undo_stack[len(edit.undo_stack) - 1].after_focus = mapped_focus
    else:
        edit.undo_stack.append(
            EditSnapshot(
                old,
                edit.anchor,
                edit.focus,
                mapped_anchor,
                mapped_focus,
                changed_byte_cost(old, next),
            )
        )
        if len(edit.undo_stack) > edit.history_capacity():
            _ = edit.undo_stack.pop(0)
        edit._trim_history()
        edit.redo_stack = List[EditSnapshot]()
        edit.history_run = 0

    edit.text = next.copy()
    edit.anchor = mapped_anchor
    edit.focus = mapped_focus
