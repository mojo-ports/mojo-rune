# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/lookup.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Split-BMP 2-stage overlapped trie lookup returning a packed 8-byte `CharProps`.

`lookup` takes a Unicode scalar value (`UInt32`) instead of Rust's `char`.
"""
from rune_unicode.props import (
    CharProps,
    UNASSIGNED_RAW,
    NONCHARACTER_RAW,
    PLANE14_IGNORABLE_RAW,
    PRIVATE_USE_RAW,
)
from rune_unicode.tables import ASCII_PROPS, BMP_IDX1, PROPS_DICT, STAGE2, SUPP_IDX1, SUPP_IDX2, PLANE14_IDX1
from rune_unicode.tabread import rd


def _read_stage2(off: Int) -> Int:
    """Reads a 12-bit little-endian `PROPS_DICT` index from `STAGE2`."""
    var bi = off + (off >> 1)
    var s = STAGE2.as_bytes()
    var pair = Int(rd(s, bi, 1)) | (Int(rd(s, bi + 1, 1)) << 8)
    return (pair >> ((off & 1) << 2)) & 0x0FFF


def lookup(cp: UInt32) -> CharProps:
    if cp < 0x80:
        return CharProps(rd(ASCII_PROPS.as_bytes(), Int(cp), 8))
    if cp < 0x10000:
        var off = Int(rd(BMP_IDX1.as_bytes(), Int((cp >> 4) - 8), 2)) + Int(cp & 0xF)
        return CharProps(rd(PROPS_DICT.as_bytes(), _read_stage2(off), 8))
    return _lookup_supplementary(cp)


def _lookup_supplementary(cp: UInt32) -> CharProps:
    if cp < 0x40000:
        var rel = Int(cp - 0x10000)
        var mid_off = Int(rd(SUPP_IDX1.as_bytes(), rel >> 9, 2)) + ((rel >> 4) & 0x1F)
        var s2_off = Int(rd(SUPP_IDX2.as_bytes(), mid_off, 2)) + (rel & 0xF)
        return CharProps(rd(PROPS_DICT.as_bytes(), _read_stage2(s2_off), 8))
    if cp >= 0xE0000 and cp < 0xE0200:
        var rel = Int(cp - 0xE0000)
        var s2_off = Int(rd(PLANE14_IDX1.as_bytes(), rel >> 4, 2)) + (rel & 0xF)
        return CharProps(rd(PROPS_DICT.as_bytes(), _read_stage2(s2_off), 8))
    if (cp & 0xFFFE) == 0xFFFE:
        return CharProps(NONCHARACTER_RAW)
    if cp >= 0xE0200 and cp <= 0xE0FFF:
        return CharProps(PLANE14_IGNORABLE_RAW)
    if cp >= 0xF0000:
        return CharProps(PRIVATE_USE_RAW)
    return CharProps(UNASSIGNED_RAW)
