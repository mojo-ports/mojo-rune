# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_cdata(source: String, byte_offset: Int) -> Tuple[Optional[String], Int]:
    """Read CDATA at byte_offset, matching XmlScanner::next_token's CDATA branch."""
    var bytes = source.as_bytes()
    var prefix = "<![CDATA[".as_bytes()
    if byte_offset < 0 or byte_offset + len(prefix) > len(bytes):
        return (Optional[String](), len(bytes))
    for i in range(len(prefix)):
        if bytes[byte_offset + i] != prefix[i]:
            return (Optional[String](), len(bytes))
    var cursor = byte_offset + len(prefix)
    while cursor + 2 < len(bytes):
        if bytes[cursor] == UInt8(93) and bytes[cursor + 1] == UInt8(93) and bytes[cursor + 2] == UInt8(62):
            return (
                Optional[String](String(source[byte=byte_offset + len(prefix):cursor])),
                cursor + 3,
            )
        cursor += 1
    return (Optional[String](), len(bytes))
