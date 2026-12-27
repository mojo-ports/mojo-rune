# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Header validation and metadata reader for AAT `kerx` versions 2–4."""

@fieldwise_init
struct AatKerxHeader(Copyable, ImplicitlyCopyable):
    var version: UInt16
    var subtable_count: UInt32


def parse_aat_kerx_header(data: Span[UInt8, _]) -> Optional[AatKerxHeader]:
    """Return the v2/v3/v4 header metadata, or None for short/unsupported input."""
    if len(data) < 8:
        return Optional[AatKerxHeader]()
    var version = (UInt16(data[0]) << 8) | UInt16(data[1])
    if version < 2 or version > 4:
        return Optional[AatKerxHeader]()
    var count = (UInt32(data[4]) << 24) | (UInt32(data[5]) << 16) | (UInt32(data[6]) << 8) | UInt32(data[7])
    return AatKerxHeader(version, count)
