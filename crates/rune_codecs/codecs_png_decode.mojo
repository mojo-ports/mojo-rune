# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PNG decoder entrypoints, fused RGBA8/RGB8 reconstruction, and row-by-row reader.

Deviation: Rust's in-place tail-buffer trick (inflating into the tail of the output) is replaced
by a separate inflate buffer; the order of errors (inflate, then per-row unfilter/expand) is kept.
"""

from rune_deflate.inflate import InflateScratch
from rune_codecs.codecs_error import (
    AlphaMode,
    DecodeLimits,
    err_buffer_length,
    err_memory,
)
from rune_codecs.codecs_png_adam7 import scatter_row_bytes, scatter_row_native
from rune_codecs.codecs_png_chunks import (
    ChunkIter,
    ChunkRun,
    ParseMode,
    inflate_run,
    inflate_run_into,
    parse_ihdr,
    parse_png,
)
from rune_codecs.codecs_png_filter import Ptr, rptr, unfilter_row
from rune_codecs.codecs_png_pixel import (
    PaletteLut,
    PixelCtx,
    expand_row_rgb8,
    expand_row_rgba8,
    premultiply_rgba8_in_place,
)
from rune_codecs.codecs_png_stream import ZlibRowPump, check_reserve
from rune_codecs.codecs_png_types import (
    BitDepth,
    ColorType,
    DecodedPng,
    InterlaceMethod,
    K_IHDR,
    PngHeader,
    PngInfo,
    pass_height,
    pass_width,
)

comptime ZLIB_WINDOW_BYTES: Int = 32 * 1024


def read_header(bytes: List[UInt8]) raises -> PngHeader:
    """Parses only the PNG signature and `IHDR` chunk (with CRC-32 verification)."""
    var iter = ChunkIter.new(bytes)
    var first = iter.next_chunk(bytes)
    if not first:
        raise Error("MissingData")
    if first.value().kind != K_IHDR:
        raise Error("InvalidHeader")
    return parse_ihdr(bytes, first.value().start, first.value().end)


def read_info(bytes: List[UInt8], limits: DecodeLimits) raises -> PngInfo:
    """Parses the header and all metadata chunks, verifying CRCs without decompressing `IDAT`."""
    var scratch = InflateScratch()
    var parsed = parse_png(bytes, limits, scratch, ParseMode.Full)
    return parsed.info.copy()


struct RowStream(Copyable):
    """`ZlibRowPump` for large frames, otherwise a fully inflated buffer (`Buffered`)."""

    var is_pump: Bool
    var pump: Optional[ZlibRowPump]
    var data: List[UInt8]
    var pos: Int
    var prev: List[UInt8]
    var cur: List[UInt8]
    var bpp: Int
    var has_prev: Bool

    def __init__(
        out self,
        bytes: List[UInt8],
        run: ChunkRun,
        max_row_bytes: Int,
        bpp: Int,
        expected_raw: Int,
        limits: DecodeLimits,
        mut scratch: InflateScratch,
    ) raises:
        self.pos = 0
        self.bpp = bpp
        self.has_prev = False
        if expected_raw > ZLIB_WINDOW_BYTES and limits.max_bytes >= ZLIB_WINDOW_BYTES:
            self.is_pump = True
            self.pump = Optional[ZlibRowPump](
                ZlibRowPump(run, False, max_row_bytes, bpp, expected_raw, expected_raw)
            )
            self.data = List[UInt8]()
            self.prev = List[UInt8]()
            self.cur = List[UInt8]()
        else:
            self.is_pump = False
            self.pump = None
            self.data = inflate_run(bytes, run, expected_raw, limits, scratch)
            check_reserve(max_row_bytes, limits.max_bytes)
            self.prev = List[UInt8](length=max_row_bytes, fill=0)
            self.cur = List[UInt8](length=max_row_bytes, fill=0)

    def reset_pass(mut self):
        if self.is_pump:
            self.pump.value().reset_pass()
        else:
            for i in range(len(self.prev)):
                self.prev[i] = 0
            self.has_prev = False

    def read_unfiltered(mut self, bytes: List[UInt8], row_bytes: Int) raises:
        if self.is_pump:
            self.pump.value().read_unfiltered(bytes, row_bytes)
            return
        var stride = row_bytes + 1
        var d = rptr(self.data)
        unfilter_row(
            Int(d[unsafe_offset=self.pos]),
            self.bpp,
            rptr(self.prev),
            self.has_prev,
            d.unsafe_offset(self.pos + 1),
            rptr(self.cur),
            row_bytes,
        )
        swap(self.prev, self.cur)
        self.pos += stride
        self.has_prev = True

    def row(self) -> Ptr:
        if self.is_pump:
            return self.pump.value().current_row()
        return rptr(self.prev)

    def verify_end(mut self, bytes: List[UInt8]) raises:
        if self.is_pump:
            self.pump.value().verify_zlib_end(bytes)


def unfilter_in_place_rows(mut inflated: List[UInt8], height: Int, row_bytes: Int, bpp: Int) raises:
    """Reverses all non-interlaced row filters in place, compacting to `inflated[:height * row_bytes]`."""
    var src_stride = row_bytes + 1
    var expected = height * src_stride
    if len(inflated) != expected:
        raise err_buffer_length(expected, len(inflated))
    var p = rptr(inflated)
    for y in range(height):
        var d = y * row_bytes
        var filter = Int(p[unsafe_offset=d + y])
        if y == 0:
            unfilter_row(filter, bpp, p, False, p.unsafe_offset(d + y + 1), p, row_bytes)
        else:
            unfilter_row(
                filter,
                bpp,
                p.unsafe_offset(d - row_bytes),
                True,
                p.unsafe_offset(d + y + 1),
                p.unsafe_offset(d),
                row_bytes,
            )


@fieldwise_init
struct FrameGeometry(Copyable, ImplicitlyCopyable):
    var out_len: Int
    var expected_raw: Int
    var row_bytes: Int
    var bpp: Int
    var dst_row_bytes: Int


def frame_geometry(
    header: PngHeader, w: Int, h: Int, limits: DecodeLimits, n: Int
) raises -> FrameGeometry:
    var out_len = limits.check_image_bytes(w, h, n)
    var raw_i = header.filtered_bytes(w, h)
    if raw_i < 0:
        raise err_memory(-1, limits.max_bytes)
    var expected_raw = limits.check_bytes(raw_i)
    var row_i = header.row_bytes(w)
    if row_i < 0:
        raise err_memory(-1, limits.max_bytes)
    var row_bytes = limits.check_bytes(row_i)
    return FrameGeometry(out_len, expected_raw, row_bytes, header.filter_bpp(), w * n)


def expand_row(ctx: PixelCtx, n: Int, width: Int, src: Ptr, dst: Ptr) raises:
    if n == 4:
        expand_row_rgba8(ctx, width, src, dst)
    else:
        expand_row_rgb8(ctx, width, src, dst)


def stream_adam7_rows(
    mut rs: RowStream,
    bytes: List[UInt8],
    header: PngHeader,
    w: Int,
    h: Int,
    mut out: List[UInt8],
    ctx: PixelCtx,
    n: Int,
    full_row_bytes: Int,
) raises:
    """Streams the 7 Adam7 passes into zeroed `out`. `n` is 4 or 3 (expanded) or 0 (native)."""
    var row_out = List[UInt8](length=w * n if n > 0 else 0, fill=0)
    var rop = rptr(row_out)
    var op = rptr(out)
    for pass_ in range(7):
        var pw = pass_width(pass_, w, h)
        var ph = pass_height(pass_, w, h)
        if pw == 0 or ph == 0:
            continue
        var prb = header.row_bytes(pw)
        rs.reset_pass()
        for py in range(ph):
            rs.read_unfiltered(bytes, prb)
            var row = rs.row()
            if n == 0:
                scatter_row_native(
                    pass_, py, pw, w, full_row_bytes, header.color_type, header.bit_depth, row, op
                )
            else:
                expand_row(ctx, n, pw, row, rop)
                scatter_row_bytes(pass_, py, pw, w, n, rop, op)
    rs.verify_end(bytes)


def decode_frame_into(
    bytes: List[UInt8],
    run: ChunkRun,
    info: PngInfo,
    ctx: PixelCtx,
    w: Int,
    h: Int,
    limits: DecodeLimits,
    alpha: AlphaMode,
    n: Int,
    mut scratch: InflateScratch,
    mut dst: List[UInt8],
) raises:
    """Shared frame decoder producing packed RGBA8 (`n == 4`) or RGB8 (`n == 3`) pixels."""
    var header = info.header()
    var g = frame_geometry(header, w, h, limits, n)
    if header.interlaced():
        var rs = RowStream(bytes, run, g.row_bytes, g.bpp, g.expected_raw, limits, scratch)
        dst.clear()
        dst.resize(g.out_len, 0)
        stream_adam7_rows(rs, bytes, header, w, h, dst, ctx, n, 0)
        return
    var src_stride = g.row_bytes + 1
    if src_stride <= g.dst_row_bytes and src_stride * h == g.expected_raw:
        var inflated = inflate_run(bytes, run, g.expected_raw, limits, scratch)
        dst.clear()
        dst.resize(unsafe_uninit_length=g.out_len)
        var prev_row = List[UInt8](length=g.row_bytes, fill=0)
        var cur_row = List[UInt8](length=g.row_bytes, fill=0)
        var ip = rptr(inflated)
        var op = rptr(dst)
        for y in range(h):
            var s = y * src_stride
            unfilter_row(
                Int(ip[unsafe_offset=s]),
                g.bpp,
                rptr(prev_row),
                y > 0,
                ip.unsafe_offset(s + 1),
                rptr(cur_row),
                g.row_bytes,
            )
            expand_row(ctx, n, w, rptr(cur_row), op.unsafe_offset(y * g.dst_row_bytes))
            swap(prev_row, cur_row)
        return
    var passthrough = (
        n == 4 and info.color_type == ColorType.Rgba and info.bit_depth == BitDepth.Eight
    ) or (n == 3 and info.color_type == ColorType.Rgb and info.bit_depth == BitDepth.Eight)
    if passthrough:
        inflate_run_into(bytes, run, g.expected_raw, limits, scratch, dst)
        unfilter_in_place_rows(dst, h, g.row_bytes, g.bpp)
        if n == 4 and alpha.is_premultiplied():
            premultiply_rgba8_in_place(rptr(dst), g.out_len)
        dst.resize(g.out_len, 0)
        return
    var rs = RowStream(bytes, run, g.row_bytes, g.bpp, g.expected_raw, limits, scratch)
    dst.clear()
    dst.resize(unsafe_uninit_length=g.out_len)
    var op = rptr(dst)
    for y in range(h):
        rs.read_unfiltered(bytes, g.row_bytes)
        expand_row(ctx, n, w, rs.row(), op.unsafe_offset(y * g.dst_row_bytes))
    rs.verify_end(bytes)


def make_ctx(info: PngInfo, palette: Optional[PaletteLut], alpha: AlphaMode) -> PixelCtx:
    return PixelCtx(info.color_type, info.bit_depth, info.trns.copy(), palette, alpha)


def decode_rgba8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedPng:
    """Decodes a PNG into straight-alpha packed RGBA8."""
    return decode_with_alpha(bytes, limits, AlphaMode.Straight)


def decode_premultiplied_rgba8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedPng:
    return decode_with_alpha(bytes, limits, AlphaMode.Premultiplied)


def decode_with_alpha(
    bytes: List[UInt8], limits: DecodeLimits, alpha: AlphaMode
) raises -> DecodedPng:
    var scratch = InflateScratch()
    return decode_with_scratch(bytes, limits, alpha, scratch)


def decode_with_scratch(
    bytes: List[UInt8], limits: DecodeLimits, alpha: AlphaMode, mut scratch: InflateScratch
) raises -> DecodedPng:
    """Decodes a PNG into packed RGBA8 while reusing a caller-owned `InflateScratch`."""
    var parsed = parse_png(bytes, limits, scratch, ParseMode.Full)
    var palette = PaletteLut.from_info(parsed.info, alpha)
    var ctx = make_ctx(parsed.info, palette, alpha)
    var w = parsed.info.width
    var h = parsed.info.height
    var pixels = List[UInt8]()
    decode_frame_into(bytes, parsed.idat_run, parsed.info, ctx, w, h, limits, alpha, 4, scratch, pixels)
    return DecodedPng(parsed.info.copy(), pixels^)


def decode_rgb8(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedPng:
    """Decodes an opaque PNG directly into packed RGB8; `UnsupportedFormat` if alpha or `tRNS`."""
    var scratch = InflateScratch()
    var parsed = parse_png(bytes, limits, scratch, ParseMode.Full)
    if not parsed.info.is_opaque():
        raise Error("UnsupportedFormat")
    var header = parsed.info.header()
    var w = header.width
    var h = header.height
    _ = frame_geometry(header, w, h, limits, 3)
    var palette = PaletteLut.from_info(parsed.info, AlphaMode.Straight)
    var ctx = make_ctx(parsed.info, palette, AlphaMode.Straight)
    var pixels = List[UInt8]()
    decode_frame_into(
        bytes, parsed.idat_run, parsed.info, ctx, w, h, limits, AlphaMode.Straight, 3, scratch, pixels
    )
    return DecodedPng(parsed.info.copy(), pixels^)


def decode_raw(bytes: List[UInt8], limits: DecodeLimits) raises -> DecodedPng:
    """Decodes into unfiltered, de-interlaced bytes in the native color type and bit depth."""
    var scratch = InflateScratch()
    var parsed = parse_png(bytes, limits, scratch, ParseMode.Full)
    var header = parsed.info.header()
    var w = header.width
    var h = header.height
    _ = limits.check_dimensions(w, h)
    var row_i = header.row_bytes(w)
    if row_i < 0:
        raise err_memory(-1, limits.max_bytes)
    var row_bytes = limits.check_bytes(row_i)
    var out_i = row_i * h if row_i <= 9223372036854775807 // h else -1
    var out_len = limits.check_bytes(out_i)
    var raw_i = header.filtered_bytes(w, h)
    if raw_i < 0:
        raise err_memory(-1, limits.max_bytes)
    var expected_raw = limits.check_bytes(raw_i)
    var bpp = header.filter_bpp()
    if header.interlace == InterlaceMethod.None_:
        var inflated = inflate_run(bytes, parsed.idat_run, expected_raw, limits, scratch)
        unfilter_in_place_rows(inflated, h, row_bytes, bpp)
        inflated.resize(out_len, 0)
        return DecodedPng(parsed.info.copy(), inflated^)
    var rs = RowStream(bytes, parsed.idat_run, row_bytes, bpp, expected_raw, limits, scratch)
    var out = List[UInt8](length=out_len, fill=0)
    var ctx = make_ctx(parsed.info, None, AlphaMode.Straight)
    stream_adam7_rows(rs, bytes, header, w, h, out, ctx, 0, row_bytes)
    return DecodedPng(parsed.info.copy(), out^)


struct PngRowReader(Copyable):
    """Row-by-row streaming decoder for non-interlaced PNG images; owns nothing but the inflated rows."""

    var info: PngInfo
    var inflated: List[UInt8]
    var prev_row: List[UInt8]
    var cur_row: List[UInt8]
    var ctx_straight: PixelCtx
    var ctx_premul: PixelCtx
    var row_bytes: Int
    var bpp: Int
    var next_y: Int
    var failed: Optional[String]

    def __init__(out self, bytes: List[UInt8], limits: DecodeLimits) raises:
        var scratch = InflateScratch()
        var parsed = parse_png(bytes, limits, scratch, ParseMode.Full)
        var idat_run = parsed.idat_run
        var info = parsed.info.copy()
        if info.interlaced():
            raise Error("UnsupportedFormat")
        var header = info.header()
        var w = header.width
        var h = header.height
        var row_i = header.row_bytes(w)
        if row_i < 0:
            raise err_memory(-1, limits.max_bytes)
        var row_bytes = limits.check_bytes(row_i)
        var raw_i = header.filtered_bytes(w, h)
        if raw_i < 0:
            raise err_memory(-1, limits.max_bytes)
        var expected_raw = limits.check_bytes(raw_i)
        var pal_s = PaletteLut.from_info(info, AlphaMode.Straight)
        var pal_p = PaletteLut.from_info(info, AlphaMode.Premultiplied)
        self.ctx_straight = make_ctx(info, pal_s, AlphaMode.Straight)
        self.ctx_premul = make_ctx(info, pal_p, AlphaMode.Premultiplied)
        self.inflated = inflate_run(bytes, idat_run, expected_raw, limits, scratch)
        check_reserve(row_bytes, limits.max_bytes)
        self.prev_row = List[UInt8](length=row_bytes, fill=0)
        self.cur_row = List[UInt8](length=row_bytes, fill=0)
        self.bpp = header.filter_bpp()
        self.row_bytes = row_bytes
        self.next_y = 0
        self.failed = None
        self.info = info^

    def raw_row_bytes(self) -> Int:
        return self.row_bytes

    def _unfilter_next_row(mut self) raises -> Bool:
        if self.next_y >= self.info.height:
            return False
        var stride = self.row_bytes + 1
        var s = self.next_y * stride
        var ip = rptr(self.inflated)
        unfilter_row(
            Int(ip[unsafe_offset=s]),
            self.bpp,
            rptr(self.prev_row),
            self.next_y != 0,
            ip.unsafe_offset(s + 1),
            rptr(self.cur_row),
            self.row_bytes,
        )
        return True

    def next_row_rgba8(mut self, alpha: AlphaMode, mut out: List[UInt8]) raises -> Bool:
        var expected = self.info.width * 4
        if len(out) != expected:
            raise err_buffer_length(expected, len(out))
        if self.failed:
            raise Error(self.failed.value())
        try:
            if not self._unfilter_next_row():
                return False
            if alpha == AlphaMode.Straight:
                expand_row_rgba8(self.ctx_straight, self.info.width, rptr(self.cur_row), rptr(out))
            else:
                expand_row_rgba8(self.ctx_premul, self.info.width, rptr(self.cur_row), rptr(out))
            swap(self.prev_row, self.cur_row)
            self.next_y += 1
            return True
        except e:
            self.failed = Optional[String](String(e))
            raise e^

    def next_row_rgb8(mut self, mut out: List[UInt8]) raises -> Bool:
        if not self.info.is_opaque():
            raise Error("UnsupportedFormat")
        var expected = self.info.width * 3
        if len(out) != expected:
            raise err_buffer_length(expected, len(out))
        if self.failed:
            raise Error(self.failed.value())
        try:
            if not self._unfilter_next_row():
                return False
            expand_row_rgb8(self.ctx_straight, self.info.width, rptr(self.cur_row), rptr(out))
            swap(self.prev_row, self.cur_row)
            self.next_y += 1
            return True
        except e:
            self.failed = Optional[String](String(e))
            raise e^

    def next_row_raw(mut self, mut out: List[UInt8]) raises -> Bool:
        if len(out) != self.row_bytes:
            raise err_buffer_length(self.row_bytes, len(out))
        if self.failed:
            raise Error(self.failed.value())
        try:
            if not self._unfilter_next_row():
                return False
            for i in range(self.row_bytes):
                out[i] = self.cur_row[i]
            swap(self.prev_row, self.cur_row)
            self.next_y += 1
            return True
        except e:
            self.failed = Optional[String](String(e))
            raise e^
