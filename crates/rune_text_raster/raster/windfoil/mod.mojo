# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outline raster policy and per-instance `gasp` metadata cache."""

from std.collections import List, Optional
from std.math import floor
from std.sys import CompilationTarget
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_text_raster.atlas.place import Face
from rune_text_raster.outline.mod import Hinting, Outline
from rune_text_raster.raster.apple_hvgl import is_hvgl_only
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_types.tt_raster import FontSmoothing, OutlineHint, WINDFOIL_KEY


comptime CJK_HINT_MAX: Float32 = 24.0
comptime CJK_MONO_HINT_MAX: Float32 = 16.0
comptime CJK_WEIGHT: Float64 = 0.5
comptime GASP_CACHE_SLOTS: Int = 32
comptime GASP_INLINE_MAX: Int = 8
comptime DIRECT_WRITE_KEY: UInt8 = 0x80
comptime SUBPIXEL_BGR_KEY: UInt8 = 0x20


def _u16_be(bytes: List[UInt8], at: Int) -> UInt16:
    return (UInt16(bytes[at]) << 8) | UInt16(bytes[at + 1])


def face_kind(font: FontRef) -> FaceKind:
    """Classify faces whose glyphs cannot be drawn from outlines or need CJK hint policy."""
    if (
        font.has_table(Tag.new("COLR"))
        or font.has_table(Tag.new("CBDT"))
        or font.has_table(Tag.new("sbix"))
        or font.has_table(Tag.new("SVG "))
    ):
        return FaceKind.Color
    if is_hvgl_only(font):
        return FaceKind.Platform
    var os2 = font.table_data(Tag.new("OS/2"))
    if os2 and len(os2.value()) >= 50:
        var range2 = (
            (UInt32(os2.value()[46]) << 24)
            | (UInt32(os2.value()[47]) << 16)
            | (UInt32(os2.value()[48]) << 8)
            | UInt32(os2.value()[49])
        )
        if (range2 & (UInt32(1) << 17 | UInt32(1) << 24 | UInt32(1) << 27)) != 0:
            return FaceKind.Cjk
    if font.has_table(Tag.new("fpgm")):
        return FaceKind.Hinted
    return FaceKind.Plain


def gasp_grid_fits(font: FontRef, ppem: Float32) -> Bool:
    """Whether `gasp` requests grid fitting at the nearest ppem; absent/malformed tables fit."""
    var table = font.table_data(Tag.new("gasp"))
    if not table:
        return True
    var bytes = table.value().copy()
    var count = 0
    if len(bytes) >= 4:
        count = min(Int(_u16_be(bytes, 2)), (len(bytes) - 4) // 4)
    var size = Int(floor(max(ppem, Float32(0.0)) + Float32(0.5)))
    for i in range(count):
        var at = 4 + i * 4
        if size <= Int(_u16_be(bytes, at)):
            return (_u16_be(bytes, at + 2) & UInt16(0x0005)) != 0
    return True


def outline_hinting_with(
    smoothing: FontSmoothing,
    kind: FaceKind,
    ppem: Float32,
    gasp_fits: Optional[Bool],
) -> Optional[Hinting]:
    """Resolve the outline hint policy, including small CJK TrueType grid fitting."""
    var outline_hint = OutlineHint.None_
    var look = smoothing.look()
    if look:
        outline_hint = look.value().hint
    if outline_hint == OutlineHint.Auto:
        return Optional[Hinting](Hinting.Auto(ppem))
    if kind == FaceKind.Cjk and ppem <= CJK_HINT_MAX:
        if smoothing.lcd() or ppem > CJK_MONO_HINT_MAX:
            return Optional[Hinting](Hinting.TrueType(ppem))
        return Optional[Hinting](Hinting.Mono(ppem))
    if (
        not CompilationTarget.is_macos()
        and outline_hint == OutlineHint.DirectWrite
        and kind == FaceKind.Hinted
    ):
        if not gasp_fits:
            return None
        if gasp_fits.value():
            return Optional[Hinting](Hinting.Vertical(ppem))
    return Optional[Hinting](Hinting.None_())


def is_tt_hinted(hinting: Hinting) -> Bool:
    match hinting:
        case Hinting.TrueType(_):
            return True
        case Hinting.Mono(_):
            return True
        case _:
            return False


def pen_phase(whole: Bool, subpx: UInt8) -> Tuple[Float32, Float32]:
    """Return the fractional pen phase and whole-pixel nudge for a glyph key's x phase."""
    if whole:
        return (0.0, 1.0 if subpx >= UInt8(30) else 0.0)
    return (Float32(subpx) / Float32(60.0), 0.0)


def mask_box(outline: Outline, bbox: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
    """Integer mask bounds for a moving outline, including one extra lower row for y gliding."""
    var rect = outline.rect(bbox)
    var left = floor(rect[0])
    var top = floor(rect[1])
    return SIMD[DType.float32, 4](
        left,
        top,
        ceil(rect[0] + rect[2]) - left,
        ceil(rect[1] + rect[3]) + 1.0 - top,
    )


def smoothing_from_key_tag(tag: UInt8) -> Optional[FontSmoothing]:
    if tag & (WINDFOIL_KEY | DIRECT_WRITE_KEY) != WINDFOIL_KEY:
        return None
    match tag & ~(WINDFOIL_KEY | SUBPIXEL_BGR_KEY):
        case 0:
            return Optional[FontSmoothing](FontSmoothing.Windfoil)
        case 1:
            return Optional[FontSmoothing](FontSmoothing.WindfoilChromium)
        case 2:
            return Optional[FontSmoothing](FontSmoothing.Slug)
        case 3:
            return Optional[FontSmoothing](FontSmoothing.HintedGpu)
        case 4:
            return Optional[FontSmoothing](FontSmoothing.Hinted)
        case 5:
            return Optional[FontSmoothing](FontSmoothing.WindfoilRgb)
        case _:
            return None


def gpu_mask_needs_cg_hint(tag: UInt8) -> Bool:
    var smoothing = smoothing_from_key_tag(tag)
    if not smoothing:
        return False
    var look = smoothing.value().look()
    return Bool(look) and look.value().hint == OutlineHint.CoreGraphics


union RunLook(Copyable, ImplicitlyCopyable):
    case Ready(UInt32, Float32, UInt32)
    case PendingCg(UInt32, Float32, SIMD[DType.float64, 16])


@fieldwise_init
struct ResolvedOutlineRun(Copyable, ImplicitlyCopyable):
    var smoothing: FontSmoothing
    var font_id: UInt64
    var index: UInt32
    var coords_key: UInt64
    var skew: UInt8
    var ppem: Float32
    var hinting: Hinting
    var hinted_key: UInt64
    var tt_hinted: Bool
    var quarters: Bool
    var whole_pens: Bool
    var coverage: UInt32
    var look: RunLook


@fieldwise_init
struct GaspCacheEntry(Copyable, ImplicitlyCopyable):
    var blob_id: UInt64
    var index: UInt32
    var max_ppem: SIMD[DType.uint16, GASP_INLINE_MAX]
    var count: UInt8
    var fits_mask: UInt8
    var valid: Bool

    @staticmethod
    def empty() -> GaspCacheEntry:
        return GaspCacheEntry(0, 0, SIMD[DType.uint16, GASP_INLINE_MAX](0), 0, 0, False)

    def grid_fits(self, ppem: Float32) -> Bool:
        var size = UInt32(Int(floor(max(ppem, Float32(0.0)) + Float32(0.5))))
        for i in range(Int(self.count)):
            if size <= UInt32(self.max_ppem[i]):
                return (self.fits_mask & (UInt8(1) << UInt8(i))) != 0
        return True


struct GaspCache(Movable):
    """Per-rasterizer direct-mapped `gasp` cache; explicit state replaces thread-local storage."""

    var entries: List[GaspCacheEntry]

    def __init__(out self):
        self.entries = List[GaspCacheEntry]()
        for _ in range(GASP_CACHE_SLOTS):
            self.entries.append(GaspCacheEntry.empty())

    def slot(self, blob_id: UInt64, index: UInt32) -> Int:
        var low_font = blob_id & UInt64(GASP_CACHE_SLOTS - 1)
        var low_hash = ((low_font * UInt64(21)) ^ UInt64(index)) & UInt64(GASP_CACHE_SLOTS - 1)
        return Int(low_hash)

    def lookup(self, blob_id: UInt64, index: UInt32, ppem: Float32) -> Optional[Bool]:
        var cached = self.entries[self.slot(blob_id, index)]
        if cached.valid and cached.blob_id == blob_id and cached.index == index:
            return Optional[Bool](cached.grid_fits(ppem))
        return None

    def grid_fits(
        mut self,
        blob_id: UInt64,
        index: UInt32,
        ppem: Float32,
        font: FontRef,
    ) -> Optional[Bool]:
        var slot_index = self.slot(blob_id, index)
        var hit = self.lookup(blob_id, index, ppem)
        if hit:
            return hit
        var table = font.table_data(Tag.new("gasp"))
        var count = 0
        var bytes = List[UInt8]()
        if table:
            bytes = table.value().copy()
            if len(bytes) >= 4:
                count = min(Int(_u16_be(bytes, 2)), (len(bytes) - 4) // 4)
        if count > GASP_INLINE_MAX:
            return Optional[Bool](gasp_grid_fits(font, ppem))
        var next = GaspCacheEntry.empty()
        next.blob_id = blob_id
        next.index = index
        next.valid = True
        next.count = UInt8(count)
        for i in range(count):
            var at = 4 + i * 4
            next.max_ppem[i] = _u16_be(bytes, at)
            if (_u16_be(bytes, at + 2) & UInt16(0x0005)) != 0:
                next.fits_mask |= UInt8(1) << UInt8(i)
        self.entries[slot_index] = next
        return Optional[Bool](next.grid_fits(ppem))
