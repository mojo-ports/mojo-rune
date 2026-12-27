# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import abs
from rune_text_fonts.collection import round_away


def installed_face_rank(
    family_name_matches: Bool,
    style_rank: UInt8,
    width_ratio: Float32,
    weight: Float32,
) -> UInt64:
    var name_rank = UInt64(0) if family_name_matches else UInt64(1)
    var stretch_distance = UInt64(round_away(abs(width_ratio - Float32(1)) * Float32(1000)))
    var weight_distance = UInt64(round_away(abs(weight - Float32(400)) * Float32(10)))
    return (name_rank << UInt64(34)) | (UInt64(style_rank) << UInt64(32)) | (stretch_distance << UInt64(20)) | weight_distance
