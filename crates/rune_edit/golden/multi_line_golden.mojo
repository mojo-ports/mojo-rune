# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print editor states for a deterministic mixed input trace."""

from rune_edit.single_line import EditOutcome, Key
from rune_edit.multi_line import MultiLineEdit


def main():
    var samples: List[String] = [
        "a", "é", "é", "👩‍🔬", "🇨🇭", "a\r\nb\u2028c\u2029", "\n",
        "\t", "\x1b", "ש", "ก้", "1️⃣", "", "文", "\x00X", "\r", "\r\n", "\u2028", "\u2029",
    ]
    var state: Int = 12345
    for scenario in range(50):
        var edit = MultiLineEdit("", scenario % 2 == 1)
        for event in range(100):
            state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
            var op = (state >> 16) % 22
            var shift = Bool((state >> 31) & 1)
            var sample = (state >> 20) % len(samples)
            var outcome = EditOutcome(False, False)
            if op == 0:
                var limit = edit.buffer.text.byte_length() + 5
                edit.buffer.set_selection((state & 255) % limit, ((state >> 8) & 255) % limit)
            elif op == 1:
                edit.paste(samples[sample])
            elif op == 2 or op == 3:
                edit.key_text(samples[sample])
            elif op == 4:
                edit.buffer.insert(samples[sample])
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
                outcome = edit.key(Key.Enter, shift)
            elif op == 12:
                outcome = edit.key(Key.Escape, shift)
            elif op == 13:
                outcome = edit.key(Key.Tab, shift)
            elif op == 14 or op == 15:
                edit.move_vertical(down=op == 15, shift=shift)
            elif op < 20:
                outcome = edit.enter(
                    shift, alt=op == 16 or op == 19, primary=17 <= op <= 19
                )
            elif op == 20:
                edit.buffer.undo()
            else:
                edit.buffer.redo()
            var record = String(scenario) + " " + String(event)
            record += " " + String(edit.buffer.anchor) + " " + String(edit.buffer.focus)
            record += " " + String(Int(outcome.submit)) + " " + String(Int(outcome.blur))
            var history = edit.buffer.history_len()
            record += " " + String(history[0]) + " " + String(history[1])
            var bytes = edit.buffer.text.as_bytes()
            for i in range(len(bytes)):
                record += " " + String(Int(bytes[i]))
            print(record)
