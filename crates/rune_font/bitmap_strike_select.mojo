# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/bitmap/strike_select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Best embedded bitmap glyph for a ppem (`select_bitmap_glyph`), matching skrifa's `glyph_for_size`.

Deviation: `BitmapData` and `BitmapOrigin` are plain fields (`kind`, `mask_*`, `placement_origin`)
instead of Rust enums, and payloads are owned copies.
"""
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_font.view import View
from rune_font.bitmap_sbix import Sbix, SbixStrike, SbixGlyph, SBIX_PNG, TAG_SBIX
from rune_font.bitmap_cbdt import (
    EmbeddedBitmaps, BitmapStrike, BitmapGlyph, FMT_PNG, FMT_BIT_ALIGNED, TAG_CBLC, TAG_CBDT, TAG_EBLC, TAG_EBDT,
)

comptime BITMAP_FMT_SBIX: UInt8 = 0
comptime BITMAP_FMT_CBDT: UInt8 = 1
comptime BITMAP_FMT_EBDT: UInt8 = 2

comptime DATA_BGRA: UInt8 = 0
comptime DATA_PNG: UInt8 = 1
comptime DATA_MASK: UInt8 = 2

comptime ORIGIN_TOP_LEFT: UInt8 = 0
comptime ORIGIN_BOTTOM_LEFT: UInt8 = 1

comptime TAG_LOCA = Tag(0x6C6F6361)
comptime TAG_GLYF = Tag(0x676C7966)
comptime F32_MAX = Float32(3.4028234663852886e38)


struct SelectedBitmap(Copyable):
    var kind: UInt8
    var data: List[UInt8]
    var mask_bpp: UInt8
    var mask_is_packed: Bool
    var bearing_x: Float32
    var bearing_y: Float32
    var inner_bearing_x: Float32
    var inner_bearing_y: Float32
    var ppem_x: Float32
    var ppem_y: Float32
    var has_advance: Bool
    var advance: Float32
    var width: UInt32
    var height: UInt32
    var placement_origin: UInt8

    def __init__(
        out self,
        kind: UInt8,
        var data: List[UInt8],
        mask_bpp: UInt8,
        mask_is_packed: Bool,
        bearing_x: Float32,
        bearing_y: Float32,
        inner_bearing_x: Float32,
        inner_bearing_y: Float32,
        ppem_x: Float32,
        ppem_y: Float32,
        has_advance: Bool,
        advance: Float32,
        width: UInt32,
        height: UInt32,
        placement_origin: UInt8,
    ):
        self.kind = kind
        self.data = data^
        self.mask_bpp = mask_bpp
        self.mask_is_packed = mask_is_packed
        self.bearing_x = bearing_x
        self.bearing_y = bearing_y
        self.inner_bearing_x = inner_bearing_x
        self.inner_bearing_y = inner_bearing_y
        self.ppem_x = ppem_x
        self.ppem_y = ppem_y
        self.has_advance = has_advance
        self.advance = advance
        self.width = width
        self.height = height
        self.placement_origin = placement_origin


def _is_better_strike(entry_size: Float32, best_size: Float32, target: Float32) -> Bool:
    return (entry_size >= target and entry_size < best_size) or (best_size < target and entry_size > best_size)


def _load_sbix(font: FontRef) -> Optional[Sbix]:
    if not font.has_table(TAG_SBIX):
        return None
    try:
        var maxp = font.maxp()
        var data = font.table_data(TAG_SBIX)
        if not data:
            return None
        return Optional[Sbix](Sbix.parse(data.take(), maxp.num_glyphs))
    except:
        return None


def _load_pair(font: FontRef, loc_tag: Tag, data_tag: Tag) -> Optional[EmbeddedBitmaps]:
    if not font.has_table(loc_tag) or not font.has_table(data_tag):
        return None
    var loc = font.table_data(loc_tag)
    var dat = font.table_data(data_tag)
    if not loc or not dat:
        return None
    try:
        if loc_tag == TAG_CBLC:
            return Optional[EmbeddedBitmaps](EmbeddedBitmaps.parse_color(loc.take(), dat.take()))
        return Optional[EmbeddedBitmaps](EmbeddedBitmaps.parse_embedded(loc.take(), dat.take()))
    except:
        return None


def _glyf_y_min(font: FontRef, gid: UInt16) -> Optional[Int16]:
    try:
        var head = font.head()
        var maxp = font.maxp()
        if gid >= maxp.num_glyphs:
            return None
        var loca_opt = font.table_data(TAG_LOCA)
        var glyf_opt = font.table_data(TAG_GLYF)
        if not loca_opt or not glyf_opt:
            return None
        var loca = loca_opt.take()
        var glyf = glyf_opt.take()
        var idx = Int(gid)
        var lv = View.whole(loca)
        var s: Int
        var e: Int
        if head.is_long_loca():
            var a = lv.u32(loca, idx * 4)
            var b = lv.u32(loca, (idx + 1) * 4)
            if not a or not b:
                return None
            s = Int(a.value())
            e = Int(b.value())
        else:
            var a = lv.u16(loca, idx * 2)
            var b = lv.u16(loca, (idx + 1) * 2)
            if not a or not b:
                return None
            s = Int(a.value()) * 2
            e = Int(b.value()) * 2
        if e <= s:
            return None
        var entry_view = View.whole(glyf).slice(s, e - s)
        if not entry_view:
            return None
        var ev = entry_view.value().copy()
        var num_contours = ev.i16(glyf, 0)
        if not num_contours:
            return None
        var min_len = 12 if num_contours.value() >= 0 else 10
        if ev.len() < min_len:
            return None
        return ev.i16(glyf, 4)
    except:
        return None


def _sbix_outer_bearings(font: FontRef, gid: UInt16) -> Tuple[Float32, Float32]:
    var lsb: Int16 = 0
    try:
        var hmtx = font.hmtx()
        var v = hmtx.lsb(gid)
        if v:
            lsb = v.value()
    except:
        pass
    var y_min_opt = _glyf_y_min(font, gid)
    var y_min = Int16(0)
    if y_min_opt:
        y_min = y_min_opt.value()
    return (Float32(Int(lsb)), Float32(Int(y_min)))


def _is_png_signature(png: List[UInt8]) -> Bool:
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    if len(png) < 8:
        return False
    for i in range(8):
        if png[i] != sig[i]:
            return False
    return True


def _decode_sbix_glyph(
    font: FontRef,
    strike: SbixStrike,
    gid: UInt16,
    mut outer: Optional[Tuple[Float32, Float32]],
) -> Optional[SelectedBitmap]:
    var glyph_opt: Optional[SbixGlyph]
    try:
        glyph_opt = strike.glyph(gid)
    except:
        return None
    if not glyph_opt:
        return None
    var glyph = glyph_opt.value().copy()
    if glyph.graphic_type != SBIX_PNG:
        return None
    var png = glyph.data.copy()
    if len(png) < 24 or not _is_png_signature(png):
        return None
    var pv = View.whole(png)
    var ihdr_len = pv.u32(png, 8)
    if not ihdr_len or ihdr_len.value() != 13:
        return None
    if png[12] != 0x49 or png[13] != 0x48 or png[14] != 0x44 or png[15] != 0x52:
        return None
    var width = pv.u32(png, 16)
    var height = pv.u32(png, 20)
    if not width or not height:
        return None
    if width.value() == 0 or height.value() == 0:
        return None
    if not outer:
        outer = Optional[Tuple[Float32, Float32]](_sbix_outer_bearings(font, gid))
    var bearings = outer.value().copy()
    var ppem = Float32(strike.ppem)
    return Optional[SelectedBitmap](
        SelectedBitmap(
            DATA_PNG,
            png^,
            0,
            False,
            bearings[0],
            bearings[1],
            Float32(Int(glyph.origin_offset_x)),
            Float32(Int(glyph.origin_offset_y)),
            ppem,
            ppem,
            False,
            Float32(0),
            width.value(),
            height.value(),
            ORIGIN_BOTTOM_LEFT,
        )
    )


def _select_sbix(font: FontRef, sbix: Sbix, target: Float32, gid: UInt16) -> Optional[SelectedBitmap]:
    var best = Optional[SelectedBitmap]()
    var outer = Optional[Tuple[Float32, Float32]]()
    for i in range(Int(sbix.strike_count())):
        var s: Optional[SbixStrike]
        try:
            s = sbix.strike(UInt32(i))
        except:
            continue
        if not s:
            continue
        var strike = s.value().copy()
        var entry_size = Float32(strike.ppem)
        if best:
            if not _is_better_strike(entry_size, best.value().ppem_y, target):
                continue
        var candidate = _decode_sbix_glyph(font, strike, gid, outer)
        if candidate:
            best = candidate^
    return best^


def _decode_embedded_glyph(strike: BitmapStrike, gid: UInt16) -> Optional[SelectedBitmap]:
    var glyph_opt: Optional[BitmapGlyph]
    try:
        glyph_opt = strike.glyph(gid)
    except:
        return None
    if not glyph_opt:
        return None
    var glyph = glyph_opt.value().copy()
    var kind: UInt8
    var bpp: UInt8 = 0
    var packed = False
    var bd = glyph.bit_depth
    if bd == 32:
        if glyph.format == FMT_PNG:
            kind = DATA_PNG
        else:
            kind = DATA_BGRA
    elif bd == 1 or bd == 2 or bd == 4 or bd == 8:
        if glyph.format == FMT_PNG:
            return None
        kind = DATA_MASK
        bpp = bd
        packed = glyph.format == FMT_BIT_ALIGNED
    else:
        return None
    var m = glyph.metrics
    return Optional[SelectedBitmap](
        SelectedBitmap(
            kind,
            glyph.data.copy(),
            bpp,
            packed,
            Float32(0),
            Float32(0),
            Float32(Int(m.bearing_x)),
            Float32(Int(m.bearing_y)),
            Float32(strike.ppem_x),
            Float32(strike.ppem_y),
            True,
            Float32(Int(m.advance)),
            UInt32(m.width),
            UInt32(m.height),
            ORIGIN_TOP_LEFT,
        )
    )


def _select_embedded(table: EmbeddedBitmaps, target: Float32, gid: UInt16) -> Optional[SelectedBitmap]:
    var best = Optional[SelectedBitmap]()
    for i in range(Int(table.strike_count())):
        var s: Optional[BitmapStrike]
        try:
            s = table.strike(UInt32(i))
        except:
            continue
        if not s:
            continue
        var strike = s.value().copy()
        var entry_size = Float32(strike.ppem_y)
        if best:
            if not _is_better_strike(entry_size, best.value().ppem_y, target):
                continue
        var candidate = _decode_embedded_glyph(strike, gid)
        if candidate:
            best = candidate^
    return best^


def select_bitmap_glyph(
    font: FontRef, kind: UInt8, has_ppem: Bool, ppem: Float32, gid: UInt16
) -> Optional[SelectedBitmap]:
    var target = ppem if has_ppem else F32_MAX
    if target != target:
        return None
    if kind == BITMAP_FMT_SBIX:
        var sbix = _load_sbix(font)
        if not sbix:
            return None
        return _select_sbix(font, sbix.value(), target, gid)
    if kind == BITMAP_FMT_CBDT:
        var table = _load_pair(font, TAG_CBLC, TAG_CBDT)
        if not table:
            return None
        return _select_embedded(table.value(), target, gid)
    var table = _load_pair(font, TAG_EBLC, TAG_EBDT)
    if not table:
        return None
    return _select_embedded(table.value(), target, gid)
