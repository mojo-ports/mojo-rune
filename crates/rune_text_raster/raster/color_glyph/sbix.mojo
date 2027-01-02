# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph/sbix.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detect sbix glyphs whose image formats need the host text system."""

from rune_font.be import Tag
from rune_font.sfnt import FontRef

comptime _PNG: UInt32 = 0x706E6720
comptime _DUPE: UInt32 = 0x64757065
comptime _SBIX = Tag(0x73626978)


def _u16(data: List[UInt8], at: Int) -> Optional[UInt16]:
    if at < 0 or at > len(data) - 2:
        return None
    return Optional[UInt16]((UInt16(data[at]) << 8) | UInt16(data[at + 1]))


def _u32(data: List[UInt8], at: Int) -> Optional[Int]:
    if at < 0 or at > len(data) - 4:
        return None
    var raw = (UInt32(data[at]) << 24) | (UInt32(data[at + 1]) << 16)
    raw |= (UInt32(data[at + 2]) << 8) | UInt32(data[at + 3])
    return Optional[Int](Int(raw))


def _image(
    data: List[UInt8], strike: Int, glyph: UInt16
) -> Optional[Tuple[Int, UInt32]]:
    var offsets = strike + 4 + Int(glyph) * 4
    var start = _u32(data, offsets)
    var end = _u32(data, offsets + 4)
    if not start or not end or end.value() <= start.value():
        return None
    var at = strike + start.value()
    if at < strike or at > len(data) - 8:
        return None
    var tag = _u32(data, at + 4)
    if not tag:
        return None
    return Optional[Tuple[Int, UInt32]]((at, UInt32(tag.value())))


def foreign_image(data: List[UInt8], glyph: UInt16) -> Bool:
    """True when any strike stores a non-PNG image for `glyph`, resolving one `dupe`.
    """
    var count = _u32(data, 4)
    if not count:
        return False
    for i in range(Int(count.value())):
        var strike_off = _u32(data, 8 + i * 4)
        if not strike_off:
            break
        var entry = _image(data, strike_off.value(), glyph)
        if not entry:
            continue
        var at = entry.value()[0]
        var tag = entry.value()[1]
        if tag == _DUPE:
            var other = _u16(data, at + 8)
            if not other:
                continue
            var target = _image(data, strike_off.value(), other.value())
            if not target:
                continue
            tag = target.value()[1]
        if tag != _PNG:
            return True
    return False


def needs_platform_ref(font: FontRef, glyph: UInt16) -> Bool:
    """True when `font` has an sbix image `rune_font` cannot decode."""
    var table = font.table_data(_SBIX)
    if not table:
        return False
    return foreign_image(table.value(), glyph)


def needs_platform(data: List[UInt8], index: UInt32, glyph: UInt16) -> Bool:
    """Face-index form used by the platform face-selection tests."""
    try:
        var font = FontRef(data.copy(), index)
        return needs_platform_ref(font, glyph)
    except:
        return False
