# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/feat.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded parser for one 12-byte morx feature-chain record."""

@fieldwise_init
struct AatMorxFeatureRecord(Copyable, ImplicitlyCopyable):
    var feature_type: UInt16
    var setting: UInt16
    var enable_flags: UInt32
    var disable_flags: UInt32


def parse_aat_morx_feature_record(
    entries: Span[UInt8, _], index: UInt32,
) -> Optional[AatMorxFeatureRecord]:
    var offset=UInt64(index)*12
    if offset+12>UInt64(len(entries)):
        return Optional[AatMorxFeatureRecord]()
    var base=Int(offset)
    return AatMorxFeatureRecord(
        (UInt16(entries[base])<<8)|UInt16(entries[base+1]),
        (UInt16(entries[base+2])<<8)|UInt16(entries[base+3]),
        (UInt32(entries[base+4])<<24)|(UInt32(entries[base+5])<<16)|(UInt32(entries[base+6])<<8)|UInt32(entries[base+7]),
        (UInt32(entries[base+8])<<24)|(UInt32(entries[base+9])<<16)|(UInt32(entries[base+10])<<8)|UInt32(entries[base+11]),
    )
