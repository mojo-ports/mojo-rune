# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/keyboard.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def prefers_apple_ui_symbol(ch: UInt32) -> Bool:
    return (
        ch == 0x2318 or ch == 0x21E7 or ch == 0x2325 or ch == 0x2303
        or ch == 0x23CE or ch == 0x232B or ch == 0x2326 or ch == 0x238B
        or ch == 0x21EA or ch == 0x2327 or ch == 0x23CF
    )
