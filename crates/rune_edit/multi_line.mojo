# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/input.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain, non-secure multi-line editing without a layout or active composition.

Input normalization follows rune-edit/src/replace.rs. The buffer uses UTF-8
byte offsets and shares selection, horizontal motion and deletion with the
single-line editor.
"""

from rune_edit.single_line import EditOutcome, Key, TextEdit
from rune_edit.budget import InputBudget
from rune_unicode.utf8 import cp_at, utf8_len


def normalize_crlf(text: String) -> String:
    """Replace CRLF with LF while keeping lone CR."""
    var bytes = text.as_bytes()
    var start = 0
    var result = String()
    for i in range(len(bytes) - 1):
        if bytes[i] == 13 and bytes[i + 1] == 10:
            result += text[byte=start:i]
            start = i + 1
    if start == 0:
        return text.copy()
    result += text[byte=start:]
    return result^


struct MultiLineEdit:
    var buffer: TextEdit
    var return_inserts_newline: Bool

    def __init__(
        out self, var text: String, return_inserts_newline: Bool = False
    ):
        self.buffer = TextEdit(text^)
        self.buffer.set_line_home_end(True)
        self.return_inserts_newline = return_inserts_newline

    def set_input_budget(mut self, budget: Optional[InputBudget]):
        self.buffer.set_input_budget(budget)

    def with_input_budget(var self, budget: InputBudget) -> Self:
        self.buffer.set_input_budget(Optional[InputBudget](budget))
        return self^

    def paste(mut self, text: String):
        self.buffer.insert_user(normalize_crlf(text))

    def commit_composed(mut self, text: String):
        if text.byte_length() != 0:
            self.buffer.insert_typed(normalize_crlf(text))

    def key_text(mut self, text: String):
        var bytes = text.as_bytes()
        var i = 0
        while i < len(bytes):
            var cp = cp_at(bytes, i)
            if (
                cp == 9
                or cp == 10
                or cp == 13
                or (cp >= 32 and not (0x7F <= cp <= 0x9F))
            ):
                self.commit_composed(text)
                return
            i += utf8_len(bytes[i])

    def move_vertical(mut self, down: Bool, shift: Bool = False):
        """The layout-free Up and Down keys move to the buffer ends."""
        self.buffer.break_history_group()
        var target = self.buffer.text.byte_length() if down else 0
        self.buffer.set_selection(self.buffer.anchor if shift else target, target)

    def enter(
        mut self, shift: Bool = False, alt: Bool = False, primary: Bool = False
    ) -> EditOutcome:
        """Apply Return with the host's primary modifier already resolved."""
        if self.return_inserts_newline and primary:
            return EditOutcome(not (shift or alt), False)
        if self.return_inserts_newline or shift or alt:
            self.buffer.insert_typed("\n")
            return EditOutcome(False, False)
        return EditOutcome(True, False)

    def key(mut self, key: Key, shift: Bool = False) -> EditOutcome:
        if key == Key.Enter:
            return self.enter(shift)
        return self.buffer.key(key, shift)
