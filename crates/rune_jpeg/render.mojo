# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/render.rs, color.rs (fused YCbCr)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MCU-row rolling strip pool, fused 4:2:x YCbCr conversion and row sinks.

Deviations: `RowSink` is a struct (no closures): pixels are always written into `out` at
`y * row_stride`; a `Callback` sink additionally counts delivered rows and can fail at a chosen row
index (emulating a callback returning `Err`). The Rust tiled `append_*` helpers are not needed
because rows are written straight into `out`; the Rust `RowScratch` allocation is replaced by the
byte-limit check in `check_row_scratch`.
"""

from rune_jpeg.color import (
    OutputFormat,
    UpsampleFilter,
    clamp_u8,
    convert_row,
    copy_bytes,
    upsample_row_integer,
    vertical_pair_integer,
)
from rune_jpeg.error import DecodeLimits
from rune_jpeg.huffman import BitReader, HuffmanTable, lookup_table
from rune_jpeg.idct import idct_8x8, idct_dc_only
from rune_jpeg.info import ColorSpace, FrameHeader, MAX_COMPONENTS, ScanHeader
from rune_jpeg.scan import RestartState, decode_block_sequential


struct RowSink(Copyable):
    var out: List[UInt8]
    var is_callback: Bool
    var delivered: Int
    var fail_at: Int  # callback returns Err when asked for row `fail_at`; -1 = never
    var fail_text: String

    def __init__(out self, is_callback: Bool = False, fail_at: Int = -1, fail_text: String = ""):
        self.out = List[UInt8]()
        self.is_callback = is_callback
        self.delivered = 0
        self.fail_at = fail_at
        self.fail_text = fail_text

    def row_done(mut self) raises:
        """Called after the next scanline has been written to `out`."""
        if self.is_callback:
            var idx = self.delivered
            self.delivered += 1
            if idx == self.fail_at:
                raise Error(self.fail_text)


struct StripBuffers(Copyable):
    var planes: List[List[UInt8]]
    var strides: List[Int]
    var heights: List[Int]

    def __init__(out self, frame: FrameHeader):
        self.planes = List[List[UInt8]]()
        self.strides = List[Int]()
        self.heights = List[Int]()
        for i in range(frame.num_components):
            var c = frame.components[i]
            var stride = frame.mcus_x * c.h_samp * 8
            var height = c.v_samp * 8
            self.planes.append(List[UInt8](length=stride * height, fill=0))
            self.strides.append(stride)
            self.heights.append(height)


def check_row_scratch(dst: RowSink, row_stride: Int, limits: DecodeLimits) raises:
    """Rust allocates a `row_stride`-byte row buffer for callback sinks whose rows do not fit
    the 256-byte stack tile; the byte limit is checked here instead of allocating."""
    if dst.is_callback and row_stride > 64 * 4:
        _ = limits.check_bytes(row_stride)


def check_strip_pool_bytes(frame: FrameHeader, filter: UpsampleFilter, limits: DecodeLimits) raises:
    var strip_bytes = 0
    var stride_bytes = 0
    for i in range(frame.num_components):
        var c = frame.components[i]
        var stride = frame.mcus_x * c.h_samp * 8
        strip_bytes += stride * (c.v_samp * 8)
        stride_bytes += stride
    var need_neighbor = filter == UpsampleFilter.Triangle and frame.max_v > 1
    var prev_bytes = stride_bytes if need_neighbor else 0
    var scratch_count = 0
    for i in range(frame.num_components):
        var c = frame.components[i]
        if c.h_samp < frame.max_h or c.v_samp < frame.max_v:
            scratch_count += 1
    var scratch_bytes = frame.width * scratch_count
    var strips_needed = 2 if (need_neighbor and frame.mcus_y > 1) else 1
    var pool_bytes = strip_bytes * strips_needed + prev_bytes + scratch_bytes
    _ = limits.check_bytes(pool_bytes)


def idct_block(
    cbuf: List[Int16],
    off: Int,
    quant: List[UInt16],
    mut plane: List[UInt8],
    doff: Int,
    stride: Int,
    mut ws: List[Int32],
):
    var ac_zero = True
    for k in range(1, 64):
        if cbuf[off + k] != 0:
            ac_zero = False
            break
    if ac_zero:
        idct_dc_only(cbuf[off], quant[0], plane, doff, stride)
    else:
        idct_8x8(cbuf, off, quant, plane, doff, stride, ws)


def idct_mcu_row_from_coeffs(
    frame: FrameHeader,
    coeffs: List[List[Int16]],
    quants: List[List[UInt16]],
    my: Int,
    mut strip: StripBuffers,
    mut ws: List[Int32],
):
    for i in range(frame.num_components):
        var c = frame.components[i]
        var pbx = frame.padded_blocks(i)[0]
        var stride = strip.strides[i]
        for vy in range(c.v_samp):
            var by = my * c.v_samp + vy
            for bx in range(frame.mcus_x * c.h_samp):
                var off = (by * pbx + bx) * 64
                idct_block(coeffs[i], off, quants[i], strip.planes[i], (vy * 8) * stride + bx * 8, stride, ws)


struct StripFiller[mut: Bool, //, origin: Origin[mut=mut]](Copyable):
    """Strip producer: `mode 0` decodes a sequential scan from the bitstream, `mode 1` runs the
    IDCT over buffered coefficients."""

    var mode: Int
    var coeffs: List[List[Int16]]
    var quants: List[List[UInt16]]
    var br: BitReader[Self.origin]
    var scan: ScanHeader
    var dc_huff: List[HuffmanTable]
    var ac_huff: List[HuffmanTable]
    var dc_preds: List[Int32]
    var eob_run: Int
    var restart: RestartState
    var total_mcus: Int
    var seen: Int
    var coeff: List[Int16]
    var ws: List[Int32]

    def __init__(out self, ref [Self.origin] data: List[UInt8]):
        self.mode = 1
        self.coeffs = List[List[Int16]]()
        self.quants = List[List[UInt16]]()
        self.br = BitReader[Self.origin](data, 0)
        self.scan = ScanHeader()
        self.dc_huff = List[HuffmanTable]()
        self.ac_huff = List[HuffmanTable]()
        self.dc_preds = List[Int32](length=MAX_COMPONENTS, fill=0)
        self.eob_run = 0
        self.restart = RestartState(0)
        self.total_mcus = 0
        self.seen = 0
        self.coeff = List[Int16](length=64, fill=0)
        self.ws = List[Int32](length=64, fill=0)

    def fill(mut self, frame: FrameHeader, my: Int, mut strip: StripBuffers) raises:
        if self.mode == 1:
            idct_mcu_row_from_coeffs(frame, self.coeffs, self.quants, my, strip, self.ws)
            return
        # decode_mcu_row_into_strip
        for mx in range(frame.mcus_x):
            for si in range(self.scan.num_components):
                var sc = self.scan.components[si]
                var comp = frame.components[sc.comp_idx]
                var stride = strip.strides[sc.comp_idx]
                lookup_table(self.dc_huff, sc.dc_table, False)
                lookup_table(self.ac_huff, sc.ac_table, True)
                for vy in range(comp.v_samp):
                    for hx in range(comp.h_samp):
                        var dc_only = decode_block_sequential(
                            self.br,
                            self.dc_huff[sc.dc_table],
                            self.ac_huff[sc.ac_table],
                            self.dc_preds[sc.comp_idx],
                            self.coeff,
                            0,
                        )
                        var x = (mx * comp.h_samp + hx) * 8
                        var y = vy * 8
                        if dc_only:
                            idct_dc_only(self.coeff[0], self.quants[sc.comp_idx][0], strip.planes[sc.comp_idx], y * stride + x, stride)
                        else:
                            idct_8x8(self.coeff, 0, self.quants[sc.comp_idx], strip.planes[sc.comp_idx], y * stride + x, stride, self.ws)
                            for k in range(64):
                                self.coeff[k] = 0
            self.seen += 1
            self.restart.step_if_due(self.br, self.dc_preds, self.eob_run, self.seen < self.total_mcus)


# ---- fused 2x-horizontal YCbCr -> RGB(A) ------------------------------------------------------

comptime FUSED_NEAREST: Int = 0
comptime FUSED_H2V1: Int = 1
comptime FUSED_H2V2: Int = 2


struct FusedCfg(Copyable, ImplicitlyCopyable):
    var has: Bool
    var mode: Int
    var ry: Int
    var rgba: Bool

    def __init__(out self):
        self.has = False
        self.mode = 0
        self.ry = 1
        self.rgba = False

    def __init__(out self, mode: Int, ry: Int, rgba: Bool):
        self.has = True
        self.mode = mode
        self.ry = ry
        self.rgba = rgba


def fused_ycbcr_config(
    frame: FrameHeader, color_space: ColorSpace, format: OutputFormat, filter: UpsampleFilter
) -> FusedCfg:
    if color_space != ColorSpace.YCbCr or frame.num_components != 3:
        return FusedCfg()
    var rgba: Bool
    if format == OutputFormat.Rgba8:
        rgba = True
    elif format == OutputFormat.Rgb8:
        rgba = False
    else:
        return FusedCfg()
    var y = frame.components[0]
    var cb = frame.components[1]
    var cr = frame.components[2]
    if (
        y.h_samp != frame.max_h
        or y.v_samp != frame.max_v
        or cb.h_samp != cr.h_samp
        or cb.v_samp != cr.v_samp
        or cb.h_samp * 2 != frame.max_h
    ):
        return FusedCfg()
    var ry: Int
    if cb.v_samp == frame.max_v:
        ry = 1
    elif cb.v_samp * 2 == frame.max_v:
        ry = 2
    else:
        return FusedCfg()
    var mode: Int
    if filter == UpsampleFilter.Nearest:
        mode = FUSED_NEAREST
    elif ry == 1:
        mode = FUSED_H2V1
    else:
        mode = FUSED_H2V2
    return FusedCfg(mode, ry, rgba)


@always_inline
def chroma_deltas(cb_in: Int, cr_in: Int) -> Tuple[Int, Int, Int]:
    var cb = cb_in - 128
    var cr = cr_in - 128
    return (
        (91881 * cr + 32768) >> 16,
        (-22554 * cb - 46802 * cr + 32768) >> 16,
        (116130 * cb + 32768) >> 16,
    )


@always_inline
def store_delta[alpha: Bool](mut dst: List[UInt8], o: Int, y: Int, d: Tuple[Int, Int, Int]):
    dst[o] = UInt8(clamp_u8(y + d[0]))
    dst[o + 1] = UInt8(clamp_u8(y + d[1]))
    dst[o + 2] = UInt8(clamp_u8(y + d[2]))
    comptime if alpha:
        dst[o + 3] = 255


@always_inline
def store_ycbcr[alpha: Bool](mut dst: List[UInt8], o: Int, y: Int, cb: Int, cr: Int):
    store_delta[alpha](dst, o, y, chroma_deltas(cb, cr))


def convert_h2_nearest[alpha: Bool](
    y: List[UInt8], yo: Int, cb_cur: List[UInt8], cco: Int, cr_cur: List[UInt8], rco: Int,
    xs: Int, cw: Int, mut dst: List[UInt8], doff: Int,
):
    comptime bpp = 4 if alpha else 3
    var cs = xs // 2
    var pairs = cw // 2
    var ce = cs + pairs
    for k in range(pairs):
        var d = chroma_deltas(Int(cb_cur[cco + cs + k]), Int(cr_cur[rco + cs + k]))
        store_delta[alpha](dst, doff + k * 2 * bpp, Int(y[yo + xs + k * 2]), d)
        store_delta[alpha](dst, doff + k * 2 * bpp + bpp, Int(y[yo + xs + k * 2 + 1]), d)
    if cw & 1 == 1:
        var d = chroma_deltas(Int(cb_cur[cco + ce]), Int(cr_cur[rco + ce]))
        store_delta[alpha](dst, doff + pairs * 2 * bpp, Int(y[yo + xs + cw - 1]), d)


@always_inline
def h2_tap[vert: Bool](c: List[UInt8], co: Int, n: List[UInt8], no: Int, i: Int) -> Int:
    comptime if vert:
        return Int(c[co + i]) * 3 + Int(n[no + i])
    else:
        return Int(c[co + i])


@always_inline
def h2_emit[alpha: Bool](
    mut dst: List[UInt8], o: Int, y0: Int, y1: Int,
    cbp: Int, cbm: Int, cbn: Int, crp: Int, crm: Int, crn: Int,
    b0: Int, b1: Int, shift: Int,
):
    comptime bpp = 4 if alpha else 3
    var cb0 = (cbm * 3 + cbp + b0) >> shift
    var cr0 = (crm * 3 + crp + b0) >> shift
    var cb1 = (cbm * 3 + cbn + b1) >> shift
    var cr1 = (crm * 3 + crn + b1) >> shift
    store_ycbcr[alpha](dst, o, y0, cb0, cr0)
    store_ycbcr[alpha](dst, o + bpp, y1, cb1, cr1)


def convert_h2_tri[alpha: Bool, vert: Bool](
    y: List[UInt8], yo: Int,
    cb_c: List[UInt8], cco: Int, cb_n: List[UInt8], cbn_o: Int,
    cr_c: List[UInt8], rco: Int, cr_n: List[UInt8], crn_o: Int,
    comp_w: Int, xs: Int, cw: Int, mut dst: List[UInt8], doff: Int,
):
    """`cb_n`/`cr_n` are only read when `vert` (otherwise the current rows are used)."""
    comptime bpp = 4 if alpha else 3
    var shift = 4 if vert else 2
    var b0 = 8 if vert else 1
    var b1 = 7 if vert else 2
    if comp_w == 1:
        var cb = (h2_tap[vert](cb_c, cco, cb_n, cbn_o, 0) * 4 + b0) >> shift
        var cr = (h2_tap[vert](cr_c, rco, cr_n, crn_o, 0) * 4 + b0) >> shift
        var d = chroma_deltas(cb, cr)
        for k in range(cw):
            store_delta[alpha](dst, doff + k * bpp, Int(y[yo + xs + k]), d)
        return
    var last = comp_w - 1
    var cs = xs // 2
    var pairs = cw // 2
    var ce = cs + pairs
    if cs == 0 and pairs > 0:
        var cb0 = h2_tap[vert](cb_c, cco, cb_n, cbn_o, 0)
        var cr0 = h2_tap[vert](cr_c, rco, cr_n, crn_o, 0)
        h2_emit[alpha](
            dst, doff, Int(y[yo]), Int(y[yo + 1]),
            cb0, cb0, h2_tap[vert](cb_c, cco, cb_n, cbn_o, 1),
            cr0, cr0, h2_tap[vert](cr_c, rco, cr_n, crn_o, 1),
            b0, b1, shift,
        )
    var is_ = max(cs, 1)
    var ie = min(ce, last)
    if is_ < ie:
        var cbp = h2_tap[vert](cb_c, cco, cb_n, cbn_o, is_ - 1)
        var cbm = h2_tap[vert](cb_c, cco, cb_n, cbn_o, is_)
        var crp = h2_tap[vert](cr_c, rco, cr_n, crn_o, is_ - 1)
        var crm = h2_tap[vert](cr_c, rco, cr_n, crn_o, is_)
        for i in range(is_, ie):
            var cbv = h2_tap[vert](cb_c, cco, cb_n, cbn_o, i + 1)
            var crv = h2_tap[vert](cr_c, rco, cr_n, crn_o, i + 1)
            h2_emit[alpha](
                dst, doff + (i - cs) * 2 * bpp, Int(y[yo + i * 2]), Int(y[yo + i * 2 + 1]),
                cbp, cbm, cbv, crp, crm, crv, b0, b1, shift,
            )
            cbp = cbm
            cbm = cbv
            crp = crm
            crm = crv
    if ce == comp_w and pairs > 0:
        var cbp = h2_tap[vert](cb_c, cco, cb_n, cbn_o, last - 1)
        var cbl = h2_tap[vert](cb_c, cco, cb_n, cbn_o, last)
        var crp = h2_tap[vert](cr_c, rco, cr_n, crn_o, last - 1)
        var crl = h2_tap[vert](cr_c, rco, cr_n, crn_o, last)
        h2_emit[alpha](
            dst, doff + (last - cs) * 2 * bpp, Int(y[yo + last * 2]), Int(y[yo + last * 2 + 1]),
            cbp, cbl, cbl, crp, crl, crl, b0, b1, shift,
        )
    if cw & 1 == 1:
        var l = max(ce - 1, 0)
        var cb = (h2_tap[vert](cb_c, cco, cb_n, cbn_o, ce) * 3 + h2_tap[vert](cb_c, cco, cb_n, cbn_o, l) + b0) >> shift
        var cr = (h2_tap[vert](cr_c, rco, cr_n, crn_o, ce) * 3 + h2_tap[vert](cr_c, rco, cr_n, crn_o, l) + b0) >> shift
        store_ycbcr[alpha](dst, doff + pairs * 2 * bpp, Int(y[yo + xs + cw - 1]), cb, cr)


def convert_ycbcr_h2_row(
    mode: Int, rgba: Bool,
    y: List[UInt8], yo: Int,
    cb_c: List[UInt8], cco: Int, cb_n: List[UInt8], cbn_o: Int,
    cr_c: List[UInt8], rco: Int, cr_n: List[UInt8], crn_o: Int,
    comp_w: Int, w: Int, mut dst: List[UInt8], doff: Int,
):
    """Fuses 4:2:0/4:2:2 chroma upsampling and YCbCr -> RGBA8/RGB8 conversion into `dst`."""
    if w == 0:
        return
    if mode == FUSED_NEAREST:
        if rgba:
            convert_h2_nearest[True](y, yo, cb_c, cco, cr_c, rco, 0, w, dst, doff)
        else:
            convert_h2_nearest[False](y, yo, cb_c, cco, cr_c, rco, 0, w, dst, doff)
    elif mode == FUSED_H2V2:
        if rgba:
            convert_h2_tri[True, True](y, yo, cb_c, cco, cb_n, cbn_o, cr_c, rco, cr_n, crn_o, comp_w, 0, w, dst, doff)
        else:
            convert_h2_tri[False, True](y, yo, cb_c, cco, cb_n, cbn_o, cr_c, rco, cr_n, crn_o, comp_w, 0, w, dst, doff)
    else:
        if rgba:
            convert_h2_tri[True, False](y, yo, cb_c, cco, cb_n, cbn_o, cr_c, rco, cr_n, crn_o, comp_w, 0, w, dst, doff)
        else:
            convert_h2_tri[False, False](y, yo, cb_c, cco, cb_n, cbn_o, cr_c, rco, cr_n, crn_o, comp_w, 0, w, dst, doff)


def emit_mcu_row_fused(
    frame: FrameHeader,
    cfg: FusedCfg,
    my: Int,
    y0: Int,
    y1: Int,
    row_stride: Int,
    has_prev: Bool,
    prev_last: List[List[UInt8]],
    cur: StripBuffers,
    has_next: Bool,
    nxt: StripBuffers,
    mut dst: RowSink,
) raises:
    var w = frame.width
    var strip_h = cur.heights[1]
    var cs1 = frame.comp_size(1)
    var comp_w = cs1[0]
    var comp_h = cs1[1]
    var base_cy = my * strip_h
    for y in range(y0, y1):
        var pair = vertical_pair_integer(y, cfg.ry, comp_h)
        var cy = pair[0]
        var near_cy = pair[1]
        var yo = (y - y0) * cur.strides[0]
        var cbo = (cy - base_cy) * cur.strides[1]
        var cro = (cy - base_cy) * cur.strides[2]
        if cfg.mode != FUSED_H2V2 or near_cy == cy:
            convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, cur.planes[1], cbo, cur.planes[2], cro, cur.planes[2], cro, comp_w, w, dst.out, y * row_stride)
        elif near_cy < base_cy:
            if has_prev:
                convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, prev_last[1], 0, cur.planes[2], cro, prev_last[2], 0, comp_w, w, dst.out, y * row_stride)
            else:
                convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, cur.planes[1], cbo, cur.planes[2], cro, cur.planes[2], cro, comp_w, w, dst.out, y * row_stride)
        elif near_cy >= base_cy + strip_h:
            if has_next:
                convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, nxt.planes[1], 0, cur.planes[2], cro, nxt.planes[2], 0, comp_w, w, dst.out, y * row_stride)
            else:
                convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, cur.planes[1], cbo, cur.planes[2], cro, cur.planes[2], cro, comp_w, w, dst.out, y * row_stride)
        else:
            var nbo = (near_cy - base_cy) * cur.strides[1]
            var nro = (near_cy - base_cy) * cur.strides[2]
            convert_ycbcr_h2_row(cfg.mode, cfg.rgba, cur.planes[0], yo, cur.planes[1], cbo, cur.planes[1], nbo, cur.planes[2], cro, cur.planes[2], nro, comp_w, w, dst.out, y * row_stride)
        dst.row_done()


def emit_mcu_row(
    frame: FrameHeader,
    color_space: ColorSpace,
    format: OutputFormat,
    filter: UpsampleFilter,
    cfg: FusedCfg,
    my: Int,
    has_prev: Bool,
    prev_last: List[List[UInt8]],
    cur: StripBuffers,
    has_next: Bool,
    nxt: StripBuffers,
    mut rows: List[List[UInt8]],
    mut dst: RowSink,
) raises:
    var w = frame.width
    var h = frame.height
    var mcu_h = frame.max_v * 8
    var y0 = my * mcu_h
    var y1 = min(y0 + mcu_h, h)
    var bpp = format.channels(color_space)
    var row_stride = w * bpp
    if cfg.has:
        emit_mcu_row_fused(frame, cfg, my, y0, y1, row_stride, has_prev, prev_last, cur, has_next, nxt, dst)
        return
    for y in range(y0, y1):
        for i in range(frame.num_components):
            var c = frame.components[i]
            var rx = frame.max_h // c.h_samp
            var ry = frame.max_v // c.v_samp
            var strip_h = cur.heights[i]
            var cs = frame.comp_size(i)
            var pair = vertical_pair_integer(y, ry, cs[1])
            var cy = pair[0]
            var near_cy = pair[1]
            var base_cy = my * strip_h
            var local_cy = cy - base_cy
            var stride = cur.strides[i]
            if rx == 1 and (ry == 1 or filter == UpsampleFilter.Nearest):
                var co = local_cy * stride
                copy_bytes(cur.planes[i], co, rows[i], 0, w)
                continue
            if near_cy < base_cy and has_prev:
                upsample_row_integer(cur.planes[i], local_cy * stride, prev_last[i], 0, cs[0], w, rx, ry, y, filter, rows[i])
            elif near_cy >= base_cy + strip_h and has_next:
                upsample_row_integer(cur.planes[i], local_cy * stride, nxt.planes[i], 0, cs[0], w, rx, ry, y, filter, rows[i])
            elif near_cy < base_cy or near_cy >= base_cy + strip_h:
                upsample_row_integer(cur.planes[i], local_cy * stride, cur.planes[i], local_cy * stride, cs[0], w, rx, ry, y, filter, rows[i])
            else:
                upsample_row_integer(cur.planes[i], local_cy * stride, cur.planes[i], (near_cy - base_cy) * stride, cs[0], w, rx, ry, y, filter, rows[i])
        convert_row(color_space, format, rows, w, dst.out, y * row_stride)
        dst.row_done()


def run_rolling_strips(
    frame: FrameHeader,
    color_space: ColorSpace,
    format: OutputFormat,
    filter: UpsampleFilter,
    limits: DecodeLimits,
    mut dst: RowSink,
    mut filler: StripFiller[_],
) raises:
    var w = frame.width
    var need_neighbor = filter == UpsampleFilter.Triangle and frame.max_v > 1
    var cfg = FusedCfg()
    if not dst.is_callback:
        cfg = fused_ycbcr_config(frame, color_space, format, filter)
    check_strip_pool_bytes(frame, filter, limits)

    var strips = List[StripBuffers]()
    strips.append(StripBuffers(frame))
    var two = need_neighbor and frame.mcus_y > 1
    if two:
        strips.append(StripBuffers(frame))
    var cur_i = 0
    var nxt_i = 1 if two else 0
    var prev_last = List[List[UInt8]]()
    for i in range(MAX_COMPONENTS):
        if two and i < frame.num_components:
            prev_last.append(List[UInt8](length=strips[0].strides[i], fill=0))
        else:
            prev_last.append(List[UInt8]())
    var rows = List[List[UInt8]]()
    for _ in range(MAX_COMPONENTS):
        rows.append(List[UInt8](length=w, fill=0))

    check_row_scratch(dst, w * format.channels(color_space), limits)
    filler.fill(frame, 0, strips[cur_i])
    for my in range(frame.mcus_y):
        var has_next = my + 1 < frame.mcus_y
        if has_next and two:
            filler.fill(frame, my + 1, strips[nxt_i])
        var has_prev = my > 0 and need_neighbor
        # `next` is only available when the two-strip pool exists.
        var nx = nxt_i if (has_next and two) else cur_i
        emit_mcu_row(
            frame, color_space, format, filter, cfg, my, has_prev, prev_last,
            strips[cur_i], has_next and two, strips[nx], rows, dst,
        )
        if has_next:
            if two:
                for i in range(frame.num_components):
                    var last_r = strips[cur_i].heights[i] - 1
                    var stride = strips[cur_i].strides[i]
                    for x in range(stride):
                        prev_last[i][x] = strips[cur_i].planes[i][last_r * stride + x]
                var t = cur_i
                cur_i = nxt_i
                nxt_i = t
            else:
                filler.fill(frame, my + 1, strips[cur_i])
