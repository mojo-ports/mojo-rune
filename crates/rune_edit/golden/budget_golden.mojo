# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/budget.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_edit.budget import BudgetScope, EditOrigin, InputBudget, LengthUnit, chars, fit_prefix, utf16, utf16_user
from rune_edit.single_line import TextEdit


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
    var replaced = TextEdit("ab").with_input_budget(chars(3))
    replaced.set_selection(0, 1)
    replaced.paste("é👩‍🔬x")
    print("edit", hex_bytes(replaced.text), replaced.anchor, replaced.focus)
    var input_only = TextEdit("").with_input_budget(utf16_user(3))
    input_only.insert("👩")
    input_only.paste("a👩")
    print("edit", hex_bytes(input_only.text), input_only.anchor, input_only.focus)
    var legacy = TextEdit("")
    legacy.set_max_len(Optional[Int](2))
    legacy.paste("aéx")
    print("legacy", hex_bytes(legacy.text), legacy.max_len().value())
    legacy.set_input_budget(None)
    legacy.insert("x")
    print("legacy", hex_bytes(legacy.text))
