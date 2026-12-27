# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UTF-16 code-unit boundaries mapped to UTF-8 byte offsets."""


def _emit_ready(mut out: List[Int], units: List[Int], mut next_unit: Int, unit: Int, byte_offset: Int):
    """Consume ready offsets, skipping surrogate interiors, duplicates, and preserving order."""
    while next_unit < len(units) and units[next_unit] <= unit:
        if units[next_unit] == unit and (len(out) == 0 or out[len(out) - 1] != byte_offset):
            out.append(byte_offset)
        next_unit += 1


def utf16_to_utf8_offsets(text: String, units: List[Int]) -> List[Int]:
    """Convert ascending UTF-16 offsets to strictly ascending UTF-8 byte offsets.

    Offsets inside a surrogate pair, duplicate boundaries, and offsets beyond `text` are skipped.
    """
    var out = List[Int]()
    var next_unit = 0
    var unit = 0
    var byte_offset = 0
    for cp in text.codepoints():
        _emit_ready(out, units, next_unit, unit, byte_offset)
        var value = Int(cp.to_u32())
        if value > 0xFFFF:
            unit += 2
        else:
            unit += 1
        if value < 0x80:
            byte_offset += 1
        elif value < 0x800:
            byte_offset += 2
        elif value < 0x10000:
            byte_offset += 3
        else:
            byte_offset += 4
    _emit_ready(out, units, next_unit, unit, text.byte_length())
    return out^
