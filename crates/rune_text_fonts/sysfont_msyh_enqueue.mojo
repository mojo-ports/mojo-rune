# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def enqueue_msyh_weights(
    kind: UInt8,
    loaded: UInt8,
    used: Bool,
    pending: UInt8,
    held_back: Bool,
    weights: UInt8,
) -> Tuple[UInt8, UInt8, Bool, UInt8, Bool]:
    """Apply MsyhEvent::Enqueue and return the resulting state fields."""
    if kind == UInt8(0):
        return (UInt8(1), UInt8(0), False, weights, False)
    if kind == UInt8(2):
        return (UInt8(1), loaded, used, weights, False)
    if kind == UInt8(1):
        return (UInt8(1), loaded, used, pending | weights, held_back)
    return (kind, loaded, used, pending, held_back)
