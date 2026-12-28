# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_unquoted_value(source: String, byte_offset: Int) -> Tuple[String, Int]:
    """Read an unquoted XML value until ASCII whitespace, `>`, or `/`."""
    var bytes = source.as_bytes()
    var cursor = byte_offset
    while cursor < len(bytes):
        var byte = bytes[cursor]
        if (
            byte == UInt8(32) or byte == UInt8(9) or byte == UInt8(10)
            or byte == UInt8(11) or byte == UInt8(12) or byte == UInt8(13)
            or byte == UInt8(62) or byte == UInt8(47)
        ):
            break
        cursor += 1
    return (String(source[byte=byte_offset:cursor]), cursor)
