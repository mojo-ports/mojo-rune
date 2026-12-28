# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def is_simplified_chinese_locale(locale: Optional[String]) -> Bool:
    """Recognize zh locales except tags explicitly selecting Traditional Chinese."""
    if not locale:
        return False
    var parts = locale.value().replace("_", "-").split("-")
    var first = True
    var found_language = False
    for raw_part in parts:
        var part = String(raw_part.strip()).lower()
        if not part:
            continue
        if first:
            first = False
            if part != "zh":
                return False
            found_language = True
            continue
        if part == "hant" or part == "tw" or part == "hk" or part == "mo":
            return False
    return found_language
