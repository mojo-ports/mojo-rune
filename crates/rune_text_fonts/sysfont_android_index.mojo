# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def parse_android_font_index(raw: String) -> UInt32:
    """Parse a trimmed Android font index as u32, defaulting invalid values to zero."""
    try:
        var parsed = Int(raw.strip())
        if parsed < 0 or parsed > 0xFFFFFFFF:
            return 0
        return UInt32(parsed)
    except:
        return 0
