# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode kerx coverage flags for pair filtering and glyph direction."""

@fieldwise_init
struct AatKerxCoverage(Copyable, ImplicitlyCopyable):
    var format: UInt8
    var vertical: Bool
    var cross_stream: Bool
    var backwards: Bool
    var reverse_glyphs: Bool
    var pair_value_eligible: Bool


def aat_kerx_coverage(coverage: UInt32, is_rtl: Bool) -> AatKerxCoverage:
    var vertical = (coverage & 0x80000000) != 0
    var cross_stream = (coverage & 0x40000000) != 0
    var backwards = (coverage & 0x10000000) != 0
    return AatKerxCoverage(
        UInt8(coverage & 0xFF),
        vertical,
        cross_stream,
        backwards,
        is_rtl != backwards,
        not vertical and not cross_stream,
    )
