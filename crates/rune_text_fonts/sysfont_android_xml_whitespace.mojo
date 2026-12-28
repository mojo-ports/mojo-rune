# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def skip_android_xml_ascii_whitespace(source: String, byte_offset: Int) -> Int:
    """Advance over ASCII XML whitespace from byte_offset, matching XmlScanner::skip_ws."""
    var bytes = source.as_bytes()
    var cursor = byte_offset
    while cursor < len(bytes):
        var byte = bytes[cursor]
        if byte != UInt8(32) and byte != UInt8(9) and byte != UInt8(10) and byte != UInt8(11) and byte != UInt8(12) and byte != UInt8(13):
            break
        cursor += 1
    return cursor
