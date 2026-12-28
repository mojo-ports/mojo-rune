# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_font_path_has_parent_component(path: String) -> Bool:
    """Match Unix Path::components parent-dir detection used before Android font lookup."""
    for component in path.split("/"):
        if component == "..":
            return True
    return False
