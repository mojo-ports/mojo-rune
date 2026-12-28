# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Decode the morx subtable types handled by upstream dispatch."""

@fieldwise_init
struct AatMorxSubtableKind(Copyable, ImplicitlyCopyable):
    var kind: UInt8
    var supported: Bool


def aat_morx_subtable_kind(subtable_type: UInt8) -> AatMorxSubtableKind:
    match subtable_type:
        case 0: return AatMorxSubtableKind(0, True)
        case 1: return AatMorxSubtableKind(1, True)
        case 2: return AatMorxSubtableKind(2, True)
        case 4: return AatMorxSubtableKind(4, True)
        case 5: return AatMorxSubtableKind(5, True)
        case _: return AatMorxSubtableKind(subtable_type, False)
