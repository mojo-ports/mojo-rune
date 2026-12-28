# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_unicode.lib import script as unicode_script
from rune_unicode.script import Script


def android_char_script_is_common_or_inherited(ch: UInt32) -> Bool:
    """Android fallback selection treats Common and Inherited scalars as script-neutral."""
    var kind = unicode_script(ch)
    return kind == Script.Common or kind == Script.Inherited
