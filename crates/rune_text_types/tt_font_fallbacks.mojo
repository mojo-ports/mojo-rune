# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ordered per-script fallback family normalization."""
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_script_tag import ScriptTag


@fieldwise_init
struct ScriptFallback(Copyable):
    var script: ScriptTag
    var families: List[String]


def emoji_family_list(list: String) -> List[String]:
    """Parses CSS lists when quoted or comma-separated, otherwise keeps one literal family."""
    var trimmed = String(list.strip())
    var result = List[String]()
    if trimmed.byte_length() == 0:
        return result^
    var bytes = trimmed.as_bytes()
    var quoted = len(bytes) >= 2 and (
        (bytes[0] == 34 and bytes[len(bytes) - 1] == 34)
        or (bytes[0] == 39 and bytes[len(bytes) - 1] == 39)
    )
    var has_comma = False
    for byte in bytes:
        if byte == 44:
            has_comma = True
    if has_comma or quoted:
        for maybe in FontFamilyName.parse_css_list(trimmed):
            if maybe:
                match maybe.value():
                    case FontFamilyName.Named(name):
                        result.append(String(name.strip()))
                    case FontFamilyName.Generic(_):
                        pass
    else:
        result.append(trimmed)
    return result^


def parse_script_families(list: String) -> List[String]:
    """Returns nonempty named families in first-seen order, without duplicates."""
    var result = List[String]()
    for name in emoji_family_list(list):
        var trimmed = String(name.strip())
        var exists = False
        for previous in result:
            if previous == trimmed:
                exists = True
        if trimmed.byte_length() > 0 and not exists:
            result.append(trimmed^)
    return result^


def build_script_map(entries: Span[Tuple[ScriptTag, String], _]) -> List[ScriptFallback]:
    """Merges script entries; family order follows first occurrence and tags sort bytewise."""
    var result = List[ScriptFallback]()
    for entry in entries:
        var families = parse_script_families(entry[1])
        if len(families) == 0:
            continue
        var found = -1
        for i in range(len(result)):
            if result[i].script == entry[0]:
                found = i
                break
        if found < 0:
            var at = 0
            while at < len(result) and not (entry[0] < result[at].script):
                at += 1
            result.insert(at, ScriptFallback(entry[0], families^))
        else:
            for family in families:
                var exists = False
                for previous in result[found].families:
                    if previous == family:
                        exists = True
                if not exists:
                    result[found].families.append(family.copy())
    return result^
