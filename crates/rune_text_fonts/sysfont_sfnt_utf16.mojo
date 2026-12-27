# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def decode_sfnt_utf16_be(raw: List[UInt8]) -> Optional[String]:
    if len(raw) < 2 or len(raw) % 2 != 0:
        return None
    var out = String("")
    var i = 0
    while i < len(raw) // 2:
        var unit = (UInt32(raw[i * 2]) << UInt32(8)) | UInt32(raw[i * 2 + 1])
        i += 1
        if unit >= UInt32(0xD800) and unit <= UInt32(0xDBFF):
            if i >= len(raw) // 2:
                continue
            var next = (UInt32(raw[i * 2]) << UInt32(8)) | UInt32(raw[i * 2 + 1])
            if next < UInt32(0xDC00) or next > UInt32(0xDFFF):
                continue
            i += 1
            var cp = ((unit - UInt32(0xD800)) << UInt32(10))
                + (next - UInt32(0xDC00)) + UInt32(0x10000)
            out += chr(Int(cp))
        elif unit < UInt32(0xDC00) or unit > UInt32(0xDFFF):
            if unit != 0:
                out += chr(Int(unit))
    var trimmed = String(out.strip())
    if not trimmed:
        return None
    return Optional[String](trimmed^)
