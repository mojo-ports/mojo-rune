# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def windows_primary_files_for_script(script: String) -> Optional[List[String]]:
    """Return candidate primary Windows font files for the script fast path."""
    if script == "Arab" or script == "Hebr":
        return Optional[List[String]](["segoeui.ttf"])
    if script == "Deva" or script == "Beng" or script == "Taml":
        return Optional[List[String]](["Nirmala.ttf", "Nirmala.ttc"])
    if script == "Thai":
        return Optional[List[String]](["LeelawUI.ttf"])
    return Optional[List[String]]()
