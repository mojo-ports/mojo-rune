# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/coverage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def is_non_emoji_family(name: String, emoji: Optional[String]) -> Bool:
    return emoji != Optional[String](name) and not ("Emoji" in name)


def filter_non_emoji_families(names: List[String], emoji: Optional[String]) -> List[String]:
    var out = List[String]()
    for name in names:
        if is_non_emoji_family(name, emoji):
            out.append(name.copy())
    return out^
