# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def parse_android_font_weight(raw: String) -> Optional[UInt16]:
    """Parse Android config weight as u16, validate 1..=1000, then clamp to CSS range."""
    try:
        var parsed = Int(raw.strip())
        if parsed < 1 or parsed > 1000:
            return None
        return Optional[UInt16](UInt16(min(900, max(100, parsed))))
    except:
        return None
