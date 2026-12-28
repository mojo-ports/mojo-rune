# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/budget.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_edit.budget import BudgetScope, EditOrigin, InputBudget, LengthUnit, chars, fit_prefix, utf16, utf16_user


def hex_bytes(text: String) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for byte in text.as_bytes():
        out += digits[byte=Int(byte >> 4)]
        out += digits[byte=Int(byte & 15)]
    return out^


def emit_prefix(text: String, room: Int, unit: LengthUnit):
    var prefix = fit_prefix(text, room, unit)
    var name = "chars" if unit == LengthUnit.Chars else "utf16"
    print("prefix", name, room, hex_bytes(text), hex_bytes(prefix))


def main() raises:
    var examples: List[String] = ["", "aé👩‍🔬b", "🇨🇭x", "a\r\nb"]
    for text in examples:
        print("measure", hex_bytes(text), chars(0).measure(text), utf16(0).measure(text))
    for room in range(0, 10):
        emit_prefix("a👩‍🔬b", room, LengthUnit.Chars)
        emit_prefix("a👩‍🔬b", room, LengthUnit.Utf16)
        emit_prefix("🇨🇭x", room, LengthUnit.Chars)
    var all = InputBudget(7, LengthUnit.Chars, BudgetScope.AllEdits)
    var user = utf16_user(7)
    print("scope", all.max(), Int(all.applies_to(EditOrigin.Programmatic)))
    print("scope", user.max(), Int(user.applies_to(EditOrigin.User)))


