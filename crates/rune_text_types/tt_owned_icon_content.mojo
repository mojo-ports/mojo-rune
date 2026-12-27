# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned-icon content comparison with canonical zero and NaN view bits."""
from std.memory import bitcast


def canonical_icon_view_bits(view: Float32) -> UInt32:
    if view == 0.0:
        return UInt32(0)
    if view != view:
        return UInt32(0x7FC00000)
    return bitcast[DType.uint32](view)


@fieldwise_init
struct OwnedIconContent:
    var name: String
    var view: Float32
    var body: String

    def same_content(self, other: Self) -> Bool:
        return (
            self.name == other.name
            and self.body == other.body
            and canonical_icon_view_bits(self.view) == canonical_icon_view_bits(other.view)
        )
