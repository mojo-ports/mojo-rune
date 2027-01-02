# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/mask_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable mask keys and the per-text-system snapshot bookkeeping."""

from std.collections import Dict, List, Optional
from std.hash import Hasher
from std.memory import bitcast
from rune_motion.fx import Fx
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.shared.atlas_quad import IconKey
from rune_text_raster.shared.glyph_key import GlyphKey
from rune_text_types.tt_icon import Icon


comptime ICON_FONT: UInt64 = 0x6E6F6369656E7572
comptime FORMAT: UInt32 = 2
comptime KEY_BYTES: Int = 40
comptime ENTRY_BYTES: Int = KEY_BYTES + 16
comptime BUDGET: Int = 1 << 20


@fieldwise_init
struct StableKey(Copyable, Equatable, Hashable, ImplicitlyCopyable):
    """GlyphKey whose font word is an identity stable across process launches."""

    var key: GlyphKey

    def __eq__(self, other: Self) -> Bool:
        return self.key == other.key

    def __hash__[H: Hasher](self, mut hasher: H):
        self.key.__hash__(hasher)

    @staticmethod
    def of(key: GlyphKey, font: UInt64) -> StableKey:
        return StableKey(key.with_font(font, False))

    @staticmethod
    def color(key: GlyphKey, font: UInt64) -> StableKey:
        return StableKey(key.with_font(font, True))

    @staticmethod
    def from_icon_id(id: UInt64, size: UInt32, stroke_scale: UInt16) -> StableKey:
        return StableKey(
            GlyphKey.from_raw(
                ICON_FONT,
                UInt32(stroke_scale),
                UInt32((id >> 32) & UInt64(GlyphKey.MAX_GLYPH)),
                size,
                id,
                UInt8(0),
                UInt8(0),
                UInt32(0),
                UInt8(0),
                UInt8(0),
                False,
                False,
            )
        )

    @staticmethod
    def icon(icon: Icon, size: UInt32, stroke_scale: UInt16) -> StableKey:
        var h = Fx()
        var bytes = List[UInt8]()
        for byte in icon.body.as_bytes():
            bytes.append(byte)
        # Rust's Hash for str writes the UTF-8 bytes followed by the 0xFF sentinel.
        bytes.append(UInt8(0xFF))
        h.write(bytes)
        h.add(UInt64(bitcast[DType.uint32](icon.view)))
        return StableKey.from_icon_id(h.finish(), size, stroke_scale)


@fieldwise_init
struct Entry(Copyable, ImplicitlyCopyable):
    """Packed rectangle metadata for one cached alpha or colour mask."""

    var at: UInt32
    var w: UInt16
    var h: UInt16
    var left: Int16
    var top: Int16
    var lcd: Bool
    var color: Bool

    def len(self) -> Int:
        var channels = 4 if self.color else 1
        return Int(self.w) * Int(self.h) * channels


def is_poisoned_zero_mask(w: UInt32, h: UInt32, bytes: List[UInt8]) -> Bool:
    """A non-empty all-zero payload is a failed fill, while zero-sized glyphs are valid blanks."""
    if w == 0 or h == 0:
        return False
    for byte in bytes:
        if byte != 0:
            return False
    return True


struct MaskCache(Movable):
    """Owned decoded cache snapshot from the bounded versioned codec."""

    var entries: Dict[StableKey, Entry]
    var data: List[UInt8]
    var color: Bool
    var lease: CacheLease

    def __init__(out self):
        self.entries = Dict[StableKey, Entry]()
        self.data = List[UInt8]()
        self.color = False
        self.lease = CacheLease()

    def len(self) -> Int:
        return len(self.entries)

    def is_empty(self) -> Bool:
        return len(self.entries) == 0


enum Saving(Copyable, ImplicitlyCopyable, Equatable):
    case Unstarted
    case Settling
    case Writing
    case Written


struct Masks(Movable):
    """State associated with a text system's offered and persistent mask cache."""

    var offered: Optional[MaskCache]
    var font_hashes: Dict[UInt64, UInt64]
    var icons: Dict[IconKey, StableKey]
    var saving: Saving

    def __init__(out self):
        self.offered = None
        self.font_hashes = Dict[UInt64, UInt64]()
        self.icons = Dict[IconKey, StableKey]()
        self.saving = Saving.Unstarted

    def trim(mut self, idle_rest: Bool):
        if idle_rest or self.saving == Saving.Written:
            self.offered = None

    def retain_icons(mut self, live: List[IconKey]):
        var kept = Dict[IconKey, StableKey]()
        for item in self.icons.items():
            for key in live:
                if item.key == key:
                    kept[item.key] = item.value
                    break
        self.icons = kept^

    def has_icon_key(self, key: IconKey) -> Bool:
        return key in self.icons

