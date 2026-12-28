# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/document.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print rich document flag, pristine and text state for the same trace as golden_rich_document."""

from rune_edit.rich_document import RichEdit


def sample(i: Int) -> String:
    if i == 0:
        return String("")
    if i == 1:
        return String("a")
    if i == 2:
        return String("h\u00e9llo")
    if i == 3:
        return String("\U0001f469\u200d\U0001f52cx")
    if i == 4:
        return String("a\nb")
    return String("\u05e9")


def emit(scenario: Int, step: Int, op: Int, edit: RichEdit):
    var line = String(scenario) + " " + String(step) + " " + String(op)
    line += " " + String(Int(edit.is_rich())) + " " + String(Int(edit.is_pristine()))
    line += " " + String(edit.anchor) + " " + String(edit.focus)
    line += " " + String(edit.text.byte_length())
    for b in edit.text.as_bytes():
        line += " " + String(Int(b))
    print(line)


def main():
    var state = 12345
    for scenario in range(300):
        state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
        var edit = RichEdit(sample((state >> 20) % 6))
        emit(scenario, 0, 9, edit)
        for step in range(1, 41):
            state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
            var op = (state >> 16) % 8
            var pick = (state >> 20) % 6
            var on = Bool((state >> 31) & 1)
            if op == 0:
                edit = edit^.rich_on()
            elif op == 1:
                edit.allow_color(on)
            elif op == 2:
                edit.replace_text(sample(pick))
            elif op == 3:
                edit.clear()
            elif op == 4:
                edit.mark_edited()
            elif op == 5 or op == 6:
                pass
            else:
                edit = RichEdit(sample(pick))
            emit(scenario, step, op, edit)
