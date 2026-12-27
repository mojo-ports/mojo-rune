# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/decode.rs, gather.rs and tiled.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OpenEXR decoding: scanline, tiled (`ONE_LEVEL`) and multipart flat images to f32 / f16 / display f32.

Deviations: Rust's `on_span` closures are replaced by a `Sink` struct and `sink_span`; the SWAR/typed gather
specializations and the dense `append_*` paths are replaced by one generic scatter (identical results); output
buffers are always zero-filled up front. Errors are `Error("<ExrError variant>")`.
"""

from std.os import abort
from rune_exr.exr_error import ExrLimits, mem_limit_error, NEEDED_NONE
from rune_exr.exr_types import Channel, Compression, ExrInfo, PixelType
from rune_exr.exr_header import ParsedHeader, TileDesc, parse_header, le_u32_at, le_i32_at, slice_copy
from rune_exr.exr_compress import DecodeScratch, decompress_chunk, decompress_chunk_range
from rune_exr.exr_f16 import f16_to_f32, f32_to_f16, f32_from_bits, F16_ONE, F16_ZERO

comptime I32_MAX: Int = 2147483647


@fieldwise_init
struct ChannelPlan(Copyable, ImplicitlyCopyable):
    var present: Bool
    var byte_offset: Int
    var pixel_type: PixelType


@fieldwise_init
struct ColorMapping(Copyable, ImplicitlyCopyable):
    """`is_luma == False`: Rgba {r,g,b,a}; `is_luma == True`: Luma {y (in r slot), a}."""

    var is_luma: Bool
    var r: ChannelPlan
    var g: ChannelPlan
    var b: ChannelPlan
    var a: ChannelPlan


struct DecodedExrF32(Copyable):
    var info: ExrInfo
    var width: Int
    var height: Int
    var pixels: List[Float32]

    def __init__(out self, var info: ExrInfo, width: Int, height: Int, var pixels: List[Float32]):
        self.info = info^
        self.width = width
        self.height = height
        self.pixels = pixels^


struct DecodedExrF16(Copyable):
    var info: ExrInfo
    var width: Int
    var height: Int
    var pixels: List[UInt16]

    def __init__(out self, var info: ExrInfo, width: Int, height: Int, var pixels: List[UInt16]):
        self.info = info^
        self.width = width
        self.height = height
        self.pixels = pixels^


struct DecodedDisplayF32(Copyable):
    var info: ExrInfo
    var width: Int
    var height: Int
    var has_alpha: Bool
    var pixels: List[Float32]

    def __init__(
        out self, var info: ExrInfo, width: Int, height: Int, has_alpha: Bool, var pixels: List[Float32]
    ):
        self.info = info^
        self.width = width
        self.height = height
        self.has_alpha = has_alpha
        self.pixels = pixels^


def _absent() -> ChannelPlan:
    return ChannelPlan(False, 0, PixelType.Half)


def build_channel_mapping(
    channels: List[Channel], row_width: Int
) raises -> Tuple[ColorMapping, Int, Bool]:
    var r = _absent()
    var g = _absent()
    var b = _absent()
    var a = _absent()
    var y = _absent()
    var row_bytes = 0
    for i in range(len(channels)):
        var ch_name = channels[i].name
        var plan = ChannelPlan(True, row_bytes, channels[i].pixel_type)
        if ch_name == "R":
            r = plan
        elif ch_name == "G":
            g = plan
        elif ch_name == "B":
            b = plan
        elif ch_name == "A":
            a = plan
        elif ch_name == "Y":
            y = plan
        row_bytes += row_width * channels[i].pixel_type.byte_size()
    var has_alpha = a.present
    if r.present or g.present or b.present:
        return (ColorMapping(False, r, g, b, a), row_bytes, has_alpha)
    if y.present:
        return (ColorMapping(True, y, _absent(), _absent(), a), row_bytes, has_alpha)
    raise Error("MissingChannels")


@always_inline
def _load_f32(line: List[UInt8], p: Int, pt: PixelType) -> Float32:
    """Sample at byte offset `p` converted to f32 (Half widened, Uint rounded)."""
    if pt == PixelType.Half:
        return f16_to_f32(Int(line[p]) | (Int(line[p + 1]) << 8))
    var v = le_u32_at(line, p)
    if pt == PixelType.Float:
        return f32_from_bits(UInt32(v))
    return Float32(v)


@always_inline
def _load_f16(line: List[UInt8], p: Int, pt: PixelType) -> Int:
    if pt == PixelType.Half:
        return Int(line[p]) | (Int(line[p + 1]) << 8)
    return f32_to_f16(_load_f32(line, p, pt))


def _all_type(m: ColorMapping, pt: PixelType) -> Bool:
    return (
        m.r.present and m.g.present and m.b.present and m.a.present
        and m.r.pixel_type == pt and m.g.pixel_type == pt and m.b.pixel_type == pt and m.a.pixel_type == pt
    )


def _fused_f32_from_f32(
    mut dst: List[Float32], d0: Int, count: Int, line: List[UInt8], m: ColorMapping, base: Int, sx: Int
):
    var dp = dst.unsafe_ptr().unsafe_offset(d0)
    var lp = line.unsafe_ptr()
    var r = lp.unsafe_offset(base + m.r.byte_offset + sx * 4).unsafe_bitcast[UInt32]()
    var g = lp.unsafe_offset(base + m.g.byte_offset + sx * 4).unsafe_bitcast[UInt32]()
    var b = lp.unsafe_offset(base + m.b.byte_offset + sx * 4).unsafe_bitcast[UInt32]()
    var a = lp.unsafe_offset(base + m.a.byte_offset + sx * 4).unsafe_bitcast[UInt32]()
    var o = dp.unsafe_bitcast[UInt32]()
    for i in range(count):
        o.unsafe_offset(4 * i)[] = r.unsafe_offset(i)[]
        o.unsafe_offset(4 * i + 1)[] = g.unsafe_offset(i)[]
        o.unsafe_offset(4 * i + 2)[] = b.unsafe_offset(i)[]
        o.unsafe_offset(4 * i + 3)[] = a.unsafe_offset(i)[]


def _fused_f32_from_f16(
    mut dst: List[Float32], d0: Int, count: Int, line: List[UInt8], m: ColorMapping, base: Int, sx: Int
):
    var dp = dst.unsafe_ptr().unsafe_offset(d0)
    var lp = line.unsafe_ptr()
    var r = lp.unsafe_offset(base + m.r.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var g = lp.unsafe_offset(base + m.g.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var b = lp.unsafe_offset(base + m.b.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var a = lp.unsafe_offset(base + m.a.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    for i in range(count):
        dp.unsafe_offset(4 * i)[] = f16_to_f32(Int(r.unsafe_offset(i)[]))
        dp.unsafe_offset(4 * i + 1)[] = f16_to_f32(Int(g.unsafe_offset(i)[]))
        dp.unsafe_offset(4 * i + 2)[] = f16_to_f32(Int(b.unsafe_offset(i)[]))
        dp.unsafe_offset(4 * i + 3)[] = f16_to_f32(Int(a.unsafe_offset(i)[]))


def _fused_f16_from_f16(
    mut dst: List[UInt16], d0: Int, count: Int, line: List[UInt8], m: ColorMapping, base: Int, sx: Int
):
    var dp = dst.unsafe_ptr().unsafe_offset(d0)
    var lp = line.unsafe_ptr()
    var r = lp.unsafe_offset(base + m.r.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var g = lp.unsafe_offset(base + m.g.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var b = lp.unsafe_offset(base + m.b.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    var a = lp.unsafe_offset(base + m.a.byte_offset + sx * 2).unsafe_bitcast[UInt16]()
    for i in range(count):
        dp.unsafe_offset(4 * i)[] = r.unsafe_offset(i)[]
        dp.unsafe_offset(4 * i + 1)[] = g.unsafe_offset(i)[]
        dp.unsafe_offset(4 * i + 2)[] = b.unsafe_offset(i)[]
        dp.unsafe_offset(4 * i + 3)[] = a.unsafe_offset(i)[]


def _fused_luma_f32(
    mut dst: List[Float32], d0: Int, count: Int, stride: Int, line: List[UInt8], m: ColorMapping, base: Int, sx: Int
):
    var dp = dst.unsafe_ptr().unsafe_offset(d0)
    var lp = line.unsafe_ptr()
    var is_half = m.r.pixel_type == PixelType.Half
    var step = 2 if is_half else 4
    var src = lp.unsafe_offset(base + m.r.byte_offset + sx * step)
    if is_half:
        var q = src.unsafe_bitcast[UInt16]()
        for i in range(count):
            var v = f16_to_f32(Int(q.unsafe_offset(i)[]))
            dp.unsafe_offset(stride * i)[] = v
            dp.unsafe_offset(stride * i + 1)[] = v
            dp.unsafe_offset(stride * i + 2)[] = v
            if stride == 4:
                dp.unsafe_offset(4 * i + 3)[] = 1.0
    else:
        var q = src.unsafe_bitcast[UInt32]()
        for i in range(count):
            var v = f32_from_bits(q.unsafe_offset(i)[])
            dp.unsafe_offset(stride * i)[] = v
            dp.unsafe_offset(stride * i + 1)[] = v
            dp.unsafe_offset(stride * i + 2)[] = v
            if stride == 4:
                dp.unsafe_offset(4 * i + 3)[] = 1.0


def _lane_f32(
    mut dst: List[Float32],
    d0: Int,
    count: Int,
    stride: Int,
    line: List[UInt8],
    plan: ChannelPlan,
    base: Int,
    start_x: Int,
    default: Float32,
):
    """One output lane of `count` pixels; the channel kind is resolved once outside the pixel loop."""
    var dp = dst.unsafe_ptr()
    var lp = line.unsafe_ptr()
    if not plan.present:
        for i in range(count):
            dp.unsafe_offset(d0 + i * stride)[] = default
        return
    var pt = plan.pixel_type
    var step = pt.byte_size()
    var p = lp.unsafe_offset(base + plan.byte_offset + start_x * step)
    if pt == PixelType.Float:
        var q = p.unsafe_bitcast[UInt32]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * stride)[] = f32_from_bits(q.unsafe_offset(i)[])
    elif pt == PixelType.Half:
        var q = p.unsafe_bitcast[UInt16]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * stride)[] = f16_to_f32(Int(q.unsafe_offset(i)[]))
    else:
        var q = p.unsafe_bitcast[UInt32]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * stride)[] = Float32(q.unsafe_offset(i)[])


def write_f32(
    mut dst: List[Float32],
    dst_start: Int,
    count: Int,
    stride: Int,
    line: List[UInt8],
    line_off: Int,
    mapping: ColorMapping,
    start_x: Int,
):
    """Writes `count` pixels of `stride` (3 or 4) lanes; alpha lane defaults to 1.0, color lanes to 0.0."""
    if count <= 0:
        return
    if dst_start < 0 or dst_start + count * stride > len(dst):
        abort("write_f32: destination out of range")
    _check_plan(mapping.r, line_off, start_x, count, len(line))
    if not mapping.is_luma:
        _check_plan(mapping.g, line_off, start_x, count, len(line))
        _check_plan(mapping.b, line_off, start_x, count, len(line))
    if stride == 4:
        _check_plan(mapping.a, line_off, start_x, count, len(line))
    if not mapping.is_luma and stride == 4 and _all_type(mapping, PixelType.Float):
        _fused_f32_from_f32(dst, dst_start, count, line, mapping, line_off, start_x)
        return
    if not mapping.is_luma and stride == 4 and _all_type(mapping, PixelType.Half):
        _fused_f32_from_f16(dst, dst_start, count, line, mapping, line_off, start_x)
        return
    if mapping.is_luma and not mapping.a.present and mapping.r.present and mapping.r.pixel_type != PixelType.Uint:
        _fused_luma_f32(dst, dst_start, count, stride, line, mapping, line_off, start_x)
        return
    _lane_f32(dst, dst_start, count, stride, line, mapping.r, line_off, start_x, 0.0)
    if mapping.is_luma:
        var dp = dst.unsafe_ptr()
        for i in range(count):
            var d = dst_start + i * stride
            var v = dp.unsafe_offset(d)[]
            dp.unsafe_offset(d + 1)[] = v
            dp.unsafe_offset(d + 2)[] = v
    else:
        _lane_f32(dst, dst_start + 1, count, stride, line, mapping.g, line_off, start_x, 0.0)
        _lane_f32(dst, dst_start + 2, count, stride, line, mapping.b, line_off, start_x, 0.0)
    if stride == 4:
        _lane_f32(dst, dst_start + 3, count, stride, line, mapping.a, line_off, start_x, 1.0)


def _check_plan(plan: ChannelPlan, line_off: Int, start_x: Int, count: Int, line_len: Int):
    if plan.present:
        var step = plan.pixel_type.byte_size()
        var lo = line_off + plan.byte_offset + start_x * step
        if lo < 0 or lo + count * step > line_len:
            abort("gather: source out of range")


def _lane_f16(
    mut dst: List[UInt16],
    d0: Int,
    count: Int,
    line: List[UInt8],
    plan: ChannelPlan,
    base: Int,
    start_x: Int,
    default: Int,
):
    var dp = dst.unsafe_ptr()
    var lp = line.unsafe_ptr()
    if not plan.present:
        for i in range(count):
            dp.unsafe_offset(d0 + i * 4)[] = UInt16(default)
        return
    var pt = plan.pixel_type
    var step = pt.byte_size()
    var p = lp.unsafe_offset(base + plan.byte_offset + start_x * step)
    if pt == PixelType.Half:
        var q = p.unsafe_bitcast[UInt16]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * 4)[] = q.unsafe_offset(i)[]
    elif pt == PixelType.Float:
        var q = p.unsafe_bitcast[UInt32]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * 4)[] = UInt16(f32_to_f16(f32_from_bits(q.unsafe_offset(i)[])))
    else:
        var q = p.unsafe_bitcast[UInt32]()
        for i in range(count):
            dp.unsafe_offset(d0 + i * 4)[] = UInt16(f32_to_f16(Float32(q.unsafe_offset(i)[])))


def write_rgba_f16(
    mut dst: List[UInt16],
    dst_start: Int,
    count: Int,
    line: List[UInt8],
    line_off: Int,
    mapping: ColorMapping,
    start_x: Int,
):
    if count <= 0:
        return
    if dst_start < 0 or dst_start + count * 4 > len(dst):
        abort("write_rgba_f16: destination out of range")
    _check_plan(mapping.r, line_off, start_x, count, len(line))
    if not mapping.is_luma:
        _check_plan(mapping.g, line_off, start_x, count, len(line))
        _check_plan(mapping.b, line_off, start_x, count, len(line))
    _check_plan(mapping.a, line_off, start_x, count, len(line))
    if not mapping.is_luma and _all_type(mapping, PixelType.Half):
        _fused_f16_from_f16(dst, dst_start, count, line, mapping, line_off, start_x)
        return
    _lane_f16(dst, dst_start, count, line, mapping.r, line_off, start_x, F16_ZERO)
    if mapping.is_luma:
        var dp = dst.unsafe_ptr()
        for i in range(count):
            var d = dst_start + i * 4
            var v = dp.unsafe_offset(d)[]
            dp.unsafe_offset(d + 1)[] = v
            dp.unsafe_offset(d + 2)[] = v
    else:
        _lane_f16(dst, dst_start + 1, count, line, mapping.g, line_off, start_x, F16_ZERO)
        _lane_f16(dst, dst_start + 2, count, line, mapping.b, line_off, start_x, F16_ZERO)
    _lane_f16(dst, dst_start + 3, count, line, mapping.a, line_off, start_x, F16_ONE)


# ---------------------------------------------------------------------------------------------
# Plans


@fieldwise_init
struct ScanlinePlan(Copyable):
    var lines_per_block: Int
    var num_chunks: Int
    var part_index: Int
    var row_raw_bytes: Int
    var data_start: Int
    var table_start: Int


@fieldwise_init
struct TiledPlan(Copyable):
    var tile_w: Int
    var tile_h: Int
    var num_tiles_x: Int
    var num_tiles_y: Int
    var num_chunks: Int
    var part_index: Int
    var bytes_per_pixel: Int
    var data_start: Int
    var table_start: Int


def slice_offset_table(bytes: List[UInt8], parsed: ParsedHeader) raises -> Tuple[Int, Int]:
    """Returns `(table_start, data_start)`."""
    var table_start = parsed.tables_start + parsed.chunks_before * 8
    var table_end = table_start + parsed.chunk_count * 8
    var data_start = parsed.tables_start + parsed.total_chunks * 8
    if data_start > len(bytes):
        raise Error("UnexpectedEof")
    if table_end > len(bytes):
        raise Error("UnexpectedEof")
    return (table_start, data_start)


def read_chunk_header(
    bytes: List[UInt8], table_start: Int, data_start: Int, part_index: Int, chunk_idx: Int, fields_size: Int
) raises -> Tuple[Int, Int]:
    """Returns `(fields_lo, hdr_end)` positions in `bytes`."""
    var hdr_size = fields_size + 4 if part_index >= 0 else fields_size
    var e = table_start + chunk_idx * 8
    var lo32 = UInt64(le_u32_at(bytes, e))
    var hi32 = UInt64(le_u32_at(bytes, e + 4))
    var off64 = lo32 | (hi32 << 32)
    var off: Int
    if off64 > UInt64(1 << 60):
        off = 1 << 60
    else:
        off = Int(off64)
    if off < data_start:
        raise Error("InvalidData")
    var hdr_end = off + hdr_size
    if hdr_end > len(bytes):
        raise Error("UnexpectedEof")
    var fields_lo = off
    if part_index >= 0:
        var part_num = le_i32_at(bytes, off)
        if part_num != part_index:
            raise Error("InvalidData")
        fields_lo = off + 4
    return (fields_lo, hdr_end)


def validate_packed_len(compression: Compression, packed_len: Int, chunk_raw_bytes: Int) raises:
    if packed_len == 0:
        if compression == Compression.Uncompressed or compression == Compression.Rle:
            raise Error("InvalidData")
        raise Error("UnexpectedEof")
    if packed_len > chunk_raw_bytes or (compression == Compression.Uncompressed and packed_len != chunk_raw_bytes):
        raise Error("InvalidData")


@fieldwise_init
struct ScanChunk(Copyable, ImplicitlyCopyable):
    var first_row: Int
    var lines: Int
    var raw_bytes: Int
    var packed_lo: Int
    var packed_hi: Int


def read_scanline_chunk(
    bytes: List[UInt8], info: ExrInfo, data_h: Int, plan: ScanlinePlan, chunk_idx: Int
) raises -> ScanChunk:
    var h = read_chunk_header(bytes, plan.table_start, plan.data_start, plan.part_index, chunk_idx, 8)
    var chunk_y = le_i32_at(bytes, h[0])
    var packed_i32 = le_i32_at(bytes, h[0] + 4)
    if packed_i32 < 0:
        raise Error("InvalidData")
    var packed_len = packed_i32
    var first_row = chunk_idx * plan.lines_per_block
    var expected_y = info.data_window.y_min + first_row
    if chunk_y != expected_y:
        raise Error("InvalidData")
    var lines_in_chunk = min(plan.lines_per_block, data_h - first_row)
    var chunk_raw_bytes = plan.row_raw_bytes * lines_in_chunk
    validate_packed_len(info.compression, packed_len, chunk_raw_bytes)
    var payload_end = h[1] + packed_len
    if payload_end > len(bytes):
        raise Error("UnexpectedEof")
    return ScanChunk(first_row, lines_in_chunk, chunk_raw_bytes, h[1], payload_end)


def prepare_scanlines(
    bytes: List[UInt8], parsed: ParsedHeader, data_h: Int, row_raw_bytes: Int, limits: ExrLimits
) raises -> ScanlinePlan:
    var compression = parsed.info.compression
    if not compression.is_decodable():
        raise Error("UnsupportedCompression(" + String(compression.to_byte()) + ")")
    var lines_per_block = compression.scanlines_per_block()
    var num_chunks = (data_h + lines_per_block - 1) // lines_per_block
    if num_chunks != parsed.chunk_count:
        raise Error("InvalidHeader")
    var max_lines = min(lines_per_block, data_h)
    var max_chunk_bytes = row_raw_bytes * max_lines
    if max_chunk_bytes > I32_MAX:
        raise Error("InvalidDimensions")
    _ = limits.check_bytes(max_chunk_bytes)
    var td = slice_offset_table(bytes, parsed)
    var plan = ScanlinePlan(lines_per_block, num_chunks, parsed.part_index, row_raw_bytes, td[1], td[0])
    for chunk_idx in range(plan.num_chunks):
        _ = read_scanline_chunk(bytes, parsed.info, data_h, plan, chunk_idx)
    return plan^


@fieldwise_init
struct TileChunk(Copyable, ImplicitlyCopyable):
    var x0: Int
    var y0: Int
    var tw: Int
    var th: Int
    var tile_row_bytes: Int
    var chunk_raw_bytes: Int
    var packed_lo: Int
    var packed_hi: Int


def read_tile_chunk(
    bytes: List[UInt8],
    compression: Compression,
    data_w: Int,
    data_h: Int,
    plan: TiledPlan,
    chunk_idx: Int,
    mut seen: List[UInt8],
    check_seen: Bool,
) raises -> TileChunk:
    var h = read_chunk_header(bytes, plan.table_start, plan.data_start, plan.part_index, chunk_idx, 20)
    var tile_x = le_i32_at(bytes, h[0])
    var tile_y = le_i32_at(bytes, h[0] + 4)
    var level_x = le_i32_at(bytes, h[0] + 8)
    var level_y = le_i32_at(bytes, h[0] + 12)
    var packed_i32 = le_i32_at(bytes, h[0] + 16)
    if level_x != 0 or level_y != 0:
        raise Error("InvalidData")
    if tile_x < 0 or tile_y < 0:
        raise Error("InvalidData")
    if tile_x >= plan.num_tiles_x or tile_y >= plan.num_tiles_y:
        raise Error("InvalidData")
    if packed_i32 < 0:
        raise Error("InvalidData")
    var packed_len = packed_i32
    if check_seen:
        var slot = tile_y * plan.num_tiles_x + tile_x
        var bit = UInt8(1) << UInt8(slot & 7)
        if (seen[slot >> 3] & bit) != 0:
            raise Error("InvalidData")
        seen[slot >> 3] = seen[slot >> 3] | bit
    var x0 = tile_x * plan.tile_w
    var y0 = tile_y * plan.tile_h
    var tw = min(plan.tile_w, data_w - x0)
    var th = min(plan.tile_h, data_h - y0)
    var tile_row_bytes = tw * plan.bytes_per_pixel
    var chunk_raw_bytes = tile_row_bytes * th
    validate_packed_len(compression, packed_len, chunk_raw_bytes)
    var payload_end = h[1] + packed_len
    if payload_end > len(bytes):
        raise Error("UnexpectedEof")
    return TileChunk(x0, y0, tw, th, tile_row_bytes, chunk_raw_bytes, h[1], payload_end)


def prepare_tiles(
    bytes: List[UInt8],
    parsed: ParsedHeader,
    tile: TileDesc,
    data_w: Int,
    data_h: Int,
    limits: ExrLimits,
) raises -> TiledPlan:
    var compression = parsed.info.compression
    if not compression.is_decodable():
        raise Error("UnsupportedCompression(" + String(compression.to_byte()) + ")")
    var tile_w = tile.x_size
    var tile_h = tile.y_size
    var g = tile.grid(data_w, data_h)
    if g[2] != parsed.chunk_count:
        raise Error("InvalidHeader")
    var bpp = 0
    for i in range(len(parsed.info.channels)):
        bpp += parsed.info.channels[i].pixel_type.byte_size()
    var max_tw = min(tile_w, data_w)
    var max_th = min(tile_h, data_h)
    var max_chunk_bytes = max_tw * max_th * bpp
    if max_chunk_bytes > I32_MAX:
        raise Error("InvalidDimensions")
    _ = limits.check_bytes(max_chunk_bytes)
    var td = slice_offset_table(bytes, parsed)
    var plan = TiledPlan(tile_w, tile_h, g[0], g[1], g[2], parsed.part_index, bpp, td[1], td[0])
    var seen_len = (plan.num_chunks + 7) // 8
    if seen_len > limits.max_bytes:
        raise mem_limit_error(seen_len, limits.max_bytes)
    var seen = List[UInt8](length=seen_len, fill=0)
    for chunk_idx in range(plan.num_chunks):
        _ = read_tile_chunk(bytes, compression, data_w, data_h, plan, chunk_idx, seen, True)
    return plan^


# ---------------------------------------------------------------------------------------------
# Output sinks (replace Rust closures)

comptime SINK_F32: Int = 0
comptime SINK_F16: Int = 1
comptime SINK_DISPLAY: Int = 2


struct Sink(Copyable):
    var mode: Int
    var pixels32: List[Float32]
    var pixels16: List[UInt16]
    var w: Int  # output row width in pixels
    var has_alpha: Bool
    var dx_off: Int
    var dy_off: Int
    var disp_w: Int
    var disp_h: Int

    def __init__(out self, mode: Int):
        self.mode = mode
        self.pixels32 = List[Float32]()
        self.pixels16 = List[UInt16]()
        self.w = 0
        self.has_alpha = False
        self.dx_off = 0
        self.dy_off = 0
        self.disp_w = 0
        self.disp_h = 0


def sink_span(
    mut sink: Sink,
    x0: Int,
    y: Int,
    span_w: Int,
    mapping: ColorMapping,
    line: List[UInt8],
    line_off: Int,
):
    if sink.mode == SINK_F32:
        write_f32(sink.pixels32, (y * sink.w + x0) * 4, span_w, 4, line, line_off, mapping, 0)
    elif sink.mode == SINK_F16:
        write_rgba_f16(sink.pixels16, (y * sink.w + x0) * 4, span_w, line, line_off, mapping, 0)
    else:
        var dy = y + sink.dy_off
        if dy < 0 or dy >= sink.disp_h:
            return
        var span_dx_off = x0 + sink.dx_off
        var lx_start = min(max(-span_dx_off, 0), span_w)
        var lx_end = min(max(sink.disp_w - span_dx_off, 0), span_w)
        if lx_start >= lx_end:
            return
        var dx_start = lx_start + span_dx_off
        var count = lx_end - lx_start
        var comps = 4 if sink.has_alpha else 3
        var start = dy * sink.disp_w * comps + dx_start * comps
        write_f32(sink.pixels32, start, count, comps, line, line_off, mapping, lx_start)


def decode_part(
    bytes: List[UInt8],
    info: ExrInfo,
    is_tiled: Bool,
    scan: ScanlinePlan,
    scan_mapping: ColorMapping,
    tiled: TiledPlan,
    max_bytes: Int,
    mut scratch: DecodeScratch,
    mut sink: Sink,
) raises:
    var data_w = info.width()
    var data_h = info.height()
    if not is_tiled:
        for chunk_idx in range(scan.num_chunks):
            var ck = read_scanline_chunk(bytes, info, data_h, scan, chunk_idx)
            decompress_chunk_range(info.compression, bytes, ck.packed_lo, ck.packed_hi, ck.raw_bytes, data_w, ck.lines, info.channels, max_bytes, scratch)
            for rel_y in range(ck.lines):
                sink_span(sink, 0, ck.first_row + rel_y, data_w, scan_mapping, scratch.raw, rel_y * scan.row_raw_bytes)
    else:
        var max_tw = min(tiled.tile_w, data_w)
        var full = build_channel_mapping(info.channels, max_tw)
        var full_mapping = full[0]
        var edge_tw = data_w % tiled.tile_w
        var has_edge = edge_tw > 0 and edge_tw != max_tw
        var edge_mapping = full_mapping
        if has_edge:
            edge_mapping = build_channel_mapping(info.channels, edge_tw)[0]
        var dummy = List[UInt8]()
        for chunk_idx in range(tiled.num_chunks):
            var ck = read_tile_chunk(bytes, info.compression, data_w, data_h, tiled, chunk_idx, dummy, False)
            decompress_chunk_range(info.compression, bytes, ck.packed_lo, ck.packed_hi, ck.chunk_raw_bytes, ck.tw, ck.th, info.channels, max_bytes, scratch)
            var mapping = full_mapping
            if ck.tw != max_tw:
                if not has_edge:
                    raise Error("InvalidData")
                mapping = edge_mapping
            for rel_y in range(ck.th):
                sink_span(sink, ck.x0, ck.y0 + rel_y, ck.tw, mapping, scratch.raw, rel_y * ck.tile_row_bytes)


def _decode_common(
    bytes: List[UInt8], parsed: ParsedHeader, limits: ExrLimits, w: Int, h: Int, mut scratch: DecodeScratch, mut sink: Sink
) raises:
    """Shared prepare + decode for the rgba paths (mapping computed first, as in Rust)."""
    var map_w = 1 if parsed.has_tile else w
    var m = build_channel_mapping(parsed.info.channels, map_w)
    _run(bytes, parsed, limits, w, h, m[0], m[1], scratch, sink)


def _run(
    bytes: List[UInt8],
    parsed: ParsedHeader,
    limits: ExrLimits,
    w: Int,
    h: Int,
    mapping: ColorMapping,
    row_raw_bytes: Int,
    mut scratch: DecodeScratch,
    mut sink: Sink,
) raises:
    if parsed.has_tile:
        var plan = prepare_tiles(bytes, parsed, parsed.tile, w, h, limits)
        var dummy_scan = ScanlinePlan(1, 0, -1, 0, 0, 0)
        decode_part(bytes, parsed.info, True, dummy_scan, mapping, plan, limits.max_bytes, scratch, sink)
    else:
        var plan = prepare_scanlines(bytes, parsed, h, row_raw_bytes, limits)
        var dummy_tiled = TiledPlan(1, 1, 0, 0, 0, -1, 0, 0, 0)
        decode_part(bytes, parsed.info, False, plan, mapping, dummy_tiled, limits.max_bytes, scratch, sink)


def decode_info(bytes: List[UInt8], limits: ExrLimits) raises -> ExrInfo:
    return parse_header(bytes, limits).info.copy()


def decode_rgba_f32_with_scratch(
    bytes: List[UInt8], limits: ExrLimits, mut scratch: DecodeScratch
) raises -> DecodedExrF32:
    var parsed = parse_header(bytes, limits)
    var width = parsed.info.width()
    var height = parsed.info.height()
    var out_bytes = limits.check_image_bytes(width, height, 16)
    var sink = Sink(SINK_F32)
    sink.w = width
    sink.pixels32 = List[Float32](length=out_bytes // 4, fill=0.0)
    _decode_common(bytes, parsed, limits, width, height, scratch, sink)
    var out = List[Float32]()
    swap(out, sink.pixels32)
    return DecodedExrF32(parsed.info.copy(), width, height, out^)


def decode_rgba_f32(bytes: List[UInt8], limits: ExrLimits) raises -> DecodedExrF32:
    var scratch = DecodeScratch()
    return decode_rgba_f32_with_scratch(bytes, limits, scratch)


def decode_rgba_f16_with_scratch(
    bytes: List[UInt8], limits: ExrLimits, mut scratch: DecodeScratch
) raises -> DecodedExrF16:
    var parsed = parse_header(bytes, limits)
    var width = parsed.info.width()
    var height = parsed.info.height()
    var out_bytes = limits.check_image_bytes(width, height, 8)
    var sink = Sink(SINK_F16)
    sink.w = width
    sink.pixels16 = List[UInt16](length=out_bytes // 2, fill=0)
    _decode_common(bytes, parsed, limits, width, height, scratch, sink)
    var out = List[UInt16]()
    swap(out, sink.pixels16)
    return DecodedExrF16(parsed.info.copy(), width, height, out^)


def decode_rgba_f16(bytes: List[UInt8], limits: ExrLimits) raises -> DecodedExrF16:
    var scratch = DecodeScratch()
    return decode_rgba_f16_with_scratch(bytes, limits, scratch)


def decode_display_f32(bytes: List[UInt8], limits: ExrLimits) raises -> DecodedDisplayF32:
    var parsed = parse_header(bytes, limits)
    var data_w = parsed.info.width()
    var data_h = parsed.info.height()
    var disp_w = parsed.info.display_width()
    var disp_h = parsed.info.display_height()
    var map_w = 1 if parsed.has_tile else data_w
    var m = build_channel_mapping(parsed.info.channels, map_w)
    var has_alpha = m[2]
    var comps = 4 if has_alpha else 3
    var bpp = comps * 4
    _ = limits.check_image_bytes(data_w, data_h, bpp)
    var out_bytes = limits.check_image_bytes(disp_w, disp_h, bpp)
    var sink = Sink(SINK_DISPLAY)
    sink.has_alpha = has_alpha
    sink.dx_off = parsed.info.data_window.x_min - parsed.info.display_window.x_min
    sink.dy_off = parsed.info.data_window.y_min - parsed.info.display_window.y_min
    sink.disp_w = disp_w
    sink.disp_h = disp_h
    sink.pixels32 = List[Float32](length=out_bytes // 4, fill=0.0)
    var scratch = DecodeScratch()
    _run(bytes, parsed, limits, data_w, data_h, m[0], m[1], scratch, sink)
    var out = List[Float32]()
    swap(out, sink.pixels32)
    return DecodedDisplayF32(parsed.info.copy(), disp_w, disp_h, has_alpha, out^)
