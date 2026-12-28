# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT morx subtable direction and feature-flag eligibility gate."""

def aat_morx_subtable_eligible(
    coverage: UInt32, subtable_flags: UInt32, active_flags: UInt32, ranged_features: Bool,
) -> Bool:
    var vertical=(coverage&0x80000000)!=0
    var all_directions=(coverage&0x20000000)!=0
    if vertical and not all_directions:
        return False
    if not ranged_features and (subtable_flags&active_flags)==0:
        return False
    return True
