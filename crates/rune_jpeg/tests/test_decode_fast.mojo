# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/decode_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming/parity tests for the decode paths.

Not ported: `append_row` parity (the tiled append helper does not exist in the Mojo port; the
`convert_row` vs `ycbcr_to_rgb` half of that test is ported), the RowScratch tile-boundary checks
(rows are written straight into the output buffer), and the `*_into` byte-for-byte parity (there is
no separate borrowed-destination code path; `dst_len` selects the same code).
Run from the repo root: `pixi run mojo run --Werror -I jpeg jpeg/test_decode_fast.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_jpeg.color import OutputFormat, UpsampleFilter, convert_row, ycbcr_to_rgb
from rune_jpeg.decode import DecodeOptions, RowsResult, decode, decode_info, decode_rgb8_rows, decode_rows
from rune_jpeg.error import DecodeLimits
from rune_jpeg.idct import idct_8x8, zz
from rune_jpeg.info import ColorSpace
from rune_jpeg.tests.test_util import *

comptime YC444 = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]


def lim() -> DecodeLimits:
    return DecodeLimits.default()


def next_u32(mut seed: UInt32) -> UInt32:
    seed = seed * UInt32(1664525) + UInt32(1013904223)
    return seed


def make_blocks(mut seed: UInt32, w: Int, h: Int, comps: List[List[Int]], mixed: Bool = False) -> List[List[List[Int16]]]:
    var max_h = 0
    var max_v = 0
    for c in comps:
        max_h = max(max_h, c[1])
        max_v = max(max_v, c[2])
    var mcus_x = (w + max_h * 8 - 1) // (max_h * 8)
    var mcus_y = (h + max_v * 8 - 1) // (max_v * 8)
    var all = List[List[List[Int16]]]()
    for c in comps:
        var count = mcus_x * c[1] * mcus_y * c[2]
        var grid = List[List[Int16]]()
        for idx in range(count):
            var b = List[Int16](length=64, fill=0)
            var sample = Int(next_u32(seed) >> 24)
            b[0] = Int16((sample - 128) * 8)
            b[zz(1)] = Int16(Int(next_u32(seed) % 41) - 20)
            b[zz(2)] = Int16(Int(next_u32(seed) % 41) - 20)
            if mixed and idx % 3 == 0:
                for k in range(1, 64):
                    b[k] = 0
            grid.append(b^)
        all.append(grid^)
    return all^


def put_ac_all(mut bw: BitWriter, block: List[Int16]):
    var run = 0
    for k in range(1, 64):
        var v = Int(block[zz(k)])
        if v == 0:
            run += 1
            continue
        while run >= 16:
            bw.put_ac(0xF0)
            run -= 16
        var cb = cat_bits(v)
        bw.put_ac((run << 4) | cb[0])
        bw.put(cb[1], cb[0])
        run = 0
    if run > 0:
        bw.put_ac(0x00)


def build_prog_jpeg(w: Int, h: Int, comps: List[List[Int]], blocks: List[List[List[Int16]]]) -> List[UInt8]:
    var out: List[UInt8] = [0xFF, 0xD8]
    push_dqt8(out, 0, 1)
    push_sof(out, 0xC2, w, h, comps)
    push_std_tables(out)
    var max_h = 0
    var max_v = 0
    for c in comps:
        max_h = max(max_h, c[1])
        max_v = max(max_v, c[2])
    var mcus_x = (w + max_h * 8 - 1) // (max_h * 8)
    var mcus_y = (h + max_v * 8 - 1) // (max_v * 8)
    var scan_comps = List[List[Int]]()
    for c in comps:
        scan_comps.append([c[0], 0])
    push_sos(out, scan_comps, 0, 0, 0, 0)
    var bw = BitWriter()
    var preds = List[Int](length=len(comps), fill=0)
    for my in range(mcus_y):
        for mx in range(mcus_x):
            for ci in range(len(comps)):
                var h_i = comps[ci][1]
                var v_i = comps[ci][2]
                var pbx = mcus_x * h_i
                for vy in range(v_i):
                    for hx in range(h_i):
                        var dc = Int(blocks[ci][(my * v_i + vy) * pbx + mx * h_i + hx][0])
                        bw.put_dc_diff(dc - preds[ci])
                        preds[ci] = dc
    out.extend(bw.finish())
    for ci in range(len(comps)):
        push_sos(out, [[comps[ci][0], 0]], 1, 63, 0, 0)
        var bw2 = BitWriter()
        var h_i = comps[ci][1]
        var v_i = comps[ci][2]
        var pbx = mcus_x * h_i
        var bx_n = ((w * h_i + max_h - 1) // max_h + 7) // 8
        var by_n = ((h * v_i + max_v - 1) // max_v + 7) // 8
        for by in range(by_n):
            for bx in range(bx_n):
                put_ac_all(bw2, blocks[ci][by * pbx + bx])
        out.extend(bw2.finish())
    out.extend([0xFF, 0xD9])
    return out^


def seq(w: Int, h: Int, comps: List[List[Int]], blocks: List[List[List[Int16]]], interleaved: Bool, dri: Int, prefix: List[UInt8]) -> List[UInt8]:
    return build_seq_jpeg(0xC0, w, h, comps, 1, blocks, interleaved, dri, prefix)


def find_first_scan_start(jpg: List[UInt8]) -> Int:
    var pos = 2
    while pos + 4 <= len(jpg):
        var marker = Int(jpg[pos + 1])
        var seg_len = (Int(jpg[pos + 2]) << 8) | Int(jpg[pos + 3])
        pos += 2 + seg_len
        if marker == 0xDA:
            return pos
    return -1


def find_marker(jpg: List[UInt8], start: Int, end: Int, m: Int) -> Int:
    for i in range(start, end - 1):
        if jpg[i] == 0xFF and Int(jpg[i + 1]) == m:
            return i
    return -1


def err_text(data: List[UInt8], l: DecodeLimits, fmt: OutputFormat = OutputFormat.Rgba8) -> String:
    try:
        _ = decode(data, DecodeOptions.new(l), fmt)
        return "ok"
    except e:
        return String(e)


def assert_streaming_parity(jpg: List[UInt8], expected_cs: ColorSpace, has_meta: Bool = False) raises:
    var expected = decode(jpg, DecodeOptions.new(lim()), OutputFormat.Rgb8)
    var stride = expected.info.width * 3
    var r = decode_rgb8_rows(jpg, lim())
    assert_true(not r.has_err)
    assert_equal(r.nrows, expected.info.height)
    assert_true(r.rows == expected.pixels)
    assert_equal(r.info.width, expected.info.width)
    assert_equal(r.info.height, expected.info.height)
    assert_true(r.info.color_space == expected_cs)
    assert_true(not r.info.has_icc)
    assert_true(not r.info.has_exif)
    var near = DecodeOptions(lim(), UpsampleFilter.Nearest)
    var en = decode(jpg, near, OutputFormat.Rgb8)
    var rn = decode_rows(jpg, near, OutputFormat.Rgb8)
    assert_true(rn.rows == en.pixels)
    var er = decode(jpg, DecodeOptions.new(lim()), OutputFormat.Rgba8)
    var px = decode(jpg, DecodeOptions.new(lim()), OutputFormat.Rgba8, False)
    assert_true(px.pixels == er.pixels)
    _ = stride


def test_color_convert_row_matches_ycbcr_reference_across_formats_and_widths() raises:
    var seed = UInt32(0x5A17C0DE)
    var max_w = 257
    var planes = List[List[UInt8]]()
    for _ in range(4):
        var p = List[UInt8](length=max_w, fill=0)
        for i in range(max_w):
            p[i] = UInt8(next_u32(seed) >> 24)
        planes.append(p^)
    var ext: List[List[Int]] = [[0, 0, 0], [0, 255, 255], [255, 0, 255], [255, 255, 0], [255, 255, 255]]
    for i in range(5):
        planes[0][i] = UInt8(ext[i][0])
        planes[1][i] = UInt8(ext[i][1])
        planes[2][i] = UInt8(ext[i][2])
    var widths: List[Int] = [0, 1, 2, 3, 7, 8, 63, 64, 65, 127, 128, 129, 255, 257]
    for w in widths:
        var rgb = List[UInt8](length=w * 3 + 1, fill=0x5A)
        convert_row(ColorSpace.YCbCr, OutputFormat.Rgb8, planes, w, rgb, 0)
        var rgba = List[UInt8](length=w * 4 + 1, fill=0x5A)
        convert_row(ColorSpace.YCbCr, OutputFormat.Rgba8, planes, w, rgba, 0)
        for i in range(w):
            var t = ycbcr_to_rgb(Int(planes[0][i]), Int(planes[1][i]), Int(planes[2][i]))
            assert_equal(Int(rgb[i * 3]), t[0])
            assert_equal(Int(rgb[i * 3 + 1]), t[1])
            assert_equal(Int(rgb[i * 3 + 2]), t[2])
            assert_equal(Int(rgba[i * 4]), t[0])
            assert_equal(Int(rgba[i * 4 + 3]), 255)
        assert_equal(rgb[w * 3], 0x5A)  # nothing written past the row


def test_alloc_and_streaming_parity_across_modes_subsampling_and_odd_sizes() raises:
    var seed = UInt32(0xDEADBEEF)
    var y444: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y422: List[List[Int]] = [[1, 2, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y440: List[List[Int]] = [[1, 1, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y420: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var gray: List[List[Int]] = [[1, 1, 1, 0]]
    var g32: List[List[Int]] = [[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]]
    var sizes: List[List[Int]] = [[1, 1], [7, 9], [9, 7], [15, 17], [17, 15], [65, 17]]
    var sets = List[List[List[Int]]]()
    sets.append(y444.copy())
    sets.append(y422.copy())
    sets.append(y440.copy())
    sets.append(y420.copy())
    sets.append(gray.copy())
    for sz in sizes:
        for si in range(len(sets)):
            var b = make_blocks(seed, sz[0], sz[1], sets[si])
            var jpg = seq(sz[0], sz[1], sets[si], b, True, 0, List[UInt8]())
            assert_streaming_parity(jpg, ColorSpace.Gray if si == 4 else ColorSpace.YCbCr)
    var b420 = make_blocks(seed, 33, 33, y420)
    assert_streaming_parity(build_seq_jpeg(0xC1, 33, 33, y420, 1, b420, True, 2, List[UInt8]()), ColorSpace.YCbCr)
    assert_streaming_parity(seq(33, 33, y420, b420, False, 0, List[UInt8]()), ColorSpace.YCbCr)
    for si in range(3):
        var cs = y444.copy() if si == 0 else (y422.copy() if si == 1 else y420.copy())
        var b = make_blocks(seed, 65, 19, cs)
        assert_streaming_parity(build_prog_jpeg(65, 19, cs, b), ColorSpace.YCbCr)
    var b32 = make_blocks(seed, 19, 13, g32)
    assert_streaming_parity(seq(19, 13, g32, b32, False, 0, List[UInt8]()), ColorSpace.YCbCr)
    var a0 = List[UInt8]()
    push_app14_adobe(a0, 0)
    var a2 = List[UInt8]()
    push_app14_adobe(a2, 2)
    var cmyk1: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0], [4, 1, 1, 0]]
    var cmyk4: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0], [4, 2, 2, 0]]
    for ci in range(2):
        var cs = cmyk1.copy() if ci == 0 else cmyk4.copy()
        var b = make_blocks(seed, 17, 17, cs)
        assert_streaming_parity(seq(17, 17, cs, b, True, 0, a0), ColorSpace.Cmyk)
        assert_streaming_parity(seq(17, 17, cs, b, True, 0, a2), ColorSpace.Ycck)
    var rb = make_blocks(seed, 17, 17, y420)
    assert_streaming_parity(seq(17, 17, y420, rb, True, 0, a0), ColorSpace.Rgb)

    # 1x1 and tight budgets.
    var ob = make_blocks(seed, 1, 1, y444)
    var one = seq(1, 1, y444, ob, True, 0, List[UInt8]())
    var px = decode(one, DecodeOptions.new(DecodeLimits.new(1, 1, 1, 4)), OutputFormat.Rgba8, False)
    assert_equal(len(px.pixels), 4)
    var rr = decode_rgb8_rows(one, DecodeLimits.new(1, 1, 1, 3))
    assert_true(not rr.has_err)
    assert_equal(rr.nrows, 1)

    # Metadata is skipped by the rows decode but kept by the full decode.
    var meta = List[UInt8]()
    push_seg(meta, 0xE1, bytes_of("Exif\0\0II*\0"))
    var icc = bytes_of("ICC_PROFILE\0")
    icc.extend([1, 1, 0xAA, 0xBB])
    push_seg(meta, 0xE2, icc)
    var mb = make_blocks(seed, 13, 11, y444)
    var mj = seq(13, 11, y444, mb, True, 0, meta)
    var full = decode(mj, DecodeOptions.new(lim()), OutputFormat.Rgb8)
    assert_true(full.info.has_exif and full.info.has_icc)
    assert_streaming_parity(mj, ColorSpace.YCbCr)


def test_mid_scan_error_returns_err_and_respects_max_bytes() raises:
    var seed = UInt32(0x13579BDF)
    var y420: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var blocks = make_blocks(seed, 33, 33, y420)
    var jpg = seq(33, 33, y420, blocks, True, 1, List[UInt8]())
    var scan_start = find_first_scan_start(jpg)
    var scan_len = len(jpg) - 2 - scan_start
    var mid = List[UInt8](jpg[: scan_start + (scan_len * 3) // 4])
    for f in range(3):
        var fmt = OutputFormat.Rgba8 if f == 0 else (OutputFormat.Rgb8 if f == 1 else OutputFormat.Raw)
        assert_true(err_text(mid, lim(), fmt) != "ok")
    var no_eoi = List[UInt8](jpg[: len(jpg) - 2])
    assert_equal(err_text(no_eoi, lim(), OutputFormat.Rgba8), "UnexpectedEof")
    assert_equal(err_text(no_eoi, lim(), OutputFormat.Rgb8), "UnexpectedEof")
    assert_equal(err_text(no_eoi, lim(), OutputFormat.Raw), "UnexpectedEof")

    var bad = jpg.copy()
    var rel = find_marker(bad, scan_start, len(bad) - 2, 0xD6)
    assert_true(rel >= 0)
    bad[rel + 1] = 0xD7
    for f in range(2):
        var o = DecodeOptions(lim(), UpsampleFilter.Triangle if f == 0 else UpsampleFilter.Nearest)
        try:
            _ = decode(bad, o, OutputFormat.Rgba8)
            assert_true(False)
        except e:
            assert_equal(String(e), "InvalidRestartMarker { expected: 214, found: Some(215) }")

    var prog = build_prog_jpeg(33, 33, y420, blocks)
    assert_true(err_text(List[UInt8](prog[: len(prog) - 4]), lim()) != "ok")

    var b65 = make_blocks(seed, 65, 33, y420)
    var j65 = seq(65, 33, y420, b65, True, 0, List[UInt8]())
    var out_len = 65 * 33 * 4
    assert_equal(
        err_text(j65, DecodeLimits.new(65, 33, 65 * 33, out_len - 1)),
        "MemoryLimitExceeded { needed: Some(" + String(out_len) + "), max: " + String(out_len - 1) + " }",
    )
    assert_equal(err_text(j65, DecodeLimits.new(65, 33, 65 * 33, out_len)), "ok")


def test_rows_abort_immediately_on_callback_error_and_propagate_eof() raises:
    var seed = UInt32(0x0BADF00D)
    var y444: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y420: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var g32: List[List[Int]] = [[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]]
    var j1 = seq(13, 25, y444, make_blocks(seed, 13, 25, y444), True, 0, List[UInt8]())
    var j420 = seq(86, 49, y420, make_blocks(seed, 86, 49, y420), True, 0, List[UInt8]())
    var jprog = build_prog_jpeg(17, 25, y420, make_blocks(seed, 17, 25, y420))
    var j32 = seq(19, 13, g32, make_blocks(seed, 19, 13, g32), False, 0, List[UInt8]())
    var jpgs: List[List[UInt8]] = [j1.copy(), j420.copy(), jprog.copy(), j32.copy()]
    var stops: List[List[Int]] = [[0, 3, 10], [0, 5, 17], [0, 4], [0, 2]]
    for k in range(4):
        for stop in stops[k]:
            var r = decode_rgb8_rows(jpgs[k], lim(), stop, "OutOfMemory")
            assert_true(r.has_err)
            assert_equal(r.err, "OutOfMemory")
            assert_equal(r.nrows, stop + 1)
    for k in range(2):
        var ne = List[UInt8](jpgs[k][: len(jpgs[k]) - 2])
        assert_equal(err_text(ne, lim()), "UnexpectedEof")
        var r = decode_rgb8_rows(ne, lim())
        assert_true(r.has_err)
        assert_equal(r.err, "UnexpectedEof")


def ref_general_raw(
    w: Int, h: Int, comps: List[List[Int]], blocks: List[List[List[Int16]]], filter: UpsampleFilter
) -> List[UInt8]:
    var nc = len(comps)
    var max_h = 0
    var max_v = 0
    for c in comps:
        max_h = max(max_h, c[1])
        max_v = max(max_v, c[2])
    var mcus_x = (w + max_h * 8 - 1) // (max_h * 8)
    var mcus_y = (h + max_v * 8 - 1) // (max_v * 8)
    var q = List[UInt16](length=64, fill=1)
    var ws = List[Int32](length=64, fill=0)
    var planes = List[List[UInt8]]()
    var strides = List[Int]()
    var cws = List[Int]()
    var chs = List[Int]()
    for ci in range(nc):
        var pbx = mcus_x * comps[ci][1]
        var pby = mcus_y * comps[ci][2]
        var stride = pbx * 8
        var plane = List[UInt8](length=stride * pby * 8, fill=0)
        for by in range(pby):
            for bx in range(pbx):
                idct_8x8(blocks[ci][by * pbx + bx], 0, q, plane, by * 8 * stride + bx * 8, stride, ws)
        planes.append(plane^)
        strides.append(stride)
        cws.append((w * comps[ci][1] + max_h - 1) // max_h)
        chs.append((h * comps[ci][2] + max_v - 1) // max_v)
    var den_x = 2 * max_h
    var den_y = 2 * max_v
    var denom = den_x * den_y
    var half = denom // 2
    var out = List[UInt8]()
    var row_vals = List[List[UInt8]]()
    for _ in range(nc):
        row_vals.append(List[UInt8](length=w, fill=0))
    for y in range(h):
        for ci in range(nc):
            var hi = comps[ci][1]
            var vi = comps[ci][2]
            var cw = cws[ci]
            var ch = chs[ci]
            var stride = strides[ci]
            if filter == UpsampleFilter.Nearest:
                var ro = min(y * vi // max_v, ch - 1) * stride
                for x in range(w):
                    row_vals[ci][x] = planes[ci][ro + min(x * hi // max_h, cw - 1)]
                continue
            var ty = ref_tap(y, vi, max_v, ch)
            var wy0 = den_y - ty[2]
            for x in range(w):
                var tx = ref_tap(x, hi, max_h, cw)
                var wx0 = den_x - tx[2]
                var top = Int(planes[ci][ty[0] * stride + tx[0]]) * wx0 + Int(planes[ci][ty[0] * stride + tx[1]]) * tx[2]
                var bot = Int(planes[ci][ty[1] * stride + tx[0]]) * wx0 + Int(planes[ci][ty[1] * stride + tx[1]]) * tx[2]
                row_vals[ci][x] = UInt8((top * wy0 + bot * ty[2] + half) // denom)
        for x in range(w):
            for ci in range(nc):
                out.append(row_vals[ci][x])
    return out^


def ref_tap(pos: Int, samp: Int, max_s: Int, length: Int) -> Tuple[Int, Int, Int]:
    var den = 2 * max_s
    var num = (2 * pos + 1) * samp - max_s
    if num <= 0:
        return (0, 0, 0)
    var i0 = num // den
    return (min(i0, length - 1), min(i0 + 1, length - 1), num % den)


def test_general_ratio_streaming_matches_full_plane_reference_and_sinks() raises:
    var seed = UInt32(0x2468ACE1)
    var ratios = List[List[List[Int]]]()
    ratios.append([[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]])
    ratios.append([[1, 3, 3, 0], [2, 2, 2, 0], [3, 2, 2, 0]])
    ratios.append([[1, 4, 4, 0], [2, 3, 3, 0], [3, 3, 3, 0]])
    ratios.append([[1, 3, 1, 0], [2, 2, 2, 0], [3, 2, 2, 0]])
    ratios.append([[1, 4, 2, 0], [2, 3, 1, 0], [3, 3, 1, 0]])
    ratios.append([[1, 1, 3, 0], [2, 2, 2, 0], [3, 2, 2, 0]])
    ratios.append([[1, 3, 2, 0], [2, 3, 2, 0], [3, 2, 1, 0]])
    var sizes: List[List[Int]] = [[1, 1], [7, 9], [8, 8], [9, 17], [15, 16], [17, 33]]
    for comps in ratios:
        for sz in sizes:
            var w = sz[0]
            var h = sz[1]
            var blocks = make_blocks(seed, w, h, comps, True)
            var jpg = seq(w, h, comps, blocks, False, 0, List[UInt8]())
            for f in range(2):
                var filt = UpsampleFilter.Triangle if f == 0 else UpsampleFilter.Nearest
                var got = decode(jpg, DecodeOptions(lim(), filt), OutputFormat.Raw).pixels.copy()
                assert_true(got == ref_general_raw(w, h, comps, blocks, filt))
            assert_streaming_parity(jpg, ColorSpace.YCbCr)
    var prog_ratios = List[List[List[Int]]]()
    prog_ratios.append([[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]])
    prog_ratios.append([[1, 3, 1, 0], [2, 2, 1, 0], [3, 1, 1, 0]])
    prog_ratios.append([[1, 1, 3, 0], [2, 1, 2, 0], [3, 1, 1, 0]])
    var psizes: List[List[Int]] = [[64, 64], [86, 29]]
    for comps in prog_ratios:
        for sz in psizes:
            var blocks = make_blocks(seed, sz[0], sz[1], comps, True)
            var prog = build_prog_jpeg(sz[0], sz[1], comps, blocks)
            for f in range(2):
                var filt = UpsampleFilter.Triangle if f == 0 else UpsampleFilter.Nearest
                var got = decode(prog, DecodeOptions(lim(), filt), OutputFormat.Raw).pixels.copy()
                assert_true(got == ref_general_raw(sz[0], sz[1], comps, blocks, filt))
            assert_streaming_parity(prog, ColorSpace.YCbCr)
    var a0 = List[UInt8]()
    push_app14_adobe(a0, 0)
    var a2 = List[UInt8]()
    push_app14_adobe(a2, 2)
    var cmyk32: List[List[Int]] = [[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0], [4, 3, 2, 0]]
    var cb = make_blocks(seed, 17, 25, cmyk32, True)
    var cj = seq(17, 25, cmyk32, cb, False, 0, a0)
    assert_true(dec_raw(cj) == ref_general_raw(17, 25, cmyk32, cb, UpsampleFilter.Triangle))
    assert_streaming_parity(cj, ColorSpace.Cmyk)
    assert_streaming_parity(seq(17, 25, cmyk32, cb, False, 0, a2), ColorSpace.Ycck)
    var g32 = ratios[0].copy()
    var j49 = seq(49, 49, g32, make_blocks(seed, 49, 49, g32, True), False, 0, List[UInt8]())
    assert_equal(
        err_text(j49, DecodeLimits.new(49, 49, 49 * 49, 15359), OutputFormat.Raw),
        "MemoryLimitExceeded { needed: Some(15360), max: 15359 }",
    )
    assert_equal(err_text(j49, DecodeLimits.new(49, 49, 49 * 49, 15360), OutputFormat.Raw), "ok")
    var rr = decode_rgb8_rows(j49, DecodeLimits.new(49, 49, 49 * 49, 15360))
    assert_true(not rr.has_err)


def dec_raw(d: List[UInt8]) raises -> List[UInt8]:
    return decode(d, DecodeOptions.new(lim()), OutputFormat.Raw).pixels.copy()


def test_sequential_1x1_band_and_callback_parity() raises:
    var seed = UInt32(0x9E3779B9)
    var empty = List[UInt8]()
    var gray: List[List[Int]] = [[1, 1, 1, 0]]
    var y444: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var cmyk: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0], [4, 1, 1, 0]]
    var y420: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y422: List[List[Int]] = [[1, 2, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var y440: List[List[Int]] = [[1, 1, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var a0 = List[UInt8]()
    push_app14_adobe(a0, 0)
    var a2 = List[UInt8]()
    push_app14_adobe(a2, 2)
    var ws: List[Int] = [1, 7, 8, 9, 17, 65, 86, 257]
    for w in ws:
        for k in range(5):
            var comps = gray.copy() if k == 0 else (cmyk.copy() if k >= 3 else y444.copy())
            var pfx = empty.copy()
            var cs = ColorSpace.Gray
            if k == 1:
                cs = ColorSpace.YCbCr
            elif k == 2:
                cs = ColorSpace.Rgb
                pfx = a0.copy()
            elif k == 3:
                cs = ColorSpace.Cmyk
                pfx = a0.copy()
            elif k == 4:
                cs = ColorSpace.Ycck
                pfx = a2.copy()
            var jpg = seq(w, 1, comps, make_blocks(seed, w, 1, comps, True), True, 0, pfx)
            assert_streaming_parity(jpg, cs)
    var wh: List[List[Int]] = [[1, 2], [7, 7], [8, 8], [9, 9], [17, 15], [16, 16], [17, 17], [86, 33]]
    for sz in wh:
        for k in range(2):
            var comps = gray.copy() if k == 0 else y444.copy()
            var jpg = seq(sz[0], sz[1], comps, make_blocks(seed, sz[0], sz[1], comps, True), True, 0, empty)
            assert_streaming_parity(jpg, ColorSpace.Gray if k == 0 else ColorSpace.YCbCr)

    # Callback rows across the 256-byte threshold for several formats.
    var cases = List[List[Int]]()
    # w, fmt (0 rgba, 1 rgb, 2 raw), comps id (0 y420, 1 y422, 2 y440, 3 gray), prog
    cases.append([64, 0, 0, 0])
    cases.append([65, 0, 0, 0])
    cases.append([85, 1, 1, 0])
    cases.append([86, 1, 1, 0])
    cases.append([86, 1, 2, 0])
    cases.append([256, 2, 3, 1])
    cases.append([257, 2, 3, 1])
    for c in cases:
        var comps = y420.copy()
        if c[2] == 1:
            comps = y422.copy()
        elif c[2] == 2:
            comps = y440.copy()
        elif c[2] == 3:
            comps = gray.copy()
        var b = make_blocks(seed, c[0], 9, comps, True)
        var jpg = build_prog_jpeg(c[0], 9, comps, b) if c[3] == 1 else seq(c[0], 9, comps, b, True, 0, empty)
        var fmt = OutputFormat.Rgba8 if c[1] == 0 else (OutputFormat.Rgb8 if c[1] == 1 else OutputFormat.Raw)
        var r = decode_rows(jpg, DecodeOptions.new(lim()), fmt)
        assert_true(not r.has_err)
        assert_true(r.rows == decode(jpg, DecodeOptions.new(lim()), fmt).pixels)

    var j86 = seq(86, 1, y444, make_blocks(seed, 86, 1, y444, True), True, 0, empty)
    assert_equal(err_text(j86, DecodeLimits.new(86, 1, 86, 343)), "MemoryLimitExceeded { needed: Some(344), max: 343 }")
    assert_equal(err_text(j86, DecodeLimits.new(86, 1, 86, 344)), "ok")
    assert_true(err_text(List[UInt8](j86[: len(j86) - 4]), lim()) != "ok")
    var rr = decode_rgb8_rows(j86, lim(), 0, "OutOfMemory")
    assert_equal(rr.err, "OutOfMemory")
    assert_equal(rr.nrows, 1)
    var bad = seq(17, 17, y444, make_blocks(seed, 17, 17, y444, True), True, 2, empty)
    var start = find_first_scan_start(bad)
    var rel = find_marker(bad, start, len(bad) - 2, 0xD0)
    bad[rel + 1] = 0xD1
    assert_equal(err_text(bad, lim()), "InvalidRestartMarker { expected: 208, found: Some(209) }")
    var g32: List[List[Int]] = [[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]]
    var j32 = seq(17, 25, g32, make_blocks(seed, 17, 25, g32, True), False, 0, empty)
    var stops: List[Int] = [0, 7, 8, 9, 15, 16]
    for stop in stops:
        var r = decode_rgb8_rows(j32, lim(), stop, "OutOfMemory")
        assert_equal(r.err, "OutOfMemory")
        assert_equal(r.nrows, stop + 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
