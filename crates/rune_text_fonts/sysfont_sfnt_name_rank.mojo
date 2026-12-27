# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def sfnt_name_record_rank(
    platform: UInt16, encoding: UInt16, language: UInt16, name_id: UInt16
) -> Optional[UInt8]:
    if name_id != 16 and name_id != 1:
        return None
    var base = UInt8(0) if name_id == 16 else UInt8(4)
    if platform == 3 and (encoding == 1 or encoding == 10):
        return base if language == UInt16(0x0409) else base + UInt8(1)
    if platform == 0:
        return base + UInt8(1)
    if platform == 1 and encoding == 0:
        return base + UInt8(2) if language == 0 else base + UInt8(3)
    return None
