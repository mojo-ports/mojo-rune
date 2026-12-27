# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/tests/conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""End-to-end conformance tests (the `adversarial_and_error_cases` test lives in test_jpeg.mojo).

Run from the repo root: `pixi run mojo run --Werror -I jpeg jpeg/test_conformance.mojo`.
"""

from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true

from rune_jpeg.color import OutputFormat, UpsampleFilter
from rune_jpeg.decode import DecodeOptions, decode, decode_info
from rune_jpeg.error import DecodeLimits
from rune_jpeg.idct import zz
from rune_jpeg.info import AdobeTransform, ColorSpace, DensityUnit, Encoding
from rune_jpeg.tests.test_util import *


def lim() -> DecodeLimits:
    return DecodeLimits.default()


def dec(data: List[UInt8], fmt: OutputFormat) raises -> List[UInt8]:
    return decode(data, DecodeOptions.new(lim()), fmt).pixels.copy()


def dec_near(data: List[UInt8], fmt: OutputFormat) raises -> List[UInt8]:
    return decode(data, DecodeOptions(lim(), UpsampleFilter.Nearest), fmt).pixels.copy()


def all_eq(px: List[UInt8], v: Int) -> Bool:
    for p in px:
        if Int(p) != v:
            return False
    return True


def test_decode_repo_fixture_proof_jpg() raises:
    var bytes = Path("upstream/src/examples/web-hello/assets/proof.jpg").read_bytes()
    var info = decode_info(bytes, lim())
    assert_equal(info.width, 12)
    assert_equal(info.height, 6)
    assert_equal(info.num_components, 3)
    assert_true(info.color_space == ColorSpace.YCbCr)
    assert_true(info.encoding == Encoding.Baseline)
    assert_equal(info.precision, 8)
    assert_equal(info.rgba8_byte_len(), 12 * 6 * 4)
    assert_equal(info.rgb8_byte_len(), 12 * 6 * 3)
    assert_equal(info.raw_byte_len(), 12 * 6 * 3)
    assert_true(info.has_jfif)
    var rgba = dec(bytes, OutputFormat.Rgba8)
    var rgb = dec(bytes, OutputFormat.Rgb8)
    var raw = dec(bytes, OutputFormat.Raw)
    assert_equal(len(rgba), 12 * 6 * 4)
    assert_equal(len(rgb), 12 * 6 * 3)
    assert_equal(len(raw), 12 * 6 * 3)
    for i in range(12 * 6):
        for c in range(3):
            assert_equal(rgba[i * 4 + c], rgb[i * 3 + c])
        assert_equal(rgba[i * 4 + 3], 255)
    var o = DecodeOptions.new(lim())
    var d1 = decode(bytes, o, OutputFormat.Rgba8, True, 12 * 6 * 4)
    var d2 = decode(bytes, o, OutputFormat.Rgb8, True, 12 * 6 * 3)
    var d3 = decode(bytes, o, OutputFormat.Raw, True, 12 * 6 * 3)
    assert_true(d1.pixels == rgba)
    assert_true(d2.pixels == rgb)
    assert_true(d3.pixels == raw)


def test_baseline_subsampling_modes_and_upsample_filters() raises:
    var jfif = List[UInt8]()
    push_app0_jfif(jfif, 1, 72, 72)

    var gray = build_seq_jpeg(0xC0, 8, 8, [[1, 1, 1, 0]], 1, [[make_dc_block(200)]], True, 0, jfif)
    var dg = decode(gray, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_true(dg.info.color_space == ColorSpace.Gray)
    assert_true(all_eq(dg.pixels, 200))
    var dg4 = dec(gray, OutputFormat.Rgba8)
    for i in range(64):
        assert_equal(dg4[i * 4], 200)
        assert_equal(dg4[i * 4 + 1], 200)
        assert_equal(dg4[i * 4 + 2], 200)
        assert_equal(dg4[i * 4 + 3], 255)

    var cr_pair: List[List[Int16]] = [make_dc_block(100), make_dc_block(200)]
    var cb_pair = dc_blocks(128, 2)
    var jpg422 = build_seq_jpeg(
        0xC0, 32, 8, [[1, 2, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [dc_blocks(128, 4), cb_pair.copy(), cr_pair.copy()], True, 0, jfif,
    )
    var near = dec_near(jpg422, OutputFormat.Raw)
    var tri = dec(jpg422, OutputFormat.Raw)
    assert_equal(near[15 * 3 + 2], 100)
    assert_equal(near[16 * 3 + 2], 200)
    assert_equal(tri[15 * 3 + 2], 125)
    assert_equal(tri[16 * 3 + 2], 175)

    var jpg440 = build_seq_jpeg(
        0xC0, 8, 32, [[1, 1, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [dc_blocks(128, 4), cb_pair.copy(), cr_pair.copy()], True, 0, jfif,
    )
    var t440 = dec(jpg440, OutputFormat.Raw)
    assert_equal(t440[(15 * 8) * 3 + 2], 125)
    assert_equal(t440[(16 * 8) * 3 + 2], 175)

    var jpg420 = build_seq_jpeg(
        0xC0, 16, 32, [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [dc_blocks(128, 8), cb_pair.copy(), cr_pair.copy()], True, 0, jfif,
    )
    var t420 = dec(jpg420, OutputFormat.Raw)
    assert_equal(t420[(15 * 16) * 3 + 2], 125)
    assert_equal(t420[(16 * 16) * 3 + 2], 175)


def test_general_sampling_factors_and_odd_dimensions() raises:
    var jpg411 = build_seq_jpeg(
        0xC0, 32, 8, [[1, 4, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [dc_blocks(180, 4), dc_blocks(128, 1), dc_blocks(128, 1)], True, 0, List[UInt8](),
    )
    assert_true(all_eq(dec(jpg411, OutputFormat.Rgb8), 180))

    var jpg32 = build_seq_jpeg(
        0xC0, 19, 11, [[1, 3, 2, 0], [2, 2, 1, 0], [3, 2, 1, 0]], 1,
        [dc_blocks(90, 6), dc_blocks(128, 2), dc_blocks(128, 2)], False, 0, List[UInt8](),
    )
    var tri = dec(jpg32, OutputFormat.Rgba8)
    var nr = dec_near(jpg32, OutputFormat.Rgba8)
    assert_equal(len(tri), 19 * 11 * 4)
    for i in range(19 * 11):
        assert_equal(tri[i * 4], 90)
        assert_equal(tri[i * 4 + 1], 90)
        assert_equal(tri[i * 4 + 2], 90)
        assert_equal(tri[i * 4 + 3], 255)
    assert_true(tri == nr)

    var dims: List[List[Int]] = [[1, 1], [7, 13], [17, 19], [33, 15]]
    for d in dims:
        var w = d[0]
        var h = d[1]
        var mx = (w + 15) // 16
        var my = (h + 15) // 16
        var jpg = build_seq_jpeg(
            0xC0, w, h, [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
            [dc_blocks(140, mx * my * 4), dc_blocks(128, mx * my), dc_blocks(128, mx * my)],
            True, 0, List[UInt8](),
        )
        var r = decode(jpg, DecodeOptions.new(lim()), OutputFormat.Rgb8)
        assert_equal(r.info.width, w)
        assert_equal(r.info.height, h)
        assert_equal(len(r.pixels), w * h * 3)
        assert_true(all_eq(r.pixels, 140))

    var j1 = build_seq_jpeg(
        0xC0, 1, 1, [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [[make_dc_block(77)], [make_dc_block(128)], [make_dc_block(128)]], True, 0, List[UInt8](),
    )
    var tight = decode(j1, DecodeOptions.new(DecodeLimits.new(1, 1, 1, 4)), OutputFormat.Rgba8)
    assert_true(tight.pixels == [UInt8(77), 77, 77, 255])
    try:
        _ = decode(j1, DecodeOptions.new(DecodeLimits.new(1, 1, 1, 3)), OutputFormat.Rgba8)
        assert_true(False)
    except e:
        assert_equal(String(e), "MemoryLimitExceeded { needed: Some(4), max: 3 }")


def test_extended_sequential_16bit_dqt_and_16bit_huffman_and_restarts() raises:
    var out: List[UInt8] = [0xFF, 0xD8, 0xFF, 0xFF]
    push_seg(out, 0xFE, bytes_of("hello comment"))
    push_seg(out, 0xE7, bytes_of("unknown app7"))
    var q16 = List[Int](length=64, fill=1)
    q16[0] = 256
    push_dqt16(out, 0, q16)
    push_sof(out, 0xC1, 8, 8, [[1, 1, 1, 0]])
    var bits = List[UInt8](length=16, fill=1)
    var vals: List[UInt8] = [0, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 1]
    push_dht(out, 0x00, bits, vals)
    push_dht(out, 0x10, ac256_bits(), ac256_vals())
    push_sos(out, [[1, 0x00]], 0, 63, 0, 0)
    var bw = BitWriter()
    bw.put(0xFFFE, 16)
    bw.put(0, 1)
    bw.put_ac(0x00)
    out.extend(bw.finish())
    push_seg(out, 0xDC, [0x00, 0x08])
    out.extend([0xFF, 0xD9])
    var d = decode(out, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_true(d.info.encoding == Encoding.ExtendedSequential)
    assert_true(all_eq(d.pixels, 96))

    var blocks = List[List[Int16]]()
    for i in range(10):
        blocks.append(make_dc_block(40 + i * 20))
    var j_rst = build_seq_jpeg(0xC0, 80, 8, [[1, 1, 1, 0]], 1, [blocks^], True, 1, List[UInt8]())
    var d_rst = decode(j_rst, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_equal(d_rst.info.restart_interval, 1)
    for i in range(10):
        assert_equal(Int(d_rst.pixels[i * 8]), 40 + i * 20)

    var bad_rst = j_rst.copy()
    var pos = -1
    for i in range(len(bad_rst) - 1):
        if bad_rst[i] == 0xFF and bad_rst[i + 1] == 0xD0:
            pos = i
            break
    assert_true(pos >= 0)
    bad_rst[pos + 1] = 0xD2
    try:
        _ = decode(bad_rst, DecodeOptions.new(lim()), OutputFormat.Raw)
        assert_true(False)
    except e:
        assert_equal(String(e), "InvalidRestartMarker { expected: 208, found: Some(210) }")


def test_progressive_sof2_dc_ac_refinement_and_eobn_and_odd_420() raises:
    var target_y00 = List[Int16](length=64, fill=0)
    target_y00[0] = -41
    target_y00[zz(1)] = 37
    target_y00[zz(2)] = -19
    target_y00[zz(3)] = -1
    target_y00[zz(5)] = 1
    var target_y10 = List[Int16](length=64, fill=0)
    target_y10[0] = 63
    target_y10[zz(1)] = 21

    var prog: List[UInt8] = [0xFF, 0xD8]
    push_dqt8(prog, 0, 1)
    push_sof(prog, 0xC2, 17, 17, [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]])
    push_std_tables(prog)

    push_sos(prog, [[1, 0], [2, 0], [3, 0]], 0, 0, 0, 1)
    var bw = BitWriter()
    var y_dc_order: List[Int] = [-21, 31, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    var py = 0
    var pcb = 0
    var pcr = 0
    for m in range(4):
        for b in range(4):
            var v = y_dc_order[m * 4 + b]
            bw.put_dc_diff(v - py)
            py = v
        bw.put_dc_diff(-pcb)
        pcb = 0
        bw.put_dc_diff(-pcr)
        pcr = 0
    prog.extend(bw.finish())

    push_sos(prog, [[1, 0], [2, 0], [3, 0]], 0, 0, 1, 0)
    var bw2 = BitWriter()
    for m in range(4):
        for b in range(4):
            var bit = 1 if (m == 0 and (b == 0 or b == 1)) else 0
            bw2.put(bit, 1)
        bw2.put(0, 1)
        bw2.put(0, 1)
    prog.extend(bw2.finish())

    push_sos(prog, [[1, 0]], 1, 10, 0, 1)
    var bw3 = BitWriter()
    var c1 = cat_bits(18)
    bw3.put_ac(c1[0])
    bw3.put(c1[1], c1[0])
    var c2 = cat_bits(-9)
    bw3.put_ac(c2[0])
    bw3.put(c2[1], c2[0])
    bw3.put_ac(0x00)
    var c3 = cat_bits(10)
    bw3.put_ac(c3[0])
    bw3.put(c3[1], c3[0])
    bw3.put_ac(0x00)
    bw3.put_ac(0x20)
    bw3.put(3, 2)
    prog.extend(bw3.finish())

    push_sos(prog, [[1, 0]], 1, 10, 1, 0)
    var bw4 = BitWriter()
    bw4.put_ac(0x01)
    bw4.put(0, 1)
    bw4.put(1, 1)
    bw4.put(1, 1)
    bw4.put_ac(0x11)
    bw4.put(1, 1)
    bw4.put_ac(0x30)
    bw4.put(1, 3)
    bw4.put(1, 1)
    prog.extend(bw4.finish())
    prog.extend([0xFF, 0xD9])

    var y_blocks = zero_blocks(16)
    y_blocks[0] = target_y00^
    y_blocks[1] = target_y10^
    var base = build_seq_jpeg(
        0xC0, 17, 17, [[1, 2, 2, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [y_blocks^, zero_blocks(4), zero_blocks(4)], True, 0, List[UInt8](),
    )
    var dp = decode(prog, DecodeOptions.new(lim()), OutputFormat.Rgba8)
    var db = decode(base, DecodeOptions.new(lim()), OutputFormat.Rgba8)
    assert_true(dp.info.encoding == Encoding.Progressive)
    assert_true(dp.pixels == db.pixels)


def test_progressive_restart_resets_eob_run_and_dc_predictor() raises:
    var p: List[UInt8] = [0xFF, 0xD8]
    push_dqt8(p, 0, 1)
    push_sof(p, 0xC2, 16, 8, [[1, 1, 1, 0]])
    push_std_tables(p)
    push_dri(p, 1)
    push_sos(p, [[1, 0]], 0, 0, 0, 0)
    var bw = BitWriter()
    bw.put_dc_diff(80)
    push_marker_raw(bw, 0xD0)
    bw.put_dc_diff(0)
    p.extend(bw.finish())
    push_sos(p, [[1, 0]], 1, 63, 0, 0)
    var bw2 = BitWriter()
    bw2.put_ac(0x20)
    bw2.put(3, 2)
    push_marker_raw(bw2, 0xD0)
    var cb = cat_bits(40)
    bw2.put_ac(cb[0])
    bw2.put(cb[1], cb[0])
    bw2.put_ac(0x00)
    p.extend(bw2.finish())
    p.extend([0xFF, 0xD9])

    var b0 = List[Int16](length=64, fill=0)
    b0[0] = 80
    var b1 = List[Int16](length=64, fill=0)
    b1[1] = 40
    var blocks: List[List[Int16]] = [b0^, b1^]
    var base = build_seq_jpeg(0xC0, 16, 8, [[1, 1, 1, 0]], 1, [blocks^], True, 0, List[UInt8]())
    assert_true(dec(p, OutputFormat.Raw) == dec(base, OutputFormat.Raw))


def icc_chunk(seq: Int, total: Int, data: String) -> List[UInt8]:
    var p = bytes_of("ICC_PROFILE\0")
    p.append(UInt8(seq))
    p.append(UInt8(total))
    p.extend(bytes_of(data))
    return p^


def test_metadata_exif_multichunk_icc_and_adobe_colorspaces() raises:
    var base = build_seq_jpeg(
        0xC0, 8, 8, [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [[make_dc_block(100)], [make_dc_block(128)], [make_dc_block(128)]], True, 0, List[UInt8](),
    )
    var with_meta = inject_after_soi(base, 0xE1, bytes_of("http://ns.adobe.com/xap/1.0/\0<xmp/>"))
    var tiff: List[UInt8] = [0x49, 0x49, 0x2A, 0, 8, 0, 0, 0, 0, 0]
    var exif = bytes_of("Exif\0\0")
    exif.extend(tiff.copy())
    with_meta = inject_after_soi(with_meta, 0xE1, exif)
    with_meta = inject_after_soi(with_meta, 0xE2, icc_chunk(3, 3, "CCC"))
    with_meta = inject_after_soi(with_meta, 0xE2, icc_chunk(1, 3, "AAA"))
    with_meta = inject_after_soi(with_meta, 0xE2, icc_chunk(2, 3, "BBB"))

    var info = decode_info(with_meta, lim())
    assert_true(info.has_exif)
    assert_true(info.exif == tiff)
    assert_true(info.has_icc)
    assert_true(info.icc_profile == bytes_of("AAABBBCCC"))
    assert_true(not info.has_jfif)

    var into = decode(with_meta, DecodeOptions.new(lim()), OutputFormat.Rgba8, True, 8 * 8 * 4)
    assert_true(not into.info.has_exif)
    assert_true(not into.info.has_icc)

    var bad_cases = List[List[List[Int]]]()
    # each chunk: seq, total, data id (data is "X", "A", "B")
    bad_cases.append([[0, 1, 0]])
    bad_cases.append([[2, 1, 0]])
    bad_cases.append([[1, 0, 0]])
    bad_cases.append([[1, 2, 1]])
    bad_cases.append([[1, 2, 1], [1, 2, 2]])
    bad_cases.append([[1, 2, 1], [2, 3, 2]])
    var names: List[String] = ["X", "A", "B"]
    for chunks in bad_cases:
        var img = base.copy()
        for c in chunks:
            img = inject_after_soi(img, 0xE2, icc_chunk(c[0], c[1], names[c[2]]))
        assert_true(not decode_info(img, lim()).has_icc)

    var jf = List[UInt8]()
    push_app0_jfif(jf, 2, 118, 118)
    var j_jfif: List[UInt8] = [base[0], base[1]]
    j_jfif.extend(jf^)
    for i in range(2, len(base)):
        j_jfif.append(base[i])
    var ji = decode_info(j_jfif, lim()).jfif
    assert_equal(ji.version_major, 1)
    assert_equal(ji.version_minor, 2)
    assert_true(ji.units == DensityUnit.DotsPerCm)
    assert_equal(ji.x_density, 118)
    assert_equal(ji.y_density, 118)

    var app14_0 = List[UInt8]()
    push_app14_adobe(app14_0, 0)
    var j_rgb = build_seq_jpeg(
        0xC0, 8, 8, [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0]], 1,
        [[make_dc_block(10)], [make_dc_block(20)], [make_dc_block(30)]], True, 0, app14_0,
    )
    var d_rgb = decode(j_rgb, DecodeOptions.new(lim()), OutputFormat.Rgba8)
    assert_true(d_rgb.info.color_space == ColorSpace.Rgb)
    assert_true(d_rgb.info.has_adobe and d_rgb.info.adobe_transform == AdobeTransform.Unknown)
    assert_equal(d_rgb.pixels[0], 10)
    assert_equal(d_rgb.pixels[1], 20)
    assert_equal(d_rgb.pixels[2], 30)
    assert_equal(d_rgb.pixels[3], 255)

    var j_rgb_id = build_seq_jpeg(
        0xC0, 8, 8, [[82, 1, 1, 0], [71, 1, 1, 0], [66, 1, 1, 0]], 1,
        [[make_dc_block(50)], [make_dc_block(60)], [make_dc_block(70)]], True, 0, List[UInt8](),
    )
    assert_true(decode_info(j_rgb_id, lim()).color_space == ColorSpace.Rgb)

    var cm_comps: List[List[Int]] = [[1, 1, 1, 0], [2, 1, 1, 0], [3, 1, 1, 0], [4, 1, 1, 0]]
    var j_cmyk = build_seq_jpeg(
        0xC0, 8, 8, cm_comps.copy(), 1,
        [[make_dc_block(255)], [make_dc_block(128)], [make_dc_block(0)], [make_dc_block(200)]], True, 0, app14_0,
    )
    var raw_cmyk = decode(j_cmyk, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_true(raw_cmyk.info.color_space == ColorSpace.Cmyk)
    var want_c: List[UInt8] = [255, 128, 0, 200]
    for i in range(4):
        assert_equal(raw_cmyk.pixels[i], want_c[i])
    var rgba_cmyk = dec(j_cmyk, OutputFormat.Rgba8)
    var rgb_cmyk = dec(j_cmyk, OutputFormat.Rgb8)
    var want_rgba: List[UInt8] = [200, 100, 0, 255]
    for i in range(4):
        assert_equal(rgba_cmyk[i], want_rgba[i])
    for i in range(3):
        assert_equal(rgb_cmyk[i], want_rgba[i])

    var app14_2 = List[UInt8]()
    push_app14_adobe(app14_2, 2)
    var j_ycck = build_seq_jpeg(
        0xC0, 8, 8, cm_comps.copy(), 1,
        [[make_dc_block(0)], [make_dc_block(128)], [make_dc_block(128)], [make_dc_block(255)]], True, 0, app14_2,
    )
    var raw_ycck = decode(j_ycck, DecodeOptions.new(lim()), OutputFormat.Raw)
    assert_true(raw_ycck.info.color_space == ColorSpace.Ycck)
    var rgba_ycck = dec(j_ycck, OutputFormat.Rgba8)
    var rgb_ycck = dec(j_ycck, OutputFormat.Rgb8)
    for i in range(4):
        assert_equal(raw_ycck.pixels[i], 255)
        assert_equal(rgba_ycck[i], 255)
    for i in range(3):
        assert_equal(rgb_ycck[i], 255)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
