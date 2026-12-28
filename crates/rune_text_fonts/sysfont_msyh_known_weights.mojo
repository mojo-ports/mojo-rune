# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def known_msyh_weights(kind: UInt8, loaded: UInt8, pending: UInt8) -> UInt8:
    """Return loaded ∪ pending for Pending, loaded for Ready, and none for Idle."""
    if kind == UInt8(1):
        return loaded | pending
    if kind == UInt8(2):
        return loaded
    return UInt8(0)
