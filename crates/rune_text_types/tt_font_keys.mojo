# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unicode-normalized keys for family-specific font settings."""
from rune_hunspell.hunspell_case import lower_map
from rune_unicode.utf8 import cp_at, push_cp, utf8_len


def to_lowercase_owned(text: String) -> String:
    """Returns Unicode lowercase text, including multi-scalar lowercase expansions."""
    var result = String()
    var bytes = text.as_bytes()
    var pos = 0
    while pos < len(bytes):
        var mapped = lower_map(cp_at(bytes, pos))
        for i in range(mapped.n):
            push_cp(result, mapped.get(i))
        pos += utf8_len(bytes[pos])
    return result^


def normalize_family_feature_key(family: String) -> Optional[String]:
    """Trims, removes matching outer CSS quotes, then Unicode-lowercases a nonempty name."""
    var value = String(family.strip())
    var bytes = value.as_bytes()
    if len(bytes) >= 2 and (
        (bytes[0] == 34 and bytes[len(bytes) - 1] == 34)
        or (bytes[0] == 39 and bytes[len(bytes) - 1] == 39)
    ):
        var inner_span = StringSpan(unsafe_from_utf8=bytes[1:len(bytes) - 1])
        var inner = String(inner_span.strip())
        value = inner^
    if value.byte_length() == 0:
        return None
    return Optional(to_lowercase_owned(value))


def normalize_emoji_family(family: Optional[String]) -> Optional[String]:
    """Trims an optional family name and maps an empty result to None."""
    if not family:
        return None
    var value = String(family.value().strip())
    if value.byte_length() == 0:
        return None
    return Optional(value^)
