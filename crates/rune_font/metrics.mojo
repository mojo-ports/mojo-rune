# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/metrics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`head`, `hhea`, `maxp`, `OS/2`, `post` (header only), and `hmtx`."""
from rune_font.be import *


@fieldwise_init
struct Head(Copyable, ImplicitlyCopyable):
    var flags: UInt16
    var units_per_em: UInt16
    var x_min: Int16
    var y_min: Int16
    var x_max: Int16
    var y_max: Int16
    var mac_style: UInt16
    var lowest_rec_ppem: UInt16
    var index_to_loc_format: Int16

    @staticmethod
    def parse(data: List[UInt8]) raises -> Head:
        if len(data) < 54:
            raise invalid_table(HEAD)
        var units_per_em = u16_at(data, 18).value()
        if units_per_em == 0:
            raise invalid_table(HEAD)
        var fmt = i16_at(data, 50).value()
        if fmt != 0 and fmt != 1:
            raise invalid_table(HEAD)
        return Head(
            u16_at(data, 16).value(),
            units_per_em,
            i16_at(data, 36).value(),
            i16_at(data, 38).value(),
            i16_at(data, 40).value(),
            i16_at(data, 42).value(),
            u16_at(data, 44).value(),
            u16_at(data, 46).value(),
            fmt,
        )

    def is_long_loca(self) -> Bool:
        return self.index_to_loc_format == 1


@fieldwise_init
struct Hhea(Copyable, ImplicitlyCopyable):
    var ascender: Int16
    var descender: Int16
    var line_gap: Int16
    var advance_width_max: UInt16
    var min_left_side_bearing: Int16
    var min_right_side_bearing: Int16
    var x_max_extent: Int16
    var caret_slope_rise: Int16
    var caret_slope_run: Int16
    var caret_offset: Int16
    var number_of_h_metrics: UInt16

    @staticmethod
    def parse(data: List[UInt8]) raises -> Hhea:
        if len(data) < 36:
            raise invalid_table(HHEA)
        return Hhea(
            i16_at(data, 4).value(),
            i16_at(data, 6).value(),
            i16_at(data, 8).value(),
            u16_at(data, 10).value(),
            i16_at(data, 12).value(),
            i16_at(data, 14).value(),
            i16_at(data, 16).value(),
            i16_at(data, 18).value(),
            i16_at(data, 20).value(),
            i16_at(data, 22).value(),
            u16_at(data, 34).value(),
        )


@fieldwise_init
struct Maxp(Copyable, ImplicitlyCopyable):
    var version: UInt32
    var num_glyphs: UInt16
    var max_points: Optional[UInt16]
    var max_contours: Optional[UInt16]
    var max_composite_points: Optional[UInt16]
    var max_composite_contours: Optional[UInt16]

    @staticmethod
    def parse(data: List[UInt8]) raises -> Maxp:
        if len(data) < 6:
            raise invalid_table(MAXP)
        var version = u32_at(data, 0).value()
        var num_glyphs = u16_at(data, 4).value()
        if version == 0x00010000 and len(data) >= 14:
            return Maxp(
                version, num_glyphs, u16_at(data, 6), u16_at(data, 8), u16_at(data, 10), u16_at(data, 12)
            )
        return Maxp(version, num_glyphs, None, None, None, None)


struct Os2(Copyable):
    var version: UInt16
    var x_avg_char_width: Int16
    var weight_class: UInt16
    var width_class: UInt16
    var fs_type: UInt16
    var strikeout_size: Int16
    var strikeout_position: Int16
    var family_class: Int16
    var unicode_ranges: SIMD[DType.uint32, 4]
    var fs_selection: UInt16
    var first_char_index: UInt16
    var last_char_index: UInt16
    var s_typo_ascender: Int16
    var s_typo_descender: Int16
    var s_typo_line_gap: Int16
    var us_win_ascent: UInt16
    var us_win_descent: UInt16
    var sx_height: Optional[Int16]
    var s_cap_height: Optional[Int16]
    var default_char: Optional[UInt16]
    var break_char: Optional[UInt16]
    var max_context: Optional[UInt16]
    var lower_optical_point_size: Optional[UInt16]
    var upper_optical_point_size: Optional[UInt16]

    comptime FS_ITALIC: UInt16 = 1 << 0
    comptime FS_BOLD: UInt16 = 1 << 5
    comptime FS_REGULAR: UInt16 = 1 << 6
    comptime FS_USE_TYPO_METRICS: UInt16 = 1 << 7
    comptime FS_OBLIQUE: UInt16 = 1 << 9

    def __init__(out self, data: List[UInt8]) raises:
        if len(data) < 78:
            raise invalid_table(OS2)
        var version = u16_at(data, 0).value()
        var min_len = 78
        if version == 1:
            min_len = 86
        elif version >= 2 and version <= 4:
            min_len = 96
        elif version >= 5:
            min_len = 100
        if len(data) < min_len:
            raise invalid_table(OS2)
        var has_v2 = version >= 2
        var has_v5 = version >= 5
        self.version = version
        self.x_avg_char_width = i16_at(data, 2).value()
        self.weight_class = u16_at(data, 4).value()
        self.width_class = u16_at(data, 6).value()
        self.fs_type = u16_at(data, 8).value()
        self.strikeout_size = i16_at(data, 26).value()
        self.strikeout_position = i16_at(data, 28).value()
        self.family_class = i16_at(data, 30).value()
        self.unicode_ranges = SIMD[DType.uint32, 4](
            u32_at(data, 42).value(), u32_at(data, 46).value(), u32_at(data, 50).value(), u32_at(data, 54).value()
        )
        self.fs_selection = u16_at(data, 62).value()
        self.first_char_index = u16_at(data, 64).value()
        self.last_char_index = u16_at(data, 66).value()
        self.s_typo_ascender = i16_at(data, 68).value()
        self.s_typo_descender = i16_at(data, 70).value()
        self.s_typo_line_gap = i16_at(data, 72).value()
        self.us_win_ascent = u16_at(data, 74).value()
        self.us_win_descent = u16_at(data, 76).value()
        self.sx_height = i16_at(data, 86) if has_v2 else Optional[Int16]()
        self.s_cap_height = i16_at(data, 88) if has_v2 else Optional[Int16]()
        self.default_char = u16_at(data, 90) if has_v2 else Optional[UInt16]()
        self.break_char = u16_at(data, 92) if has_v2 else Optional[UInt16]()
        self.max_context = u16_at(data, 94) if has_v2 else Optional[UInt16]()
        self.lower_optical_point_size = u16_at(data, 96) if has_v5 else Optional[UInt16]()
        self.upper_optical_point_size = u16_at(data, 98) if has_v5 else Optional[UInt16]()

    def is_italic(self) -> Bool:
        return (self.fs_selection & Self.FS_ITALIC) != 0

    def is_bold(self) -> Bool:
        return (self.fs_selection & Self.FS_BOLD) != 0

    def is_regular(self) -> Bool:
        return (self.fs_selection & Self.FS_REGULAR) != 0

    def is_oblique(self) -> Bool:
        return (self.fs_selection & Self.FS_OBLIQUE) != 0

    def use_typo_metrics(self) -> Bool:
        return (self.fs_selection & Self.FS_USE_TYPO_METRICS) != 0


@fieldwise_init
struct Post(Copyable, ImplicitlyCopyable):
    """Fixed 32-byte `post` header (glyph-name lookup is not ported)."""
    var version: UInt32
    var italic_angle_raw: Int32
    var underline_position: Int16
    var underline_thickness: Int16
    var is_fixed_pitch: Bool

    @staticmethod
    def parse(data: List[UInt8]) raises -> Post:
        if len(data) < 32:
            raise invalid_table(POST)
        return Post(
            u32_at(data, 0).value(),
            i32_at(data, 4).value(),
            i16_at(data, 8).value(),
            i16_at(data, 10).value(),
            u32_at(data, 12).value() != 0,
        )


struct Hmtx(Copyable):
    var data: List[UInt8]
    var number_of_h_metrics: UInt16
    var num_glyphs: UInt16

    def __init__(out self, var data: List[UInt8], number_of_h_metrics: UInt16, num_glyphs: UInt16) raises:
        self.data = data^
        if num_glyphs == 0:
            self.number_of_h_metrics = 0
            self.num_glyphs = 0
            return
        if number_of_h_metrics == 0 or number_of_h_metrics > num_glyphs:
            raise invalid_table(HMTX)
        var required = Int(number_of_h_metrics) * 4 + Int(num_glyphs - number_of_h_metrics) * 2
        if required > len(self.data):
            raise invalid_table(HMTX)
        self.number_of_h_metrics = number_of_h_metrics
        self.num_glyphs = num_glyphs

    def advance(self, gid: UInt16) -> Optional[UInt16]:
        if gid >= self.num_glyphs:
            return None
        var idx = Int(gid) if gid < self.number_of_h_metrics else Int(self.number_of_h_metrics) - 1
        return u16_at(self.data, idx * 4)

    def lsb(self, gid: UInt16) -> Optional[Int16]:
        if gid >= self.num_glyphs:
            return None
        if gid < self.number_of_h_metrics:
            return i16_at(self.data, Int(gid) * 4 + 2)
        var base = Int(self.number_of_h_metrics) * 4
        var extra = Int(gid - self.number_of_h_metrics) * 2
        return i16_at(self.data, base + extra)


@fieldwise_init
struct Decoration(Copyable, ImplicitlyCopyable):
    var offset: Float32
    var thickness: Float32


struct ScaledMetrics(Copyable):
    var units_per_em: UInt16
    var glyph_count: UInt16
    var is_monospace: Bool
    var italic_angle: Float32
    var ascent: Float32
    var descent: Float32
    var leading: Float32
    var cap_height: Optional[Float32]
    var x_height: Optional[Float32]
    var average_width: Optional[Float32]
    var max_width: Optional[Float32]
    var underline: Optional[Decoration]
    var strikeout: Optional[Decoration]
    var bounds: Optional[Rect]

    def __init__(out self):
        self.units_per_em = 0
        self.glyph_count = 0
        self.is_monospace = False
        self.italic_angle = 0.0
        self.ascent = 0.0
        self.descent = 0.0
        self.leading = 0.0
        self.cap_height = None
        self.x_height = None
        self.average_width = None
        self.max_width = None
        self.underline = None
        self.strikeout = None
        self.bounds = None


# ---- fixed-point helpers (hint/math.rs) used by scaled advances -------------------------------

def mul_div(a: Int32, b: Int32, c: Int32) -> Int32:
    var neg = (a < 0) != (b < 0) != (c < 0)
    var au = UInt64(abs(Int64(a)))
    var bu = UInt64(abs(Int64(b)))
    var cu = UInt64(abs(Int64(c)))
    var q = UInt64(0x7FFFFFFF)
    if cu != 0:
        q = (au * bu + (cu >> 1)) // cu
    var r = wrap_i32(q)
    return -r if neg else r


def div_16dot16(a: Int32, b: Int32) -> Int32:
    var neg = (a < 0) != (b < 0)
    var au = UInt64(abs(Int64(a)))
    var bu = UInt64(abs(Int64(b)))
    var q = UInt64(0x7FFFFFFF)
    if bu != 0:
        q = ((au << 16) + (bu >> 1)) // bu
    var r = wrap_i32(q)
    return -r if neg else r


def wrap_i32(q: UInt64) -> Int32:
    """Rust `q as i32` (keeps the low 32 bits)."""
    var low = Int64(q & 0xFFFFFFFF)
    if low >= 0x80000000:
        low -= 0x100000000
    return Int32(low)
