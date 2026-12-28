# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode one packed kerx format-1 tuple action value."""


def aat_kerx_f1_action_value(
    values: Span[UInt8, _], action_index: UInt16, tuple_count: UInt32
) -> Optional[Tuple[Int32, Bool, UInt64]]:
    var stride = UInt64(tuple_count)
    if stride == 0:
        stride = 1
    var off = UInt64(action_index) * 2
    if off + 2 > UInt64(len(values)):
        return Optional[Tuple[Int32, Bool, UInt64]]()
    var raw = (UInt16(values[Int(off)]) << 8) | UInt16(values[Int(off + 1)])
    var value = Int32(raw)
    if value >= 32768:
        value -= 65536
    var next_index = UInt64(action_index) + stride
    return Tuple(value & Int32(0xFFFFFFFE), (raw & 1) != 0, next_index)
