# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_end_tag(source: String, byte_offset: Int) -> Tuple[Optional[String], Int]:
    """Read and trim an end-tag body from `</` through `>`, matching the scanner."""
    var bytes = source.as_bytes()
    if byte_offset < 0 or byte_offset + 2 > len(bytes):
        return (Optional[String](), len(bytes))
    if bytes[byte_offset] != UInt8(60) or bytes[byte_offset + 1] != UInt8(47):
        return (Optional[String](), len(bytes))
    var cursor = byte_offset + 2
    while cursor < len(bytes) and bytes[cursor] != UInt8(62):
        cursor += 1
    if cursor >= len(bytes):
        return (Optional[String](), len(bytes))
    var body = String(source[byte=byte_offset + 2:cursor])
    return (Optional[String](String(body.strip())), cursor + 1)
