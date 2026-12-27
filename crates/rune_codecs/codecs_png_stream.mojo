# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/stream.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Incremental row-by-row PNG decoding backed by `ZlibInflater` (`ZlibRowPump`, `PngStreamReader`).

Deviation: Rust's `RowPumpScratch` buffer-reuse struct is not ported (each pump owns fresh
buffers). Reader failures latch as the error text.
"""

from rune_deflate.inflate import InflateScratch
from rune_deflate.inflate_stream import ZlibInflater
from rune_codecs.codecs_error import (
    AlphaMode,
    DecodeLimits,
    err_buffer_length,
    err_memory,
    map_deflate_err,
)
from rune_codecs.codecs_png_chunks import ChunkCursor, ChunkRun, ParseMode, parse_png
from rune_codecs.codecs_png_filter import Ptr, rptr, unfilter_row
from rune_codecs.codecs_png_pixel import PaletteLut, PixelCtx, expand_row_rgb8, expand_row_rgba8
from rune_codecs.codecs_png_types import PngInfo


def check_reserve(cap: Int, max_bytes: Int) raises:
    """`reuse_vec`: enforces `max_bytes` for a buffer of `cap` bytes."""
    if cap > max_bytes:
        raise err_memory(cap, max_bytes)


struct ZlibRowPump(Copyable):
    var cursor: ChunkCursor
    var cur_start: Int
    var cur_end: Int
    var inflater: ZlibInflater
    var raw_row: List[UInt8]
    var prev_row: List[UInt8]
    var cur_row: List[UInt8]
    var bpp: Int
    var max_bytes: Int
    var has_prev: Bool
    var verified_end: Bool

    def __init__(
        out self,
        run: ChunkRun,
        verify_crc: Bool,
        max_row_bytes: Int,
        bpp: Int,
        expected_raw: Int,
        max_bytes: Int,
    ) raises:
        if run.is_empty():
            raise Error("UnexpectedEof")
        var max_stride = max_row_bytes + 1
        check_reserve(max_stride, max_bytes)
        check_reserve(max_row_bytes, max_bytes)
        check_reserve(max_row_bytes, max_bytes)
        self.cursor = ChunkCursor(run, verify_crc)
        self.cur_start = 0
        self.cur_end = 0
        self.inflater = ZlibInflater(expected_raw)
        self.raw_row = List[UInt8](length=max_stride, fill=0)
        self.prev_row = List[UInt8](length=max_row_bytes, fill=0)
        self.cur_row = List[UInt8](length=max_row_bytes, fill=0)
        self.bpp = bpp
        self.max_bytes = max_bytes
        self.has_prev = False
        self.verified_end = False

    def current_chunk(mut self, bytes: List[UInt8]) raises:
        if self.cur_start == self.cur_end:
            var r = self.cursor.next_payload_range(bytes)
            if r.found:
                self.cur_start = r.start
                self.cur_end = r.end

    def reset_pass(mut self):
        for i in range(len(self.prev_row)):
            self.prev_row[i] = 0
        self.has_prev = False

    def read_row(mut self, bytes: List[UInt8], stride: Int) raises:
        """Inflates exactly `stride` filtered scanline bytes into `raw_row`."""
        var filled = 0
        while filled < stride:
            self.current_chunk(bytes)
            var p_consumed: Int
            var p_written: Int
            try:
                var p = self.inflater.decompress(
                    bytes, self.cur_start, self.cur_end, self.raw_row, filled, stride
                )
                p_consumed = p.consumed
                p_written = p.written
            except e:
                raise map_deflate_err(e, self.max_bytes)
            self.cur_start += p_consumed
            filled += p_written
            if filled < stride and p_consumed == 0 and p_written == 0:
                raise Error("UnexpectedEof")

    def read_unfiltered(mut self, bytes: List[UInt8], row_bytes: Int) raises:
        """Inflates and unfilters one scanline; the result is `prev_row[:row_bytes]`."""
        var stride = row_bytes + 1
        self.read_row(bytes, stride)
        var filter = Int(self.raw_row[0])
        var raw = rptr(self.raw_row)
        unfilter_row(
            filter,
            self.bpp,
            rptr(self.prev_row),
            self.has_prev,
            raw.unsafe_offset(1),
            rptr(self.cur_row),
            row_bytes,
        )
        swap(self.prev_row, self.cur_row)
        self.has_prev = True

    def current_row(self) -> Ptr:
        return rptr(self.prev_row)

    def verify_zlib_end(mut self, bytes: List[UInt8]) raises:
        if self.verified_end:
            return
        while not self.inflater.is_done():
            self.current_chunk(bytes)
            var p_consumed: Int
            var p_done: Bool
            try:
                var p = self.inflater.decompress(
                    bytes, self.cur_start, self.cur_end, self.raw_row, 0, 0
                )
                p_consumed = p.consumed
                p_done = p.done
            except e:
                raise map_deflate_err(e, self.max_bytes)
            self.cur_start += p_consumed
            if (not p_done) and p_consumed == 0:
                raise Error("UnexpectedEof")
        if (
            self.cur_start < self.cur_end
            or self.inflater.buffered_input() > 0
            or self.cursor.drain_and_has_more(bytes)
        ):
            raise Error("TrailingData")
        self.verified_end = True


struct PngStreamReader(Copyable):
    """Incremental row-by-row decoder for non-interlaced PNG images; owns a copy of the bytes."""

    var bytes: List[UInt8]
    var info: PngInfo
    var pump: ZlibRowPump
    var ctx_straight: PixelCtx
    var ctx_premul: PixelCtx
    var row_bytes: Int
    var next_y: Int
    var failed: Optional[String]

    def __init__(out self, var bytes: List[UInt8], limits: DecodeLimits) raises:
        var scratch = InflateScratch()
        var parsed = parse_png(bytes, limits, scratch, ParseMode.Stream)
        var idat_run = parsed.idat_run
        var info = parsed.info.copy()
        if info.interlaced():
            raise Error("UnsupportedFormat")
        if idat_run.is_empty():
            raise Error("UnexpectedEof")
        var header = info.header()
        var w = header.width
        var h = header.height
        var row_bytes_i = header.row_bytes(w)
        if row_bytes_i < 0:
            raise err_memory(-1, limits.max_bytes)
        var row_bytes = limits.check_bytes(row_bytes_i)
        _ = limits.check_bytes(row_bytes_i + 1)
        var expected_raw = header.filtered_bytes(w, h)
        if expected_raw < 0:
            raise err_memory(-1, limits.max_bytes)
        var pal_s = PaletteLut.from_info(info, AlphaMode.Straight)
        var pal_p = PaletteLut.from_info(info, AlphaMode.Premultiplied)
        var trns = info.trns.copy()
        self.ctx_straight = PixelCtx(info.color_type, info.bit_depth, trns, pal_s, AlphaMode.Straight)
        self.ctx_premul = PixelCtx(info.color_type, info.bit_depth, trns, pal_p, AlphaMode.Premultiplied)
        self.pump = ZlibRowPump(
            idat_run, True, row_bytes, header.filter_bpp(), expected_raw, limits.max_bytes
        )
        self.row_bytes = row_bytes
        self.next_y = 0
        self.failed = None
        self.info = info^
        self.bytes = bytes^

    def raw_row_bytes(self) -> Int:
        return self.row_bytes

    def _unfilter_next_row(mut self) raises -> Bool:
        var height = self.info.height
        if self.next_y >= height:
            return False
        self.pump.read_unfiltered(self.bytes, self.row_bytes)
        if self.next_y + 1 == height:
            self.pump.verify_zlib_end(self.bytes)
        return True

    def next_row_rgba8(mut self, alpha: AlphaMode, mut out: List[UInt8]) raises -> Bool:
        """Decodes the next scanline into `out` (`width * 4` bytes); `False` once all rows are read."""
        var expected = self.info.width * 4
        if len(out) != expected:
            raise err_buffer_length(expected, len(out))
        if self.failed:
            raise Error(self.failed.value())
        try:
            if not self._unfilter_next_row():
                return False
            if alpha == AlphaMode.Straight:
                expand_row_rgba8(self.ctx_straight, self.info.width, self.pump.current_row(), rptr(out))
            else:
                expand_row_rgba8(self.ctx_premul, self.info.width, self.pump.current_row(), rptr(out))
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
            expand_row_rgb8(self.ctx_straight, self.info.width, self.pump.current_row(), rptr(out))
            self.next_y += 1
            return True
        except e:
            self.failed = Optional[String](String(e))
            raise e^

    def next_row_raw(mut self, mut out: List[UInt8]) raises -> Bool:
        """Copies the next unfiltered native scanline into `out` (Rust returns a borrowed slice)."""
        if self.failed:
            raise Error(self.failed.value())
        try:
            if not self._unfilter_next_row():
                return False
            var cur = self.pump.current_row()
            out.clear()
            for i in range(self.row_bytes):
                out.append(cur[unsafe_offset=i])
            self.next_y += 1
            return True
        except e:
            self.failed = Optional[String](String(e))
            raise e^
