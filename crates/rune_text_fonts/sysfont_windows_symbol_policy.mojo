# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.fallback import is_emoji, needs_symbols


def needs_windows_text_symbols(chars: List[UInt32]) -> Bool:
    """Select the Windows text-symbol family stack when a non-emoji symbol needs it."""
    for ch in chars:
        if needs_symbols(ch) and not is_emoji(String(chr(Int(ch)))):
            return True
    return False
