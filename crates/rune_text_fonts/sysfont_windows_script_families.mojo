# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/script_fallbacks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def windows_script_default_families(script: String) -> List[String]:
    if script == "Arab" or script == "Hebr":
        return ["Segoe UI", "Arial"]
    if script == "Deva" or script == "Beng" or script == "Taml":
        return ["Nirmala UI", "Nirmala Text"]
    if script == "Thai":
        return ["Leelawadee UI", "Tahoma"]
    return []
