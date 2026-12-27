# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_fonts.sysfont_apple_names import is_hidden, system_family

comptime CORE_TEXT_LOOKUP_SKIP = UInt8(0)
comptime CORE_TEXT_LOOKUP_UI_FACE = UInt8(1)
comptime CORE_TEXT_LOOKUP_PUBLIC_FAMILY = UInt8(2)


def core_text_family_lookup_kind(name: String) -> UInt8:
    if system_family(name):
        return CORE_TEXT_LOOKUP_UI_FACE
    if is_hidden(name):
        return CORE_TEXT_LOOKUP_SKIP
    return CORE_TEXT_LOOKUP_PUBLIC_FAMILY
