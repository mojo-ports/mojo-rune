# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT morx subtable coverage and glyph-order decisions."""

@fieldwise_init
struct AatMorxCoverage(Copyable, ImplicitlyCopyable):
    var subtable_type: UInt8
    var vertical: Bool
    var skip_for_direction: Bool
    var reverse_glyphs: Bool


def aat_morx_coverage(coverage: UInt32, is_rtl: Bool) -> AatMorxCoverage:
    var vertical = (coverage & 0x80000000) != 0
    var descending = (coverage & 0x40000000) != 0
    var all_directions = (coverage & 0x20000000) != 0
    var logical = (coverage & 0x10000000) != 0
    var reverse = descending if logical else (is_rtl != descending)
    return AatMorxCoverage(
        UInt8(coverage & 0xFF), vertical, vertical and not all_directions, reverse,
    )
