# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_quoted_value(
    source: String, byte_offset: Int, quote: UInt8
) -> Tuple[Optional[String], Int]:
    """Read through the next matching quote, or return None at end-of-input if absent."""
    var bytes = source.as_bytes()
    var cursor = byte_offset
    while cursor < len(bytes):
        if bytes[cursor] == quote:
            return (Optional[String](String(source[byte=byte_offset:cursor])), cursor + 1)
        cursor += 1
    return (Optional[String](), len(bytes))
