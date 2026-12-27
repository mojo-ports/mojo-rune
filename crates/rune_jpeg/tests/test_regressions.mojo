# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/tests/regressions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Regression tests from upstream `tests/regressions.rs` not already in test_jpeg.mojo
(all_ones_huffman, zrl_past_band and the two DNL tests live there).

Run from the repo root: `pixi run mojo run --Werror -I jpeg jpeg/test_regressions.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_jpeg.color import OutputFormat
from rune_jpeg.decode import DecodeOptions, decode, decode_info
from rune_jpeg.error import DecodeLimits
from rune_jpeg.idct import zz
from rune_jpeg.info import ColorSpace, Encoding
from rune_jpeg.tests.test_util import *


def lim() -> DecodeLimits:
    return DecodeLimits.default()


def raw(data: List[UInt8], l: DecodeLimits) raises -> List[UInt8]:
    return decode(data, DecodeOptions.new(l), OutputFormat.Raw).pixels.copy()


def err_of(data: List[UInt8], l: DecodeLimits, fmt: OutputFormat) -> String:
    try:
        _ = decode(data, DecodeOptions.new(l), fmt)
        return "ok"
    except e:
        return String(e)


def gray_header(sof: Int, w: Int, h: Int, comps: List[List[Int]], with_dqt: Bool = True) -> List[UInt8]:
    var s = soi()
    if with_dqt:
        push_dqt8(s, 0, 1)
    push_sof(s, sof, w, h, comps)
    push_std_tables(s)
    return s^


def test_dqt_snapshot_on_first_scan_sequential_and_progressive() raises:
    var seq = soi()
    push_seg(seq, 0xEE, bytes_of("Adobe\0d\0\0\0\0\0"))
    push_sof(seq, 0xC0, 8, 8, [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]])
    push_std_tables(seq)
    var ids: List[Int] = [1, 2, 3]
    var qs: List[Int] = [1, 2, 4]
    for i in range(3):
        push_dqt8(seq, 0, qs[i])
        push_sos(seq, [[ids[i], 0x00]], 0, 63, 0, 0)
        var bw = BitWriter()
        var pred = 0
        bw.put_dc_only(80, pred)
        seq.extend(bw.finish())
    eoi(seq)
    var dec = decode(seq, DecodeOptions.new(lim()), OutputFormat.Rgb8)
    assert_equal(Int(dec.pixels[0]), 138)
    assert_equal(Int(dec.pixels[1]), 148)
    assert_equal(Int(dec.pixels[2]), 168)

    var prog = soi()
    push_dqt8(prog, 0, 1)
    push_sof(prog, 0xC2, 8, 8, [[1, 1, 1, 0]])
    push_std_tables(prog)
    push_sos(prog, [[1, 0x00]], 0, 0, 0, 0)
    var bw1 = BitWriter()
    bw1.put_dc_diff(80)
    prog.extend(bw1.finish())
    push_dqt8(prog, 0, 10)
    push_sos(prog, [[1, 0x00]], 1, 63, 0, 0)
    var bw2 = BitWriter()
    bw2.put_ac(0x00)
    prog.extend(bw2.finish())
    eoi(prog)
    var dp = decode(prog, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_true(dp.info.encoding == Encoding.Progressive)
    for p in dp.pixels:
        assert_equal(Int(p), 138)


def test_single_component_non_interleaved_1_block_mcu_with_2x2_sampling() raises:
    var j8 = gray_header(0xC0, 8, 8, [[1, 2, 2, 0]])
    push_sos(j8, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only((200 - 128) * 8, pred)
    j8.extend(bw.finish())
    eoi(j8)
    var d8 = raw(j8, lim())
    assert_equal(len(d8), 64)
    for p in d8:
        assert_equal(Int(p), 200)

    var j16 = gray_header(0xC0, 16, 8, [[1, 2, 2, 0]])
    push_dri(j16, 1)
    push_sos(j16, [[1, 0x00]], 0, 63, 0, 0)
    var bw2 = BitWriter()
    pred = 0
    bw2.put_dc_only((60 - 128) * 8, pred)
    push_marker_raw(bw2, 0xD0)
    pred = 0
    bw2.put_dc_only((210 - 128) * 8, pred)
    j16.extend(bw2.finish())
    eoi(j16)
    var d16 = raw(j16, lim())
    for y in range(8):
        for x in range(16):
            assert_equal(Int(d16[y * 16 + x]), 60 if x < 8 else 210)

    var j12 = gray_header(0xC0, 12, 12, [[1, 2, 2, 0]])
    push_sos(j12, [[1, 0x00]], 0, 63, 0, 0)
    var bw3 = BitWriter()
    pred = 0
    var vals: List[Int] = [40, 100, 160, 220]
    for s in vals:
        bw3.put_dc_only((s - 128) * 8, pred)
    j12.extend(bw3.finish())
    eoi(j12)
    var d12 = raw(j12, lim())
    assert_equal(Int(d12[0]), 40)
    assert_equal(Int(d12[10]), 100)
    assert_equal(Int(d12[10 * 12]), 160)
    assert_equal(Int(d12[10 * 12 + 10]), 220)


def test_missing_eoi_rejected_and_trailing_scan_respects_max_scans() raises:
    var l = lim()
    var seq1 = gray_header(0xC0, 8, 8, [[1, 1, 1, 0]])
    push_sos(seq1, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only(0, pred)
    seq1.extend(bw.finish())
    assert_equal(err_of(seq1, l, OutputFormat.Raw), "UnexpectedEof")
    var with_ff = seq1.copy()
    with_ff.append(0xFF)
    assert_equal(err_of(with_ff, l, OutputFormat.Raw), "UnexpectedEof")

    var extra = seq1.copy()
    push_sos(extra, [[1, 0x00]], 0, 63, 0, 0)
    extra.extend([0x00, 0x00, 0xFF, 0xD9])
    assert_equal(err_of(extra, l.with_max_scans(1), OutputFormat.Raw), "TooManyScans { max: 1 }")
    assert_equal(err_of(extra, l.with_max_scans(2), OutputFormat.Raw), "InvalidScanHeader")

    var s420 = gray_header(0xC0, 16, 16, [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]])
    push_sos(s420, [[1, 0x00], [2, 0x00], [3, 0x00]], 0, 63, 0, 0)
    var bw2 = BitWriter()
    pred = 0
    for _ in range(6):
        bw2.put_dc_only(0, pred)
    s420.extend(bw2.finish())
    assert_equal(err_of(s420, l, OutputFormat.Rgba8), "UnexpectedEof")

    var prog = gray_header(0xC2, 8, 8, [[1, 1, 1, 0]])
    push_sos(prog, [[1, 0x00]], 0, 0, 0, 0)
    prog.append(0x00)
    assert_equal(err_of(prog, l, OutputFormat.Raw), "UnexpectedEof")


def test_progressive_progression_and_component_coverage_validated() raises:
    var l = lim()
    var ref_first = gray_header(0xC2, 8, 8, [[1, 1, 1, 0]])
    push_sos(ref_first, [[1, 0x00]], 0, 0, 1, 0)
    ref_first.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(ref_first, l, OutputFormat.Raw), "InvalidScanHeader")

    var skip_al = gray_header(0xC2, 8, 8, [[1, 1, 1, 0]])
    push_sos(skip_al, [[1, 0x00]], 0, 0, 0, 2)
    skip_al.append(0x00)
    push_sos(skip_al, [[1, 0x00]], 0, 0, 1, 0)
    skip_al.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(skip_al, l, OutputFormat.Raw), "InvalidScanHeader")

    var dup = gray_header(0xC2, 8, 8, [[1, 1, 1, 0]])
    push_sos(dup, [[1, 0x00]], 0, 0, 0, 0)
    dup.append(0x00)
    push_sos(dup, [[1, 0x00]], 0, 0, 0, 0)
    dup.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(dup, l, OutputFormat.Raw), "InvalidScanHeader")

    var overlap = gray_header(0xC2, 8, 8, [[1, 1, 1, 0]])
    push_sos(overlap, [[1, 0x00]], 0, 0, 0, 0)
    overlap.append(0x00)
    push_sos(overlap, [[1, 0x00]], 1, 5, 0, 0)
    overlap.append(0x00)
    push_sos(overlap, [[1, 0x00]], 4, 10, 0, 0)
    overlap.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(overlap, l, OutputFormat.Raw), "InvalidScanHeader")

    var missing = gray_header(0xC2, 8, 8, [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]])
    push_sos(missing, [[1, 0x00]], 0, 0, 0, 0)
    missing.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(missing, l, OutputFormat.Rgba8), "MissingScanData")


def test_idct_dc5_ac1_5_equals_129_end_to_end() raises:
    var s = gray_header(0xC0, 8, 8, [[1, 1, 1, 0]])
    push_sos(s, [[1, 0x00]], 0, 63, 0, 0)
    var coeffs = List[Int16](length=64, fill=0)
    coeffs[0] = 5
    coeffs[1] = 5
    var bw = BitWriter()
    var pd = 0
    put_seq_block(bw, coeffs, pd)
    s.extend(bw.finish())
    eoi(s)
    var px = raw(s, lim())
    var exp: List[Int] = [129, 129, 129, 129, 128, 128, 128, 128]
    for i in range(8):
        assert_equal(Int(px[i]), exp[i])


def test_jpeg_info_clamps_mutated_num_components_and_caps_byte_len() raises:
    var s = soi()
    push_sof(s, 0xC0, 8, 8, [[1, 1, 1, 0]])
    eoi(s)
    var info = decode_info(s, lim())
    assert_equal(len(info.components_active()), 1)
    info.num_components = 4
    assert_equal(len(info.components_active()), 4)
    info.num_components = 5
    assert_equal(len(info.components_active()), 4)
    info.num_components = 255
    assert_equal(len(info.components_active()), 4)

    # 64-bit: width * height = 2^61 so `* 4` == isize::MAX + 1 (None) while `* 3` fits.
    var hi = 31
    var lo = 30
    info.width = 1 << hi
    info.height = 1 << lo
    assert_equal(info.rgba8_byte_len(), -1)
    assert_equal(info.rgb8_byte_len(), 3 << (hi + lo))
    assert_equal(info.raw_byte_len(), 1 << (hi + lo))
    info.color_space = ColorSpace.Cmyk
    assert_equal(info.raw_byte_len(), -1)
    info.width = (1 << hi) - 1
    assert_equal(info.rgba8_byte_len(), ((1 << hi) - 1) * (1 << lo) * 4)
    info.width = 0xFFFFFFFF
    info.height = 0xFFFFFFFF
    info.color_space = ColorSpace.Gray
    assert_equal(info.raw_byte_len(), -1)
    assert_equal(info.rgba8_byte_len(), -1)


def big_build(sof: Int, w: Int, h: Int, comps: List[List[Int]], scan_comps: List[List[Int]], ss: Int, se: Int, with_dqt: Bool, tail: List[UInt8]) -> List[UInt8]:
    var s = gray_header(sof, w, h, comps, with_dqt)
    push_sos(s, scan_comps, ss, se, 0, 0)
    s.extend(tail.copy())
    return s^


def test_truncated_or_invalid_large_jpegs_fail_before_output_allocation() raises:
    var ul = DecodeLimits.unlimited()
    var gray: List[List[Int]] = [[1, 1, 1, 0]]
    var gscan: List[List[Int]] = [[1, 0x00]]
    var y420: List[List[Int]] = [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]]
    var yscan: List[List[Int]] = [[1, 0x00], [2, 0x00], [3, 0x00]]
    var none = List[UInt8]()
    var w = 16384
    var h = 16384
    assert_equal(err_of(big_build(0xC0, w, h, gray, gscan, 0, 63, False, none), ul, OutputFormat.Rgba8), "MissingQuantTable(0)")
    assert_equal(err_of(big_build(0xC0, w, h, y420, yscan, 0, 63, False, none), ul, OutputFormat.Rgba8), "MissingQuantTable(0)")
    assert_equal(err_of(big_build(0xC2, w, h, gray, gscan, 0, 0, False, none), ul, OutputFormat.Rgba8), "MissingQuantTable(0)")

    var sofs: List[Int] = [0xC0, 0xC0, 0xC2, 0xC2]
    var ss_l: List[Int] = [0, 0, 0, 1]
    var se_l: List[Int] = [63, 63, 0, 63]
    for k in range(4):
        var comps = y420.copy() if k == 1 else gray.copy()
        var sc = yscan.copy() if k == 1 else gscan.copy()
        var t1: List[UInt8] = [0x00]
        assert_equal(err_of(big_build(sofs[k], w, h, comps, sc, ss_l[k], se_l[k], True, t1), ul, OutputFormat.Rgba8), "UnexpectedEof")
        var t2: List[UInt8] = [0x00, 0xFF, 0xD9]
        assert_equal(err_of(big_build(sofs[k], w, h, comps, sc, ss_l[k], se_l[k], True, t2), ul, OutputFormat.Rgba8), "UnexpectedEof")

    var multi = big_build(0xC2, 32, 32, gray, gscan, 1, 63, True, none)
    var bw = BitWriter()
    bw.put_ac(0x40)
    bw.put(0, 4)
    multi.extend(bw.finish())
    push_sos(multi, gscan, 0, 0, 0, 0)
    multi.extend([0x00, 0xFF, 0xD9])
    assert_equal(err_of(multi, lim(), OutputFormat.Raw), "UnexpectedEof")

    var t3: List[UInt8] = [0x00]
    assert_equal(
        err_of(big_build(0xC0, 8, 8, y420, yscan, 0, 63, True, t3), DecodeLimits.new(8, 8, 64, 256), OutputFormat.Rgba8),
        "MemoryLimitExceeded { needed: Some(432), max: 256 }",
    )

    assert_equal(err_of(big_build(0xC0, 65535, 65535, gray, gscan, 0, 63, False, none), ul, OutputFormat.Rgba8), "MissingQuantTable(0)")
    var t4: List[UInt8] = [0x00, 0xFF, 0xD9]
    assert_equal(err_of(big_build(0xC2, 65535, 65535, gray, gscan, 1, 63, True, t4), ul, OutputFormat.Rgba8), "UnexpectedEof")


def icc_chunk(seq: Int, total: Int, body: String) -> List[UInt8]:
    var p = bytes_of("ICC_PROFILE\0")
    p.append(UInt8(seq))
    p.append(UInt8(total))
    p.extend(bytes_of(body))
    return p^


def test_deferred_jpeg_info_collects_post_scan_metadata_and_checks_dst_len() raises:
    var l = lim()
    var exif = bytes_of("Exif\0\0")
    exif.extend(bytes_of("II*\0"))
    var s = soi()
    push_seg(s, 0xE2, icc_chunk(1, 2, "AAA"))
    push_dqt8(s, 0, 1)
    push_sof(s, 0xC0, 8, 8, [[1, 1, 1, 0]])
    push_std_tables(s)
    push_sos(s, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    var pred = 0
    bw.put_dc_only((160 - 128) * 8, pred)
    s.extend(bw.finish())
    push_seg(s, 0xE2, icc_chunk(2, 2, "BBB"))
    push_seg(s, 0xE1, exif)
    eoi(s)

    var head = decode_info(s, l)
    assert_true(not head.has_icc)
    assert_true(not head.has_exif)

    var dec = decode(s, DecodeOptions.new(l), OutputFormat.Rgba8)
    assert_true(dec.info.has_icc and dec.info.icc_profile == bytes_of("AAABBB"))
    assert_true(dec.info.has_exif and dec.info.exif == bytes_of("II*\0"))
    var exp4: List[Int] = [160, 160, 160, 255]
    for i in range(4):
        assert_equal(Int(dec.pixels[i]), exp4[i])

    try:
        _ = decode(s, DecodeOptions.new(l), OutputFormat.Rgba8, False, 255)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidBufferLength { expected: 256, actual: 255 }")
    var into = decode(s, DecodeOptions.new(l), OutputFormat.Rgba8, False, 256)
    assert_true(not into.info.has_icc)
    assert_true(not into.info.has_exif)
    assert_true(into.pixels == dec.pixels)

    assert_equal(
        err_of(s, DecodeLimits.new(8, 8, 64, 255), OutputFormat.Rgba8),
        "MemoryLimitExceeded { needed: Some(256), max: 255 }",
    )
    assert_equal(err_of(List[UInt8](s[: len(s) - 2]), l, OutputFormat.Rgba8), "UnexpectedEof")

    var rgb = soi()
    push_dqt8(rgb, 0, 1)
    push_sof(rgb, 0xC0, 8, 8, [[82, 1, 1, 0], [71, 1, 1, 0], [66, 1, 1, 0]])
    push_std_tables(rgb)
    push_sos(rgb, [[82, 0], [71, 0], [66, 0]], 0, 63, 0, 0)
    var bwr = BitWriter()
    var pr = 0
    var pg = 0
    var pb = 0
    bwr.put_dc_only((200 - 128) * 8, pr)
    bwr.put_dc_only((100 - 128) * 8, pg)
    bwr.put_dc_only((50 - 128) * 8, pb)
    rgb.extend(bwr.finish())
    push_seg(rgb, 0xEE, bytes_of("Adobe\0d\0\0\0\0\x01"))
    eoi(rgb)
    var dr = decode(rgb, DecodeOptions.new(l), OutputFormat.Rgb8)
    assert_true(dr.info.color_space == ColorSpace.Rgb)
    assert_equal(Int(dr.pixels[0]), 200)
    assert_equal(Int(dr.pixels[1]), 100)
    assert_equal(Int(dr.pixels[2]), 50)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
