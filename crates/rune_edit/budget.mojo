# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/budget.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Length budgets and grapheme-safe prefix fitting for text input."""
from rune_unicode.grapheme import next_grapheme_boundary
from rune_unicode.utf8 import cp_at, utf8_len


enum LengthUnit(Copyable, ImplicitlyCopyable):
    case Chars
    case Utf16


enum BudgetScope(Copyable, ImplicitlyCopyable):
    case AllEdits
    case UserInputOnly


enum EditOrigin(Copyable, ImplicitlyCopyable):
    case User
    case Programmatic


@fieldwise_init
struct InputBudget(Copyable, ImplicitlyCopyable):
    var limit: Int
    var unit: LengthUnit
    var scope: BudgetScope

    def max(self) -> Int:
        return self.limit

    def measure(self, text: String) -> Int:
        var bytes = text.as_bytes()
        var count = 0
        var i = 0
        while i < len(bytes):
            var cp = cp_at(bytes, i)
            count += 2 if self.unit == LengthUnit.Utf16 and cp > 0xFFFF else 1
            i += utf8_len(bytes[i])
        return count

    def applies_to(self, origin: EditOrigin) -> Bool:
        return self.scope == BudgetScope.AllEdits or origin == EditOrigin.User


def chars(max: Int) -> InputBudget:
    return InputBudget(max, LengthUnit.Chars, BudgetScope.AllEdits)


def utf16(max: Int) -> InputBudget:
    return InputBudget(max, LengthUnit.Utf16, BudgetScope.AllEdits)


def utf16_user(max: Int) -> InputBudget:
    return InputBudget(max, LengthUnit.Utf16, BudgetScope.UserInputOnly)


def fit_prefix(text: String, room: Int, unit: LengthUnit) -> String:
    """Return the longest whole-grapheme prefix within `room` measured units."""
    if room <= 0 or text.byte_length() == 0:
        return String()
    var budget = InputBudget(room, unit, BudgetScope.AllEdits)
    if budget.measure(text) <= room:
        return text.copy()
    var pos = 0
    var accepted = 0
    while pos < text.byte_length():
        var next = next_grapheme_boundary(text, pos)
        var cluster = String(text[byte=pos:next])
        var cluster_len = budget.measure(cluster)
        if accepted + cluster_len > room:
            break
        accepted += cluster_len
        pos = next
    return String(text[byte=:pos])
