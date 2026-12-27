# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded AAT ligature action decode and component-table lookup."""

from std.memory import bitcast


@fieldwise_init
struct AatLigatureAction(Copyable, ImplicitlyCopyable):
    var component_value: UInt16
    var is_last: Bool
    var is_store: Bool


def aat_ligature_action_at(
    action_data: Span[UInt8, _], action_index: Int,
    gid: UInt16, components: Span[UInt8, _],
) -> Optional[AatLigatureAction]:
    if action_index < 0 or action_index > (len(action_data) - 4) // 4:
        return Optional[AatLigatureAction]()
    var offset = action_index * 4
    var action = (UInt32(action_data[offset]) << 24) | (UInt32(action_data[offset + 1]) << 16) | (UInt32(action_data[offset + 2]) << 8) | UInt32(action_data[offset + 3])
    var component_offset = bitcast[DType.int32](action << UInt32(2)) >> 2
    var component_index = Int32(gid) + component_offset
    if component_index < 0:
        return Optional[AatLigatureAction]()
    var byte_offset = Int(component_index) * 2
    if byte_offset < 0 or byte_offset + 2 > len(components):
        return Optional[AatLigatureAction]()
    var value = (UInt16(components[byte_offset]) << 8) | UInt16(components[byte_offset + 1])
    return AatLigatureAction(value, (action & 0x80000000) != 0, (action & 0x40000000) != 0)
