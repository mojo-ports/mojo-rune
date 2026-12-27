# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/ascii_table/punct/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The admitted-punctuation alphabet of the analyzer's extended ASCII fast path (`PUNCT_CHARS`),
its UTF-8 decoders, and the one-pass scanner that decides whether a text is plain ASCII plus
admitted scalars. Only the pieces `engine/analyze*.rs` uses are ported (the face-dependent shaping
table of ascii_table belongs to step 43)."""

comptime UI_PUNCT_COUNT = 10
comptime PUNCT_COUNT = 14
comptime PUNCT_BIT_BASE = 0x10
comptime SLOT_NNBSP = 10
comptime SLOT_ZWSP = 11
comptime SLOT_LRI = 12
comptime SLOT_PDI = 13


def punct_char(slot: Int) -> UInt32:
    if slot == 0:
        return 0x00B7
    if slot == 1:
        return 0x2022
    if slot == 2:
        return 0x00D7
    if slot == 3:
        return 0x2013
    if slot == 4:
        return 0x2014
    if slot == 5:
        return 0x2026
    if slot == 6:
        return 0x2018
    if slot == 7:
        return 0x2019
    if slot == 8:
        return 0x201C
    if slot == 9:
        return 0x201D
    if slot == 10:
        return 0x202F
    if slot == 11:
        return 0x200B
    if slot == 12:
        return 0x2066
    return 0x2069


def punct_tok(slot: Int) -> Int:
    return PUNCT_BIT_BASE + slot


@fieldwise_init
struct PunctDecode(Copyable, ImplicitlyCopyable):
    var slot: Int
    var len: Int


def decode_ui_punct_at[o: ImmOrigin](bytes: Span[UInt8, o], i: Int) -> Optional[PunctDecode]:
    """Decodes one UI punctuation sequence (slots 0..10) at `bytes[i]`."""
    var n = len(bytes)
    if i >= n:
        return None
    var b0 = bytes[i]
    if b0 == 0xC2 and i + 1 < n and bytes[i + 1] == 0xB7:
        return PunctDecode(0, 2)
    if b0 == 0xC3 and i + 1 < n and bytes[i + 1] == 0x97:
        return PunctDecode(2, 2)
    if b0 == 0xE2 and i + 2 < n and bytes[i + 1] == 0x80:
        var b2 = bytes[i + 2]
        if b2 == 0x93:
            return PunctDecode(3, 3)
        if b2 == 0x94:
            return PunctDecode(4, 3)
        if b2 == 0x98:
            return PunctDecode(6, 3)
        if b2 == 0x99:
            return PunctDecode(7, 3)
        if b2 == 0x9C:
            return PunctDecode(8, 3)
        if b2 == 0x9D:
            return PunctDecode(9, 3)
        if b2 == 0xA2:
            return PunctDecode(1, 3)
        if b2 == 0xA6:
            return PunctDecode(5, 3)
    return None


def decode_punct_at[o: ImmOrigin](bytes: Span[UInt8, o], i: Int) -> Optional[PunctDecode]:
    """Decodes any admitted scalar (slots 0..14) at `bytes[i]`."""
    var n = len(bytes)
    if i >= n:
        return None
    var b0 = bytes[i]
    if b0 == 0xE2 and i + 2 < n:
        var b1 = bytes[i + 1]
        var b2 = bytes[i + 2]
        if b1 == 0x80:
            if b2 == 0xAF:
                return PunctDecode(10, 3)
            if b2 == 0x8B:
                return PunctDecode(11, 3)
            if b2 == 0x93:
                return PunctDecode(3, 3)
            if b2 == 0x94:
                return PunctDecode(4, 3)
            if b2 == 0x98:
                return PunctDecode(6, 3)
            if b2 == 0x99:
                return PunctDecode(7, 3)
            if b2 == 0x9C:
                return PunctDecode(8, 3)
            if b2 == 0x9D:
                return PunctDecode(9, 3)
            if b2 == 0xA2:
                return PunctDecode(1, 3)
            if b2 == 0xA6:
                return PunctDecode(5, 3)
        elif b1 == 0x81:
            if b2 == 0xA6:
                return PunctDecode(12, 3)
            if b2 == 0xA9:
                return PunctDecode(13, 3)
        return None
    if b0 == 0xC2 and i + 1 < n and bytes[i + 1] == 0xB7:
        return PunctDecode(0, 2)
    if b0 == 0xC3 and i + 1 < n and bytes[i + 1] == 0x97:
        return PunctDecode(2, 2)
    return None


def _is_audited_ascii(b: UInt8) -> Bool:
    return (b >= 0x20 and b <= 0x7E) or b == 0x0D or b == 0x0A


@fieldwise_init
struct PunctScan(Copyable, ImplicitlyCopyable):
    """`Some` result of the scanner: bit `punct_tok(slot) - 0x10` of `mask` is set per slot seen."""

    var mask: UInt16


def scan_plain_ascii_or_punct[o: ImmOrigin](bytes: Span[UInt8, o]) -> Optional[PunctScan]:
    """Plain ASCII (`0x20..=0x7E`, CR, LF) plus every admitted scalar; the mask is the set of
    admitted slots (Rust returns the same set shifted into a u128 token mask)."""
    var mask = UInt16(0)
    var i = 0
    var n = len(bytes)
    while i < n:
        var b = bytes[i]
        if b < 0x80:
            if not _is_audited_ascii(b):
                return None
            i += 1
        else:
            var d = decode_punct_at(bytes, i)
            if not d:
                return None
            mask |= UInt16(1) << UInt16(d.value().slot)
            i += d.value().len
    return PunctScan(mask)


def is_plain_ascii_bytes[o: ImmOrigin](bytes: Span[UInt8, o]) -> Bool:
    for i in range(len(bytes)):
        if not _is_audited_ascii(bytes[i]):
            return False
    return True
