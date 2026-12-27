# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS family-list parsing with a literal fallback for hidden family names."""
from rune_text_types.tt_css import FontFamilyName


def css_or_named(list: String) -> List[FontFamilyName]:
    """Parses CSS family entries, or preserves a nonempty unparseable single name literally."""
    var result = List[FontFamilyName]()
    for maybe in FontFamilyName.parse_css_list(list):
        if maybe:
            result.append(maybe.value().copy())
    var has_comma = False
    for byte in list.as_bytes():
        if byte == 44:
            has_comma = True
    if len(result) == 0 and list.byte_length() > 0 and not has_comma:
        if String(list.strip()).byte_length() > 0:
            result.append(FontFamilyName.named(list))
    return result^
