# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_xml_recovery_char_step(source: String, byte_offset: Int) -> Int:
    """Return one next Rust char's UTF-8 byte length for malformed-token recovery."""
    var bytes = source.as_bytes()
    if byte_offset < 0 or byte_offset >= len(bytes):
        return 1
    var lead = bytes[byte_offset]
    if lead < UInt8(128):
        return 1
    if lead >= UInt8(240):
        return 4
    if lead >= UInt8(224):
        return 3
    if lead >= UInt8(194):
        return 2
    return 1
