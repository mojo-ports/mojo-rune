# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/history.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_edit.single_line import TextEdit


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


def main():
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
