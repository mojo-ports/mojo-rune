# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def complete_msyh_weights(
    kind: UInt8,
    loaded: UInt8,
    used: Bool,
    pending: UInt8,
    held_back: Bool,
    weights: UInt8,
    registered_yahei: Bool,
) -> Tuple[UInt8, UInt8, Bool, UInt8, Bool, Bool, Bool]:
    """Apply MsyhEvent::Complete and return state plus (newly_loaded, relayout_held_back)."""
    var newly_loaded = (loaded & weights) != weights
    var next_loaded = loaded | weights
    var next_used = used or registered_yahei
    if kind == UInt8(0):
        return (
            UInt8(2), next_loaded, registered_yahei, UInt8(0), False,
            weights != UInt8(0), False,
        )
    if kind == UInt8(2):
        return (UInt8(2), next_loaded, next_used, UInt8(0), False, newly_loaded, False)
    if kind == UInt8(1):
        var next_pending = pending & (UInt8.max ^ weights)
        if next_pending == UInt8(0):
            return (UInt8(2), next_loaded, next_used, UInt8(0), False, newly_loaded, held_back)
        return (UInt8(1), next_loaded, next_used, next_pending, held_back, newly_loaded, False)
    return (kind, loaded, used, pending, held_back, False, False)
