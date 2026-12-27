# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned-icon retained-byte estimate for the 64-bit Rune target layout."""

comptime OWNED_ICON_INNER_BYTES_64: UInt = 56


def owned_icon_approx_bytes(name: String, body: String) -> UInt:
    """Metadata layout bytes plus UTF-8 payload lengths, with saturating additions."""
    var result = OWNED_ICON_INNER_BYTES_64
    var name_bytes = UInt(name.byte_length())
    var body_bytes = UInt(body.byte_length())
    var maximum = UInt.max
    if name_bytes > maximum - result:
        return maximum
    result += name_bytes
    if body_bytes > maximum - result:
        return maximum
    return result + body_bytes
