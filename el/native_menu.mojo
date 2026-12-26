# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/lib.rs (native_menu::normalize_access_key)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure native-menu access-key normalization."""


def _is_control(codepoint: UInt32) -> Bool:
    """Unicode General Category Cc, the codepoint ranges used by Rust `char::is_control`."""
    return codepoint <= 0x1F or (codepoint >= 0x7F and codepoint <= 0x9F)


def _is_whitespace(codepoint: UInt32) -> Bool:
    """The Unicode White_Space set used by Rust `char::is_whitespace`."""
    return (
        (codepoint >= 0x09 and codepoint <= 0x0D)
        or codepoint == 0x20
        or codepoint == 0x85
        or codepoint == 0xA0
        or codepoint == 0x1680
        or (codepoint >= 0x2000 and codepoint <= 0x200A)
        or codepoint == 0x2028
        or codepoint == 0x2029
        or codepoint == 0x202F
        or codepoint == 0x205F
        or codepoint == 0x3000
    )


def normalize_access_key(codepoint: UInt32) -> Optional[UInt32]:
    """Keeps a Unicode scalar unless it is a control, whitespace, or ampersand.

    Rune uses this for native-menu key equivalents. A raw codepoint is used here because this
    Mojo slice has no char scalar type; invalid scalar values are rejected as `None`.
    """
    if codepoint > 0x10FFFF or (codepoint >= 0xD800 and codepoint <= 0xDFFF):
        return None
    if _is_control(codepoint) or _is_whitespace(codepoint) or codepoint == 0x26:
        return None
    return Optional[UInt32](codepoint)
