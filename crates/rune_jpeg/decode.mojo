# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/decode.rs, render.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Top-level JPEG decode entry points.

Deviations from the Rust API (output and errors match; see jpeg/ golden):
- No closures: `RowSink` (render.mojo) is a struct. `decode_rgb8_rows` returns the rows delivered
  before completion or failure; `fail_at_row >= 0` emulates a callback returning `Err(fail_text)`
  when asked for that row.
- `dst_len >= 0` on `decode` mimics the `*_into` entry points: the length is validated and metadata
  is not collected (there is no borrowed destination).
- Non-uniform sampling factors (`render_coeffs_general`) use the rolling 8-row band cache as in
  Rust; the output is identical.
"""

from rune_jpeg.color import (
    OutputFormat,
    UpsampleFilter,
    convert_row,
    convert_row_at,
    copy_bytes,
    general_vertical_tap,
    sample_general_row,
)
from rune_jpeg.error import DecodeLimits, err_memory
from rune_jpeg.idct import idct_8x8, idct_dc_only
from rune_jpeg.info import (
    ColorSpace,
    Encoding,
    FrameHeader,
    JpegInfo,
    MAX_COMPONENTS,
    ScanHeader,
    infer_color_space,
)
from rune_jpeg.markers import DecoderState, NextSection, consume_soi, parse_until_scan
from rune_jpeg.scan import RestartState, decode_block_sequential, decode_scan_into_coeffs
from rune_jpeg.huffman import BitReader, lookup_table
from rune_jpeg.render import (
    RowSink,
    StripBuffers,
    StripFiller,
    check_row_scratch,
    check_strip_pool_bytes,
    idct_block,
    run_rolling_strips,
)


@fieldwise_init
struct DecodeOptions(Copyable, ImplicitlyCopyable):
    var limits: DecodeLimits
    var upsample: UpsampleFilter

    @staticmethod
    def new(limits: DecodeLimits) -> Self:
        return Self(limits, UpsampleFilter.Triangle)


struct DecodedJpeg(Copyable):
    var info: JpegInfo
    var pixels: List[UInt8]

    def __init__(out self):
        self.info = JpegInfo()
        self.pixels = List[UInt8]()


def decode_info(bytes: List[UInt8], limits: DecodeLimits) raises -> JpegInfo:
    var pos = consume_soi(bytes)
    var state = DecoderState(limits, True)
    _ = parse_until_scan(bytes, pos, -1, state)
    return state.build_info(bytes)


struct Prepared(Copyable):
    var state: DecoderState
    var color_space: ColorSpace
    var first_scan: ScanHeader
    var data_start: Int
    var out_len: Int

    def __init__(out self, var state: DecoderState, color_space: ColorSpace, var first_scan: ScanHeader, data_start: Int, out_len: Int):
        self.state = state^
        self.color_space = color_space
        self.first_scan = first_scan^
        self.data_start = data_start
        self.out_len = out_len


def prepare_decode(
    bytes: List[UInt8], limits: DecodeLimits, format: OutputFormat, collect_metadata: Bool
) raises -> Prepared:
    var pos = consume_soi(bytes)
    var state = DecoderState(limits, collect_metadata)
    var sec = parse_until_scan(bytes, pos, -1, state)
    if not sec.is_scan:
        if not state.has_frame:
            raise Error("MissingFrameHeader")
        raise Error("MissingScanData")
    if limits.max_scans == 0:
        raise Error("TooManyScans { max: 0 }")
    if not state.has_frame:
        raise Error("MissingFrameHeader")
    var color_space = infer_color_space(state.frame, state.has_jfif, state.has_adobe, state.adobe_transform)
    var out_len = limits.check_image_bytes(
        state.frame.width, state.frame.height, format.channels(color_space)
    )
    var first = sec.header.copy()
    return Prepared(state^, color_space, first^, sec.data_start, out_len)


def check_min_scan_bytes(
    bytes: List[UInt8], data_start: Int, frame: FrameHeader, scan: ScanHeader
) raises:
    var rem_bytes = len(bytes) - data_start - 2
    if rem_bytes < 0:
        raise Error("UnexpectedEof")
    var blocks: Int
    if scan.num_components == 1:
        var b = frame.comp_blocks(scan.components[0].comp_idx)
        blocks = b[0] * b[1]
    else:
        var mcu_blocks = 0
        for si in range(scan.num_components):
            var c = frame.components[scan.components[si].comp_idx]
            mcu_blocks += c.h_samp * c.v_samp
        blocks = frame.mcus_x * frame.mcus_y * mcu_blocks
    var min_bits: Int
    if frame.encoding != Encoding.Progressive:
        min_bits = blocks * 2
    elif scan.ss == 0:
        min_bits = blocks
    else:
        min_bits = (blocks + 32766) // 32767
    if rem_bytes < (min_bits + 7) // 8:
        raise Error("UnexpectedEof")


def collect_quants(frame: FrameHeader, state: DecoderState) raises -> List[List[UInt16]]:
    var out = List[List[UInt16]]()
    for i in range(frame.num_components):
        var qid = frame.components[i].quant_table
        if not state.quant_has[qid]:
            raise Error("MissingQuantTable(" + String(qid) + ")")
        out.append(state.quant[qid].copy())
    return out^


def expect_eoi(
    bytes: List[UInt8], pos_in: Int, next_marker: Int, mut state: DecoderState, max_scans: Int
) raises:
    var pos = pos_in
    var sec = parse_until_scan(bytes, pos, next_marker, state)
    if not sec.is_scan:
        return
    if max_scans <= 1:
        raise Error("TooManyScans { max: " + String(max_scans) + " }")
    raise Error("InvalidScanHeader")


def validate_and_snapshot_scan(
    frame: FrameHeader,
    scan: ScanHeader,
    state: DecoderState,
    mut snapped: List[Bool],
    mut snapped_quants: List[List[UInt16]],
    mut coeff_al: List[Int],
    mut scanned_mask: Int,
) raises:
    """`coeff_al` holds `MAX_COMPONENTS * 64` entries, `-1` meaning `None`."""
    for si in range(scan.num_components):
        var ci = scan.components[si].comp_idx
        scanned_mask |= 1 << ci
        if not snapped[ci]:
            var qid = frame.components[ci].quant_table
            if not state.quant_has[qid]:
                raise Error("MissingQuantTable(" + String(qid) + ")")
            snapped_quants[ci] = state.quant[qid].copy()
            snapped[ci] = True
        for k in range(scan.ss, scan.se + 1):
            var slot = coeff_al[ci * 64 + k]
            if slot < 0 and scan.ah == 0:
                coeff_al[ci * 64 + k] = scan.al
            elif slot >= 0 and scan.ah > 0 and scan.ah == slot:
                coeff_al[ci * 64 + k] = scan.al
            else:
                raise Error("InvalidScanHeader")


struct RowsResult(Copyable):
    """Result of `decode_rgb8_rows`: the rows delivered (concatenated) and the outcome."""

    var info: JpegInfo
    var rows: List[UInt8]
    var nrows: Int
    var has_err: Bool
    var err: String

    def __init__(out self):
        self.info = JpegInfo()
        self.rows = List[UInt8]()
        self.nrows = 0
        self.has_err = False
        self.err = ""


def decode(
    bytes: List[UInt8],
    options: DecodeOptions,
    format: OutputFormat,
    collect_metadata: Bool = True,
    dst_len: Int = -1,
) raises -> DecodedJpeg:
    """Decodes `bytes` into `format` pixels. `dst_len >= 0` emulates a caller-supplied
    destination buffer (`*_into`): the length is validated and metadata is not collected."""
    var collect = collect_metadata and dst_len < 0
    var prep = prepare_decode(bytes, options.limits, format, collect)
    if dst_len >= 0 and dst_len != prep.out_len:
        raise Error(
            "InvalidBufferLength { expected: "
            + String(prep.out_len)
            + ", actual: "
            + String(dst_len)
            + " }"
        )
    var sink = RowSink()
    decode_body(bytes, prep, options, format, sink, dst_len >= 0)
    var out = DecodedJpeg()
    out.pixels = sink.out.copy()
    out.info = prep.state.build_info(bytes)
    # Keep the color space used to convert `pixels` if trailing APP0/APP14 appeared after SOS.
    out.info.color_space = prep.color_space
    return out^


def decode_rows(
    bytes: List[UInt8],
    options: DecodeOptions,
    format: OutputFormat,
    fail_at_row: Int = -1,
    fail_text: String = "InvalidScanData",
) -> RowsResult:
    """Row-callback decode (Rust `decode_rows`): rows are delivered in order; see module doc."""
    var res = RowsResult()
    var sink = RowSink(True, fail_at_row, fail_text)
    var row_stride = 0
    try:
        var prep = prepare_decode(bytes, options.limits, format, False)
        row_stride = prep.state.frame.width * format.channels(prep.color_space)
        try:
            decode_body(bytes, prep, options, format, sink, False)
            res.info = prep.state.build_info(bytes)
            res.info.color_space = prep.color_space
        except e:
            res.has_err = True
            res.err = String(e)
    except e:
        res.has_err = True
        res.err = String(e)
    res.nrows = sink.delivered
    for i in range(sink.delivered * row_stride):
        res.rows.append(sink.out[i])
    return res^


def decode_rgb8_rows(
    bytes: List[UInt8],
    limits: DecodeLimits,
    fail_at_row: Int = -1,
    fail_text: String = "InvalidScanData",
) -> RowsResult:
    return decode_rows(bytes, DecodeOptions.new(limits), OutputFormat.Rgb8, fail_at_row, fail_text)


def decode_sequential_1x1(
    bytes: List[UInt8],
    data_start: Int,
    frame: FrameHeader,
    scan: ScanHeader,
    quants: List[List[UInt16]],
    state: DecoderState,
    color_space: ColorSpace,
    format: OutputFormat,
    mut dst: RowSink,
) raises -> Tuple[Int, Int]:
    var w = frame.width
    var h = frame.height
    var bpp = format.channels(color_space)
    var row_stride = w * bpp
    var blocks_x = (w + 7) // 8
    var blocks_y = (h + 7) // 8
    var total_mcus = blocks_x * blocks_y

    var br = BitReader(bytes, data_start)
    var dc_preds = List[Int32](length=MAX_COMPONENTS, fill=0)
    var eob_run = 0
    var restart = RestartState(state.restart_interval)
    var coeff = List[Int16](length=64, fill=0)
    var ws = List[Int32](length=64, fill=0)
    var sb = blocks_x * 8  # band stride
    var band = List[List[UInt8]]()
    for i in range(MAX_COMPONENTS):
        band.append(List[UInt8](length=sb * 8 if i < frame.num_components else 8 * 8, fill=0))
    var seen = 0

    for my in range(blocks_y):
        var y0 = my * 8
        var nrows = min(h - y0, 8)
        for mx in range(blocks_x):
            for si in range(scan.num_components):
                var sc = scan.components[si]
                lookup_table(state.dc_huff, sc.dc_table, False)
                lookup_table(state.ac_huff, sc.ac_table, True)
                var dc_only = decode_block_sequential(
                    br, state.dc_huff[sc.dc_table], state.ac_huff[sc.ac_table], dc_preds[sc.comp_idx], coeff, 0
                )
                if dc_only:
                    idct_dc_only(coeff[0], quants[sc.comp_idx][0], band[sc.comp_idx], mx * 8, sb)
                else:
                    idct_8x8(coeff, 0, quants[sc.comp_idx], band[sc.comp_idx], mx * 8, sb, ws)
                    for k in range(64):
                        coeff[k] = 0
            seen += 1
            restart.step_if_due(br, dc_preds, eob_run, seen < total_mcus)
        for r in range(nrows):
            convert_row_at(
                color_space, format,
                band[0], r * sb, band[1], r * sb, band[2], r * sb, band[3], r * sb,
                w, dst.out, (y0 + r) * row_stride,
            )
        for _ in range(nrows):
            dst.row_done()
    return br.finish_scan()


def decode_body(
    bytes: List[UInt8],
    mut prep: Prepared,
    options: DecodeOptions,
    format: OutputFormat,
    mut dst: RowSink,
    is_into: Bool,
) raises:
    var frame = prep.state.frame.copy()
    var first_scan = prep.first_scan.copy()
    var data_start = prep.data_start
    var color_space = prep.color_space
    ref state = prep.state
    var single_scan_seq = (
        frame.encoding != Encoding.Progressive
        and first_scan.num_components == frame.num_components
        and first_scan.ss == 0
        and first_scan.se == 63
        and first_scan.ah == 0
        and first_scan.al == 0
    )
    var bpp = format.channels(color_space)

    if single_scan_seq and (frame.num_components == 1 or (frame.max_h == 1 and frame.max_v == 1)):
        var quants = collect_quants(frame, state)
        check_min_scan_bytes(bytes, data_start, frame, first_scan)
        dst.out = List[UInt8](length=prep.out_len, fill=0)
        if (dst.is_callback or not is_into) and frame.height > 1:
            _ = options.limits.check_bytes(frame.width * bpp * min(frame.height, 8))
        var fin = decode_sequential_1x1(
            bytes, data_start, frame, first_scan, quants, state, color_space, format, dst
        )
        expect_eoi(bytes, fin[1], fin[0], state, options.limits.max_scans)
        return

    if single_scan_seq and frame.has_uniform_divisors():
        var quants = collect_quants(frame, state)
        check_strip_pool_bytes(frame, options.upsample, options.limits)
        check_min_scan_bytes(bytes, data_start, frame, first_scan)
        dst.out = List[UInt8](length=prep.out_len, fill=0)
        var filler = StripFiller(bytes)
        filler.mode = 0
        filler.br = BitReader(bytes, data_start)
        filler.scan = first_scan.copy()
        filler.dc_huff = state.dc_huff.copy()
        filler.ac_huff = state.ac_huff.copy()
        filler.quants = quants^
        filler.restart = RestartState(state.restart_interval)
        filler.total_mcus = frame.mcus_x * frame.mcus_y
        run_rolling_strips(frame, color_space, format, options.upsample, options.limits, dst, filler)
        var fin = filler.br.finish_scan()
        expect_eoi(bytes, fin[1], fin[0], state, options.limits.max_scans)
        return

    var coeffs = List[List[Int16]]()
    var quants = List[List[UInt16]]()
    decode_buffered(bytes, state, first_scan, data_start, frame, options.limits, coeffs, quants)
    dst.out = List[UInt8](length=prep.out_len, fill=0)
    if frame.has_uniform_divisors():
        var filler = StripFiller(bytes)
        filler.mode = 1
        filler.coeffs = coeffs^
        filler.quants = quants^
        run_rolling_strips(frame, color_space, format, options.upsample, options.limits, dst, filler)
    else:
        render_coeffs_general(frame, coeffs, quants, color_space, format, options.upsample, options.limits, dst)


def alloc_coeffs(frame: FrameHeader, mut coeffs: List[List[Int16]]):
    coeffs.clear()
    for i in range(frame.num_components):
        var pb = frame.padded_blocks(i)
        coeffs.append(List[Int16](length=pb[0] * pb[1] * 64, fill=0))


def decode_buffered(
    bytes: List[UInt8],
    mut state: DecoderState,
    first_scan: ScanHeader,
    first_data_start: Int,
    frame: FrameHeader,
    limits: DecodeLimits,
    mut coeffs: List[List[Int16]],
    mut quants: List[List[UInt16]],
) raises:
    var total_coeff_bytes = 0
    for i in range(frame.num_components):
        var pb = frame.padded_blocks(i)
        var nbytes = pb[0] * pb[1] * 64 * 2
        total_coeff_bytes += nbytes
        _ = limits.check_bytes(nbytes)
    _ = limits.check_bytes(total_coeff_bytes)

    var snapped = List[Bool](length=MAX_COMPONENTS, fill=False)
    var snapped_quants = List[List[UInt16]]()
    for _ in range(MAX_COMPONENTS):
        snapped_quants.append(List[UInt16](length=64, fill=0))
    var coeff_al = List[Int](length=MAX_COMPONENTS * 64, fill=-1)
    var scanned_mask = 0
    validate_and_snapshot_scan(frame, first_scan, state, snapped, snapped_quants, coeff_al, scanned_mask)
    check_min_scan_bytes(bytes, first_data_start, frame, first_scan)

    alloc_coeffs(frame, coeffs)

    var scan = first_scan.copy()
    var data_start = first_data_start
    var scan_count = 1
    while True:
        var br = BitReader(bytes, data_start)
        decode_scan_into_coeffs(
            br, frame, scan, state.dc_huff, state.ac_huff, state.restart_interval, coeffs
        )
        var fin = br.finish_scan()
        var pos = fin[1]
        var sec = parse_until_scan(bytes, pos, fin[0], state)
        if sec.is_scan:
            scan_count += 1
            if scan_count > limits.max_scans:
                raise Error("TooManyScans { max: " + String(limits.max_scans) + " }")
            validate_and_snapshot_scan(
                frame, sec.header, state, snapped, snapped_quants, coeff_al, scanned_mask
            )
            check_min_scan_bytes(bytes, sec.data_start, frame, sec.header)
            scan = sec.header.copy()
            data_start = sec.data_start
        else:
            break

    var expected_mask = (1 << frame.num_components) - 1
    if scanned_mask != expected_mask:
        raise Error("MissingScanData")
    quants = List[List[UInt16]]()
    for i in range(frame.num_components):
        if not snapped[i]:
            raise Error("MissingScanData")
        quants.append(snapped_quants[i].copy())


def ensure_band_row(
    mut bands: List[List[UInt8]],
    mut prev_lasts: List[List[UInt8]],
    mut cur_by: List[Int],
    i: Int,
    target_by: Int,
    coeffs: List[Int16],
    quant: List[UInt16],
    blocks_x: Int,
    padded_bx: Int,
    stride: Int,
    comp_w: Int,
    need_v: Bool,
    mut ws: List[Int32],
):
    """Rolling 8-scanline band cache: IDCTs block row `target_by` of component `i` into
    `bands[i]`, first keeping the band's trailing row in `prev_lasts[i]` when vertical
    triangle blending needs it."""
    if cur_by[i] == target_by:
        return
    if need_v and cur_by[i] >= 0:
        var last_off = 7 * stride
        for x in range(comp_w):
            prev_lasts[i][x] = bands[i][last_off + x]
    for bx in range(blocks_x):
        var off = (target_by * padded_bx + bx) * 64
        idct_block(coeffs, off, quant, bands[i], bx * 8, stride, ws)
    cur_by[i] = target_by


def render_coeffs_general(
    frame: FrameHeader,
    coeffs: List[List[Int16]],
    quants: List[List[UInt16]],
    color_space: ColorSpace,
    format: OutputFormat,
    filter: UpsampleFilter,
    limits: DecodeLimits,
    mut dst: RowSink,
) raises:
    """Streaming 8-row rolling-band renderer for arbitrary non-dividing sampling factors
    (for example 3:2): only one block row per component is IDCT'd at a time."""
    var w = frame.width
    var h = frame.height
    var bpp = format.channels(color_space)
    var row_stride = w * bpp
    var total_bytes = 0
    for i in range(frame.num_components):
        var c = frame.components[i]
        var cs = frame.comp_size(i)
        var bc = frame.comp_blocks(i)
        var need_v_blend = filter == UpsampleFilter.Triangle and c.v_samp < frame.max_v
        var direct = c.h_samp == frame.max_h and not need_v_blend
        var prev_bytes = cs[0] if (need_v_blend and bc[1] > 1) else 0
        var row_bytes = 0 if direct else w
        total_bytes += bc[0] * 64 + prev_bytes + row_bytes
    _ = limits.check_bytes(total_bytes)
    check_row_scratch(dst, row_stride, limits)

    var n = frame.num_components
    var bands = List[List[UInt8]]()
    var prev_lasts = List[List[UInt8]]()
    var rows = List[List[UInt8]]()
    var cur_by = List[Int](length=MAX_COMPONENTS, fill=-1)
    var strides = List[Int](length=MAX_COMPONENTS, fill=0)
    var blocks_xs = List[Int](length=MAX_COMPONENTS, fill=0)
    var padded_bxs = List[Int](length=MAX_COMPONENTS, fill=0)
    var comp_ws = List[Int](length=MAX_COMPONENTS, fill=0)
    var comp_hs = List[Int](length=MAX_COMPONENTS, fill=0)
    var need_vs = List[Bool](length=MAX_COMPONENTS, fill=False)
    var directs = List[Bool](length=MAX_COMPONENTS, fill=False)
    for _ in range(MAX_COMPONENTS):
        bands.append(List[UInt8]())
        prev_lasts.append(List[UInt8]())
        rows.append(List[UInt8](length=w, fill=0))
    for i in range(n):
        var c = frame.components[i]
        var cs = frame.comp_size(i)
        var bc = frame.comp_blocks(i)
        var pb = frame.padded_blocks(i)
        var need_v_blend = filter == UpsampleFilter.Triangle and c.v_samp < frame.max_v
        var stride = bc[0] * 8
        strides[i] = stride
        blocks_xs[i] = bc[0]
        padded_bxs[i] = pb[0]
        comp_ws[i] = cs[0]
        comp_hs[i] = cs[1]
        need_vs[i] = need_v_blend
        directs[i] = c.h_samp == frame.max_h and not need_v_blend
        bands[i] = List[UInt8](length=stride * 8, fill=0)
        if need_v_blend and bc[1] > 1:
            prev_lasts[i] = List[UInt8](length=cs[0], fill=0)

    var ws = List[Int32](length=64, fill=0)
    for y in range(h):
        for i in range(n):
            var c = frame.components[i]
            var h_samp = c.h_samp
            var v_samp = c.v_samp
            var stride = strides[i]
            if directs[i]:
                var sy = y
                if v_samp != frame.max_v:
                    sy = min(y * v_samp // frame.max_v, comp_hs[i] - 1)
                ensure_band_row(bands, prev_lasts, cur_by, i, sy >> 3, coeffs[i], quants[i], blocks_xs[i], padded_bxs[i], stride, comp_ws[i], False, ws)
                copy_bytes(bands[i], (sy & 7) * stride, rows[i], 0, w)
                continue
            var v_filter = filter if need_vs[i] else UpsampleFilter.Nearest
            var tap = general_vertical_tap(y, v_samp, frame.max_v, comp_hs[i], v_filter)
            var y0 = tap[0]
            var y1 = tap[1]
            var fy = tap[2]
            ensure_band_row(bands, prev_lasts, cur_by, i, y1 >> 3, coeffs[i], quants[i], blocks_xs[i], padded_bxs[i], stride, comp_ws[i], need_vs[i], ws)
            var r1_off = (y1 & 7) * stride
            if (y0 >> 3) == (y1 >> 3):
                sample_general_row(
                    bands[i], (y0 & 7) * stride, bands[i], r1_off, fy, comp_ws[i],
                    h_samp, frame.max_h, frame.max_v, w, filter, rows[i],
                )
            else:
                sample_general_row(
                    prev_lasts[i], 0, bands[i], r1_off, fy, comp_ws[i],
                    h_samp, frame.max_h, frame.max_v, w, filter, rows[i],
                )
        convert_row(color_space, format, rows, w, dst.out, y * row_stride)
        dst.row_done()
