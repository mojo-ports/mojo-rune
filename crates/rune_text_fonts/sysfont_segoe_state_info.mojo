# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def segoe_state_info(
    kind: UInt8, loaded: UInt16, pending: UInt16, symbols_pending: Bool
) -> Tuple[Bool, UInt16, Bool]:
    """Return (has_loaded, known_style_bits, text_symbols_pending) for a Segoe state."""
    if kind == UInt8(1):
        return (loaded != UInt16(0), loaded | pending, symbols_pending)
    if kind == UInt8(2):
        return (loaded != UInt16(0), loaded, False)
    return (False, UInt16(0), False)
