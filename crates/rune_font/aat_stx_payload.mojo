# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""STXHeader entry metadata and the payload range within its raw entry."""

@fieldwise_init
struct AatStxEntryView(Copyable, ImplicitlyCopyable):
    var new_state: UInt16
    var flags: UInt16
    var payload_offset: UInt32
    var payload_length: UInt32


def _stxp_u16(data: Span[UInt8, _], offset: Int) -> UInt16:
    if offset < 0 or offset + 2 > len(data):
        return 0
    return (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])


def _stxp_u32(data: Span[UInt8, _], offset: Int) -> UInt32:
    if offset < 0 or offset + 4 > len(data):
        return 0
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_stx_payload_valid(data: Span[UInt8, _], entry_size: Int) -> Bool:
    if len(data) < 16 or entry_size < 4:
        return False
    var n_classes = _stxp_u32(data, 0)
    return (
        n_classes != 0 and n_classes <= 65536
        and _stxp_u32(data, 4) <= UInt32(len(data))
        and _stxp_u32(data, 8) <= UInt32(len(data))
        and _stxp_u32(data, 12) <= UInt32(len(data))
    )


def aat_stx_entry_view(
    data: Span[UInt8, _], entry_size: Int, state: UInt16, class_id: UInt16
) -> Optional[AatStxEntryView]:
    if not aat_stx_payload_valid(data, entry_size):
        return Optional[AatStxEntryView]()
    var n_classes = _stxp_u32(data, 0)
    var state_base = Int(_stxp_u32(data, 8))
    var entry_base = Int(_stxp_u32(data, 12))
    if UInt32(class_id) >= n_classes:
        return Optional[AatStxEntryView]()
    var state_offset = state_base + Int(state) * Int(n_classes) * 2 + Int(class_id) * 2
    if state_offset + 2 > len(data):
        return Optional[AatStxEntryView]()
    var entry_index = Int(_stxp_u16(data, state_offset))
    var entry_offset = entry_base + entry_index * entry_size
    if entry_offset + entry_size > len(data):
        return Optional[AatStxEntryView]()
    return AatStxEntryView(
        _stxp_u16(data, entry_offset), _stxp_u16(data, entry_offset + 2),
        UInt32(entry_offset + 4), UInt32(entry_size - 4),
    )
