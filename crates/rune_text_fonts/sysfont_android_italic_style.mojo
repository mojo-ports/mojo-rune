# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_font_style_is_italic(raw: String) -> Bool:
    """Match parse_familyset's trimmed ASCII-insensitive italic/oblique styles."""
    var value = String(raw.strip()).lower()
    return value == "italic" or value == "oblique"
