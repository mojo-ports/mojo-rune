# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print editor state for a deterministic mixed key and IME trace."""

from rune_edit.single_line import EditOutcome, Key, TextEdit


def emit_history(scenario: Int, direction: String, step: Int, edit: TextEdit):
    var record = String("history ") + String(scenario) + " " + direction
    record += (
        " "
        + String(step)
        + " "
        + String(edit.anchor)
        + " "
        + String(edit.focus)
    )
    var history = edit.history_len()
    record += " " + String(history[0]) + " " + String(history[1])
    for byte in edit.text.as_bytes():
        record += " " + String(Int(byte))
    print(record)


def main():
    var samples: List[String] = [
        "a",
        "é",
        "é",
        "👩‍🔬",
        "🇨🇭",
        "a\r\nb\u2028c\u2029",
        "\n",
        "\t",
        "\x1b",
        "ש",
        "ก้",
        "1️⃣",
        "",
        "文",
        "\x00X",
    ]
    var state: Int = 12345
    for scenario in range(50):
        var edit = TextEdit("")
        for event in range(100):
            state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
            var op = (state >> 16) % 20
            var shift = Bool((state >> 31) & 1)
            var sample = (state >> 20) % len(samples)
            var outcome = EditOutcome(False, False)
            if op == 0:
                var limit = edit.text.byte_length() + 5
                edit.set_selection(
                    (state & 255) % limit, ((state >> 8) & 255) % limit
                )
            elif op == 1:
                edit.paste(samples[sample])
            elif op == 2 or op == 3:
                edit.key_text(samples[sample])
            elif op == 4:
                edit.insert(samples[sample])
            elif op == 5:
                outcome = edit.key(Key.Left, shift)
            elif op == 6:
                outcome = edit.key(Key.Right, shift)
            elif op == 7:
                outcome = edit.key(Key.Home, shift)
            elif op == 8:
                outcome = edit.key(Key.End, shift)
            elif op == 9:
                outcome = edit.key(Key.Backspace, shift)
            elif op == 10:
                outcome = edit.key(Key.Delete, shift)
            elif op == 11:
                if not edit.preedit_text():
                    outcome = edit.key(Key.Enter, shift)
            elif op == 12:
                if not edit.preedit_text():
                    outcome = edit.key(Key.Escape, shift)
            elif op == 13:
                outcome = edit.key(Key.Tab, shift)
            elif op == 14:
                edit.undo()
            elif op == 15:
                edit.redo()
            elif op == 16:
                var n = samples[sample].byte_length() + 4
                var a = (state >> 3) % n
                var b = (state >> 11) % n
                edit.ime_preedit(samples[sample], Optional((a, b)))
            elif op == 17:
                edit.ime_commit(samples[sample])
            elif op == 18:
                edit.cancel_composition()
            else:
                var limit = edit.text.byte_length() + 5
                var a = (state >> 3) % limit
                var b = (state >> 11) % limit
                edit.break_history_group()
                edit.set_selection(a, b)
            var record = (
                String(scenario)
                + " "
                + String(event)
                + " "
                + String(edit.anchor)
                + " "
                + String(edit.focus)
            )
            record += (
                " "
                + String(Int(outcome.submit))
                + " "
                + String(Int(outcome.blur))
            )
            var history = edit.history_len()
            record += " " + String(history[0]) + " " + String(history[1])
            var bytes = edit.text.as_bytes()
            for i in range(len(bytes)):
                record += " " + String(Int(bytes[i]))
            print(record)
        var undo_count = edit.history_len()[0]
        for step in range(undo_count):
            edit.undo()
            emit_history(scenario, "undo", step, edit)
        var redo_count = edit.history_len()[1]
        for step in range(redo_count):
            edit.redo()
            emit_history(scenario, "redo", step, edit)
