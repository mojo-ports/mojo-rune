# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/upsample_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bit-exact unit tests for fused 4:2:0/4:2:2 upsampling, general integer upsampling, the
reciprocal table and hoisted Huffman-table resolution in `decode_scan_into_coeffs`.

Adaptations: `YCbCrH2Row`/`append_ycbcr_h2_row`/tile buffers do not exist in the Mojo port (planes
are passed as (list, offset) pairs, rows are written straight to the output), so only the slice
variant is compared. `rolling_strips_fused...` cannot inject random strips through a closure, so the
strip filler runs the IDCT over seeded random coefficients; the compared property is the same
(fused slice path == unfused callback path across MCU boundaries).
Run from the repo root: `pixi run mojo run --Werror -I jpeg jpeg/test_upsample_fast.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_jpeg.color import (
    OutputFormat,
    UpsampleFilter,
    clamp_u8,
    convert_row,
    recip_u32,
    sample_general_row,
    upsample_integer_general_fancy,
    upsample_row_integer,
    ycbcr_to_rgb,
)
from rune_jpeg.error import DecodeLimits
from rune_jpeg.huffman import BitReader, HuffmanTable, build_huffman
from rune_jpeg.info import ColorSpace, ComponentInfo, Encoding, FrameHeader, ScanComponent, ScanHeader
from rune_jpeg.render import FUSED_H2V1, FUSED_H2V2, FUSED_NEAREST, RowSink, StripFiller, convert_ycbcr_h2_row, run_rolling_strips
from rune_jpeg.scan import decode_scan_into_coeffs


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x

    def byte(mut self) -> UInt8:
        return UInt8((self.next() >> 24) & 0xFF)


def fill_random(mut rng: Rng, n: Int) -> List[UInt8]:
    var v = List[UInt8](length=n, fill=0)
    for i in range(n):
        v[i] = rng.byte()
    return v^


def make_frame(w: Int, h: Int, comps: List[List[Int]], enc: Encoding) -> FrameHeader:
    var f = FrameHeader()
    f.encoding = enc
    f.precision = 8
    f.width = w
    f.height = h
    f.num_components = len(comps)
    var mh = 1
    var mv = 1
    for i in range(len(comps)):
        var c = ComponentInfo()
        c.id = comps[i][0]
        c.h_samp = comps[i][1]
        c.v_samp = comps[i][2]
        f.components[i] = c
        mh = max(mh, comps[i][1])
        mv = max(mv, comps[i][2])
    f.max_h = mh
    f.max_v = mv
    f.mcus_x = (w + mh * 8 - 1) // (mh * 8)
    f.mcus_y = (h + mv * 8 - 1) // (mv * 8)
    return f^


def test_ycbcr_matches_bt601_reference() raises:
    var ys: List[Int] = [0, 1, 16, 63, 127, 128, 191, 235, 254, 255]
    for cb in range(256):
        for cr in range(256):
            var cbi = cb - 128
            var cri = cr - 128
            for y in ys:
                var er = clamp_u8(y + ((91881 * cri + 32768) >> 16))
                var eg = clamp_u8(y + ((-22554 * cbi - 46802 * cri + 32768) >> 16))
                var eb = clamp_u8(y + ((116130 * cbi + 32768) >> 16))
                var got = ycbcr_to_rgb(y, cb, cr)
                assert_equal(got[0], er)
                assert_equal(got[1], eg)
                assert_equal(got[2], eb)


def test_recip_u32_exact_for_all_denoms_and_accumulators() raises:
    for d in range(1, 65):
        var r = recip_u32(d)
        var half = d // 2
        for acc in range(255 * d + 1):
            var n = acc + half
            var got = (n * r) >> 32
            assert_equal(got, n // d)
            assert_true(got <= 255)


def test_fused_h2_matches_unfused_all_widths_and_modes() raises:
    var rng = Rng(0x5234344_1CAFEBABE)
    var widths: List[Int] = [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 63, 64, 65, 255, 256, 257, 258, 513]
    var modes: List[Int] = [FUSED_NEAREST, FUSED_H2V1, FUSED_H2V2]
    var rys: List[Int] = [2, 1, 2]
    var empty = List[UInt8]()
    var sentinel = List[UInt8](length=8, fill=0xEE)
    for m in modes:
        convert_ycbcr_h2_row(m, True, empty, 0, empty, 0, empty, 0, empty, 0, empty, 0, 0, 0, sentinel, 0)
    for b in sentinel:
        assert_equal(b, 0xEE)

    # comp_w == 1 rounding bias.
    for near in range(4):
        var cbc: List[UInt8] = [1]
        var cbn: List[UInt8] = [UInt8(near)]
        var crc: List[UInt8] = [0]
        var crn: List[UInt8] = [UInt8(near)]
        var yr: List[UInt8] = [100, 180]
        for w in range(1, 3):
            var ucb = List[UInt8](length=2, fill=0)
            var ucr = List[UInt8](length=2, fill=0)
            upsample_row_integer(cbc, 0, cbn, 0, 1, w, 2, 2, 0, UpsampleFilter.Triangle, ucb)
            upsample_row_integer(crc, 0, crn, 0, 1, w, 2, 2, 0, UpsampleFilter.Triangle, ucr)
            var planes: List[List[UInt8]] = [yr.copy(), ucb.copy(), ucr.copy(), List[UInt8]()]
            var exp = List[UInt8](length=8, fill=0)
            var got = List[UInt8](length=8, fill=0x5A)
            convert_row(ColorSpace.YCbCr, OutputFormat.Rgba8, planes, w, exp, 0)
            convert_ycbcr_h2_row(FUSED_H2V2, True, yr, 0, cbc, 0, cbn, 0, crc, 0, crn, 0, 1, w, got, 0)
            for i in range(w * 4):
                assert_equal(got[i], exp[i])

    for w in widths:
        var comp_w = (w + 1) // 2
        var y_stride = (w + 15) // 16 * 16
        var c_stride = (comp_w + 7) // 8 * 8
        var y_row = List[UInt8](length=y_stride, fill=0)
        var cb_cur = List[UInt8](length=c_stride, fill=0)
        var cb_near = List[UInt8](length=c_stride, fill=0)
        var cr_cur = List[UInt8](length=c_stride, fill=0)
        var cr_near = List[UInt8](length=c_stride, fill=0)
        for pat in range(3):
            if pat == 0:
                y_row = fill_random(rng, y_stride)
                cb_cur = fill_random(rng, c_stride)
                cb_near = fill_random(rng, c_stride)
                cr_cur = fill_random(rng, c_stride)
                cr_near = fill_random(rng, c_stride)
            elif pat == 1:
                cb_near = cb_cur.copy()
                cr_near = cr_cur.copy()
            else:
                for i in range(y_stride):
                    y_row[i] = 0 if i & 1 == 0 else 255
                var a: List[UInt8] = [0, 128, 255]
                var b: List[UInt8] = [255, 1, 127]
                var c: List[UInt8] = [255, 0, 128]
                var d: List[UInt8] = [1, 254, 127]
                for i in range(c_stride):
                    cb_cur[i] = a[i % 3]
                    cb_near[i] = b[i % 3]
                    cr_cur[i] = c[i % 3]
                    cr_near[i] = d[i % 3]
            for mi in range(3):
                var mode = modes[mi]
                var filt = UpsampleFilter.Nearest if mi == 0 else UpsampleFilter.Triangle
                var ucb = List[UInt8](length=w, fill=0)
                var ucr = List[UInt8](length=w, fill=0)
                upsample_row_integer(cb_cur, 0, cb_near, 0, comp_w, w, 2, rys[mi], 0, filt, ucb)
                upsample_row_integer(cr_cur, 0, cr_near, 0, comp_w, w, 2, rys[mi], 0, filt, ucr)
                var yw = List[UInt8](y_row[:w])
                var planes: List[List[UInt8]] = [yw^, ucb^, ucr^, List[UInt8]()]
                for fi in range(2):
                    var rgba = fi == 0
                    var bpp = 4 if rgba else 3
                    var exp = List[UInt8](length=w * bpp, fill=0)
                    var got = List[UInt8](length=w * bpp, fill=0x5A)
                    convert_row(ColorSpace.YCbCr, OutputFormat.Rgba8 if rgba else OutputFormat.Rgb8, planes, w, exp, 0)
                    if mode == FUSED_H2V2:
                        convert_ycbcr_h2_row(mode, rgba, y_row, 0, cb_cur, 0, cb_near, 0, cr_cur, 0, cr_near, 0, comp_w, w, got, 0)
                    else:
                        convert_ycbcr_h2_row(mode, rgba, y_row, 0, cb_cur, 0, empty, 0, cr_cur, 0, empty, 0, comp_w, w, got, 0)
                    assert_true(got == exp)


def fill_coeffs(mut rng: Rng, frame: FrameHeader) -> List[List[Int16]]:
    var coeffs = List[List[Int16]]()
    for ci in range(frame.num_components):
        var pb = frame.padded_blocks(ci)
        var v = List[Int16](length=pb[0] * pb[1] * 64, fill=0)
        for b in range(pb[0] * pb[1]):
            v[b * 64] = Int16((Int(rng.byte()) - 128) * 8)
            v[b * 64 + 1] = Int16(Int(rng.byte() % 41) - 20)
            v[b * 64 + 8] = Int16(Int(rng.byte() % 41) - 20)
        coeffs.append(v^)
    return coeffs^


def test_rolling_strips_fused_matches_callback_across_mcu_boundaries() raises:
    var lim = DecodeLimits.default()
    var cases = List[List[List[Int]]]()
    cases.append([[1, 2, 2], [2, 1, 1], [3, 1, 1]])
    cases.append([[1, 2, 1], [2, 1, 1], [3, 1, 1]])
    cases.append([[1, 4, 2], [2, 2, 1], [3, 2, 1]])
    cases.append([[1, 1, 2], [2, 1, 1], [3, 1, 1]])
    cases.append([[1, 2, 2], [2, 1, 1], [3, 1, 1]])
    cases.append([[1, 1, 1]])
    cases.append([[1, 2, 2], [2, 1, 1], [3, 1, 1], [4, 2, 2]])
    var spaces: List[ColorSpace] = [
        ColorSpace.YCbCr, ColorSpace.YCbCr, ColorSpace.YCbCr, ColorSpace.YCbCr,
        ColorSpace.Rgb, ColorSpace.Gray, ColorSpace.Ycck,
    ]
    var dims: List[List[Int]] = [[1, 1], [2, 2], [3, 3], [7, 15], [8, 16], [9, 17], [17, 33], [63, 9], [65, 18], [257, 17]]
    for ci in range(len(cases)):
        var rng = Rng(UInt64(0x10000001 + ci * 17))
        for d in dims:
            var w = d[0]
            var h = d[1]
            if ci >= 2 and w > 65:
                continue
            var frame = make_frame(w, h, cases[ci], Encoding.Baseline)
            for fi in range(2):
                var filt = UpsampleFilter.Triangle if fi == 0 else UpsampleFilter.Nearest
                for fm in range(3):
                    var fmt = OutputFormat.Rgba8 if fm == 0 else (OutputFormat.Rgb8 if fm == 1 else OutputFormat.Raw)
                    if ci >= 3 and fmt == OutputFormat.Rgb8:
                        continue
                    var coeffs = fill_coeffs(rng, frame)
                    var quants = List[List[UInt16]]()
                    for _ in range(frame.num_components):
                        quants.append(List[UInt16](length=64, fill=1))
                    var nobytes = List[UInt8]()
                    var f1 = StripFiller(nobytes)
                    f1.mode = 1
                    f1.coeffs = coeffs.copy()
                    f1.quants = quants.copy()
                    var f2 = StripFiller(nobytes)
                    f2.mode = 1
                    f2.coeffs = coeffs.copy()
                    f2.quants = quants.copy()
                    var total = w * h * fmt.channels(spaces[ci])
                    var cb = RowSink(True)
                    cb.out = List[UInt8](length=total, fill=0x5A)
                    run_rolling_strips(frame, spaces[ci], fmt, filt, lim, cb, f1)
                    var sl = RowSink(False)
                    sl.out = List[UInt8](length=total, fill=0x5A)
                    run_rolling_strips(frame, spaces[ci], fmt, filt, lim, sl, f2)
                    assert_equal(len(cb.out), total)
                    assert_true(cb.out == sl.out)


def ref_general_fancy(cur: List[UInt8], near: List[UInt8], cw: Int, w: Int, rx: Int, ry: Int, y: Int) -> List[UInt8]:
    var den_y = 2 * ry
    var w_near = 0
    if ry > 1:
        w_near = abs((2 * (y % ry) + 1) - ry)
    var w_cur = den_y - w_near
    var last_x = cw - 1
    var den_x = 2 * rx
    var denom = den_y * den_x
    var half = denom // 2
    var out = List[UInt8](length=w, fill=0)
    for x in range(w):
        var num = (2 * x + 1) - rx
        var x0 = 0
        var x1 = 0
        var fx = 0
        if num > 0:
            var i0 = num // den_x
            x0 = min(i0, last_x)
            x1 = min(i0 + 1, last_x)
            fx = num % den_x
        var v0 = Int(cur[x0]) * w_cur + Int(near[x0]) * w_near
        var v1 = Int(cur[x1]) * w_cur + Int(near[x1]) * w_near
        out[x] = UInt8((v0 * (den_x - fx) + v1 * fx + half) // denom)
    return out^


def ref_sample_general(
    r0: List[UInt8], r1: List[UInt8], fy: Int, cw: Int, hs: Int, mh: Int, mv: Int, w: Int, filt: UpsampleFilter
) -> List[UInt8]:
    var last_x = cw - 1
    var out = List[UInt8](length=w, fill=0)
    if filt == UpsampleFilter.Nearest:
        for x in range(w):
            out[x] = r0[min(x * hs // mh, last_x)]
        return out^
    var den_x = 2 * mh
    var den_y = 2 * mv
    var wy0 = den_y - fy
    var denom = den_x * den_y
    var half = denom // 2
    for x in range(w):
        var num_x = (2 * x + 1) * hs - mh
        var x0 = 0
        var x1 = 0
        var fx = 0
        if num_x > 0:
            var i0 = num_x // den_x
            x0 = min(i0, last_x)
            x1 = min(i0 + 1, last_x)
            fx = num_x % den_x
        var wx0 = den_x - fx
        var top = Int(r0[x0]) * wx0 + Int(r0[x1]) * fx
        var bot = Int(r1[x0]) * wx0 + Int(r1[x1]) * fx
        out[x] = UInt8((top * wy0 + bot * fy + half) // denom)
    return out^


def test_general_integer_and_sample_general_match_division_reference() raises:
    var rng = Rng(0xDEADBEEF12345678)
    var empty = List[UInt8]()
    var one_a: List[UInt8] = [10]
    var one_b: List[UInt8] = [20]
    upsample_integer_general_fancy(one_a, 0, one_b, 0, 1, 0, 3, 2, 0, empty)
    sample_general_row(one_a, 0, one_b, 0, 0, 1, 2, 3, 2, 0, UpsampleFilter.Nearest, empty)
    sample_general_row(one_a, 0, one_b, 0, 1, 1, 2, 3, 2, 0, UpsampleFilter.Triangle, empty)
    var widths: List[Int] = [1, 2, 3, 4, 5, 7, 8, 9, 17, 33]
    for rx in range(1, 5):
        for ry in range(1, 5):
            for w in widths:
                var cws: List[Int] = [1, (w + rx - 1) // rx]
                for cw in cws:
                    var cur = fill_random(rng, cw)
                    var near = fill_random(rng, cw)
                    for y in range(ry * 2 + 1):
                        var exp = ref_general_fancy(cur, near, cw, w, rx, ry, y)
                        var got = List[UInt8](length=w, fill=0x5A)
                        upsample_integer_general_fancy(cur, 0, near, 0, cw, w, rx, ry, y, got)
                        assert_true(got == exp)
    for mh in range(1, 5):
        for hs in range(1, 5):
            for mv in range(1, 5):
                for w in widths:
                    var cws: List[Int] = [1, (w * hs + mh - 1) // mh]
                    for cw in cws:
                        var r0 = fill_random(rng, cw)
                        var r1 = fill_random(rng, cw)
                        var exp_n = ref_sample_general(r0, r1, 0, cw, hs, mh, mv, w, UpsampleFilter.Nearest)
                        var got_n = List[UInt8](length=w, fill=0x5A)
                        sample_general_row(r0, 0, r1, 0, 0, cw, hs, mh, mv, w, UpsampleFilter.Nearest, got_n)
                        assert_true(got_n == exp_n)
                        for fy in range(2 * mv):
                            var exp_t = ref_sample_general(r0, r1, fy, cw, hs, mh, mv, w, UpsampleFilter.Triangle)
                            var got_t = List[UInt8](length=w, fill=0x5A)
                            sample_general_row(r0, 0, r1, 0, fy, cw, hs, mh, mv, w, UpsampleFilter.Triangle, got_t)
                            assert_true(got_t == exp_t)


def tables(t0: Bool, t1: Bool, tbl: HuffmanTable) -> List[HuffmanTable]:
    var v = List[HuffmanTable]()
    for i in range(4):
        if (i == 0 and t0) or (i == 1 and t1):
            v.append(tbl.copy())
        else:
            v.append(HuffmanTable())
    return v^


def scan_hdr(comps: List[List[Int]], ss: Int, se: Int, ah: Int, al: Int) -> ScanHeader:
    var s = ScanHeader()
    s.num_components = len(comps)
    for i in range(len(comps)):
        s.components[i] = ScanComponent(comps[i][0], comps[i][1], comps[i][2])
    s.ss = ss
    s.se = se
    s.ah = ah
    s.al = al
    return s^


def run_scan(
    data: List[UInt8], frame: FrameHeader, scan: ScanHeader, dc: List[HuffmanTable], ac: List[HuffmanTable],
    mut coeffs: List[List[Int16]],
) -> String:
    var br = BitReader(data, 0)
    try:
        decode_scan_into_coeffs(br, frame, scan, dc, ac, 0, coeffs)
        return "ok"
    except e:
        return String(e)


def test_scan_empty_frame_skips_missing_tables_and_hoists_all_modes() raises:
    var no = HuffmanTable()
    var empty_dc = tables(False, False, no)
    var empty_ac = tables(False, False, no)
    var none = List[UInt8]()
    var coeffs = List[List[Int16]](length=4, fill=List[Int16]())

    var empty_frame = make_frame(0, 0, [[1, 2, 2], [2, 1, 1], [3, 1, 1]], Encoding.Progressive)
    var params: List[List[Int]] = [[0, 63, 0, 0], [0, 0, 0, 0], [0, 0, 1, 0], [1, 63, 0, 0], [1, 63, 1, 0]]
    for p in params:
        var sc = scan_hdr([[0, 3, 3]], p[0], p[1], p[2], p[3])
        assert_equal(run_scan(none, empty_frame, sc, empty_dc, empty_ac, coeffs), "ok")
    var seq_i = scan_hdr([[0, 0, 0], [1, 1, 1]], 0, 63, 0, 0)
    assert_equal(run_scan(none, empty_frame, seq_i, empty_dc, empty_ac, coeffs), "ok")

    # `0` -> 0x00, `10` -> 0x01.
    var dc_tbl = build_huffman([1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], [0, 1], 0, 2)
    var ac_tbl = build_huffman([1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], [0], 0, 1)
    var dc_one = tables(True, False, dc_tbl)
    var ac_one = tables(True, False, ac_tbl)
    var dc_both = tables(True, True, dc_tbl)
    var ac_both = tables(True, True, ac_tbl)

    var frame1 = make_frame(8, 8, [[1, 1, 1]], Encoding.Progressive)
    var sc1: List[List[Int]] = [[0, 0, 0]]
    var seq1 = scan_hdr(sc1, 0, 63, 0, 0)
    var c1 = List[List[Int16]](length=4, fill=List[Int16]())
    c1[0] = List[Int16](length=64, fill=0)
    assert_equal(run_scan(none, frame1, seq1, empty_dc, empty_ac, c1), "MissingHuffmanTable { is_ac: false, index: 0 }")
    assert_equal(run_scan(none, frame1, seq1, dc_one, empty_ac, c1), "MissingHuffmanTable { is_ac: true, index: 0 }")

    var dc_first = scan_hdr(sc1, 0, 0, 0, 1)
    var a0: List[UInt8] = [0xA0]
    assert_equal(run_scan(a0, frame1, dc_first, dc_one, empty_ac, c1), "ok")
    assert_equal(Int(c1[0][0]), 2)
    var dc_ref = scan_hdr(sc1, 0, 0, 1, 0)
    var a80: List[UInt8] = [0x80]
    assert_equal(run_scan(a80, frame1, dc_ref, empty_dc, empty_ac, c1), "ok")
    assert_equal(Int(c1[0][0]), 3)
    for ah in range(2):
        var ac_scan = scan_hdr(sc1, 1, 63, ah, 0)
        var z: List[UInt8] = [0x00]
        assert_equal(run_scan(z, frame1, ac_scan, empty_dc, ac_one, c1), "ok")

    var frame2 = make_frame(16, 8, [[1, 2, 1], [2, 1, 1]], Encoding.Baseline)
    var c2 = List[List[Int16]](length=4, fill=List[Int16]())
    c2[0] = List[Int16](length=128, fill=0)
    c2[1] = List[Int16](length=64, fill=0)
    assert_equal(run_scan(none, frame2, seq_i, dc_both, ac_one, c2), "UnexpectedEof")
    var aa: List[UInt8] = [0xAA]
    assert_equal(run_scan(aa, frame2, seq_i, dc_both, ac_one, c2), "MissingHuffmanTable { is_ac: true, index: 1 }")
    c2[0] = List[Int16](length=128, fill=0)
    c2[1] = List[Int16](length=64, fill=0)
    var aa00: List[UInt8] = [0xAA, 0x00]
    assert_equal(run_scan(aa00, frame2, seq_i, dc_both, ac_both, c2), "ok")
    assert_equal(Int(c2[0][0]), 1)
    assert_equal(Int(c2[0][64]), 2)
    assert_equal(Int(c2[1][0]), 0)

    var frame2m = make_frame(32, 8, [[1, 2, 1], [2, 1, 1]], Encoding.Baseline)
    var c2m = List[List[Int16]](length=4, fill=List[Int16]())
    c2m[0] = List[Int16](length=256, fill=9)
    c2m[1] = List[Int16](length=128, fill=9)
    var zz2: List[UInt8] = [0x00, 0x00]
    assert_equal(run_scan(zz2, frame2m, seq_i, dc_both, ac_both, c2m), "ok")
    assert_equal(Int(c2m[0][0]), 0)
    assert_equal(Int(c2m[0][64]), 0)
    assert_equal(Int(c2m[0][128]), 0)
    assert_equal(Int(c2m[0][192]), 0)
    assert_equal(Int(c2m[1][0]), 0)
    assert_equal(Int(c2m[1][64]), 0)

    var dcf_i = scan_hdr([[0, 0, 0], [1, 1, 1]], 0, 0, 0, 0)
    var c2d = List[List[Int16]](length=4, fill=List[Int16]())
    c2d[0] = List[Int16](length=128, fill=0)
    c2d[1] = List[Int16](length=64, fill=0)
    assert_equal(run_scan(aa, frame2, dcf_i, dc_both, empty_ac, c2d), "ok")
    assert_equal(Int(c2d[0][0]), 1)
    assert_equal(Int(c2d[0][64]), 1)
    assert_equal(Int(c2d[1][0]), 1)
    var dcr_i = scan_hdr([[0, 0, 0], [1, 1, 1]], 0, 0, 1, 0)
    var c2r = List[List[Int16]](length=4, fill=List[Int16]())
    c2r[0] = List[Int16](length=128, fill=4)
    c2r[1] = List[Int16](length=64, fill=6)
    assert_equal(run_scan(a80, frame2, dcr_i, empty_dc, empty_ac, c2r), "ok")
    assert_equal(Int(c2r[0][0]), 5)
    assert_equal(Int(c2r[0][64]), 4)
    assert_equal(Int(c2r[1][0]), 6)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
