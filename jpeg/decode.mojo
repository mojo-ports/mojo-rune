# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/decode.rs, render.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Top-level JPEG decode entry points.

Deviations from the Rust structure (output and error results are the same by design):
- Rust streams sequential single-scan images through a rolling two-strip pool; here every path
  decodes all scans into per-component coefficient buffers, runs the IDCT into full component
  planes and then upsamples/converts row by row. The Rust byte-budget checks that run before
  those allocations (`check_strip_pool_bytes`, `render_coeffs_general` total) are kept in
  the same order, so limit errors match.
- No row callback API (`decode_rgb8_rows`) and no `*_into` borrowed destination; `dst_len >= 0`
  on `decode` mimics `*_into` by checking `InvalidBufferLength` and omitting metadata.
- The fused YCbCr 4:2:x path and strip/band bookkeeping are not ported.
"""

from color import (
    OutputFormat,
    UpsampleFilter,
    convert_row,
    general_vertical_tap,
    sample_general_row,
    upsample_row_integer,
    vertical_pair_integer,
)
from error import DecodeLimits, err_memory
from idct import idct_8x8, idct_dc_only
from info import (
    ColorSpace,
    Encoding,
    FrameHeader,
    JpegInfo,
    MAX_COMPONENTS,
    ScanHeader,
    infer_color_space,
)
from markers import DecoderState, NextSection, consume_soi, parse_until_scan
from scan import decode_scan_into_coeffs
from huffman import BitReader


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
    var color_space = prep.color_space
    var coeffs = List[List[Int16]]()
    var quants = List[List[UInt16]]()
    var path = decode_body(
        bytes, prep, options, coeffs, quants, dst_len >= 0, format.channels(color_space)
    )
    var uniform = prep.state.frame.has_uniform_divisors()
    if uniform and path != 0:
        check_strip_pool_bytes(prep.state.frame, options.upsample, options.limits)
    var out = DecodedJpeg()
    out.pixels = render_pixels(prep.state.frame, coeffs, quants, color_space, format, options.upsample, options.limits, uniform)
    out.info = prep.state.build_info(bytes)
    # Keep the color space used to convert `pixels` if trailing APP0/APP14 appeared after SOS.
    out.info.color_space = color_space
    return out^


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


def decode_body(
    bytes: List[UInt8],
    mut prep: Prepared,
    options: DecodeOptions,
    mut coeffs: List[List[Int16]],
    mut quants: List[List[UInt16]],
    is_into: Bool,
    format_bpp: Int,
) raises -> Int:
    """Decodes all scans into `coeffs` and fills `quants` (per-component natural-order tables).
    Returns the Rust path taken: 0 = 1x1 sequential, 1 = strip sequential, 2 = buffered."""
    var frame = prep.state.frame.copy()
    var first_scan = prep.first_scan.copy()
    var data_start = prep.data_start
    ref state = prep.state
    var single_scan_seq = (
        frame.encoding != Encoding.Progressive
        and first_scan.num_components == frame.num_components
        and first_scan.ss == 0
        and first_scan.se == 63
        and first_scan.ah == 0
        and first_scan.al == 0
    )

    if single_scan_seq and (frame.num_components == 1 or (frame.max_h == 1 and frame.max_v == 1)):
        quants = collect_quants(frame, state)
        check_min_scan_bytes(bytes, data_start, frame, first_scan)
        if not is_into and frame.height > 1:
            var band_bytes = frame.width * format_bpp * min(frame.height, 8)
            _ = options.limits.check_bytes(band_bytes)
        alloc_coeffs(frame, options.limits, coeffs, check_total=False)
        var br = BitReader(bytes, data_start)
        decode_scan_into_coeffs(
            br, frame, first_scan, state.dc_huff, state.ac_huff, state.restart_interval, coeffs
        )
        var fin = br.finish_scan()
        expect_eoi(bytes, fin[1], fin[0], state, options.limits.max_scans)
        return 0

    if single_scan_seq and frame.has_uniform_divisors():
        quants = collect_quants(frame, state)
        check_strip_pool_bytes(frame, options.upsample, options.limits)
        check_min_scan_bytes(bytes, data_start, frame, first_scan)
        alloc_coeffs(frame, options.limits, coeffs, check_total=False)
        var br = BitReader(bytes, data_start)
        decode_scan_into_coeffs(
            br, frame, first_scan, state.dc_huff, state.ac_huff, state.restart_interval, coeffs
        )
        var fin = br.finish_scan()
        expect_eoi(bytes, fin[1], fin[0], state, options.limits.max_scans)
        return 1

    decode_buffered(bytes, state, first_scan, data_start, frame, options.limits, coeffs, quants)
    return 2


def alloc_coeffs(
    frame: FrameHeader, limits: DecodeLimits, mut coeffs: List[List[Int16]], check_total: Bool
) raises:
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

    alloc_coeffs(frame, limits, coeffs, check_total=True)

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


def render_pixels(
    frame: FrameHeader,
    coeffs: List[List[Int16]],
    quants: List[List[UInt16]],
    color_space: ColorSpace,
    format: OutputFormat,
    filter: UpsampleFilter,
    limits: DecodeLimits,
    uniform: Bool,
) raises -> List[UInt8]:
    var w = frame.width
    var h = frame.height
    var bpp = format.channels(color_space)
    var row_stride = w * bpp

    if not uniform:
        # `render_coeffs_general` total byte budget.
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

    # Inverse DCT of every block into full (MCU-padded) component planes.
    var planes = List[List[UInt8]]()
    var strides = List[Int]()
    var ws = List[Int32](length=64, fill=0)
    for i in range(frame.num_components):
        var pb = frame.padded_blocks(i)
        var stride = pb[0] * 8
        strides.append(stride)
        var plane = List[UInt8](length=stride * pb[1] * 8, fill=0)
        ref cbuf = coeffs[i]
        ref q = quants[i]
        for by in range(pb[1]):
            for bx in range(pb[0]):
                var off = (by * pb[0] + bx) * 64
                var ac_zero = True
                for k in range(1, 64):
                    if cbuf[off + k] != 0:
                        ac_zero = False
                        break
                var doff = by * 8 * stride + bx * 8
                if ac_zero:
                    idct_dc_only(cbuf[off], q[0], plane, doff, stride)
                else:
                    idct_8x8(cbuf, off, q, plane, doff, stride, ws)
        planes.append(plane^)

    var out = List[UInt8](length=h * row_stride, fill=0)
    var rows = List[List[UInt8]]()
    for _ in range(MAX_COMPONENTS):
        rows.append(List[UInt8](length=w, fill=0))

    for y in range(h):
        for i in range(frame.num_components):
            var c = frame.components[i]
            var cs = frame.comp_size(i)
            var comp_w = cs[0]
            var comp_h = cs[1]
            ref plane = planes[i]
            var stride = strides[i]
            if uniform:
                var rx = frame.max_h // c.h_samp
                var ry = frame.max_v // c.v_samp
                var pair = vertical_pair_integer(y, ry, comp_h)
                var cy = pair[0]
                var near_cy = pair[1]
                if rx == 1 and (ry == 1 or filter == UpsampleFilter.Nearest):
                    var co = cy * stride
                    for x in range(w):
                        rows[i][x] = plane[co + x]
                else:
                    upsample_row_integer(
                        plane, cy * stride, plane, near_cy * stride, comp_w, w, rx, ry, y, filter, rows[i]
                    )
            else:
                var need_v_blend = filter == UpsampleFilter.Triangle and c.v_samp < frame.max_v
                var direct = c.h_samp == frame.max_h and not need_v_blend
                if direct:
                    var sy = y
                    if c.v_samp != frame.max_v:
                        sy = min(y * c.v_samp // frame.max_v, comp_h - 1)
                    var co = sy * stride
                    for x in range(w):
                        rows[i][x] = plane[co + x]
                else:
                    var v_filter = filter if need_v_blend else UpsampleFilter.Nearest
                    var tap = general_vertical_tap(y, c.v_samp, frame.max_v, comp_h, v_filter)
                    sample_general_row(
                        plane,
                        tap[0] * stride,
                        plane,
                        tap[1] * stride,
                        tap[2],
                        comp_w,
                        c.h_samp,
                        frame.max_h,
                        frame.max_v,
                        w,
                        filter,
                        rows[i],
                    )
        convert_row(color_space, format, rows, w, out, y * row_stride)
    return out^
