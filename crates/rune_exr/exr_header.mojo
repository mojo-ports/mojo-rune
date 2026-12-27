# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/header.rs and tiled.rs (TileDesc, parse_tiledesc)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenEXR v2 header parser (single-part, tiled, multipart).

Errors are raised as `Error("<ExrError variant>")`. `TileDesc` and `parse_tiledesc` live here (not in
the tiled module) because Mojo has no circular imports.
"""

from rune_exr.exr_mem import copy_bytes
from std.math import isfinite
from rune_exr.exr_error import ExrLimits, mem_limit_error, NEEDED_NONE, ISIZE_MAX
from rune_exr.exr_types import Box2i, Channel, Chromaticities, Compression, ExrInfo, LineOrder, PixelType
from rune_exr.exr_f16 import f32_from_bits

comptime EXR_MAGIC_0: UInt8 = 0x76
comptime EXR_MAGIC_1: UInt8 = 0x2F
comptime EXR_MAGIC_2: UInt8 = 0x31
comptime EXR_MAGIC_3: UInt8 = 0x01
comptime EXR_VERSION: Int = 2

comptime MAX_ATTRIBUTES: Int = 4096
comptime MAX_PARTS: Int = 64
comptime FLAG_TILED: Int = 0x0200
comptime FLAG_LONG_NAMES: Int = 0x0400
comptime FLAG_DEEP: Int = 0x0800
comptime FLAG_MULTIPART: Int = 0x1000
# size_of::<Channel>() in the Rust build (String 24 + 4 + 4 + 1 + padding = 40).
comptime SIZE_OF_CHANNEL: Int = 40

comptime PART_NONE: Int = 0
comptime PART_SCANLINE: Int = 1
comptime PART_TILED: Int = 2


def is_exr(bytes: List[UInt8]) -> Bool:
    return (
        len(bytes) >= 4
        and bytes[0] == EXR_MAGIC_0
        and bytes[1] == EXR_MAGIC_1
        and bytes[2] == EXR_MAGIC_2
        and bytes[3] == EXR_MAGIC_3
    )


@fieldwise_init
struct TileDesc(Copyable, ImplicitlyCopyable):
    var x_size: Int
    var y_size: Int

    def grid(self, data_w: Int, data_h: Int) raises -> Tuple[Int, Int, Int]:
        var nx = (data_w + self.x_size - 1) // self.x_size
        var ny = (data_h + self.y_size - 1) // self.y_size
        return (nx, ny, nx * ny)


def parse_tiledesc(val: List[UInt8]) raises -> TileDesc:
    if len(val) != 9:
        raise Error("InvalidHeader")
    var x_size = le_u32_at(val, 0)
    var y_size = le_u32_at(val, 4)
    if x_size == 0 or y_size == 0:
        raise Error("InvalidHeader")
    var mode = Int(val[8])
    var level_mode = mode & 0x0F
    var rounding_mode = mode >> 4
    if rounding_mode > 1:
        raise Error("InvalidHeader")
    if level_mode == 0:
        return TileDesc(x_size, y_size)
    if level_mode == 1 or level_mode == 2:
        raise Error("UnsupportedTiled")
    raise Error("InvalidHeader")


@always_inline
def le_u32_at(b: List[UInt8], p: Int) -> Int:
    return Int(b[p]) | (Int(b[p + 1]) << 8) | (Int(b[p + 2]) << 16) | (Int(b[p + 3]) << 24)


@always_inline
def le_i32_at(b: List[UInt8], p: Int) -> Int:
    var v = le_u32_at(b, p)
    if v >= 0x80000000:
        v -= 0x100000000
    return v


@always_inline
def le_f32_at(b: List[UInt8], p: Int) -> Float32:
    return f32_from_bits(UInt32(le_u32_at(b, p)))


def read_le_u32(bytes: List[UInt8], mut pos: Int) raises -> Int:
    var end = pos + 4
    if end > len(bytes):
        raise Error("UnexpectedEof")
    var v = le_u32_at(bytes, pos)
    pos = end
    return v


def slice_copy(b: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var n = hi - lo
    var out = List[UInt8](length=n, fill=0)
    if n > 0:
        copy_bytes(out, 0, b, lo, n)
    return out^


def is_valid_utf8(b: List[UInt8], lo: Int, hi: Int) -> Bool:
    var i = lo
    while i < hi:
        var c = Int(b[i])
        if c < 0x80:
            i += 1
        elif c >= 0xC2 and c <= 0xDF:
            if i + 1 >= hi or (Int(b[i + 1]) & 0xC0) != 0x80:
                return False
            i += 2
        elif c >= 0xE0 and c <= 0xEF:
            if i + 2 >= hi:
                return False
            var c1 = Int(b[i + 1])
            var c2 = Int(b[i + 2])
            if (c1 & 0xC0) != 0x80 or (c2 & 0xC0) != 0x80:
                return False
            if c == 0xE0 and c1 < 0xA0:
                return False
            if c == 0xED and c1 > 0x9F:
                return False
            i += 3
        elif c >= 0xF0 and c <= 0xF4:
            if i + 3 >= hi:
                return False
            var c1 = Int(b[i + 1])
            var c2 = Int(b[i + 2])
            var c3 = Int(b[i + 3])
            if (c1 & 0xC0) != 0x80 or (c2 & 0xC0) != 0x80 or (c3 & 0xC0) != 0x80:
                return False
            if c == 0xF0 and c1 < 0x90:
                return False
            if c == 0xF4 and c1 > 0x8F:
                return False
            i += 4
        else:
            return False
    return True


def bytes_eq(b: List[UInt8], lo: Int, hi: Int, s: StringLiteral) -> Bool:
    var sb = s.as_bytes()
    if hi - lo != len(sb):
        return False
    for i in range(len(sb)):
        if b[lo + i] != sb[i]:
            return False
    return True


def string_from_bytes(b: List[UInt8], lo: Int, hi: Int) -> String:
    """Builds a String from validated UTF-8 bytes."""
    var buf = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        buf.append(b[i])
    return String(unsafe_from_utf8=buf)


def read_cstr(
    bytes: List[UInt8], mut pos: Int, max_len: Int, header_cap: Int
) raises -> Tuple[Int, Int]:
    """Reads a NUL-terminated name; returns `(start, end)` of the bytes (end excludes the NUL)."""
    var start = pos
    if start > header_cap:
        raise Error("HeaderTooLarge(" + String(header_cap) + ")")
    var window_end = start + max_len + 1
    var capped_end = min(min(window_end, header_cap), len(bytes))
    if start > capped_end:
        raise Error("UnexpectedEof")
    var rel = -1
    for i in range(start, capped_end):
        if bytes[i] == 0:
            rel = i - start
            break
    if rel < 0:
        if window_end > header_cap and len(bytes) >= header_cap:
            raise Error("HeaderTooLarge(" + String(header_cap) + ")")
        if len(bytes) < window_end:
            raise Error("UnexpectedEof")
        raise Error("InvalidHeader")
    if rel == 0:
        raise Error("InvalidHeader")
    pos = start + rel + 1
    return (start, start + rel)


def parse_f32(val: List[UInt8]) raises -> Float32:
    if len(val) != 4:
        raise Error("InvalidHeader")
    return le_f32_at(val, 0)


def parse_box2i(val: List[UInt8]) raises -> Box2i:
    if len(val) != 16:
        raise Error("InvalidHeader")
    var bx = Box2i(le_i32_at(val, 0), le_i32_at(val, 4), le_i32_at(val, 8), le_i32_at(val, 12))
    _ = bx.dimensions()
    return bx


def parse_chromaticities(val: List[UInt8]) raises -> Chromaticities:
    if len(val) != 32:
        raise Error("InvalidHeader")
    var chr = Chromaticities(
        le_f32_at(val, 0),
        le_f32_at(val, 4),
        le_f32_at(val, 8),
        le_f32_at(val, 12),
        le_f32_at(val, 16),
        le_f32_at(val, 20),
        le_f32_at(val, 24),
        le_f32_at(val, 28),
    )
    if not chr.is_finite():
        raise Error("InvalidHeader")
    return chr


def name_less(a: String, b: String) -> Bool:
    var ab = a.as_bytes()
    var bb = b.as_bytes()
    var n = min(len(ab), len(bb))
    for i in range(n):
        if ab[i] != bb[i]:
            return ab[i] < bb[i]
    return len(ab) < len(bb)


def parse_chlist(
    val: List[UInt8], max_name_len: Int, max_channels: Int, max_bytes: Int
) raises -> List[Channel]:
    var pos = 0
    var count = 0
    var total_bytes = 0
    var terminated = False
    while pos < len(val):
        if val[pos] == 0:
            pos += 1
            if count == 0 or pos != len(val):
                raise Error("InvalidHeader")
            terminated = True
            break
        if count >= max_channels:
            raise Error("ChannelsExceeded(" + String(max_channels) + ")")
        var rng: Tuple[Int, Int]
        try:
            rng = read_cstr(val, pos, max_name_len, len(val))
        except:
            raise Error("InvalidHeader")
        if not is_valid_utf8(val, rng[0], rng[1]):
            raise Error("InvalidHeader")
        var desc_end = pos + 16
        if desc_end > len(val):
            raise Error("InvalidHeader")
        var raw_type = le_i32_at(val, pos)
        if not PixelType.from_i32(raw_type)[0]:
            raise Error("InvalidHeader")
        var x_sampling = le_i32_at(val, pos + 8)
        var y_sampling = le_i32_at(val, pos + 12)
        if x_sampling <= 0 or y_sampling <= 0:
            raise Error("InvalidHeader")
        if x_sampling != 1 or y_sampling != 1:
            raise Error("UnsupportedSubsampling")
        var n = total_bytes + SIZE_OF_CHANNEL + (rng[1] - rng[0])
        if n <= max_bytes:
            total_bytes = n
        else:
            raise mem_limit_error(n, max_bytes)
        pos = desc_end
        count += 1
    if not terminated:
        raise Error("InvalidHeader")

    var channels = List[Channel](capacity=count)
    pos = 0
    for _ in range(count):
        var rng = read_cstr(val, pos, max_name_len, len(val))
        var name = string_from_bytes(val, rng[0], rng[1])
        var raw_type = le_i32_at(val, pos)
        var pt = PixelType.from_i32(raw_type)[1]
        var p_linear = val[pos + 4] != 0
        var x_sampling = le_i32_at(val, pos + 8)
        var y_sampling = le_i32_at(val, pos + 12)
        channels.append(Channel(name^, pt, p_linear, x_sampling, y_sampling))
        pos += 16
    # insertion sort by name bytes
    for i in range(1, len(channels)):
        var j = i
        while j > 0 and name_less(channels[j].name, channels[j - 1].name):
            channels.swap_elements(j, j - 1)
            j -= 1
    for i in range(len(channels) - 1):
        if channels[i].name == channels[i + 1].name:
            raise Error("InvalidHeader")
    return channels^


struct HeaderAttrs(Copyable):
    var has_channels: Bool
    var channels: List[Channel]
    var has_compression: Bool
    var compression: Compression
    var has_data_window: Bool
    var data_window: Box2i
    var has_display_window: Bool
    var display_window: Box2i
    var has_line_order: Bool
    var line_order: LineOrder
    var has_par: Bool
    var pixel_aspect_ratio: Float32
    var has_swc: Bool
    var swc_x: Float32
    var swc_y: Float32
    var has_sww: Bool
    var screen_window_width: Float32
    var has_chromaticities: Bool
    var chromaticities: Chromaticities
    var has_adopted_neutral: Bool
    var an_x: Float32
    var an_y: Float32
    var has_white_luminance: Bool
    var white_luminance: Float32
    var has_chunk_count: Bool
    var chunk_count_attr: Int
    var part_type: Int
    var has_tiles: Bool
    var tiles: TileDesc

    def __init__(out self):
        self.has_channels = False
        self.channels = List[Channel]()
        self.has_compression = False
        self.compression = Compression.Uncompressed
        self.has_data_window = False
        self.data_window = Box2i(0, 0, 0, 0)
        self.has_display_window = False
        self.display_window = Box2i(0, 0, 0, 0)
        self.has_line_order = False
        self.line_order = LineOrder.IncreasingY
        self.has_par = False
        self.pixel_aspect_ratio = 0.0
        self.has_swc = False
        self.swc_x = 0.0
        self.swc_y = 0.0
        self.has_sww = False
        self.screen_window_width = 0.0
        self.has_chromaticities = False
        self.chromaticities = Chromaticities.rec709()
        self.has_adopted_neutral = False
        self.an_x = 0.0
        self.an_y = 0.0
        self.has_white_luminance = False
        self.white_luminance = 0.0
        self.has_chunk_count = False
        self.chunk_count_attr = 0
        self.part_type = PART_NONE
        self.has_tiles = False
        self.tiles = TileDesc(1, 1)


def require_kind(
    bytes: List[UInt8], klo: Int, khi: Int, expected: StringLiteral
) raises:
    if not bytes_eq(bytes, klo, khi, expected):
        raise Error("InvalidHeader")


def apply_attribute(
    mut attrs: HeaderAttrs,
    bytes: List[UInt8],
    nlo: Int,
    nhi: Int,
    klo: Int,
    khi: Int,
    val: List[UInt8],
    max_name_len: Int,
    limits: ExrLimits,
) raises:
    if bytes_eq(bytes, nlo, nhi, "channels"):
        require_kind(bytes, klo, khi, "chlist")
        var ch = parse_chlist(val, max_name_len, limits.max_channels, limits.max_bytes)
        if attrs.has_channels:
            raise Error("InvalidHeader")
        attrs.has_channels = True
        attrs.channels = ch^
    elif bytes_eq(bytes, nlo, nhi, "compression"):
        require_kind(bytes, klo, khi, "compression")
        if len(val) != 1:
            raise Error("InvalidHeader")
        var r = Compression.from_byte(Int(val[0]))
        if not r[0]:
            raise Error("UnsupportedCompression(" + String(Int(val[0])) + ")")
        if attrs.has_compression:
            raise Error("InvalidHeader")
        attrs.has_compression = True
        attrs.compression = r[1]
    elif bytes_eq(bytes, nlo, nhi, "dataWindow"):
        require_kind(bytes, klo, khi, "box2i")
        var bx = parse_box2i(val)
        if attrs.has_data_window:
            raise Error("InvalidHeader")
        attrs.has_data_window = True
        attrs.data_window = bx
    elif bytes_eq(bytes, nlo, nhi, "displayWindow"):
        require_kind(bytes, klo, khi, "box2i")
        var bx = parse_box2i(val)
        if attrs.has_display_window:
            raise Error("InvalidHeader")
        attrs.has_display_window = True
        attrs.display_window = bx
    elif bytes_eq(bytes, nlo, nhi, "lineOrder"):
        require_kind(bytes, klo, khi, "lineOrder")
        if len(val) != 1:
            raise Error("InvalidHeader")
        var r = LineOrder.from_byte(Int(val[0]))
        if not r[0]:
            raise Error("InvalidHeader")
        if attrs.has_line_order:
            raise Error("InvalidHeader")
        attrs.has_line_order = True
        attrs.line_order = r[1]
    elif bytes_eq(bytes, nlo, nhi, "tiles"):
        require_kind(bytes, klo, khi, "tiledesc")
        var td = parse_tiledesc(val)
        if attrs.has_tiles:
            raise Error("InvalidHeader")
        attrs.has_tiles = True
        attrs.tiles = td
    elif bytes_eq(bytes, nlo, nhi, "pixelAspectRatio"):
        require_kind(bytes, klo, khi, "float")
        var v = parse_f32(val)
        if not isfinite(v) or v <= 0.0:
            raise Error("InvalidHeader")
        if attrs.has_par:
            raise Error("InvalidHeader")
        attrs.has_par = True
        attrs.pixel_aspect_ratio = v
    elif bytes_eq(bytes, nlo, nhi, "screenWindowCenter"):
        require_kind(bytes, klo, khi, "v2f")
        if len(val) != 8:
            raise Error("InvalidHeader")
        var x = le_f32_at(val, 0)
        var y = le_f32_at(val, 4)
        if not isfinite(x) or not isfinite(y):
            raise Error("InvalidHeader")
        if attrs.has_swc:
            raise Error("InvalidHeader")
        attrs.has_swc = True
        attrs.swc_x = x
        attrs.swc_y = y
    elif bytes_eq(bytes, nlo, nhi, "screenWindowWidth"):
        require_kind(bytes, klo, khi, "float")
        var v = parse_f32(val)
        if not isfinite(v) or v < 0.0:
            raise Error("InvalidHeader")
        if attrs.has_sww:
            raise Error("InvalidHeader")
        attrs.has_sww = True
        attrs.screen_window_width = v
    elif bytes_eq(bytes, nlo, nhi, "chromaticities"):
        require_kind(bytes, klo, khi, "chromaticities")
        var c = parse_chromaticities(val)
        if attrs.has_chromaticities:
            raise Error("InvalidHeader")
        attrs.has_chromaticities = True
        attrs.chromaticities = c
    elif bytes_eq(bytes, nlo, nhi, "adoptedNeutral"):
        require_kind(bytes, klo, khi, "v2f")
        if len(val) != 8:
            raise Error("InvalidHeader")
        var x = le_f32_at(val, 0)
        var y = le_f32_at(val, 4)
        if not isfinite(x) or not isfinite(y):
            raise Error("InvalidHeader")
        if attrs.has_adopted_neutral:
            raise Error("InvalidHeader")
        attrs.has_adopted_neutral = True
        attrs.an_x = x
        attrs.an_y = y
    elif bytes_eq(bytes, nlo, nhi, "whiteLuminance"):
        require_kind(bytes, klo, khi, "float")
        var v = parse_f32(val)
        if not isfinite(v):
            raise Error("InvalidHeader")
        if attrs.has_white_luminance:
            raise Error("InvalidHeader")
        attrs.has_white_luminance = True
        attrs.white_luminance = v
    elif bytes_eq(bytes, nlo, nhi, "chunkCount"):
        require_kind(bytes, klo, khi, "int")
        if len(val) != 4:
            raise Error("InvalidHeader")
        var n = le_i32_at(val, 0)
        if attrs.has_chunk_count:
            raise Error("InvalidHeader")
        attrs.has_chunk_count = True
        attrs.chunk_count_attr = n
    elif bytes_eq(bytes, nlo, nhi, "type"):
        require_kind(bytes, klo, khi, "string")
        var pt: Int
        if val_eq(val, "scanlineimage"):
            pt = PART_SCANLINE
        elif val_eq(val, "tiledimage"):
            pt = PART_TILED
        elif val_eq(val, "deepscanline") or val_eq(val, "deeptile"):
            raise Error("UnsupportedDeep")
        else:
            raise Error("InvalidHeader")
        if attrs.part_type != PART_NONE:
            raise Error("InvalidHeader")
        attrs.part_type = pt


def val_eq(val: List[UInt8], s: StringLiteral) -> Bool:
    return bytes_eq(val, 0, len(val), s)


struct ParsedPart(Copyable):
    var info: ExrInfo
    var has_tile: Bool
    var tile: TileDesc
    var chunk_count: Int

    def __init__(out self, var info: ExrInfo, has_tile: Bool, tile: TileDesc, chunk_count: Int):
        self.info = info^
        self.has_tile = has_tile
        self.tile = tile
        self.chunk_count = chunk_count


struct ParsedHeader(Copyable):
    var info: ExrInfo
    var has_tile: Bool
    var tile: TileDesc
    var part_index: Int  # -1 = None
    var chunks_before: Int
    var chunk_count: Int
    var total_chunks: Int
    var tables_start: Int

    def __init__(
        out self,
        var info: ExrInfo,
        has_tile: Bool,
        tile: TileDesc,
        part_index: Int,
        chunks_before: Int,
        chunk_count: Int,
        total_chunks: Int,
        tables_start: Int,
    ):
        self.info = info^
        self.has_tile = has_tile
        self.tile = tile
        self.part_index = part_index
        self.chunks_before = chunks_before
        self.chunk_count = chunk_count
        self.total_chunks = total_chunks
        self.tables_start = tables_start


def parse_part(
    bytes: List[UInt8],
    mut pos: Int,
    max_name_len: Int,
    header_cap: Int,
    version: Int,
    has_long_names: Bool,
    is_multipart: Bool,
    flag_tiled: Bool,
    limits: ExrLimits,
) raises -> ParsedPart:
    var attrs = HeaderAttrs()
    for _ in range(MAX_ATTRIBUTES):
        if pos >= header_cap:
            raise Error("HeaderTooLarge(" + String(header_cap) + ")")
        if pos >= len(bytes):
            raise Error("UnexpectedEof")
        if bytes[pos] == 0:
            pos += 1
            var part_is_tiled: Bool
            if is_multipart:
                if attrs.part_type == PART_SCANLINE:
                    part_is_tiled = False
                elif attrs.part_type == PART_TILED:
                    part_is_tiled = True
                else:
                    raise Error("InvalidHeader")
            else:
                if not flag_tiled:
                    if attrs.part_type == PART_TILED:
                        raise Error("InvalidHeader")
                    part_is_tiled = False
                else:
                    if attrs.part_type == PART_SCANLINE:
                        raise Error("InvalidHeader")
                    part_is_tiled = True
            var tile = TileDesc(1, 1)
            if part_is_tiled:
                if not attrs.has_tiles:
                    raise Error("InvalidHeader")
                tile = attrs.tiles
            elif attrs.has_tiles:
                raise Error("InvalidHeader")
            if not attrs.has_line_order:
                raise Error("InvalidHeader")
            var line_order = attrs.line_order
            if not part_is_tiled and line_order == LineOrder.RandomY:
                raise Error("InvalidHeader")
            if not attrs.has_data_window:
                raise Error("InvalidHeader")
            var data_window = attrs.data_window
            if not attrs.has_display_window:
                raise Error("InvalidHeader")
            var display_window = attrs.display_window
            if not attrs.has_compression:
                raise Error("InvalidHeader")
            var compression = attrs.compression
            var dwh = data_window.dimensions()
            var pwh = display_window.dimensions()
            _ = limits.check_dimensions(dwh[0], dwh[1])
            _ = limits.check_dimensions(pwh[0], pwh[1])
            var expected_chunks: Int
            if part_is_tiled:
                expected_chunks = tile.grid(dwh[0], dwh[1])[2]
            else:
                var spb = compression.scanlines_per_block()
                expected_chunks = (dwh[1] + spb - 1) // spb
            if attrs.has_chunk_count:
                if attrs.chunk_count_attr != expected_chunks:
                    raise Error("InvalidHeader")

            var info = ExrInfo()
            info.version = version
            info.has_long_names = has_long_names
            if not attrs.has_channels:
                raise Error("InvalidHeader")
            info.channels = attrs.channels.copy()
            info.compression = compression
            info.data_window = data_window
            info.display_window = display_window
            info.line_order = line_order
            if not attrs.has_par:
                raise Error("InvalidHeader")
            info.pixel_aspect_ratio = attrs.pixel_aspect_ratio
            if not attrs.has_swc:
                raise Error("InvalidHeader")
            info.screen_window_center_x = attrs.swc_x
            info.screen_window_center_y = attrs.swc_y
            if not attrs.has_sww:
                raise Error("InvalidHeader")
            info.screen_window_width = attrs.screen_window_width
            info.has_chromaticities = attrs.has_chromaticities
            info.chromaticities = attrs.chromaticities
            info.has_adopted_neutral = attrs.has_adopted_neutral
            info.adopted_neutral_x = attrs.an_x
            info.adopted_neutral_y = attrs.an_y
            info.has_white_luminance = attrs.has_white_luminance
            info.white_luminance = attrs.white_luminance
            return ParsedPart(info^, part_is_tiled, tile, expected_chunks)

        var nr = read_cstr(bytes, pos, max_name_len, header_cap)
        var kr = read_cstr(bytes, pos, max_name_len, header_cap)
        if pos + 4 > header_cap:
            raise Error("HeaderTooLarge(" + String(header_cap) + ")")
        var raw_size = le_i32_at(bytes, pos) if pos + 4 <= len(bytes) else -999
        if pos + 4 > len(bytes):
            raise Error("UnexpectedEof")
        pos += 4
        if raw_size < 0:
            raise Error("InvalidHeader")
        var val_end = pos + raw_size
        if val_end > header_cap:
            raise Error("HeaderTooLarge(" + String(header_cap) + ")")
        if val_end > len(bytes):
            raise Error("UnexpectedEof")
        var val = slice_copy(bytes, pos, val_end)
        pos = val_end
        apply_attribute(attrs, bytes, nr[0], nr[1], kr[0], kr[1], val, max_name_len, limits)

    raise Error("InvalidHeader")


def multipart_rank(info: ExrInfo) -> Int:
    var decodable = info.compression.is_decodable()
    var has_rgb = info.has_rgb()
    var has_color_or_y = has_rgb
    if not has_color_or_y:
        for i in range(len(info.channels)):
            var n = info.channels[i].name
            if n == "R" or n == "G" or n == "B" or n == "Y":
                has_color_or_y = True
    if decodable and has_rgb:
        return 4
    if decodable and has_color_or_y:
        return 3
    if has_rgb:
        return 2
    if has_color_or_y:
        return 1
    return 0


def parse_header(bytes: List[UInt8], limits: ExrLimits) raises -> ParsedHeader:
    if len(bytes) < 4:
        raise Error("UnexpectedEof")
    if not is_exr(bytes):
        raise Error("InvalidSignature")
    if limits.max_header_bytes < 9:
        raise Error("HeaderTooLarge(" + String(limits.max_header_bytes) + ")")

    var pos = 4
    var flags = read_le_u32(bytes, pos)
    var version = flags & 0xFF
    if version != EXR_VERSION:
        raise Error("UnsupportedVersion(" + String(version) + ")")
    if (flags & 0x0100) != 0 or (flags >> 13) != 0:
        raise Error("UnsupportedFlags(" + String(flags) + ")")
    var is_tiled = (flags & FLAG_TILED) != 0
    var has_long_names = (flags & FLAG_LONG_NAMES) != 0
    var is_deep = (flags & FLAG_DEEP) != 0
    var is_multipart = (flags & FLAG_MULTIPART) != 0
    if is_tiled and (is_deep or is_multipart):
        raise Error("InvalidHeader")
    if is_deep:
        raise Error("UnsupportedDeep")

    var max_name_len = 255 if has_long_names else 31
    var header_cap = limits.max_header_bytes

    if not is_multipart:
        var part = parse_part(
            bytes, pos, max_name_len, header_cap, version, has_long_names, False, is_tiled, limits
        )
        return ParsedHeader(
            part.info.copy(), part.has_tile, part.tile, -1, 0, part.chunk_count, part.chunk_count, pos
        )

    var has_best = False
    var best_rank = 0
    var best_idx = 0
    var best_before = 0
    var best_part = ParsedPart(ExrInfo(), False, TileDesc(1, 1), 0)
    var total_chunks = 0
    for part_idx in range(MAX_PARTS + 1):
        if pos >= header_cap:
            raise Error("HeaderTooLarge(" + String(header_cap) + ")")
        if pos >= len(bytes):
            raise Error("UnexpectedEof")
        if bytes[pos] == 0:
            pos += 1
            if not has_best:
                raise Error("InvalidHeader")
            return ParsedHeader(
                best_part.info.copy(),
                best_part.has_tile,
                best_part.tile,
                best_idx,
                best_before,
                best_part.chunk_count,
                total_chunks,
                pos,
            )
        if part_idx == MAX_PARTS:
            raise Error("InvalidHeader")
        var part = parse_part(
            bytes, pos, max_name_len, header_cap, version, has_long_names, True, False, limits
        )
        var chunks_before = total_chunks
        total_chunks += part.chunk_count
        var rank = multipart_rank(part.info)
        if not has_best or rank > best_rank:
            has_best = True
            best_rank = rank
            best_idx = part_idx
            best_before = chunks_before
            best_part = part^
    raise Error("InvalidHeader")
