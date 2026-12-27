# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/case/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unicode mandatory line break predicates used by projected text cases."""


def is_hard_line_break(codepoint: UInt32) -> Bool:
    return (
        codepoint == 0x000A or codepoint == 0x000B or codepoint == 0x000C or codepoint == 0x000D
        or codepoint == 0x0085 or codepoint == 0x2028 or codepoint == 0x2029
    )


def contains_hard_line_break(text: String) -> Bool:
    var bytes = text.as_bytes()
    var i = 0
    while i < len(bytes):
        if bytes[i] >= 0x0A and bytes[i] <= 0x0D:
            return True
        if bytes[i] == 0xC2 and i + 1 < len(bytes) and bytes[i + 1] == 0x85:
            return True
        if (
            bytes[i] == 0xE2 and i + 2 < len(bytes) and bytes[i + 1] == 0x80
            and (bytes[i + 2] == 0xA8 or bytes[i + 2] == 0xA9)
        ):
            return True
        i += 1
    return False
