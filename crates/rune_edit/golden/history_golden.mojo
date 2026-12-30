# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_edit.single_line import Key, TextEdit
from rune_edit.history import (
    KIND_TEXT,
    History,
    HistMeta,
    Prior,
    change_between,
)
from rune_edit.history_rich import history_json
from rune_json.writer import to_string


def emit(label: String, edit: TextEdit):
    var bytes = edit.text.as_bytes()
    var encoded = String()
    var digits = "0123456789abcdef"
    for byte in bytes:
        var value = Int(byte)
        encoded += digits[byte=value >> 4 : (value >> 4) + 1]
        encoded += digits[byte=(value & 15) : (value & 15) + 1]
    var lengths = edit.history_len()
    print(
        label + " " + encoded + " " + String(edit.anchor) + " " + String(edit.focus)
        + " " + String(lengths[0]) + " " + String(lengths[1])
    )


def emit_len(label: String, edit: TextEdit):
    var lengths = edit.history_len()
    print(label + " " + String(edit.text.byte_length()) + " " + String(lengths[0]) + " " + String(lengths[1]))


def main() raises:
    var edit = TextEdit("ab")
    edit.set_caret(1)
    edit.paste("X")
    emit("edit", edit)
    edit.undo()
    emit("undo", edit)
    edit.redo()
    emit("redo", edit)
    edit.undo()
    edit.insert("y")
    emit("branch", edit)
    edit.redo()
    emit("redo-empty", edit)
    edit.clear_history()
    edit.undo()
    emit("clear", edit)

    var capped = TextEdit("")
    for _ in range(130):
        capped.insert("x")
    emit("capacity", capped)
    for _ in range(128):
        capped.undo()
    emit("capacity-undo", capped)

    var typed = TextEdit("ab")
    typed.set_caret(1)
    typed.commit_composed("x")
    typed.commit_composed("y")
    emit("typed", typed)
    typed.undo()
    emit("typed-undo", typed)

    var deleted = TextEdit("abcd")
    deleted.set_caret(4)
    _ = deleted.key(Key.Backspace)
    _ = deleted.key(Key.Backspace)
    emit("deleted", deleted)
    deleted.undo()
    emit("deleted-undo", deleted)
    deleted.set_caret(4)
    _ = deleted.key(Key.Backspace)
    deleted.commit_composed("x")
    emit("delete-type", deleted)
    deleted.undo()
    emit("delete-type-undo", deleted)

    var large_text = String(capacity_bytes=600_000)
    for _ in range(600_000):
        large_text += "x"
    var other_text = String(capacity_bytes=600_000)
    for _ in range(600_000):
        other_text += "y"
    var large = TextEdit("")
    large.insert(large_text.copy())
    large.set_selection(0, 600_000)
    large.insert(other_text)
    emit_len("large", large)
    large.undo()
    emit_len("large-undo", large)

    var replaced = TextEdit("old")
    replaced.insert("!")
    replaced.replace_text("new")
    emit("replace-text", replaced)
    replaced.undo()
    emit("replace-text-undo", replaced)

    var base = String("abcdefghij")
    var middle = String("aXbcdefghij")
    var after = String("aXbcdefgYhij")
    var before_meta = HistMeta()
    before_meta.anchor = 1
    before_meta.focus = 1
    var middle_meta = HistMeta()
    middle_meta.anchor = 2
    middle_meta.focus = 2
    var after_meta = middle_meta.copy()
    var first = change_between(
        base.copy(), middle.copy(), before_meta.copy(), middle_meta.copy()
    )
    var second = change_between(
        middle.copy(), after.copy(), middle_meta.copy(), after_meta.copy()
    )
    var history = History()
    history.push_change(
        False,
        first^,
        Prior(True, False, False, True),
        KIND_TEXT,
        middle.copy(),
    )
    history.push_change(
        False,
        second^,
        Prior(True, True, False, True),
        KIND_TEXT,
        after.copy(),
    )
    var serialized = to_string(
        history_json(after.copy(), history, 8, 1 << 20).value()
    )
    print("joined-history " + serialized)
