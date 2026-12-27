# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_font_keys import normalize_emoji_family, normalize_family_feature_key, to_lowercase_owned


def emit_optional(label: String, value: Optional[String]):
    if value:
        print(label, 1, value.value().byte_length(), value.value())
    else:
        print(label, 0, 0, "")


def main():
    for input in ["", "ABC", "ÄΣİẞK", "Straße", "ǅǄǆ"]:
        var lowered = to_lowercase_owned(input)
        print("lower", input.byte_length(), input, lowered.byte_length(), lowered)
    for input in ["  \" Noto Sans \"  ", "'İstanbul'", "  ", "Name", " name ", "\"Foo\"Bar\""]:
        emit_optional("feature", normalize_family_feature_key(input))
    emit_optional("emoji", normalize_emoji_family(None))
    emit_optional("emoji", normalize_emoji_family(Optional(" 	 ")))
    emit_optional("emoji", normalize_emoji_family(Optional("  Twemoji 17  ")))
