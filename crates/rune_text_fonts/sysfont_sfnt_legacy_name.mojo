# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def decode_sfnt_legacy_name_bytes(raw: List[UInt8]) -> Optional[String]:
    var decoded = String("")
    for byte in raw:
        if byte != UInt8(0):
            decoded += chr(Int(byte))
    var trimmed = String(decoded.strip())
    if not trimmed:
        return None
    return Optional[String](trimmed^)
