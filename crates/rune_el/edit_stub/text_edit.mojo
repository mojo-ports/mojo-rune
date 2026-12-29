# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/edit_stub/text_edit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inert `TextEdit` matching the public API of `rune_edit::TextEdit` when `text-edit` is off.

Kept: the text and selection state, the secure masking (bullets, the multiline mask, `conceal`),
revealed and single-line flags, `editing_capacity`, and the default answers of the inert
queries. Upstream's zeroing on drop (`rune_core::wipe`) is not reproduced: the value is freed
by Mojo without a wipe.

Not ported (reason: closure parameters, which Mojo 1.3 cannot take): `undo_group`, the
`*_with_images`/`*_with` HTML variants, `step_drag_anchor`, `for_each_display_range_in`,
`selected_with_pills`, `key` and `add_caret_above`/`add_caret_below` (take `&dyn EditParagraph`).
Not ported (reason: needs the rich-text or hashing crates, not used by the golden): marks,
blocks, paragraphs, the HTML codec, drag slices, history JSON, text fingerprints, byte order.
"""
from rune_core.text import Affinity
from rune_text_types.tt_direction import Flow

from rune_el.edit_stub.types import (
    Caret,
    DisplayMap,
    EditOutcome,
    InputBudget,
    MULTILINE_SECURE_MASK,
    Masking,
    QuoteStyle,
    TextSubstitutions,
)


def _floor_char_boundary(text: String, index: Int) -> Int:
    """`str::floor_char_boundary`: clamps to the length, then steps back off continuation bytes."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    var j = index
    if j >= n:
        return n
    while j > 0 and (Int(bytes[j]) & 0xC0) == 0x80:
        j -= 1
    return j


def _substring(text: String, a: Int, b: Int) -> String:
    return String(unsafe_from_utf8=text.as_bytes()[a:b])


def _bullets(count: Int) -> String:
    var out = String("")
    for _ in range(count):
        out += "•"
    return out


struct TextEdit(Copyable, Movable):
    var text: String
    var anchor: Int
    var focus: Int
    var focused: Bool
    var affinity: Affinity
    var secure: Bool
    var revealed: Bool
    var line_mode: Int  # -1 unset (follows `secure`), 0 multi line, 1 single line

    def __init__(out self, var text: String):
        self.text = text^
        self.anchor = 0
        self.focus = 0
        self.focused = False
        self.affinity = Affinity.Downstream
        self.secure = False
        self.revealed = False
        self.line_mode = -1

    @staticmethod
    def new(var text: String) -> TextEdit:
        return TextEdit(text^)

    @staticmethod
    def editing_capacity(length: Int) -> Int:
        """Recommended capacity for a non-secure edit of `length` bytes (`rune_edit` parity).

        Lengths are assumed at most 2^62: the Rust `usize` saturation above `isize::MAX` is not
        reproduced beyond what `Int` can hold, and an overflowing target clamps to `Int.max`."""
        comptime MIN_LEN = 64 * 1024
        comptime MIN_SLACK = 16 * 1024
        comptime ALIGN = 4096
        if length < MIN_LEN:
            return length
        var eighth = length >> 3
        var slack = eighth if eighth > MIN_SLACK else MIN_SLACK
        if length > Int.max - slack:
            return Int.max
        var target = length + slack
        var cap = ((target + ALIGN - 1) // ALIGN) * ALIGN
        return cap

    def range(self) -> Tuple[Int, Int]:
        var a = _floor_char_boundary(self.text, min(self.anchor, self.focus))
        var b = _floor_char_boundary(self.text, max(self.anchor, self.focus))
        return (a, b)

    def set_caret(mut self, byte: Int):
        self.set_selection(byte, byte)

    def set_selection(mut self, anchor: Int, focus: Int):
        self.anchor = _floor_char_boundary(self.text, anchor)
        self.focus = _floor_char_boundary(self.text, focus)

    def selected(self) -> String:
        var r = self.range()
        return _substring(self.text, r[0], r[1])

    def replace_text(mut self, var text: String):
        self.text = text^
        self.anchor = 0
        self.focus = 0

    def clear(mut self):
        self.text = String("")
        self.anchor = 0
        self.focus = 0

    def is_pristine(self) -> Bool:
        return True

    def mark_edited(mut self):
        pass

    def has_history(self) -> Bool:
        return False

    def content_revision(self) -> Int:
        return 0

    def model_id(self) -> Int:
        return 0

    def history_capacity(self) -> Int:
        return 0

    def history_len(self) -> Tuple[Int, Int]:
        return (0, 0)

    def is_composing(self) -> Bool:
        return False

    def cancel_composition(mut self):
        pass

    def finish_composition(self) -> Bool:
        return False

    def has_preedit(self) -> Bool:
        return False

    def return_inserts_newline(self) -> Bool:
        return False

    def line_home_end(self) -> Bool:
        return False

    def paste(mut self, s: String) -> EditOutcome:
        return EditOutcome()

    def has_any_selection(self) -> Bool:
        return self.anchor != self.focus

    def carets(self) -> List[Caret]:
        var out = List[Caret]()
        out.append(Caret.selection(self.anchor, self.focus))
        return out^

    def is_plain(self) -> Bool:
        return True

    def is_rich(self) -> Bool:
        return False

    def is_direct_display(self) -> Bool:
        return not self.secure

    def substitutions(self) -> TextSubstitutions:
        return TextSubstitutions.none()

    def set_substitutions(mut self, substitutions: TextSubstitutions):
        pass

    def text_replacement_count(self) -> Int:
        return 0

    def quote_style(self) -> Optional[QuoteStyle]:
        return Optional[QuoteStyle]()

    def forced_dir(self) -> Optional[Flow]:
        return Optional[Flow]()

    def has_extra_carets(self) -> Bool:
        return False

    def has_concealed(self) -> Bool:
        return False

    def has_replacements(self) -> Bool:
        return False

    def has_display_transforms(self) -> Bool:
        return False

    def soft_break_count(self) -> Int:
        return 0

    def is_byte_order(self) -> Bool:
        return False

    def input_budget(self) -> Optional[InputBudget]:
        return Optional[InputBudget]()

    def set_input_budget(mut self, budget: Optional[InputBudget]):
        pass

    def masking(self) -> Masking:
        if not self.secure:
            return Masking.plain()
        if self.revealed:
            return Masking.shown()
        return Masking.hidden(not self.is_single_line())

    def is_masked(self) -> Bool:
        return self.masking().kind >= 2

    def is_hidden_multiline(self) -> Bool:
        return self.masking().kind == 3

    def is_single_line(self) -> Bool:
        if self.line_mode >= 0:
            return self.line_mode == 1
        return self.secure

    def set_single_line(mut self, single_line: Bool):
        self.line_mode = 1 if single_line else 0

    def is_secure(self) -> Bool:
        return self.secure

    def set_secure(mut self, secure: Bool):
        self.secure = secure

    def is_revealed(self) -> Bool:
        return self.revealed

    def set_revealed(mut self, revealed: Bool):
        self.revealed = revealed

    def masked_display(self) -> String:
        var m = self.masking()
        if m.kind == 2:
            var n = 0
            for _ in self.text.codepoints():
                n += 1
            return _bullets(n)
        if m.kind == 3:
            if self.text.byte_length() > 0:
                return MULTILINE_SECURE_MASK
            return String("")
        return self.text

    def display(self) -> String:
        """The displayed text. Upstream's second tuple element is always `None` and is omitted."""
        if self.secure:
            return self.masked_display()
        return self.text

    def display_plain(self) -> String:
        if self.secure:
            return self.masked_display()
        return self.text

    def conceal(mut self):
        if not self.secure:
            return
        self.revealed = False
        var mask = self.masked_display()
        self.replace_text(mask^)

    def display_map(self) -> DisplayMap:
        return DisplayMap.identity(len(self.text.as_bytes()))

    def reset_for_non_secure_pool(mut self) -> Bool:
        if self.secure:
            return False
        self.clear()
        self.focused = False
        self.revealed = False
        self.line_mode = -1
        return True
