# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validate and read one extended kerx subtable header and extent."""


def _kerx_sub_u32(data: Span[UInt8, _], off: Int) -> Optional[UInt32]:
    if off < 0 or off + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[off]) << 24) | (UInt32(data[off + 1]) << 16) | (UInt32(data[off + 2]) << 8) | UInt32(data[off + 3])


def aat_kerx_subtable_header(
    data: Span[UInt8, _], offset: Int
) -> Optional[Tuple[UInt32, UInt32, UInt32, Int]]:
    if offset < 0 or len(data) < 12 or offset > len(data) - 12:
        return Optional[Tuple[UInt32, UInt32, UInt32, Int]]()
    var length = _kerx_sub_u32(data, offset)
    var coverage = _kerx_sub_u32(data, offset + 4)
    var tuple_count = _kerx_sub_u32(data, offset + 8)
    if not length or not coverage or not tuple_count or length.value() < 12:
        return Optional[Tuple[UInt32, UInt32, UInt32, Int]]()
    var end = UInt64(offset) + UInt64(length.value())
    if end > UInt64(len(data)):
        return Optional[Tuple[UInt32, UInt32, UInt32, Int]]()
    return Tuple(length.value(), coverage.value(), tuple_count.value(), Int(end))
