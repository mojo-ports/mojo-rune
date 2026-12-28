# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def complete_segoe_styles(
    kind: UInt8,
    loaded: UInt16,
    pending: UInt16,
    text_symbols_pending: Bool,
    held_back: Bool,
    styles: UInt16,
    checked_text_symbols: Bool,
) -> Tuple[UInt8, UInt16, UInt16, Bool, Bool, Bool, Bool]:
    """Apply SegoeEvent::Complete and return state plus settled effect flags."""
    var newly_loaded = (loaded & styles) != styles
    var next_loaded = loaded | styles
    if kind == UInt8(0):
        return (UInt8(2), next_loaded, UInt16(0), False, False, styles != UInt16(0), False)
    if kind == UInt8(2):
        return (UInt8(2), next_loaded, UInt16(0), False, False, newly_loaded, False)
    if kind == UInt8(1):
        var remaining = pending & (UInt16.max ^ styles)
        var symbols_pending = text_symbols_pending and not checked_text_symbols
        if remaining == UInt16(0):
            return (UInt8(2), next_loaded, UInt16(0), False, False, newly_loaded, held_back)
        return (UInt8(1), next_loaded, remaining, symbols_pending, held_back, newly_loaded, False)
    return (kind, loaded, pending, text_symbols_pending, held_back, False, False)
