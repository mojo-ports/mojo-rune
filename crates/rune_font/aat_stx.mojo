# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded AAT STXHeader parsing and state/class entry decoding."""

def _stx_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    if offset < 0 or offset + 2 > len(data):
        return 0
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _stx_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    if offset < 0 or offset + 4 > len(data):
        return 0
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_stx_valid(data: Span[UInt8, _], entry_size: Int) -> Bool:
    if len(data) < 16 or entry_size < 4:
        return False
    var classes = _stx_u32(data, 0)
    if classes == 0 or classes > 65536:
        return False
    return (
        _stx_u32(data, 4) <= UInt32(len(data))
        and _stx_u32(data, 8) <= UInt32(len(data))
        and _stx_u32(data, 12) <= UInt32(len(data))
    )


def aat_stx_entry(
    data: Span[UInt8, _], entry_size: Int, state: UInt16, class_id: UInt16
) -> Optional[Tuple[UInt16, UInt16]]:
    if not aat_stx_valid(data, entry_size):
        return Optional[Tuple[UInt16, UInt16]]()
    var n_classes = Int(_stx_u32(data, 0))
    if Int(class_id) >= n_classes:
        return Optional[Tuple[UInt16, UInt16]]()
    var state_base = Int(_stx_u32(data, 8))
    var entry_base = Int(_stx_u32(data, 12))
    var cell = Int(state) * n_classes + Int(class_id)
    var state_offset = state_base + cell * 2
    if state_offset + 2 > len(data):
        return Optional[Tuple[UInt16, UInt16]]()
    var entry_index = Int(_stx_u16(data, state_offset))
    var entry_offset = entry_base + entry_index * entry_size
    if entry_offset + entry_size > len(data):
        return Optional[Tuple[UInt16, UInt16]]()
    return Tuple(_stx_u16(data, entry_offset), _stx_u16(data, entry_offset + 2))
