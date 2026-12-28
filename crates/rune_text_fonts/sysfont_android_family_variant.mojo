# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_family_variant(raw: String) -> UInt8:
    """Map Android family `variant` values to Default=0, Compact=1, Elegant=2."""
    var value = String(raw.strip()).lower()
    if value == "compact":
        return 1
    if value == "elegant":
        return 2
    return 0
