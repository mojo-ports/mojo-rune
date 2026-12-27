# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded AAT morx v2/v3 header parser."""

@fieldwise_init
struct AatMorxHeader(Copyable, ImplicitlyCopyable):
    var version: UInt16
    var chain_count: UInt32


def parse_aat_morx_header(data: Span[UInt8, _]) -> Optional[AatMorxHeader]:
    if len(data) < 8:
        return Optional[AatMorxHeader]()
    var version = (UInt16(data[0]) << 8) | UInt16(data[1])
    if version != 2 and version != 3:
        return Optional[AatMorxHeader]()
    var count = (UInt32(data[4]) << 24) | (UInt32(data[5]) << 16) | (UInt32(data[6]) << 8) | UInt32(data[7])
    return AatMorxHeader(version, count)
