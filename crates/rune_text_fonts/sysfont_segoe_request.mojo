# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def request_segoe_styles(
    kind: UInt8,
    loaded: UInt16,
    pending: UInt16,
    text_symbols_pending: Bool,
    held_back: Bool,
    styles: UInt16,
    needs_text_symbols: Bool,
    text_symbols_loaded: Bool,
) -> Tuple[UInt8, UInt16, Bool, Bool]:
    """Return (effect tag, style load mask, allow symbols, held_back) for Segoe Request."""
    if kind == UInt8(1) and text_symbols_pending and not text_symbols_loaded and needs_text_symbols:
        return (UInt8(2), UInt16(0), False, True)
    var known = loaded | pending if kind == UInt8(1) else loaded
    var needed = UInt16(0) if text_symbols_loaded else styles & (UInt16.max ^ known)
    if needed != UInt16(0):
        var allow_symbols = not text_symbols_loaded and not text_symbols_pending and needs_text_symbols
        return (UInt8(1), needed, allow_symbols, held_back)
    if kind == UInt8(1) and (loaded == UInt16(0) or (styles & (UInt16.max ^ loaded)) != UInt16(0)):
        return (UInt8(2), UInt16(0), False, True)
    return (UInt8(0), UInt16(0), False, held_back)
