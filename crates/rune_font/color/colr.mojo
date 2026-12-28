# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/mod.rs (Colr, ColrLayer)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""COLR (colour glyph) table reader: v0 layer stacks and v1 paint graphs (base glyph list, layer
list, clip list, variation index map and item variation store).

Deviations:
- Rust borrows the table bytes; `Colr` owns a copy (`data`). Rust `ColrLayerIter` is replaced by a
  `List[ColrLayer]` (`v0_layers` returns `None` when the glyph has no v0 entry).
- Rust `Colr::v1_paint` etc. live in the same `impl`; in Mojo the painting entry points are free
  functions in traverse.mojo (`colr_paint`), because a struct method cannot live in another module.
- Accessors that return `Option` in Rust return `Optional` here; a read failure inside them is
  `None`, as with Rust `?` on `Option`.
- `FOREGROUND_PALETTE_INDEX` and `MAX_COLR_DEPTH` are defined here (Rust `mod.rs`).
"""
from rune_font.be import ERR_UNSUPPORTED, invalid_table, slice_at, tail_at, u8_at, u16_at
from rune_font.hvar import DeltaSetIndexMap, ItemVariationStore
from rune_font.sfnt import FontRef
from rune_font.color.paint import (
    COLR_TAG,
    ClipBox,
    Paint,
    PaintRef,
    decode_paint,
    rd_i16f,
    rd_u16,
    rd_u24,
    rd_u32,
    rd_u8,
    var_delta,
)


comptime FOREGROUND_PALETTE_INDEX: UInt16 = 0xFFFF
comptime MAX_COLR_DEPTH: Int = 64


@fieldwise_init
struct ColrLayer(Copyable, ImplicitlyCopyable, Equatable):
    """Single colored glyph layer in a `COLR` v0 base-glyph stack."""
    var glyph: UInt16
    var palette_index: UInt16

    def __eq__(self, o: ColrLayer) -> Bool:
        return self.glyph == o.glyph and self.palette_index == o.palette_index


def colr_bad() -> Error:
    return invalid_table(COLR_TAG)


@fieldwise_init
struct Colr(Copyable):
    """Owned-bytes `COLR` table reader supporting both v0 layer stacks and v1 paint graphs."""
    var data: List[UInt8]
    var ver: UInt16
    var base_records: List[UInt8]
    var n_base: Int
    var layer_records: List[UInt8]
    var n_layer: Int
    var base_glyph_list_off: Int
    var layer_list_off: Int
    var clip_list_off: Int
    var var_index_map: Optional[DeltaSetIndexMap]
    var ivs: Optional[ItemVariationStore]

    @staticmethod
    def parse(var data: List[UInt8]) raises -> Colr:
        """Parses a `COLR` table (version 0 or 1) from its raw bytes."""
        if len(data) < 14:
            raise colr_bad()
        var ver = rd_u16(data, 0)
        if ver > 1:
            raise Error(ERR_UNSUPPORTED)
        var n_base = Int(rd_u16(data, 2))
        var base_off = Int(rd_u32(data, 4))
        var layer_off = Int(rd_u32(data, 8))
        var n_layer = Int(rd_u16(data, 12))
        var base_records = List[UInt8]()
        if n_base != 0:
            var s = slice_at(data, base_off, n_base * 6)
            if not s:
                raise colr_bad()
            base_records = s.value().copy()
        var layer_records = List[UInt8]()
        if n_layer != 0:
            var s = slice_at(data, layer_off, n_layer * 4)
            if not s:
                raise colr_bad()
            layer_records = s.value().copy()

        var bgl_off = 0
        var ll_off = 0
        var cl_off = 0
        var vim: Optional[DeltaSetIndexMap] = None
        var ivs: Optional[ItemVariationStore] = None
        if ver == 1:
            if len(data) < 34:
                raise colr_bad()
            bgl_off = Int(rd_u32(data, 14))
            ll_off = Int(rd_u32(data, 18))
            cl_off = Int(rd_u32(data, 22))
            var vim_off = Int(rd_u32(data, 26))
            var ivs_off = Int(rd_u32(data, 30))
            if bgl_off != 0 and bgl_off > len(data):
                raise colr_bad()
            if ll_off != 0 and ll_off > len(data):
                raise colr_bad()
            if cl_off != 0 and cl_off > len(data):
                raise colr_bad()
            if vim_off != 0:
                var tail = tail_at(data, vim_off)
                if not tail:
                    raise colr_bad()
                try:
                    vim = Optional[DeltaSetIndexMap](DeltaSetIndexMap(tail.value().copy()))
                except:
                    raise colr_bad()
            if ivs_off != 0:
                var tail = tail_at(data, ivs_off)
                if not tail:
                    raise colr_bad()
                ivs = Optional[ItemVariationStore](ItemVariationStore(tail.value().copy(), COLR_TAG))
        return Colr(
            data^,
            ver,
            base_records^,
            n_base,
            layer_records^,
            n_layer,
            bgl_off,
            ll_off,
            cl_off,
            vim^,
            ivs^,
        )

    def version(self) -> UInt16:
        return self.ver

    def _v0_layers_raw(self, gid: UInt16) raises -> Optional[List[ColrLayer]]:
        var lo = 0
        var hi = self.n_base
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var base = mid * 6
            var g = u16_at(self.base_records, base)
            if not g:
                return None
            if g.value() < gid:
                lo = mid + 1
            elif g.value() > gid:
                hi = mid
            else:
                var first = Int(rd_u16(self.base_records, base + 2))
                var count = Int(rd_u16(self.base_records, base + 4))
                if first + count > self.n_layer:
                    return None
                var records_opt = slice_at(self.layer_records, first * 4, count * 4)
                if not records_opt:
                    return None
                var records = records_opt.value().copy()
                var out = List[ColrLayer]()
                for i in range(count):
                    out.append(
                        ColrLayer(rd_u16(records, i * 4), rd_u16(records, i * 4 + 2))
                    )
                return out^
        return None

    def v0_layers(self, gid: UInt16) -> Optional[List[ColrLayer]]:
        """Returns the `COLR` v0 colored layers for `gid`, if present."""
        try:
            return self._v0_layers_raw(gid)
        except:
            return None

    def _v1_paint_ref_raw(self, gid: UInt16) raises -> Optional[PaintRef]:
        if self.ver < 1 or self.base_glyph_list_off == 0:
            return None
        var bgl = self.base_glyph_list_off
        var count = Int(rd_u32(self.data, bgl))
        if bgl + 4 + count * 6 > len(self.data):
            return None
        var rec0 = bgl + 4
        var lo = 0
        var hi = count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var base = rec0 + mid * 6
            var g = rd_u16(self.data, base)
            if g < gid:
                lo = mid + 1
            elif g > gid:
                hi = mid
            else:
                var rel = Int(rd_u32(self.data, base + 2))
                var abs_off = bgl + rel
                if abs_off < len(self.data):
                    return PaintRef(abs_off)
                return None
        return None

    def v1_paint_ref(self, gid: UInt16) -> Optional[PaintRef]:
        """Returns the root `COLR` v1 `PaintRef` for `gid`, if present."""
        try:
            return self._v1_paint_ref_raw(gid)
        except:
            return None

    def _v1_layer_raw(self, index: UInt32) raises -> Optional[PaintRef]:
        if self.ver < 1 or self.layer_list_off == 0:
            return None
        var ll = self.layer_list_off
        var count = rd_u32(self.data, ll)
        if index >= count:
            return None
        var off = Int(index) * 4 + 4
        var rel = Int(rd_u32(self.data, ll + off))
        var abs_off = ll + rel
        if abs_off < len(self.data):
            return PaintRef(abs_off)
        return None

    def v1_layer(self, index: UInt32) -> Optional[PaintRef]:
        """Returns the `index`-th `PaintRef` from the `COLR` v1 `LayerList`."""
        try:
            return self._v1_layer_raw(index)
        except:
            return None

    def _v1_clip_box_raw(self, gid: UInt16, coords: List[Int16]) raises -> Optional[ClipBox]:
        if self.ver < 1 or self.clip_list_off == 0:
            return None
        var cl = self.clip_list_off
        var marker = u8_at(self.data, cl)
        if not marker or marker.value() != 1:
            return None
        var count = Int(rd_u32(self.data, cl + 1))
        var clips_base = cl + 5
        if clips_base + count * 7 > len(self.data):
            return None
        var lo = 0
        var hi = count
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            if rd_u16(self.data, clips_base + mid * 7 + 2) < gid:
                lo = mid + 1
            else:
                hi = mid
        if lo >= count or gid < rd_u16(self.data, clips_base + lo * 7):
            return None
        var box_off = cl + rd_u24(self.data, clips_base + lo * 7 + 4)
        if box_off > len(self.data):
            return None
        var fmt = rd_u8(self.data, box_off)
        var x_min = rd_i16f(self.data, box_off + 1)
        var y_min = rd_i16f(self.data, box_off + 3)
        var x_max = rd_i16f(self.data, box_off + 5)
        var y_max = rd_i16f(self.data, box_off + 7)
        if fmt == 2:
            var vb = rd_u32(self.data, box_off + 9)
            x_min += var_delta(self.var_index_map, self.ivs, vb, 0, coords)
            y_min += var_delta(self.var_index_map, self.ivs, vb, 1, coords)
            x_max += var_delta(self.var_index_map, self.ivs, vb, 2, coords)
            y_max += var_delta(self.var_index_map, self.ivs, vb, 3, coords)
        elif fmt != 1:
            return None
        return ClipBox(x_min, y_min, x_max, y_max)

    def v1_clip_box(self, gid: UInt16, coords: List[Int16]) -> Optional[ClipBox]:
        """Returns the `COLR` v1 `ClipBox` for `gid` at normalized `coords`, if present."""
        try:
            return self._v1_clip_box_raw(gid, coords)
        except:
            return None

    def v1_paint(self, paint: PaintRef, coords: List[Int16]) raises -> Paint:
        """Decodes the `COLR` v1 `Paint` node referenced by `paint` at normalized `coords`."""
        return decode_paint(self.data, self.var_index_map, self.ivs, paint, coords)


def colr_from_font(font: FontRef) raises -> Optional[Colr]:
    """Parses the font's `COLR` table; `None` when the font has none (upstream `FontRef::colr`)."""
    if not font.has_table(COLR_TAG):
        return None
    return Optional[Colr](Colr.parse(font.expect_table(COLR_TAG)))
