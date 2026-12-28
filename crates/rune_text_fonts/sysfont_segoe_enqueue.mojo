# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def enqueue_segoe_styles(
    kind: UInt8,
    loaded: UInt16,
    pending: UInt16,
    text_symbols_pending: Bool,
    held_back: Bool,
    styles: UInt16,
    with_text_symbols: Bool,
) -> Tuple[UInt8, UInt16, UInt16, Bool, Bool]:
    """Apply SegoeEvent::Enqueue and return the resulting state fields."""
    if kind == UInt8(0):
        return (UInt8(1), UInt16(0), styles, with_text_symbols, False)
    if kind == UInt8(2):
        return (UInt8(1), loaded, styles, with_text_symbols, False)
    if kind == UInt8(1):
        return (UInt8(1), loaded, pending | styles, text_symbols_pending or with_text_symbols, held_back)
    return (kind, loaded, pending, text_symbols_pending, held_back)
