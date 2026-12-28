# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def android_family_is_ignored(raw: String) -> Bool:
    """Match parse_familyset's ASCII-case-insensitive `ignore="true"` check."""
    var bytes = raw.as_bytes()
    if len(bytes) != 4:
        return False
    return (
        (bytes[0] == UInt8(84) or bytes[0] == UInt8(116))
        and (bytes[1] == UInt8(82) or bytes[1] == UInt8(114))
        and (bytes[2] == UInt8(85) or bytes[2] == UInt8(117))
        and (bytes[3] == UInt8(69) or bytes[3] == UInt8(101))
    )
