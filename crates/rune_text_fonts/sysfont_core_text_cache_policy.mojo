# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def core_text_cached_family_files(names: List[String]) -> Optional[List[String]]:
    if names:
        return None
    return Optional[List[String]](List[String]())


def core_text_cached_fallback_files(chars: List[UInt32]) -> Optional[List[String]]:
    if chars:
        return None
    return Optional[List[String]](List[String]())
