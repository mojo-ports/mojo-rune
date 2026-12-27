# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded parser for one 16-byte AAT morx chain header and declared body."""

@fieldwise_init
struct AatMorxChainHeader(Copyable, ImplicitlyCopyable):
    var default_flags: UInt32
    var chain_length: UInt32
    var feature_count: UInt32
    var subtable_count: UInt32


def _morx_chain_u32(data: Span[UInt8, _], offset: Int) -> Optional[UInt32]:
    if offset < 0 or offset + 4 > len(data):
        return Optional[UInt32]()
    return (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])


def parse_aat_morx_chain_header(
    data: Span[UInt8, _], chain_offset: UInt32,
) -> Optional[AatMorxChainHeader]:
    var base = Int(chain_offset)
    var default_flags = _morx_chain_u32(data, base)
    var chain_length = _morx_chain_u32(data, base + 4)
    var feature_count = _morx_chain_u32(data, base + 8)
    var subtable_count = _morx_chain_u32(data, base + 12)
    if not default_flags or not chain_length or not feature_count or not subtable_count:
        return Optional[AatMorxChainHeader]()
    if chain_length.value() < 16 or UInt64(chain_offset) + UInt64(chain_length.value()) > UInt64(len(data)):
        return Optional[AatMorxChainHeader]()
    return AatMorxChainHeader(default_flags.value(), chain_length.value(), feature_count.value(), subtable_count.value())
