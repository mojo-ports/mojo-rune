# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/bitmap/cbdt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paired `CBLC`/`CBDT` (colour, v3.0) and `EBLC`/`EBDT` (embedded, v2.0) bitmap strike reader.

Deviation: Rust returns zero-copy slices. Here every strike keeps an owned copy of the
location and data tables it reads from, and glyph payloads are returned as owned copies.
"""
from rune_font.be import Tag, invalid_table, ERR_UNSUPPORTED, slice_at
from rune_font.view import View

comptime BITMAP_SIZE_LEN = 48
comptime INDEX_SUBTABLE_REC_LEN = 8
comptime TAG_CBLC = Tag(0x43424C43)
comptime TAG_CBDT = Tag(0x43424454)
comptime TAG_EBLC = Tag(0x45424C43)
comptime TAG_EBDT = Tag(0x45424454)

# Pixel payload encodings (`BitmapDataFormat`).
comptime FMT_BYTE_ALIGNED: UInt8 = 0
comptime FMT_BIT_ALIGNED: UInt8 = 1
comptime FMT_PNG: UInt8 = 2


def _i8(v: UInt8) -> Int8:
    """`as i8` on a byte (two's complement)."""
    if v < 128:
        return Int8(v)
    return Int8(Int(v) - 256)


@fieldwise_init
struct BitmapMetrics(Copyable, ImplicitlyCopyable, Equatable):
    var height: UInt8
    var width: UInt8
    var bearing_x: Int8
    var bearing_y: Int8
    var advance: UInt8

    def __eq__(self, o: BitmapMetrics) -> Bool:
        return (
            self.height == o.height
            and self.width == o.width
            and self.bearing_x == o.bearing_x
            and self.bearing_y == o.bearing_y
            and self.advance == o.advance
        )


struct BitmapGlyph(Copyable):
    var metrics: BitmapMetrics
    var has_vert_metrics: Bool
    var vert_metrics: BitmapMetrics
    var image_format: UInt16
    var format: UInt8
    var bit_depth: UInt8
    var data: List[UInt8]

    def __init__(
        out self,
        metrics: BitmapMetrics,
        has_vert_metrics: Bool,
        vert_metrics: BitmapMetrics,
        image_format: UInt16,
        format: UInt8,
        bit_depth: UInt8,
        var data: List[UInt8],
    ):
        self.metrics = metrics
        self.has_vert_metrics = has_vert_metrics
        self.vert_metrics = vert_metrics
        self.image_format = image_format
        self.format = format
        self.bit_depth = bit_depth
        self.data = data^


def _small_metrics(d: List[UInt8], off: Int) -> Optional[BitmapMetrics]:
    var s = slice_at(d, off, 5)
    if not s:
        return None
    var b = s.take()
    return BitmapMetrics(b[0], b[1], _i8(b[2]), _i8(b[3]), b[4])


def _big_metrics(d: List[UInt8], off: Int) -> Optional[Tuple[BitmapMetrics, BitmapMetrics]]:
    var s = slice_at(d, off, 8)
    if not s:
        return None
    var b = s.take()
    var hori = BitmapMetrics(b[0], b[1], _i8(b[2]), _i8(b[3]), b[4])
    var vert = BitmapMetrics(b[0], b[1], _i8(b[5]), _i8(b[6]), b[7])
    return Optional[Tuple[BitmapMetrics, BitmapMetrics]]((hori, vert))


def _min_bitmap_bytes(metrics: BitmapMetrics, bit_depth: UInt8, format: UInt8) -> Optional[Int]:
    if bit_depth == 0:
        return None
    var h = Int(metrics.height)
    var w = Int(metrics.width)
    var d = Int(bit_depth)
    if format == FMT_BYTE_ALIGNED:
        return Optional[Int](h * ((w * d + 7) // 8))
    if format == FMT_BIT_ALIGNED:
        return Optional[Int]((h * w * d + 7) // 8)
    return Optional[Int](0)


@fieldwise_init
struct GlyphLocation(Copyable, ImplicitlyCopyable):
    var start: Int
    var length: Int
    var has_shared: Bool
    var shared_h: BitmapMetrics
    var shared_v: BitmapMetrics


def _range_loc(
    base: Int, a: Int, b: Int, err: Error
) raises -> Optional[GlyphLocation]:
    if a == b:
        return None
    if b < a:
        raise err
    return Optional[GlyphLocation](
        GlyphLocation(base + a, b - a, False, BitmapMetrics(0, 0, 0, 0, 0), BitmapMetrics(0, 0, 0, 0, 0))
    )


def _fixed_loc(
    base: Int, index: Int, image_size: Int, h: BitmapMetrics, v: BitmapMetrics
) -> Optional[GlyphLocation]:
    if image_size == 0:
        return None
    return Optional[GlyphLocation](
        GlyphLocation(base + index * image_size, image_size, True, h, v)
    )


def _resolve_index_subtable(
    sub_data: List[UInt8],
    sub: View,
    index_format: UInt16,
    first: UInt16,
    last: UInt16,
    gid: UInt16,
    image_data_off: Int,
    err: Error,
) raises -> Optional[GlyphLocation]:
    var glyph_count = Int(last) - Int(first) + 1
    var rel_idx = Int(gid) - Int(first)
    if index_format == 1:
        if 8 + (glyph_count + 1) * 4 > sub.len():
            raise err
        var a = Int(sub.u32(sub_data, 8 + rel_idx * 4).or_else(0))
        var b = Int(sub.u32(sub_data, 8 + (rel_idx + 1) * 4).or_else(0))
        return _range_loc(image_data_off, a, b, err)
    if index_format == 2:
        var image_size = sub.u32(sub_data, 8)
        if not image_size:
            raise err
        var metrics = _big_metrics_view(sub_data, sub, 12)
        if not metrics:
            raise err
        var m = metrics.value().copy()
        return _fixed_loc(image_data_off, rel_idx, Int(image_size.value()), m[0], m[1])
    if index_format == 3:
        if 8 + (glyph_count + 1) * 2 > sub.len():
            raise err
        var a = Int(sub.u16(sub_data, 8 + rel_idx * 2).or_else(0))
        var b = Int(sub.u16(sub_data, 8 + (rel_idx + 1) * 2).or_else(0))
        return _range_loc(image_data_off, a, b, err)
    if index_format == 4:
        var num_glyphs_opt = sub.u32(sub_data, 8)
        if not num_glyphs_opt:
            raise err
        var num_glyphs = Int(num_glyphs_opt.value())
        if 12 + (num_glyphs + 1) * 4 > sub.len():
            raise err
        var lo = 0
        var hi = num_glyphs
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var id = sub.u16(sub_data, 12 + mid * 4)
            if not id:
                raise err
            if id.value() < gid:
                lo = mid + 1
            elif id.value() > gid:
                hi = mid
            else:
                var a = Int(sub.u16(sub_data, 12 + mid * 4 + 2).or_else(0))
                var b = Int(sub.u16(sub_data, 12 + (mid + 1) * 4 + 2).or_else(0))
                return _range_loc(image_data_off, a, b, err)
        return None
    if index_format == 5:
        var image_size_opt = sub.u32(sub_data, 8)
        if not image_size_opt:
            raise err
        var metrics = _big_metrics_view(sub_data, sub, 12)
        if not metrics:
            raise err
        var num_opt = sub.u32(sub_data, 20)
        if not num_opt:
            raise err
        var num_glyphs = Int(num_opt.value())
        if 24 + num_glyphs * 2 > sub.len():
            raise err
        var m = metrics.value().copy()
        var lo = 0
        var hi = num_glyphs
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var id = sub.u16(sub_data, 24 + mid * 2)
            if not id:
                raise err
            if id.value() < gid:
                lo = mid + 1
            elif id.value() > gid:
                hi = mid
            else:
                return _fixed_loc(image_data_off, mid, Int(image_size_opt.value()), m[0], m[1])
        return None
    raise Error(ERR_UNSUPPORTED)


def _big_metrics_view(
    d: List[UInt8], sub: View, rel: Int
) -> Optional[Tuple[BitmapMetrics, BitmapMetrics]]:
    var s = sub.slice(rel, 8)
    if not s:
        return None
    var v = s.value().copy()
    var hori = BitmapMetrics(
        v.u8(d, 0).value(), v.u8(d, 1).value(), _i8(v.u8(d, 2).value()), _i8(v.u8(d, 3).value()), v.u8(d, 4).value()
    )
    var vert = BitmapMetrics(
        v.u8(d, 0).value(), v.u8(d, 1).value(), _i8(v.u8(d, 5).value()), _i8(v.u8(d, 6).value()), v.u8(d, 7).value()
    )
    return Optional[Tuple[BitmapMetrics, BitmapMetrics]]((hori, vert))


def _decode_image(
    raw: List[UInt8],
    image_format: UInt16,
    has_shared: Bool,
    shared_h: BitmapMetrics,
    shared_v: BitmapMetrics,
    bit_depth: UInt8,
    err: Error,
) raises -> BitmapGlyph:
    var metrics: BitmapMetrics
    var has_vert = False
    var vert = BitmapMetrics(0, 0, 0, 0, 0)
    var fmt: UInt8
    var data: List[UInt8]
    var rv = View.whole(raw)
    if image_format == 1 or image_format == 2:
        var sm = _small_metrics(raw, 0)
        if not sm:
            raise err
        metrics = sm.value()
        fmt = FMT_BYTE_ALIGNED if image_format == 1 else FMT_BIT_ALIGNED
        data = slice_at(raw, 5, len(raw) - 5).value().copy()
    elif image_format == 5:
        if not has_shared:
            raise err
        metrics = shared_h
        has_vert = True
        vert = shared_v
        fmt = FMT_BIT_ALIGNED
        data = raw.copy()
    elif image_format == 6 or image_format == 7:
        var bm = _big_metrics(raw, 0)
        if not bm:
            raise err
        var m = bm.value().copy()
        metrics = m[0]
        has_vert = True
        vert = m[1]
        fmt = FMT_BYTE_ALIGNED if image_format == 6 else FMT_BIT_ALIGNED
        data = slice_at(raw, 8, len(raw) - 8).value().copy()
    elif image_format == 17:
        var sm = _small_metrics(raw, 0)
        if not sm:
            raise err
        metrics = sm.value()
        var ln = rv.u32(raw, 5)
        if not ln:
            raise err
        var png = slice_at(raw, 9, Int(ln.value()))
        if not png:
            raise err
        fmt = FMT_PNG
        data = png.take()
    elif image_format == 18:
        var bm = _big_metrics(raw, 0)
        if not bm:
            raise err
        var m = bm.value().copy()
        metrics = m[0]
        has_vert = True
        vert = m[1]
        var ln = rv.u32(raw, 8)
        if not ln:
            raise err
        var png = slice_at(raw, 12, Int(ln.value()))
        if not png:
            raise err
        fmt = FMT_PNG
        data = png.take()
    elif image_format == 19:
        if not has_shared:
            raise err
        metrics = shared_h
        has_vert = True
        vert = shared_v
        var ln = rv.u32(raw, 0)
        if not ln:
            raise err
        var png = slice_at(raw, 4, Int(ln.value()))
        if not png:
            raise err
        fmt = FMT_PNG
        data = png.take()
    else:
        raise Error(ERR_UNSUPPORTED)
    if fmt != FMT_PNG:
        var required = _min_bitmap_bytes(metrics, bit_depth, fmt)
        if not required:
            raise err
        var cut = slice_at(data, 0, required.value())
        if not cut:
            raise err
        data = cut.take()
    return BitmapGlyph(metrics, has_vert, vert, image_format, fmt, bit_depth, data^)


@fieldwise_init
struct BitmapStrike(Copyable):
    var loc_tag: Tag
    var data_tag: Tag
    var loc: List[UInt8]
    var data: List[UInt8]
    var subtable_list: View
    var subtable_count: UInt32
    var start_glyph_id: UInt16
    var end_glyph_id: UInt16
    var ppem_x: UInt8
    var ppem_y: UInt8
    var bit_depth: UInt8
    var flags: Int8

    def _find_subtable_record(self, gid: UInt16) -> Optional[Int]:
        var count = Int(self.subtable_count)
        for i in range(count):
            var base = i * INDEX_SUBTABLE_REC_LEN
            var first = self.subtable_list.u16(self.loc, base)
            if not first:
                return None
            var last = self.subtable_list.u16(self.loc, base + 2)
            if not last:
                return None
            if first.value() <= gid and gid <= last.value():
                return Optional[Int](i)
        return None

    def glyph(self, gid: UInt16) raises -> Optional[BitmapGlyph]:
        if gid < self.start_glyph_id or gid > self.end_glyph_id:
            return None
        var loc_err = invalid_table(self.loc_tag)
        var data_err = invalid_table(self.data_tag)
        var rec_idx = self._find_subtable_record(gid)
        if not rec_idx:
            return None
        var rec_base = rec_idx.value() * INDEX_SUBTABLE_REC_LEN
        var first = self.subtable_list.u16(self.loc, rec_base)
        if not first:
            raise loc_err
        var last = self.subtable_list.u16(self.loc, rec_base + 2)
        if not last:
            raise loc_err
        if last.value() < first.value() or gid < first.value() or gid > last.value():
            return None
        var sub_off_opt = self.subtable_list.u32(self.loc, rec_base + 4)
        if not sub_off_opt:
            raise loc_err
        var sub_rel = self.subtable_list.tail(Int(sub_off_opt.value()))
        if not sub_rel:
            raise loc_err
        var sub = sub_rel.value().copy()
        var index_format = sub.u16(self.loc, 0)
        var image_format = sub.u16(self.loc, 2)
        var image_data_off_opt = sub.u32(self.loc, 4)
        if not index_format or not image_format or not image_data_off_opt:
            raise loc_err
        var loc = _resolve_index_subtable(
            self.loc,
            sub,
            index_format.value(),
            first.value(),
            last.value(),
            gid,
            Int(image_data_off_opt.value()),
            loc_err,
        )
        if not loc:
            return None
        var g = loc.value().copy()
        var raw_opt = slice_at(self.data, g.start, g.length)
        if not raw_opt:
            raise data_err
        return Optional[BitmapGlyph](
            _decode_image(
                raw_opt.take(),
                image_format.value(),
                g.has_shared,
                g.shared_h,
                g.shared_v,
                self.bit_depth,
                data_err,
            )
        )


struct EmbeddedBitmaps(Copyable):
    var loc_tag: Tag
    var data_tag: Tag
    var loc: List[UInt8]
    var data: List[UInt8]
    var num_sizes: UInt32

    def __init__(
        out self, loc_tag: Tag, data_tag: Tag, var loc: List[UInt8], var data: List[UInt8], num_sizes: UInt32
    ):
        self.loc_tag = loc_tag
        self.data_tag = data_tag
        self.loc = loc^
        self.data = data^
        self.num_sizes = num_sizes

    @staticmethod
    def parse_color(var cblc: List[UInt8], var cbdt: List[UInt8]) raises -> EmbeddedBitmaps:
        return EmbeddedBitmaps._parse_pair(cblc^, cbdt^, TAG_CBLC, TAG_CBDT, 3)

    @staticmethod
    def parse_embedded(var eblc: List[UInt8], var ebdt: List[UInt8]) raises -> EmbeddedBitmaps:
        return EmbeddedBitmaps._parse_pair(eblc^, ebdt^, TAG_EBLC, TAG_EBDT, 2)

    @staticmethod
    def _parse_pair(
        var loc: List[UInt8],
        var data: List[UInt8],
        loc_tag: Tag,
        data_tag: Tag,
        expected_major: UInt16,
    ) raises -> EmbeddedBitmaps:
        var loc_err = invalid_table(loc_tag)
        var data_err = invalid_table(data_tag)
        if len(loc) < 8:
            raise loc_err
        if len(data) < 4:
            raise data_err
        var lv = View.whole(loc)
        var dv = View.whole(data)
        var loc_major = lv.u16(loc, 0)
        if not loc_major:
            raise loc_err
        var data_major = dv.u16(data, 0)
        if not data_major:
            raise data_err
        if loc_major.value() != expected_major or data_major.value() != expected_major:
            raise Error(ERR_UNSUPPORTED)
        var num_sizes = lv.u32(loc, 4)
        if not num_sizes:
            raise loc_err
        if 8 + Int(num_sizes.value()) * BITMAP_SIZE_LEN > len(loc):
            raise loc_err
        return EmbeddedBitmaps(loc_tag, data_tag, loc^, data^, num_sizes.value())

    def strike_count(self) -> UInt32:
        return self.num_sizes

    def strike(self, index: UInt32) raises -> Optional[BitmapStrike]:
        if index >= self.num_sizes:
            return None
        var loc_err = invalid_table(self.loc_tag)
        var lv = View.whole(self.loc)
        var base = 8 + Int(index) * BITMAP_SIZE_LEN
        var list_off_opt = lv.u32(self.loc, base)
        var list_size_opt = lv.u32(self.loc, base + 4)
        var subtable_count_opt = lv.u32(self.loc, base + 8)
        var start_opt = lv.u16(self.loc, base + 40)
        var end_opt = lv.u16(self.loc, base + 42)
        if not list_off_opt or not list_size_opt or not subtable_count_opt or not start_opt or not end_opt:
            raise loc_err
        var start_glyph_id = start_opt.value().copy()
        var end_glyph_id = end_opt.value().copy()
        if start_glyph_id > end_glyph_id:
            raise loc_err
        var ppem_x = lv.u8(self.loc, base + 44)
        var ppem_y = lv.u8(self.loc, base + 45)
        var bit_depth = lv.u8(self.loc, base + 46)
        var flags = lv.u8(self.loc, base + 47)
        if not ppem_x or not ppem_y or not bit_depth or not flags:
            raise loc_err
        var list_off = Int(list_off_opt.value())
        var list_size = Int(list_size_opt.value())
        var subtable_count = subtable_count_opt.value().copy()
        var recs_len = Int(subtable_count) * INDEX_SUBTABLE_REC_LEN
        if recs_len > list_size:
            raise loc_err
        if list_off < 0 or list_off > len(self.loc) or list_size > len(self.loc) - list_off:
            raise loc_err
        return Optional[BitmapStrike](
            BitmapStrike(
                self.loc_tag,
                self.data_tag,
                self.loc.copy(),
                self.data.copy(),
                View(list_off, list_off + list_size),
                subtable_count,
                start_glyph_id,
                end_glyph_id,
                ppem_x.value(),
                ppem_y.value(),
                bit_depth.value(),
                _i8(flags.value()),
            )
        )

    def best_strike(self, target_ppem: UInt16) -> Optional[BitmapStrike]:
        var best_ge = Optional[BitmapStrike]()
        var best_lt = Optional[BitmapStrike]()
        for i in range(Int(self.num_sizes)):
            var s: Optional[BitmapStrike]
            try:
                s = self.strike(UInt32(i))
            except:
                continue
            if not s:
                continue
            var strike = s.value().copy()
            var p = UInt16(strike.ppem_y)
            if p >= target_ppem:
                if not best_ge or p < UInt16(best_ge.value().ppem_y):
                    best_ge = Optional[BitmapStrike](strike^)
            elif not best_lt or p > UInt16(best_lt.value().ppem_y):
                best_lt = Optional[BitmapStrike](strike^)
        if best_ge:
            return best_ge^
        return best_lt^
