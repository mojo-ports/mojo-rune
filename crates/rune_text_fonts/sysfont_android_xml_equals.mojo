# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_attribute_equals(source: String, byte_offset: Int) -> Tuple[Bool, Int]:
    """Skip scanner ASCII whitespace, consume `=`, then skip value-leading whitespace."""
    var bytes = source.as_bytes()
    var cursor = byte_offset
    if cursor < 0:
        cursor = 0
    while cursor < len(bytes):
        var byte = bytes[cursor]
        if byte != UInt8(32) and byte != UInt8(9) and byte != UInt8(10) and byte != UInt8(11) and byte != UInt8(12) and byte != UInt8(13):
            break
        cursor += 1
    if cursor >= len(bytes) or bytes[cursor] != UInt8(61):
        return (False, cursor)
    cursor += 1
    while cursor < len(bytes):
        var byte = bytes[cursor]
        if byte != UInt8(32) and byte != UInt8(9) and byte != UInt8(10) and byte != UInt8(11) and byte != UInt8(12) and byte != UInt8(13):
            break
        cursor += 1
    return (True, cursor)
