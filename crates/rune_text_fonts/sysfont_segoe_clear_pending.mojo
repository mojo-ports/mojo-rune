# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def clear_segoe_pending(
    kind: UInt8,
    loaded: UInt16,
    pending: UInt16,
    text_symbols_pending: Bool,
    held_back: Bool,
    styles: UInt16,
    clear_text_symbols: Bool,
) -> Tuple[UInt8, UInt16, UInt16, Bool, Bool]:
    """Apply SegoeState::clear_pending and return its resulting state fields."""
    if styles == UInt16(0) and not clear_text_symbols:
        return (kind, loaded, pending, text_symbols_pending, held_back)
    if kind != UInt8(1):
        return (kind, loaded, pending, text_symbols_pending, held_back)
    var remaining = pending & (UInt16.max ^ styles)
    var symbols = text_symbols_pending and not clear_text_symbols
    if remaining == UInt16(0):
        if loaded == UInt16(0):
            return (UInt8(0), UInt16(0), UInt16(0), False, False)
        return (UInt8(2), loaded, UInt16(0), False, False)
    return (UInt8(1), loaded, remaining, symbols, held_back)
