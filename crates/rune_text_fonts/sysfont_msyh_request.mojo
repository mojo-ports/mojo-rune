# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def request_msyh_weights(
    kind: UInt8,
    loaded: UInt8,
    used: Bool,
    pending: UInt8,
    held_back: Bool,
    requested: UInt8,
) -> Tuple[UInt8, UInt8, Bool]:
    """Return (effect tag, load mask, held_back) for an MSYH Request event."""
    var known = loaded | pending if kind == UInt8(1) else loaded
    var needed = requested & (UInt8.max ^ known)
    if needed != UInt8(0):
        return (UInt8(1), needed, held_back)
    if kind == UInt8(1) and (not used or (requested & (UInt8.max ^ loaded)) != UInt8(0)):
        return (UInt8(2), UInt8(0), True)
    return (UInt8(0), UInt8(0), held_back)
