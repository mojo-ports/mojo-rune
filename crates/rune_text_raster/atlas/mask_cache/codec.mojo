# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/mask_cache/codec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded, fail-closed reader for the versioned mask cache wire format."""

from std.collections import Dict, List, Optional
from std.memory import bitcast
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_motion.fx import Fx
from rune_paint.atlas import ATLAS_SIZE
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.atlas.mask_cache.mod import (
    ENTRY_BYTES,
    FORMAT,
    ICON_FONT,
    KEY_BYTES,
    Entry,
    MaskCache,
    StableKey,
    is_poisoned_zero_mask,
)
from rune_text_raster.shared.glyph_key import GlyphKey


def _u32_le(bytes: List[UInt8], at: Int) -> UInt32:
    return (
        UInt32(bytes[at])
        | (UInt32(bytes[at + 1]) << 8)
        | (UInt32(bytes[at + 2]) << 16)
        | (UInt32(bytes[at + 3]) << 24)
    )


def _u64_le(bytes: List[UInt8], at: Int) -> UInt64:
    return UInt64(_u32_le(bytes, at)) | (UInt64(_u32_le(bytes, at + 4)) << 32)


def font_identity(bytes: List[UInt8]) -> UInt64:
    """Stable, bounded-work identity from file length, both edges, and the first `head` table."""
    var h = Fx()
    h.add(UInt64(len(bytes)))
    var edge = min(len(bytes), 64 * 1024)
    var first = List[UInt8]()
    var last = List[UInt8]()
    for i in range(edge):
        first.append(bytes[i])
    for i in range(max(len(bytes) - edge, 0), len(bytes)):
        last.append(bytes[i])
    h.write(first)
    h.write(last)
    try:
        var font = FontRef(bytes.copy(), UInt32(0))
        var head = font.table_data(Tag.new("head"))
        if head:
            h.write(head.value())
    except:
        pass
    return h.finish()


def _stable_key(bytes: List[UInt8], at: Int) -> Optional[StableKey]:
    var font = _u64_le(bytes, at)
    var coords = _u64_le(bytes, at + 8)
    var index = _u32_le(bytes, at + 16)
    var glyph = _u32_le(bytes, at + 20)
    var size = _u32_le(bytes, at + 24)
    var dilation = _u32_le(bytes, at + 28)
    var subpx = bytes[at + 32]
    var subpy = bytes[at + 33]
    var apple = bytes[at + 34]
    var skew = bytes[at + 35]
    var bold = bytes[at + 36] != 0
    var color = bytes[at + 37] != 0
    if (
        index > UInt32(0xFFFF)
        or subpx > GlyphKey.MAX_SUBPX
        or subpy > GlyphKey.MAX_SUBPY
        or skew > GlyphKey.MAX_SKEW
    ):
        return None
    if font == ICON_FONT:
        if glyph != UInt32(coords >> 32):
            return None
        glyph &= GlyphKey.MAX_GLYPH
    elif glyph > GlyphKey.MAX_GLYPH:
        return None
    return Optional[StableKey](StableKey(GlyphKey.from_raw(
        font,
        index,
        glyph,
        size,
        coords,
        subpx,
        subpy,
        dilation,
        apple,
        skew,
        bold,
        color,
    )))


def decode(bytes: List[UInt8], stamp: Optional[UInt64]) -> Optional[MaskCache]:
    """Decode only an exact format/stamp match; reject truncated, oversized, or malformed data."""
    if not stamp or len(bytes) < 24:
        return None
    if (
        bytes[0] != UInt8(0x52)
        or bytes[1] != UInt8(0x55)
        or bytes[2] != UInt8(0x4E)
        or bytes[3] != UInt8(0x45)
        or bytes[4] != UInt8(0x4D)
        or bytes[5] != UInt8(0x53)
        or bytes[6] != UInt8(0x4B)
        or bytes[7] != UInt8(0x31)
    ):
        return None
    if _u32_le(bytes, 8) != FORMAT or _u64_le(bytes, 12) != stamp.value():
        return None
    var count = Int(_u32_le(bytes, 20))
    if count > (len(bytes) - 24) // ENTRY_BYTES:
        return None
    var table_end = 24 + count * ENTRY_BYTES
    var entries = Dict[StableKey, Entry]()
    var data = List[UInt8]()
    var offset = 0
    for i in range(count):
        var at = 24 + i * ENTRY_BYTES
        var wl = _u32_le(bytes, at + KEY_BYTES)
        var w = wl & UInt32(0x3FFFFFFF)
        var h = _u32_le(bytes, at + KEY_BYTES + 4)
        var left = bitcast[DType.int32](_u32_le(bytes, at + KEY_BYTES + 8))
        var top = bitcast[DType.int32](_u32_le(bytes, at + KEY_BYTES + 12))
        var lcd = (wl >> 31) != 0
        var color = ((wl >> 30) & 1) != 0
        if w > ATLAS_SIZE or h > ATLAS_SIZE:
            return None
        var channels = 4 if color else 1
        var size = Int(w) * Int(h) * channels
        var next = offset + size
        if next < offset or table_end + next > len(bytes):
            return None
        var payload = List[UInt8]()
        for i in range(table_end + offset, table_end + next):
            payload.append(bytes[i])
        var key = _stable_key(bytes, at)
        if not is_poisoned_zero_mask(w, h, payload) and left >= -32768 and left <= 32767 and top >= -32768 and top <= 32767 and key:
            var key_value = key.value()
            var entry = Entry(
                UInt32(offset),
                UInt16(w),
                UInt16(h),
                Int16(left),
                Int16(top),
                lcd,
                color,
            )
            entries[key_value] = entry
        for byte in payload:
            data.append(byte)
        offset = next
    if table_end + offset != len(bytes):
        return None
    var has_color = False
    for item in entries.items():
        has_color = has_color or item.value.color
    var cache = MaskCache()
    cache.lease.set(len(entries) * ENTRY_BYTES + len(data))
    cache.entries = entries^
    cache.data = data^
    cache.color = has_color
    return Optional[MaskCache](cache^)


def decode_or_empty(bytes: List[UInt8], stamp: Optional[UInt64]) -> MaskCache:
    """Convenience equivalent of upstream `MaskCache::decode`: invalid inputs yield an empty cache."""
    var decoded = decode(bytes, stamp)
    if decoded:
        return decoded.take()
    return MaskCache()
