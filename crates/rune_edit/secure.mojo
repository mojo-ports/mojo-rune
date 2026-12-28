# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secure.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Secure text editing with borrowed reveal access and fixed masked display."""

from rune_edit.secret import SecretString
from rune_unicode.utf8 import floor_boundary


struct SecureInput(Movable):
    var secret: SecretString
    var anchor: Int
    var focus: Int
    var revealed: Bool
    var multiline: Bool

    def __init__(out self, text: String, multiline: Bool = False):
        self.secret = SecretString(text)
        self.anchor = text.byte_length()
        self.focus = self.anchor
        self.revealed = False
        self.multiline = multiline

    def range(self) -> Tuple[Int, Int]:
        return (min(self.anchor, self.focus), max(self.anchor, self.focus))

    def set_selection(mut self, anchor: Int, focus: Int):
        var bytes = self.secret.expose_secret().as_bytes()
        self.anchor = floor_boundary(bytes, max(0, min(anchor, len(bytes))))
        self.focus = floor_boundary(bytes, max(0, min(focus, len(bytes))))

    def set_revealed(mut self, revealed: Bool):
        self.revealed = revealed

    def masked_display(self) -> String:
        return self.secret.masked_display(self.multiline)

    def expose_secret(ref self) -> StringSpan[origin_of(self)]:
        return self.secret.expose_secret()

    def insert(mut self, text: String) -> Bool:
        var bounds = self.range()
        var retained_len = self.secret.byte_length() - (bounds[1] - bounds[0])
        if not self.secret.replace_range_sanitized(
            bounds[0], bounds[1], text, self.multiline
        ):
            return False
        var at = bounds[0] + self.secret.byte_length() - retained_len
        self.anchor = at
        self.focus = at
        return True

    def backspace(mut self) -> Bool:
        var bounds = self.range()
        if bounds[0] == bounds[1]:
            bounds[0] = self.secret.prev_grapheme_boundary(bounds[0])
        if bounds[0] == bounds[1]:
            return False
        if not self.secret.replace_range(bounds[0], bounds[1], String()):
            return False
        self.anchor = bounds[0]
        self.focus = bounds[0]
        return True

    def delete_forward(mut self) -> Bool:
        var bounds = self.range()
        if bounds[0] == bounds[1]:
            bounds[1] = self.secret.next_grapheme_boundary(bounds[1])
        if bounds[0] == bounds[1]:
            return False
        if not self.secret.replace_range(bounds[0], bounds[1], String()):
            return False
        self.anchor = bounds[0]
        self.focus = bounds[0]
        return True

    def clear(mut self):
        self.secret.clear()
        self.anchor = 0
        self.focus = 0
        self.revealed = False

    def __repr__(self) -> String:
        return "SecureInput(***)"
