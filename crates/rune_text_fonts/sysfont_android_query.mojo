# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def normalize_android_font_query(name: String) -> String:
    """Keep ASCII letters and digits and lowercase them, matching Android font lookup."""
    var out = String()
    for byte in name.as_bytes():
        if (byte >= UInt8(65) and byte <= UInt8(90)) or (byte >= UInt8(97) and byte <= UInt8(122)) or (byte >= UInt8(48) and byte <= UInt8(57)):
            var normalized = byte
            if byte >= UInt8(65) and byte <= UInt8(90):
                normalized = byte + UInt8(32)
            out += chr(Int(normalized))
    return out^


def normalize_android_font_base_stem(file_name: String) -> String:
    """Strip the last extension and style suffix, then ASCII-normalize the family stem."""
    var bytes = file_name.as_bytes()
    var end = len(bytes)
    for i in range(len(bytes)):
        if bytes[i] == UInt8(46):
            end = i
    var base_end = end
    for i in range(end):
        if bytes[i] == UInt8(45) or bytes[i] == UInt8(91):
            base_end = i
            break
    var prefix = String(file_name[byte=0:base_end])
    return normalize_android_font_query(prefix)


def android_font_query_matches_stem(stem: String, name: String) -> Bool:
    """Compare a normalized base stem with the normalized query bytes."""
    return stem == normalize_android_font_query(name)
