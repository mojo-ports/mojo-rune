# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SFNT/TTC reader. `FontRef` owns the file bytes (Rust borrows them) and hands out table copies."""
from std.math import isfinite
from rune_font.be import *
from rune_font.metrics import *
from rune_font.name import Name
from rune_font.cmap import Cmap
from rune_font.hvar import Hvar
from rune_font.fvar import Fvar, Avar, AxisSetting, normalize_coords, wrap_i32_64
from rune_font.gvar import Gvar, GvarScratch
from rune_font.otl import Gdef, LayoutTable
from rune_font.kern import Kern, GposKern
from rune_font.mvar import *
from rune_font.post_names import post_glyph_id_by_name
from rune_font.outline import Point

comptime SFNT_TRUETYPE: UInt32 = 0x00010000
comptime SFNT_OPENTYPE: UInt32 = 0x4F54544F
comptime SFNT_TRUE: UInt32 = 0x74727565
comptime TTCF_TAG: UInt32 = 0x74746366

comptime TTC_V1: UInt32 = 0x00010000
comptime TTC_V2: UInt32 = 0x00020000
comptime TTC_V1_HEADER_LEN = 12
comptime TTC_V2_TRAILER_LEN = 12
comptime SFNT_HEADER_LEN = 12
comptime TABLE_RECORD_LEN = 16


def is_sfnt_version(version: UInt32) -> Bool:
    return version == SFNT_TRUETYPE or version == SFNT_OPENTYPE or version == SFNT_TRUE


@fieldwise_init
struct TableRecord(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var checksum: UInt32
    var offset: UInt32
    var length: UInt32


def face_count(data: List[UInt8]) raises -> UInt32:
    var tag = u32_at(data, 0)
    if not tag:
        raise Error(ERR_EOF)
    if is_sfnt_version(tag.value()):
        if len(data) < SFNT_HEADER_LEN:
            raise Error(ERR_EOF)
        return 1
    if tag.value() != TTCF_TAG:
        raise Error(ERR_SIGNATURE)
    var version = u32_at(data, 4)
    if not version:
        raise Error(ERR_EOF)
    var count = u32_at(data, 8)
    if not count:
        raise Error(ERR_EOF)
    var trailer: Int
    if version.value() == TTC_V1:
        trailer = 0
    elif version.value() == TTC_V2:
        trailer = TTC_V2_TRAILER_LEN
    else:
        raise Error(ERR_UNSUPPORTED)
    if count.value() == 0:
        raise Error(ERR_FACE_INDEX)
    var required = TTC_V1_HEADER_LEN + Int(count.value()) * 4 + trailer
    if required > len(data):
        raise Error(ERR_EOF)
    return count.value()


def round_half_up_i32(x: Float32) -> Int32:
    if not isfinite(x):
        return 0
    var y = Float64(x) + 0.5
    if y >= Float64(2147483647):
        return 2147483647
    if y <= Float64(-2147483648):
        return -2147483648
    var t = Int32(y)
    return t - 1 if y < Float64(t) else t


struct FontRef(Copyable):
    var data: List[UInt8]
    var face_offset: Int
    var num_tables: UInt16
    var sfnt_version: UInt32

    def __init__(out self, var data: List[UInt8], index: UInt32 = 0) raises:
        var count = face_count(data)
        if index >= count:
            raise Error(ERR_FACE_INDEX)
        var sig = u32_at(data, 0).value()
        var face_offset = 0
        if sig == TTCF_TAG:
            var entry = u32_at(data, TTC_V1_HEADER_LEN + Int(index) * 4)
            if not entry:
                raise Error(ERR_EOF)
            face_offset = Int(entry.value())
        var ver = u32_at(data, face_offset)
        if not ver:
            raise Error(ERR_EOF)
        if not is_sfnt_version(ver.value()):
            raise Error(ERR_SIGNATURE)
        var nt = u16_at(data, face_offset + 4)
        if not nt:
            raise Error(ERR_EOF)
        var dir_len = Int(nt.value()) * TABLE_RECORD_LEN
        if face_offset + SFNT_HEADER_LEN + dir_len > len(data):
            raise Error(ERR_EOF)
        self.face_offset = face_offset
        self.num_tables = nt.value()
        self.sfnt_version = ver.value()
        self.data = data^

    def _record_at(self, i: Int) -> TableRecord:
        var b = self.face_offset + SFNT_HEADER_LEN + i * TABLE_RECORD_LEN
        return TableRecord(
            Tag(u32_at(self.data, b).value()),
            u32_at(self.data, b + 4).value(),
            u32_at(self.data, b + 8).value(),
            u32_at(self.data, b + 12).value(),
        )

    def table_records(self) -> List[TableRecord]:
        var out = List[TableRecord]()
        for i in range(Int(self.num_tables)):
            out.append(self._record_at(i))
        return out^

    def table_record(self, tag: Tag) -> Optional[TableRecord]:
        var lo = 0
        var hi = Int(self.num_tables)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var rec = self._record_at(mid)
            if rec.tag.value < tag.value:
                lo = mid + 1
            elif rec.tag.value > tag.value:
                hi = mid
            else:
                return Optional[TableRecord](rec)
        return None

    def has_table(self, tag: Tag) -> Bool:
        return Bool(self.table_record(tag))

    def table_data(self, tag: Tag) -> Optional[List[UInt8]]:
        var rec = self.table_record(tag)
        if not rec:
            return None
        return slice_at(self.data, Int(rec.value().offset), Int(rec.value().length))

    def expect_table(self, tag: Tag) raises -> List[UInt8]:
        var rec = self.table_record(tag)
        if not rec:
            raise missing_table(tag)
        var s = slice_at(self.data, Int(rec.value().offset), Int(rec.value().length))
        if not s:
            raise invalid_table(tag)
        return s.take()

    def head(self) raises -> Head:
        return Head.parse(self.expect_table(HEAD))

    def hhea(self) raises -> Hhea:
        return Hhea.parse(self.expect_table(HHEA))

    def maxp(self) raises -> Maxp:
        return Maxp.parse(self.expect_table(MAXP))

    def os2(self) raises -> Os2:
        return Os2(self.expect_table(OS2))

    def post(self) raises -> Post:
        return Post.parse(self.expect_table(POST))

    def name(self) raises -> Name:
        return Name(self.expect_table(NAME))

    def cmap(self) raises -> Cmap:
        return Cmap(self.expect_table(CMAP))

    def hmtx(self) raises -> Hmtx:
        var hhea = self.hhea()
        var maxp = self.maxp()
        return Hmtx(self.expect_table(HMTX), hhea.number_of_h_metrics, maxp.num_glyphs)

    def hvar(self) raises -> Optional[Hvar]:
        var t = self.table_data(HVAR)
        if not t:
            return None
        return Optional[Hvar](Hvar(t.value()))

    def fvar(self) raises -> Optional[Fvar]:
        var t = self.table_data(FVAR)
        if not t:
            return None
        return Optional[Fvar](Fvar(t.take()))

    def avar(self) raises -> Optional[Avar]:
        var t = self.table_data(AVAR)
        if not t:
            return None
        return Optional[Avar](Avar(t.take()))

    def gvar(self) raises -> Optional[Gvar]:
        var t = self.table_data(GVAR)
        if not t:
            return None
        return Optional[Gvar](Gvar(t.take()))

    def normalize_coords(self, settings: List[AxisSetting]) raises -> List[Int16]:
        var fv = self.fvar()
        if not fv:
            return List[Int16]()
        var av = Optional[Avar]()
        try:
            av = self.avar()
        except:
            pass
        return normalize_coords(fv.value(), av, settings)

    def gdef(self) raises -> Optional[Gdef]:
        var t = self.table_data(GDEF)
        if not t:
            return None
        return Optional[Gdef](Gdef(t.take()))

    def kern(self) raises -> Optional[Kern]:
        var t = self.table_data(KERN)
        if not t:
            return None
        return Optional[Kern](Kern(self.expect_table(KERN)))

    def gpos_kern(self) raises -> Optional[GposKern]:
        if not self.has_table(GPOS):
            return None
        return Optional[GposKern](GposKern(self.expect_table(GPOS)))

    def has_cff(self) -> Bool:
        return self.has_table(CFF) or self.has_table(CFF2)

    def advance_width(self, gid: UInt16, ppem: Optional[Float32] = None) -> Optional[Float32]:
        return self._scaled_h_metric(gid, ppem, List[Int16](), True)

    def lsb(self, gid: UInt16, ppem: Optional[Float32] = None) -> Optional[Float32]:
        return self._scaled_h_metric(gid, ppem, List[Int16](), False)

    def advance_width_at(self, gid: UInt16, ppem: Optional[Float32], coords: List[Int16]) -> Optional[Float32]:
        return self._scaled_h_metric(gid, ppem, coords, True)

    def lsb_at(self, gid: UInt16, ppem: Optional[Float32], coords: List[Int16]) -> Optional[Float32]:
        return self._scaled_h_metric(gid, ppem, coords, False)

    def _scaled_h_metric(
        self, gid: UInt16, ppem: Optional[Float32], coords: List[Int16], is_advance: Bool
    ) -> Optional[Float32]:
        try:
            var hmtx = self.hmtx()
            var value: Int32
            if is_advance:
                var a = hmtx.advance(gid)
                if not a:
                    return None
                value = Int32(a.value())
            else:
                var l = hmtx.lsb(gid)
                if not l:
                    return None
                value = Int32(l.value())
            var varied = False
            for i in range(len(coords)):
                if coords[i] != 0:
                    varied = True
            if varied:
                var delta: Int32 = 0
                var hv = Optional[Hvar]()
                try:
                    hv = self.hvar()
                except:
                    pass
                if hv:
                    if is_advance:
                        delta = round_half_up_i32(hv.value().advance_delta(gid, coords))
                    else:
                        var d = hv.value().lsb_delta(gid, coords)
                        delta = round_half_up_i32(d.value()) if d else 0
                else:
                    var d2 = self._gvar_phantom_h_deltas(gid, coords)
                    if d2:
                        var pair = d2.value()
                        delta = pair[1] if is_advance else pair[0]
                value = wrap_i32_64(Int64(value) + Int64(delta))
            var upem = UInt16(0)
            try:
                upem = self.head().units_per_em
            except:
                pass
            return fixed_scale_apply(ppem, upem, value)
        except:
            return None

    def _gvar_phantom_h_deltas(self, gid: UInt16, coords: List[Int16]) -> Optional[Tuple[Int32, Int32]]:
        try:
            var gv = self.gvar()
            if not gv:
                return None
            var head = self.head()
            var loca = self.table_data(LOCA)
            var glyf = self.table_data(GLYF)
            if not loca or not glyf:
                return None
            var found = find_phantom_glyph_and_points(glyf.value(), loca.value(), head.is_long_loca(), gid, 0)
            if not found:
                return None
            var target_gid = found.value()[0]
            var point_count = found.value()[1]
            var scratch = GvarScratch()
            var none_pts = List[Point]()
            var none_ends = List[UInt16]()
            if not gv.value().compute_deltas(target_gid, coords, point_count, none_pts, 0, 0, none_ends, scratch):
                return None
            if point_count + 1 >= len(scratch.total_dx):
                return None
            var pp0 = scratch.total_dx[point_count]
            var pp1 = scratch.total_dx[point_count + 1]
            return Optional[Tuple[Int32, Int32]]((round_half_up_i32(pp0), round_half_up_i32(pp1 - pp0)))
        except:
            return None

    def scaled_metrics(self, ppem: Optional[Float32]) -> ScaledMetrics:
        return scaled_metrics(self, ppem, List[Int16]())

    def scaled_metrics(self, ppem: Optional[Float32], coords: List[Int16]) -> ScaledMetrics:
        return scaled_metrics(self, ppem, coords)

    def mvar(self) raises -> Optional[Mvar]:
        var t = self.table_data(MVAR_TAG)
        if not t:
            return None
        return Optional[Mvar](Mvar(self.expect_table(MVAR_TAG)))

    def glyph_id_by_name(self, name: String) raises -> Optional[UInt16]:
        """`post.glyph_id_by_name`: lowest glyph ID carrying PostScript `name` (post formats 1.0 and 2.0)."""
        var data = self.expect_table(POST)
        _ = Post.parse(data)
        return post_glyph_id_by_name(data, name)


def find_phantom_glyph_and_points(
    glyf: List[UInt8], loca: List[UInt8], long_loca: Bool, gid: UInt16, depth: Int
) -> Optional[Tuple[UInt16, Int]]:
    if depth > 64:
        return None
    var idx = Int(gid)
    var start: Int
    var end: Int
    if long_loca:
        var a = u32_at(loca, idx * 4)
        var b = u32_at(loca, (idx + 1) * 4)
        if not a or not b:
            return None
        start = Int(a.value())
        end = Int(b.value())
    else:
        var a = u16_at(loca, idx * 2)
        var b = u16_at(loca, (idx + 1) * 2)
        if not a or not b:
            return None
        start = Int(a.value()) * 2
        end = Int(b.value()) * 2
    if end < start or end > len(glyf):
        return None
    if start == end:
        return Optional[Tuple[UInt16, Int]]((gid, 0))
    var nc = i16_at(glyf, start)
    if not nc:
        return None
    var num_contours = Int(nc.value())
    if num_contours == 0:
        return Optional[Tuple[UInt16, Int]]((gid, 0))
    if num_contours > 0:
        var last_off = start + 10 + (num_contours - 1) * 2
        if last_off + 2 > end:
            return None
        var v = u16_at(glyf, last_off)
        if not v:
            return None
        return Optional[Tuple[UInt16, Int]]((gid, Int(v.value()) + 1))
    var off = 10
    var count = 0
    var inherit = Optional[UInt16]()
    var slice_len = end - start
    while True:
        if off + 2 > slice_len or off + 4 > slice_len:
            return None
        var flags = u16_at(glyf, start + off).value()
        var comp_gid = u16_at(glyf, start + off + 2).value()
        var arg_bytes = 4 if (flags & 0x0001) != 0 else 2
        var xform_bytes = 0
        if (flags & 0x0008) != 0:
            xform_bytes = 2
        elif (flags & 0x0040) != 0:
            xform_bytes = 4
        elif (flags & 0x0080) != 0:
            xform_bytes = 8
        off = off + 4 + arg_bytes + xform_bytes
        if off > slice_len:
            return None
        count += 1
        if (flags & 0x0200) != 0:
            inherit = Optional[UInt16](comp_gid)
        if (flags & 0x0020) == 0:
            break
    if inherit:
        return find_phantom_glyph_and_points(glyf, loca, long_loca, inherit.value(), depth + 1)
    return Optional[Tuple[UInt16, Int]]((gid, count))


def fixed_scale_apply(ppem: Optional[Float32], upem: UInt16, value: Int32) -> Optional[Float32]:
    """`FixedScaleFactor::new(ppem, upem)?.apply(value)`."""
    var unscaled = False
    var factor = Optional[Int32]()
    var p: Float32 = 0.0
    var u: UInt16 = upem
    if not ppem:
        unscaled = True
    else:
        p = ppem.value()
        if not isfinite(p) or p < 0.0:
            return None
        if p == 0.0:
            factor = Optional[Int32](Int32(0))
            u = 1
        elif upem == 0:
            unscaled = True
        else:
            if p < 33554432.0:
                var a = Int32(p * 64.0)
                var uu = UInt64(upem)
                if (((UInt64(a) << 16) + (uu >> 1)) // uu) <= UInt64(0x7FFFFFFF):
                    factor = Optional[Int32](div_16dot16(a, Int32(upem)))
    if unscaled:
        return Optional[Float32](fixed_to_f32(mul_div(0x00010000 * 64, value, 64)))
    if factor:
        var f = factor.value()
        var fa = UInt64(abs(Int64(f)))
        var va = UInt64(abs(Int64(value)))
        if (fa * va + 32) // 64 <= UInt64(0x7FFFFFFF):
            return Optional[Float32](fixed_to_f32(mul_div(f, value, 64)))
    var out = Float32(Float64(value) * Float64(p) / Float64(u))
    if isfinite(out):
        return Optional[Float32](out)
    return None


def scaled_metrics(font: FontRef, ppem: Optional[Float32], coords: List[Int16]) -> ScaledMetrics:
    var m = ScaledMetrics()
    var head = Optional[Head]()
    try:
        head = Optional[Head](font.head())
    except:
        pass
    var upem: UInt16 = 0
    if head:
        upem = head.value().units_per_em
    m.units_per_em = upem
    try:
        m.glyph_count = font.maxp().num_glyphs
    except:
        pass
    var post = Optional[Post]()
    try:
        post = Optional[Post](font.post())
    except:
        pass
    if post:
        m.is_monospace = post.value().is_fixed_pitch
        m.italic_angle = Float32(Float64(post.value().italic_angle_raw) / 65536.0)
    var scale: Float64 = 1.0
    if ppem:
        var p = ppem.value()
        if not isfinite(p) or p < 0.0:
            return m^
        if p == 0.0:
            scale = 0.0
        elif upem != 0:
            scale = Float64(p) / Float64(upem)
    var mvar = Optional[Mvar]()
    var varied = False
    for c in coords:
        if c != 0:
            varied = True
    if varied:
        try:
            mvar = font.mvar()
        except:
            pass
    if head:
        var h = head.value()
        m.bounds = Optional[Rect](
            Rect(
                _scale_f(Float64(h.x_min), scale),
                _scale_f(Float64(h.y_min), scale),
                _scale_f(Float64(h.x_max), scale),
                _scale_f(Float64(h.y_max), scale),
            )
        )
    if post:
        m.underline = Optional[Decoration](
            Decoration(
                _scale_f(Float64(post.value().underline_position) + _mvar_delta(mvar, UNDO, coords), scale),
                _scale_f(Float64(post.value().underline_thickness) + _mvar_delta(mvar, UNDS, coords), scale),
            )
        )
    var hhea = Optional[Hhea]()
    try:
        hhea = Optional[Hhea](font.hhea())
    except:
        pass
    if hhea:
        m.max_width = Optional[Float32](_scale_f(Float64(hhea.value().advance_width_max), scale))
    var asc: Float64 = 0.0
    var desc: Float64 = 0.0
    var lead: Float64 = 0.0
    var used_typo = False
    var has_os2 = False
    var o_typo_asc: Int16 = 0
    var o_typo_desc: Int16 = 0
    var o_typo_gap: Int16 = 0
    var o_win_asc: UInt16 = 0
    var o_win_desc: UInt16 = 0
    try:
        var o = font.os2()
        has_os2 = True
        o_typo_asc = o.s_typo_ascender
        o_typo_desc = o.s_typo_descender
        o_typo_gap = o.s_typo_line_gap
        o_win_asc = o.us_win_ascent
        o_win_desc = o.us_win_descent
        if o.use_typo_metrics():
            asc = Float64(o.s_typo_ascender)
            desc = Float64(o.s_typo_descender)
            lead = Float64(o.s_typo_line_gap)
            used_typo = True
        m.average_width = Optional[Float32](_scale_f(Float64(o.x_avg_char_width), scale))
        if o.s_cap_height:
            m.cap_height = Optional[Float32](_scale_f(Float64(o.s_cap_height.value()) + _mvar_delta(mvar, CPHT, coords), scale))
        if o.sx_height:
            m.x_height = Optional[Float32](_scale_f(Float64(o.sx_height.value()) + _mvar_delta(mvar, XHGT, coords), scale))
        m.strikeout = Optional[Decoration](
            Decoration(
                _scale_f(Float64(o.strikeout_position) + _mvar_delta(mvar, STRO, coords), scale),
                _scale_f(Float64(o.strikeout_size) + _mvar_delta(mvar, STRS, coords), scale),
            )
        )
    except:
        pass
    if not used_typo:
        if hhea:
            asc = Float64(hhea.value().ascender)
            desc = Float64(hhea.value().descender)
            lead = Float64(hhea.value().line_gap)
        if asc == 0.0 and desc == 0.0 and has_os2:
            if o_typo_asc != 0 or o_typo_desc != 0:
                asc = Float64(o_typo_asc)
                desc = Float64(o_typo_desc)
                lead = Float64(o_typo_gap)
            else:
                asc = Float64(o_win_asc)
                desc = -Float64(o_win_desc)
    m.ascent = _scale_f(asc + _mvar_delta(mvar, HASC, coords), scale)
    m.descent = _scale_f(desc + _mvar_delta(mvar, HDSC, coords), scale)
    m.leading = _scale_f(lead + _mvar_delta(mvar, HLGP, coords), scale)
    return m^


def _mvar_delta(mvar: Optional[Mvar], tag: Tag, coords: List[Int16]) -> Float64:
    if not mvar:
        return 0.0
    var d = mvar.value().delta(tag, coords)
    if not d:
        return 0.0
    return Float64(round_half_up_i32(d.value()))


def _scale_f(v: Float64, scale: Float64) -> Float32:
    var r = v * scale
    if not isfinite(r) or r == 0.0:
        return 0.0
    var mx = Float64(3.4028234663852886e38)
    if r > mx:
        r = mx
    if r < -mx:
        r = -mx
    return Float32(r)
