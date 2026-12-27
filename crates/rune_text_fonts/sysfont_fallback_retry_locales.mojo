# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/script_fallbacks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def _script_covers(script: UInt8, ch: UInt32) -> Bool:
    if script == 0:  # Hebr
        return (ch >= 0x0590 and ch <= 0x05FF) or (ch >= 0xFB1D and ch <= 0xFB4F)
    if script == 1:  # Arab
        return (
            (ch >= 0x0600 and ch <= 0x06FF) or (ch >= 0x0750 and ch <= 0x077F)
            or (ch >= 0x0870 and ch <= 0x08FF) or (ch >= 0xFB50 and ch <= 0xFDFF)
            or (ch >= 0xFE70 and ch <= 0xFEFF)
        )
    if script == 2:  # Deva
        return (ch >= 0x0900 and ch <= 0x097F) or (ch >= 0xA8E0 and ch <= 0xA8FF)
    if script == 3:  # Beng
        return ch >= 0x0980 and ch <= 0x09FF
    if script == 4:  # Taml
        return ch >= 0x0B80 and ch <= 0x0BFF
    if script == 5:  # Thai
        return ch >= 0x0E00 and ch <= 0x0E7F
    return False


def _script_base_locale(script: UInt8) -> String:
    if script == 0:
        return "he"
    if script == 1:
        return "ar"
    if script == 2:
        return "hi"
    if script == 3:
        return "bn"
    if script == 4:
        return "ta"
    return "th"


def fallback_retry_locales(chars: List[UInt32], locale: Optional[String]) -> List[String]:
    var retries = List[String]()
    for script in range(6):
        var covered = False
        for ch in chars:
            if _script_covers(UInt8(script), ch):
                covered = True
                break
        if not covered:
            continue
        var base = _script_base_locale(UInt8(script))
        var already_requested = False
        if locale:
            already_requested = locale.value().lower() == base
        if not already_requested:
            retries.append(base^)
    if not locale or locale.value() != "":
        retries.append("")
    return retries^
