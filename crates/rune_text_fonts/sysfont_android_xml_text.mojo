# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_text_segment(source: String, byte_offset: Int) -> Tuple[String, Int]:
    """Read the raw text token up to `<`, matching XmlScanner::next_token."""
    var bytes = source.as_bytes()
    if byte_offset < 0 or byte_offset >= len(bytes):
        return (String(), len(bytes))
    var cursor = byte_offset
    while cursor < len(bytes):
        if bytes[cursor] == UInt8(60):
            break
        cursor += 1
    return (String(source[byte=byte_offset:cursor]), cursor)
