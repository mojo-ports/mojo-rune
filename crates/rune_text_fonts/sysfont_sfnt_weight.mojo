# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def normalize_sfnt_weight_class(weight: UInt16) -> Optional[UInt16]:
    if weight < 1 or weight > 1000:
        return None
    if weight < 100:
        return UInt16(100)
    if weight > 900:
        return UInt16(900)
    return weight
