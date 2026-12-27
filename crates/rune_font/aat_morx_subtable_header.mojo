# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded parser for the 12-byte AAT morx subtable header."""

@fieldwise_init
struct AatMorxSubtableHeader(Copyable, ImplicitlyCopyable):
    var length: UInt32
    var coverage: UInt32
    var subtable_flags: UInt32


def _morx_sub_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def parse_aat_morx_subtable_header(
    data: Span[UInt8, _], offset: UInt32,
) -> Optional[AatMorxSubtableHeader]:
    var base=Int(offset)
    var length=_morx_sub_u32(data,base)
    var coverage=_morx_sub_u32(data,base+4)
    var flags=_morx_sub_u32(data,base+8)
    if not length or not coverage or not flags:
        return Optional[AatMorxSubtableHeader]()
    if length.value()<12 or UInt64(offset)+UInt64(length.value())>UInt64(len(data)):
        return Optional[AatMorxSubtableHeader]()
    return AatMorxSubtableHeader(length.value(),coverage.value(),flags.value())
