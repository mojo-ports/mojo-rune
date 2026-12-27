# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_font_fallbacks import build_script_map, emoji_family_list, parse_script_families
from rune_text_types.tt_script_tag import ScriptTag
from rune_text_types.engine_types import ByteTag


def emit_list(label: String, values: List[String]):
    print(label, len(values))
    for value in values:
        print(value.byte_length(), value)


def main():
    for input in [
        "Twemoji 17", "'.Apple Color Emoji UI'", "\"A, B\", C", "serif, Noto Color Emoji",
        "   ", "Noto Color Emoji, Noto Color Emoji", "\"A\\, B\", Inter",
    ]:
        emit_list("emoji", emoji_family_list(input))
        emit_list("scripts", parse_script_families(input))
    var entries: List[Tuple[ScriptTag, String]] = [
        (ScriptTag.new(ByteTag(76, 97, 116, 110)), "Latin Fallback, Shared"),
        (ScriptTag.new(ByteTag(65, 114, 97, 98)), "Arabic Fallback"),
        (ScriptTag.new(ByteTag(108, 97, 116, 110)), "Shared, Second"),
        (ScriptTag.new(ByteTag(72, 97, 110, 105)), "Han Fallback"),
    ]
    for entry in build_script_map(Span(entries)):
        var tag = entry.script.as_bytes()
        var tag_text = String()
        for i in range(4):
            tag_text += chr(Int(tag[i]))
        print("map", tag_text, len(entry.families))
        for family in entry.families:
            print(family.byte_length(), family)

