# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def skip_android_xml_comment(source: String, byte_offset: Int) -> Tuple[Bool, Int]:
    """Skip one `<!-- ... -->` construct, matching XmlScanner::next_token."""
    var bytes = source.as_bytes()
    var prefix = "<!--".as_bytes()
    if byte_offset < 0 or byte_offset + len(prefix) > len(bytes):
        return (False, len(bytes))
    for i in range(len(prefix)):
        if bytes[byte_offset + i] != prefix[i]:
            return (False, len(bytes))
    var cursor = byte_offset + len(prefix)
    while cursor + 2 < len(bytes):
        if bytes[cursor] == UInt8(45) and bytes[cursor + 1] == UInt8(45) and bytes[cursor + 2] == UInt8(62):
            return (True, cursor + 3)
        cursor += 1
    return (False, len(bytes))
