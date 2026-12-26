# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Minimal UTF-8 helpers over byte spans (input is assumed to be valid UTF-8, as `String` guarantees)."""


def utf8_len(b0: UInt8) -> Int:
    if b0 < 0x80:
        return 1
    if b0 < 0xE0:
        return 2
    if b0 < 0xF0:
        return 3
    return 4


def cp_at[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> UInt32:
    """Decodes the scalar starting at byte offset `pos`."""
    var b0 = UInt32(b[pos])
    if b0 < 0x80:
        return b0
    if b0 < 0xE0:
        return ((b0 & 0x1F) << 6) | (UInt32(b[pos + 1]) & 0x3F)
    if b0 < 0xF0:
        return ((b0 & 0x0F) << 12) | ((UInt32(b[pos + 1]) & 0x3F) << 6) | (UInt32(b[pos + 2]) & 0x3F)
    return (
        ((b0 & 0x07) << 18)
        | ((UInt32(b[pos + 1]) & 0x3F) << 12)
        | ((UInt32(b[pos + 2]) & 0x3F) << 6)
        | (UInt32(b[pos + 3]) & 0x3F)
    )


def cp_len(cp: UInt32) -> Int:
    if cp < 0x80:
        return 1
    if cp < 0x800:
        return 2
    if cp < 0x10000:
        return 3
    return 4


def push_cp(mut out: String, cp: UInt32):
    out.append(Codepoint(unsafe_unchecked_codepoint=cp))


def is_boundary[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Bool:
    """`str::is_char_boundary`."""
    if pos == 0 or pos == len(b):
        return True
    if pos > len(b):
        return False
    return (b[pos] & 0xC0) != 0x80


def floor_boundary[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Int:
    if pos >= len(b):
        return len(b)
    var p = pos
    while p > 0 and (b[p] & 0xC0) == 0x80:
        p -= 1
    return p


def ceil_boundary[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Int:
    if pos >= len(b):
        return len(b)
    var p = pos
    while p < len(b) and (b[p] & 0xC0) == 0x80:
        p += 1
    return p


def prev_cp_start[o: ImmOrigin](b: Span[UInt8, o], pos: Int) -> Int:
    """Start offset of the scalar ending at `pos` (`pos > 0`)."""
    var p = pos - 1
    while p > 0 and (b[p] & 0xC0) == 0x80:
        p -= 1
    return p


def char_from_u32(v: UInt32) -> Optional[UInt32]:
    """`char::from_u32`."""
    if v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF):
        return Optional[UInt32]()
    return Optional[UInt32](v)


def decode_all(s: String) -> List[UInt32]:
    var out = List[UInt32]()
    var b = s.as_bytes()
    var pos = 0
    while pos < len(b):
        out.append(cp_at(b, pos))
        pos += utf8_len(b[pos])
    return out^


def encode_all(cps: List[UInt32]) -> String:
    var out = String()
    for i in range(len(cps)):
        push_cp(out, cps[i])
    return out^
