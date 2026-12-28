# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def read_android_xml_tag_close(source: String, byte_offset: Int) -> Tuple[Bool, Bool, Int]:
    """Recognize the start-tag `/>` and `>` endings used by XmlScanner."""
    var bytes = source.as_bytes()
    if byte_offset < 0 or byte_offset >= len(bytes):
        return (False, False, byte_offset)
    if bytes[byte_offset] == UInt8(62):
        return (True, False, byte_offset + 1)
    if byte_offset + 1 < len(bytes) and bytes[byte_offset] == UInt8(47) and bytes[byte_offset + 1] == UInt8(62):
        return (True, True, byte_offset + 2)
    return (False, False, byte_offset)
