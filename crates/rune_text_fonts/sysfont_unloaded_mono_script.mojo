# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/coverage/load.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def has_unloaded_mono_script(loaded_scripts: UInt64, mono_script_indices: List[UInt32]) -> Bool:
    """Return true when an Arabic/Hebrew fallback slot index is unset or outside the mask."""
    for index in mono_script_indices:
        if index >= UInt32(64):
            return True
        if (loaded_scripts & (UInt64(1) << UInt64(index))) == UInt64(0):
            return True
    return False
