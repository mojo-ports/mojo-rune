# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def clear_msyh_pending(
    kind: UInt8,
    loaded: UInt8,
    used: Bool,
    pending: UInt8,
    held_back: Bool,
    weights: UInt8,
) -> Tuple[UInt8, UInt8, Bool, UInt8, Bool]:
    """Apply MsyhState::clear_pending and return (kind, loaded, used, pending, held_back)."""
    if weights == UInt8(0) or kind != UInt8(1):
        return (kind, loaded, used, pending, held_back)
    var remaining = pending & (UInt8.max ^ weights)
    if remaining != UInt8(0):
        return (kind, loaded, used, remaining, held_back)
    if loaded == UInt8(0) and not used:
        return (UInt8(0), UInt8(0), False, UInt8(0), False)
    return (UInt8(2), loaded, used, UInt8(0), False)
