# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Helpers shared by the CLDR table modules (`likely`, `plurals`, `numbers`, `lists`).

Port notes: the Rust `b"..."` key pools and the `&str` pool are stored as hex strings and decoded on
demand, as `lang_subtags.mojo` does. Upstream has no equivalent (its statics are compiled in).
"""


def hex_nibble(c: UInt8) -> UInt8:
    if c <= UInt8(57):
        return c - UInt8(48)
    return c - UInt8(87)


def hex_decode(hex: String) -> List[UInt8]:
    var src = hex.as_bytes()
    var out = List[UInt8](capacity=len(src) // 2)
    var i = 0
    while i < len(src):
        out.append((hex_nibble(src[i]) << UInt8(4)) | hex_nibble(src[i + 1]))
        i += 2
    return out^


def to_u8_list(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(vals))
    for v in vals:
        out.append(UInt8(v))
    return out^
