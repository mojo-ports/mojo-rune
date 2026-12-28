# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/xml.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.math import isfinite


def _valid_android_f32_text(raw: String) -> Bool:
    var bytes = raw.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and (bytes[start] == 32 or bytes[start] == 9 or bytes[start] == 10 or bytes[start] == 13):
        start += 1
    while end > start and (bytes[end - 1] == 32 or bytes[end - 1] == 9 or bytes[end - 1] == 10 or bytes[end - 1] == 13):
        end -= 1
    if start >= end:
        return False
    var lower = String(raw[byte=start:end]).lower()
    if lower == "nan" or lower == "+nan" or lower == "-nan" or lower == "inf" or lower == "+inf" or lower == "-inf" or lower == "infinity" or lower == "+infinity" or lower == "-infinity":
        return True
    var cursor = start
    if bytes[cursor] == 43 or bytes[cursor] == 45:
        cursor += 1
    var digits = 0
    while cursor < end and bytes[cursor] >= 48 and bytes[cursor] <= 57:
        cursor += 1
        digits += 1
    if cursor < end and bytes[cursor] == 46:
        cursor += 1
        while cursor < end and bytes[cursor] >= 48 and bytes[cursor] <= 57:
            cursor += 1
            digits += 1
    if digits == 0:
        return False
    if cursor < end and (bytes[cursor] == 69 or bytes[cursor] == 101):
        cursor += 1
        if cursor < end and (bytes[cursor] == 43 or bytes[cursor] == 45):
            cursor += 1
        var exponent_digits = 0
        while cursor < end and bytes[cursor] >= 48 and bytes[cursor] <= 57:
            cursor += 1
            exponent_digits += 1
        if exponent_digits == 0:
            return False
    return cursor == end

def parse_android_wght_axis(tag: String, raw_value: String) -> Optional[UInt16]:
    """Parse Android XML `wght` stylevalue as finite f32, rounded and clamped 100..900."""
    var normalized_tag = String(tag.strip()).lower()
    if normalized_tag != "wght":
        return None
    try:
        var text = String(raw_value.strip())
        if not _valid_android_f32_text(text):
            return None
        var value = Float32(atof(text))
        if not isfinite(value):
            return None
        var clamped = min(Float32(900), max(Float32(100), value))
        return Optional[UInt16](UInt16(Int(clamped + Float32(0.5))))
    except:
        return None
