# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validated indexed subtable range lookup within one morx chain."""

@fieldwise_init
struct AatMorxSubtableRange(Copyable, ImplicitlyCopyable):
    var offset: UInt32
    var length: UInt32
    var coverage: UInt32
    var flags: UInt32


def _chain_sub_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def aat_morx_chain_subtable(
    chain: Span[UInt8, _], subtable_index: UInt32,
) -> Optional[AatMorxSubtableRange]:
    var chain_length=_chain_sub_u32(chain,4)
    var feature_count=_chain_sub_u32(chain,8)
    var subtable_count=_chain_sub_u32(chain,12)
    if len(chain)<16 or not chain_length or not feature_count or not subtable_count:
        return Optional[AatMorxSubtableRange]()
    if chain_length.value()<16 or chain_length.value()>UInt32(len(chain)) or subtable_index>=subtable_count.value():
        return Optional[AatMorxSubtableRange]()
    if feature_count.value()>0xFFFFFFFF//12:
        return Optional[AatMorxSubtableRange]()
    var offset=UInt64(16)+UInt64(feature_count.value())*12
    if offset>UInt64(chain_length.value()):
        return Optional[AatMorxSubtableRange]()
    for index in range(Int(subtable_index)+1):
        var length=_chain_sub_u32(chain,Int(offset))
        var coverage=_chain_sub_u32(chain,Int(offset)+4)
        var flags=_chain_sub_u32(chain,Int(offset)+8)
        if not length or not coverage or not flags or length.value()<12:
            return Optional[AatMorxSubtableRange]()
        if offset+UInt64(length.value())>UInt64(chain_length.value()):
            return Optional[AatMorxSubtableRange]()
        if UInt32(index)==subtable_index:
            return AatMorxSubtableRange(UInt32(offset),length.value(),coverage.value(),flags.value())
        offset+=UInt64(length.value())
    return Optional[AatMorxSubtableRange]()
