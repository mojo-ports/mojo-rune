# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_font_symbols import is_keyboard_symbol


def main():
    for cp in range(0x110000):
        if not (0xD800 <= cp <= 0xDFFF) and is_keyboard_symbol(UInt32(cp)):
            print(cp)
