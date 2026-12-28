# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def skip_android_xml_processing_instruction(source: String, byte_offset: Int) -> Tuple[Bool, Int]:
    """Skip one `<? ... ?>` construct, matching XmlScanner::next_token."""
    var bytes = source.as_bytes()
    if byte_offset < 0 or byte_offset + 2 > len(bytes):
        return (False, len(bytes))
    if bytes[byte_offset] != UInt8(60) or bytes[byte_offset + 1] != UInt8(63):
        return (False, len(bytes))
    var cursor = byte_offset + 2
    while cursor + 1 < len(bytes):
        if bytes[cursor] == UInt8(63) and bytes[cursor + 1] == UInt8(62):
            return (True, cursor + 2)
        cursor += 1
    return (False, len(bytes))
