# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""JSON string escaping for an owned String sink."""


def write_escaped_str(mut output: String, value: String):
    var bytes = value.as_bytes()
    var digits = "0123456789abcdef".as_bytes()
    output += '"'
    var start = 0
    for i in range(len(bytes)):
        var byte = bytes[i]
        if byte >= 32 and byte != 34 and byte != 92:
            continue
        if start < i:
            output += String(unsafe_from_utf8=bytes[start:i])
        if byte == 34:
            output += '\\"'
        elif byte == 92:
            output += "\\\\"
        elif byte == 8:
            output += "\\b"
        elif byte == 12:
            output += "\\f"
        elif byte == 10:
            output += "\\n"
        elif byte == 13:
            output += "\\r"
        elif byte == 9:
            output += "\\t"
        else:
            output += "\\u00"
            output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte >> 4)])))
            output.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte & 15)])))
        start = i + 1
    if start < len(bytes):
        output += String(unsafe_from_utf8=bytes[start:len(bytes)])
    output += '"'
