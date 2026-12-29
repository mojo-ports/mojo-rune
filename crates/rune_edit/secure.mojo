# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/secure.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Secure text editing with borrowed reveal access and fixed masked display."""

from rune_edit.secret import SecretString
from rune_edit.ime import ImeEvent, ImeText
from rune_edit.single_line import EditOutcome, Key
from rune_unicode.utf8 import floor_boundary


enum SecretVisibility(Copyable, ImplicitlyCopyable):
    case Hidden
    case Revealed

    def is_revealed(self) -> Bool:
        return self == SecretVisibility.Revealed

    def toggle(self) -> SecretVisibility:
        if self.is_revealed():
            return SecretVisibility.Hidden
        return SecretVisibility.Revealed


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

    def selection_range(self) -> Tuple[Int, Int]:
        return self.range()

    def has_selection(self) -> Bool:
        var bounds = self.range()
        return bounds[0] != bounds[1]

    def set_caret(mut self, byte: Int):
        self.set_selection(byte, byte)

    def _line_edge(self, end: Bool) -> Int:
        var bytes = self.secret.expose_secret().as_bytes()
        var at = floor_boundary(bytes, max(0, self.focus))
        if (
            at > 0
            and at < len(bytes)
            and bytes[at - 1] == 13
            and bytes[at] == 10
        ):
            at -= 1
        if end:
            var i = at
            while i < len(bytes) and bytes[i] != 10:
                i += 1
            if i > 0 and i < len(bytes) and bytes[i - 1] == 13:
                i -= 1
            return i
        var i = at
        while i > 0 and bytes[i - 1] != 10:
            i -= 1
        return i

    def set_selection(mut self, anchor: Int, focus: Int):
        var bytes = self.secret.expose_secret().as_bytes()
        self.anchor = floor_boundary(bytes, max(0, min(anchor, len(bytes))))
        self.focus = floor_boundary(bytes, max(0, min(focus, len(bytes))))

    def set_revealed(mut self, revealed: Bool):
        self.revealed = revealed

    def visibility(self) -> SecretVisibility:
        if self.revealed:
            return SecretVisibility.Revealed
        return SecretVisibility.Hidden

    def set_visibility(mut self, visibility: SecretVisibility):
        self.revealed = visibility.is_revealed()

    def toggle_visibility(mut self) -> SecretVisibility:
        var next = self.visibility().toggle()
        self.set_visibility(next)
        return next

    def masked_display(self) -> String:
        return self.secret.masked_display(self.multiline)

    def display(self) -> String:
        """Return the current visible text, honoring the reveal state."""
        if self.revealed:
            return String(self.secret.expose_secret())
        return self.masked_display()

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

    def paste(mut self, text: String) -> Bool:
        return self.insert(text)

    def replace(mut self, text: String):
        self.secret.replace(text)
        self.anchor = self.secret.byte_length()
        self.focus = self.anchor

    def take_secret(mut self) -> SecretString:
        var out = self.secret.take()
        self.anchor = 0
        self.focus = 0
        self.revealed = False
        return out^

    def ime(mut self, event: ImeEvent) -> EditOutcome:
        """Ignore IME composition and commits for a secure field."""
        return EditOutcome(False, False)

    def ime_text(self) -> Optional[ImeText]:
        """Secure fields never expose text context to an input method."""
        return None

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

    def key(mut self, key: Key, shift: Bool = False) -> EditOutcome:
        """Apply basic secure navigation, deletion, submit and blur keys."""
        match key:
            case Key.Left:
                var bounds = self.range()
                var target = bounds[0] if not shift and bounds[0] != bounds[
                    1
                ] else self.secret.prev_grapheme_boundary(self.focus)
                self.set_selection(self.anchor if shift else target, target)
            case Key.Right:
                var bounds = self.range()
                var target = bounds[1] if not shift and bounds[0] != bounds[
                    1
                ] else self.secret.next_grapheme_boundary(self.focus)
                self.set_selection(self.anchor if shift else target, target)
            case Key.Home:
                var target = 0
                if self.multiline:
                    target = self._line_edge(False)
                self.set_selection(self.anchor if shift else target, target)
            case Key.End:
                var target = self.secret.byte_length()
                if self.multiline:
                    target = self._line_edge(True)
                self.set_selection(self.anchor if shift else target, target)
            case Key.Backspace:
                _ = self.backspace()
            case Key.Delete:
                _ = self.delete_forward()
            case Key.Enter:
                if self.multiline:
                    _ = self.insert("\n")
                    return EditOutcome(False, False)
                return EditOutcome(True, False)
            case Key.Escape:
                return EditOutcome(False, True)
            case Key.Tab:
                pass
            case Key.Up:
                self.set_caret(0)
            case Key.Down:
                self.set_caret(self.secret.byte_length())
        return EditOutcome(False, False)

    def clear(mut self):
        self.secret.clear()
        self.anchor = 0
        self.focus = 0
        self.revealed = False

    def clear_and_hide(mut self):
        self.secret.clear_and_shrink()
        self.anchor = 0
        self.focus = 0
        self.revealed = False

    def __repr__(self) -> String:
        return "SecureInput(***)"
