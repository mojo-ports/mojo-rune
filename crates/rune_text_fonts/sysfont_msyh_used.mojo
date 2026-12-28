# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def msyh_state_used(kind: UInt8, used: Bool) -> Bool:
    """Return whether the MSYH state has registered its family at least once."""
    return kind != UInt8(0) and used
