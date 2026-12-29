# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/glyph_masks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact inline glyph records and packed atlas/color mask state."""

from std.collections import List
from std.sys import size_of
from rune_text_raster.atlas.mod import AtlasGlyph, ColorGlyph


comptime MAX_INLINE_GLYPHS: Int = 32768
comptime LARGE_BROKEN_GLYPH_ID: UInt16 = 0xFFFF
comptime MASK_UNKNOWN: UInt8 = 0
comptime MASK_PLACED: UInt8 = 1
comptime MASK_EMPTY: UInt8 = 2
comptime MASK_COLOR: UInt8 = 3

comptime STATE_MASK: UInt64 = 0b11
comptime LCD_BIT: UInt64 = 1 << 2
comptime PAGE_SHIFT: UInt64 = 3
comptime BUCKET_SHIFT: UInt64 = 6
comptime SUBPX_SHIFT: UInt64 = 9
comptime SUBPY_SHIFT: UInt64 = 15
comptime X_SHIFT: UInt64 = 17
comptime Y_SHIFT: UInt64 = 28
comptime W_SHIFT: UInt64 = 39
comptime H_SHIFT: UInt64 = 46
comptime LEFT_SHIFT: UInt64 = 52
comptime TOP_SHIFT: UInt64 = 58
comptime BUCKET_SUB_MASK: UInt64 = 0x7FF
comptime COLOR_IDX_SHIFT: UInt64 = 2
comptime COLOR_W_SHIFT: UInt64 = 20
comptime COLOR_H_SHIFT: UInt64 = 31
comptime COLOR_LEFT_SHIFT: UInt64 = 42
comptime COLOR_TOP_SHIFT: UInt64 = 53


@fieldwise_init
struct BrokenGlyph(Copyable, ImplicitlyCopyable, Equatable):
    var pen_x: Float32
    var y: Float32
    var byte: UInt32
    var id: UInt16
    var run_meta: UInt16


@fieldwise_init
struct BrokenRunMeta(Copyable, ImplicitlyCopyable, Equatable):
    var coords_key: UInt64
    var run_index: UInt32
    var baseline: Float32


@fieldwise_init
struct PackedMask(Copyable, ImplicitlyCopyable, Equatable):
    var bits: UInt64

    @staticmethod
    def unknown() -> PackedMask:
        return PackedMask(0)

    def state(self) -> UInt8:
        return UInt8(self.bits & STATE_MASK)

    def page(self) -> UInt8:
        return UInt8((self.bits >> PAGE_SHIFT) & 0x7)

    @staticmethod
    def bucket_sub_key(bucket: UInt8, sub: Tuple[UInt8, UInt8]) -> Optional[UInt64]:
        if bucket > 7 or sub[0] > 63 or sub[1] > 3:
            return None
        return Optional[UInt64](
            UInt64(bucket) | (UInt64(sub[0]) << 3) | (UInt64(sub[1]) << 9)
        )

    def matches_bucket_sub(self, key: UInt64) -> Bool:
        return ((self.bits >> BUCKET_SHIFT) & BUCKET_SUB_MASK) == key

    @staticmethod
    def pack_atlas(mask: AtlasGlyph, sub: Tuple[UInt8, UInt8], bucket: UInt8) -> Optional[PackedMask]:
        if (
            bucket > 7 or sub[0] > 63 or sub[1] > 3 or mask.page >= 8 or mask.x >= 2048
            or mask.y >= 2048 or mask.w == 0 or mask.w > 128 or mask.h == 0 or mask.h > 64
            or mask.left < -32 or mask.left > 31 or mask.top < -16 or mask.top > 47
        ):
            return None
        var bits = UInt64(MASK_PLACED)
        if mask.lcd:
            bits |= LCD_BIT
        bits |= UInt64(mask.page) << PAGE_SHIFT
        bits |= UInt64(bucket) << BUCKET_SHIFT
        bits |= UInt64(sub[0]) << SUBPX_SHIFT
        bits |= UInt64(sub[1]) << SUBPY_SHIFT
        bits |= UInt64(mask.x) << X_SHIFT
        bits |= UInt64(mask.y) << Y_SHIFT
        bits |= UInt64(mask.w - 1) << W_SHIFT
        bits |= UInt64(mask.h - 1) << H_SHIFT
        bits |= UInt64(Int(mask.left) + 32) << LEFT_SHIFT
        bits |= UInt64(Int(mask.top) + 16) << TOP_SHIFT
        return Optional[PackedMask](PackedMask(bits))

    def unpack_atlas(self) -> AtlasGlyph:
        return AtlasGlyph(
            UInt16((self.bits >> X_SHIFT) & 0x7FF),
            UInt16((self.bits >> Y_SHIFT) & 0x7FF),
            UInt16(((self.bits >> W_SHIFT) & 0x7F) + 1),
            UInt16(((self.bits >> H_SHIFT) & 0x3F) + 1),
            Int16(Int((self.bits >> LEFT_SHIFT) & 0x3F) - 32),
            Int16(Int((self.bits >> TOP_SHIFT) & 0x3F) - 16),
            self.page(),
            (self.bits & LCD_BIT) != 0,
        )

    @staticmethod
    def pack_empty(sub: Tuple[UInt8, UInt8], bucket: UInt8) -> Optional[PackedMask]:
        var key = PackedMask.bucket_sub_key(bucket, sub)
        if not key:
            return None
        return Optional[PackedMask](PackedMask(UInt64(MASK_EMPTY) | (key.value() << BUCKET_SHIFT)))

    @staticmethod
    def pack_color(color: ColorGlyph) -> Optional[PackedMask]:
        if (
            color.index >= (1 << 18) or color.w >= 2048 or color.h >= 2048
            or color.left < -1024 or color.left > 1023
            or color.top < -1024 or color.top > 1023
        ):
            return None
        var bits = UInt64(MASK_COLOR) | (UInt64(color.index) << COLOR_IDX_SHIFT)
        bits |= UInt64(color.w) << COLOR_W_SHIFT
        bits |= UInt64(color.h) << COLOR_H_SHIFT
        bits |= UInt64(color.left + 1024) << COLOR_LEFT_SHIFT
        bits |= UInt64(color.top + 1024) << COLOR_TOP_SHIFT
        return Optional[PackedMask](PackedMask(bits))

    def unpack_color(self) -> ColorGlyph:
        return ColorGlyph(
            UInt32((self.bits >> COLOR_IDX_SHIFT) & 0x3FFFF),
            True,
            Int32(Int((self.bits >> COLOR_LEFT_SHIFT) & 0x7FF) - 1024),
            Int32(Int((self.bits >> COLOR_TOP_SHIFT) & 0x7FF) - 1024),
            UInt32((self.bits >> COLOR_W_SHIFT) & 0x7FF),
            UInt32((self.bits >> COLOR_H_SHIFT) & 0x7FF),
        )


@fieldwise_init
struct MaskEpochStamp(Copyable, ImplicitlyCopyable):
    var page_gen0: UInt64
    var page_gen1: UInt64
    var page_gen2: UInt64
    var page_gen3: UInt64
    var page_gen4: UInt64
    var page_gen5: UInt64
    var page_gen6: UInt64
    var page_gen7: UInt64
    var owner_id: UInt64
    var atlas_clock: UInt64
    var global_clock: UInt64
    var color_epoch: UInt64
    var k_bits: UInt32
    var last_k_frame: UInt16
    var apple: UInt8
    var page_mask: UInt8

    @staticmethod
    def default() -> MaskEpochStamp:
        return MaskEpochStamp(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)


struct InlineGlyphStorage(Movable):
    """Inline line/glyph geometry and mask slots owned by a broken paragraph."""

    var line_glyph_ranges: List[Tuple[UInt32, UInt32]]
    var broken_runs: List[BrokenRunMeta]
    var broken_glyphs: List[BrokenGlyph]
    var glyph_masks: List[PackedMask]
    var large_broken_glyph_ids: List[Tuple[UInt32, UInt32]]
    var mask_stamp: MaskEpochStamp

    def __init__(out self):
        self.line_glyph_ranges = List[Tuple[UInt32, UInt32]]()
        self.broken_runs = List[BrokenRunMeta]()
        self.broken_glyphs = List[BrokenGlyph]()
        self.glyph_masks = List[PackedMask]()
        self.large_broken_glyph_ids = List[Tuple[UInt32, UInt32]]()
        self.mask_stamp = MaskEpochStamp.default()

    def clear(mut self):
        self.line_glyph_ranges.clear()
        self.broken_runs.clear()
        self.broken_glyphs.clear()
        self.glyph_masks.clear()
        self.large_broken_glyph_ids.clear()
        self.mask_stamp = MaskEpochStamp.default()

    def glyph_id(self, glyph_idx: Int) -> UInt32:
        var short_id = self.broken_glyphs[glyph_idx].id
        if short_id != LARGE_BROKEN_GLYPH_ID:
            return UInt32(short_id)
        for item in self.large_broken_glyph_ids:
            if Int(item[0]) == glyph_idx:
                return item[1]
        return UInt32(short_id)

    def heap_bytes(self) -> Int:
        var total = size_of[InlineGlyphStorage]()
        total += self.line_glyph_ranges.capacity() * size_of[Tuple[UInt32, UInt32]]()
        total += self.broken_runs.capacity() * size_of[BrokenRunMeta]()
        total += self.broken_glyphs.capacity() * size_of[BrokenGlyph]()
        total += self.glyph_masks.capacity() * size_of[PackedMask]()
        total += self.large_broken_glyph_ids.capacity() * size_of[Tuple[UInt32, UInt32]]()
        return total
