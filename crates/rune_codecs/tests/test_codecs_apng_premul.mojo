# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/apng_premul.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_apng_premul.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_deflate.container import compress_zlib
from rune_codecs.codecs_error import AlphaMode, DecodeLimits, premultiply_rgba8
from rune_codecs.codecs_png_apng import ApngDecoder
from rune_codecs.codecs_png_decode import decode_premultiplied_rgba8, decode_rgba8
from rune_codecs.codecs_png_encode import EncodeOptions, FilterStrategy, encode_rgba8_with_options
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_types import BlendOp, DisposeOp, FrameControl, png_signature
from rune_codecs.tests.codecs_test_util import (
    assert_bytes_equal,
    build_png,
    fctl_payload,
    filter_adam7_up,
    filter_up_rows,
    ihdr_payload,
    make_chunk,
    premul_err,
    prng_bytes,
    ptr_addr,
    push_fdat,
    round_u16_to_u8,
    slice_list,
    split_idat,
)


def fc_eq(a: FrameControl, b: FrameControl) -> Bool:
    return (
        a.sequence_number == b.sequence_number
        and a.width == b.width
        and a.height == b.height
        and a.x_offset == b.x_offset
        and a.y_offset == b.y_offset
        and a.delay_num == b.delay_num
        and a.delay_den == b.delay_den
        and a.dispose_op == b.dispose_op
        and a.blend_op == b.blend_op
    )


def rows_wh(w: Int, h: Int, filters: List[FilterStrategy]) raises:
    var limits = DecodeLimits.default()
    var rgba = prng_bytes(UInt64(w) * 131 + UInt64(h) * 17, w * h * 4)
    var edge: List[UInt8] = [0, 1, 127, 128, 254, 255]
    for i in range(len(edge)):
        if i * 4 + 3 < len(rgba):
            rgba[i * 4] = 255
            rgba[i * 4 + 1] = 129
            rgba[i * 4 + 2] = 1
            rgba[i * 4 + 3] = edge[i]
    var expected = rgba.copy()
    premultiply_rgba8(expected)
    for fi in range(len(filters)):
        var opts = EncodeOptions()
        opts.compression = 1
        opts.filter = filters[fi]
        var png = encode_rgba8_with_options(w, h, rgba, opts)
        assert_bytes_equal(decode_rgba8(png, limits).pixels, rgba, "straight")
        assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, expected, "premul")


def test_premultiplied_rgba8_matches_straight_and_stream_across_window_boundary() raises:
    var limits = DecodeLimits.default()
    var N = FilterStrategy.None_
    var S = FilterStrategy.Sub
    var U = FilterStrategy.Up
    var A = FilterStrategy.Average
    var P = FilterStrategy.Paeth
    var D = FilterStrategy.Adaptive
    rows_wh(1, 1, [N, U, P])
    rows_wh(1, 17, [N, S, U, A, P])
    rows_wh(7, 5, [N, S, U, A, P, D])
    rows_wh(90, 90, [N, U, P])
    rows_wh(64, 128, [N, S, U, P, D])
    rows_wh(128, 128, [D])

    var full = List[UInt8](capacity=256 * 256 * 4)
    for a in range(256):
        for c in range(256):
            full.append(UInt8(c))
            full.append(UInt8(c ^ 0x55))
            full.append(UInt8((c * 3) & 255))
            full.append(UInt8(a))
    var opts = EncodeOptions()
    opts.compression = 1
    opts.filter = P
    var png = encode_rgba8_with_options(256, 256, full, opts)
    var split = split_idat(png, 1024)
    var expected = full.copy()
    premultiply_rgba8(expected)

    var sr = PngStreamReader(png.copy(), limits)
    var streamed = List[UInt8](capacity=len(expected))
    var row = List[UInt8](length=256 * 4, fill=0)
    while sr.next_row_rgba8(AlphaMode.Premultiplied, row):
        streamed.extend(row.copy())
    assert_bytes_equal(streamed, expected, "streamed")
    assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, expected, "png")
    assert_bytes_equal(decode_premultiplied_rgba8(split, limits).pixels, expected, "split")

    var expected_raw = 256 * 256 * 4 + 256
    assert_equal(
        premul_err(png, DecodeLimits(256, 256, 65536, expected_raw - 1)),
        "MemoryLimitExceeded { needed: Some(" + String(expected_raw) + "), max: " + String(expected_raw - 1) + " }",
    )
    assert_bytes_equal(
        decode_premultiplied_rgba8(png, DecodeLimits(256, 256, 65536, expected_raw)).pixels, expected, "exact"
    )


def test_premultiplied_rgba8_rejects_corrupt_streams_above_window() raises:
    var limits = DecodeLimits.default()
    var ihdr = ihdr_payload(64, 128, 8, 6, 0)
    var raw_len = 64 * 128 * 4 + 128
    var ok_z = compress_zlib(List[UInt8](length=raw_len, fill=0), 1)
    var short_z = compress_zlib(List[UInt8](length=raw_len - 1, fill=0), 1)
    var over_z = compress_zlib(List[UInt8](length=raw_len + 1, fill=0), 0)
    var trail_z = ok_z.copy()
    trail_z.append(0)
    var bad_adler = ok_z.copy()
    bad_adler[len(bad_adler) - 1] = bad_adler[len(bad_adler) - 1] ^ 0xFF
    var zs = List[List[UInt8]]()
    zs.append(slice_list(ok_z, 0, len(ok_z) - 1))
    zs.append(short_z^)
    zs.append(over_z^)
    zs.append(trail_z^)
    zs.append(bad_adler^)
    var expected = List[String]()
    expected.append("UnexpectedEof")
    expected.append("UnexpectedEof")
    # Deviation: the Mojo deflate port's OutputLimitExceeded carries no `needed`, so it prints `Some(?)`.
    expected.append("MemoryLimitExceeded { needed: Some(?), max: " + String(raw_len) + " }")
    expected.append("TrailingData")
    expected.append("Deflate(ChecksumMismatch)")
    for i in range(len(zs)):
        var z = zs[i].copy()
        var half = len(z) // 2
        var one = List[List[UInt8]]()
        one.append(z.copy())
        assert_equal(premul_err(build_png(ihdr, one), limits), expected[i], "single " + String(i))
        var two = List[List[UInt8]]()
        two.append(slice_list(z, 0, half))
        two.append(slice_list(z, half, len(z)))
        assert_equal(premul_err(build_png(ihdr, two), limits), expected[i], "split " + String(i))
    var emp = List[List[UInt8]]()
    emp.append(List[UInt8]())
    assert_equal(premul_err(build_png(ihdr, emp), limits), "UnexpectedEof")
    var tr = List[List[UInt8]]()
    tr.append(ok_z.copy())
    tr.append([UInt8(0)])
    assert_equal(premul_err(build_png(ihdr, tr), limits), "TrailingData")


def apng_head(w: Int, h: Int, frames: Int, plays: Int) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr_payload(w, h, 8, 6, 0)))
    var actl: List[UInt8] = [0, 0, 0, UInt8(frames), 0, 0, 0, UInt8(plays)]
    out.extend(make_chunk("acTL", actl))
    return out^


def test_apng_next_frame_into_reuses_allocation_and_matches_next_frame() raises:
    var limits = DecodeLimits.default()
    var f0 = prng_bytes(11, 16 * 16 * 4)
    var f1 = prng_bytes(22, 16 * 16 * 4)
    var f2 = prng_bytes(33, 6 * 7 * 4)
    var f3 = prng_bytes(44, 16 * 16 * 4)
    var z0 = compress_zlib(filter_up_rows(f0, 16 * 4, 16), 1)
    var z1 = compress_zlib(filter_up_rows(f1, 16 * 4, 16), 1)
    var z2 = compress_zlib(filter_up_rows(f2, 6 * 4, 7), 1)
    var z3 = compress_zlib(filter_up_rows(f3, 16 * 4, 16), 1)
    var mid = len(z3) // 2

    var apng = apng_head(16, 16, 4, 2)
    apng.extend(make_chunk("fcTL", fctl_payload(0, 16, 16, 0, 0)))
    apng.extend(make_chunk("IDAT", z0))
    apng.extend(make_chunk("fcTL", fctl_payload(1, 16, 16, 0, 0)))
    push_fdat(apng, 2, z1)
    apng.extend(make_chunk("fcTL", fctl_payload(3, 6, 7, 3, 4)))
    push_fdat(apng, 4, z2)
    apng.extend(make_chunk("fcTL", fctl_payload(5, 16, 16, 0, 0)))
    push_fdat(apng, 6, slice_list(z3, 0, mid))
    push_fdat(apng, 7, List[UInt8]())
    apng.extend(make_chunk("tEXt", [UInt8(107), 0, 118]))
    push_fdat(apng, 8, slice_list(z3, mid, len(z3)))
    apng.extend(make_chunk("IEND", List[UInt8]()))

    var modes = [AlphaMode.Straight, AlphaMode.Premultiplied, AlphaMode.Premultiplied, AlphaMode.Premultiplied]
    var ref_dec = ApngDecoder(apng.copy(), limits)
    var expected_frames = List[ApngFrameCopy]()
    for i in range(4):
        var f = ref_dec.next_frame(modes[i])
        assert_true(Bool(f))
        expected_frames.append(ApngFrameCopy(f.value().control, f.value().pixels.copy()))
    assert_true(not Bool(ref_dec.next_frame(AlphaMode.Straight)))

    var dec = ApngDecoder(apng.copy(), limits)
    var out = List[UInt8]()
    var base_ptr = 0
    var base_cap = 0
    for i in range(4):
        var fc = dec.next_frame_into(modes[i], out)
        assert_true(Bool(fc))
        assert_true(fc_eq(fc.value(), expected_frames[i].control))
        assert_bytes_equal(out, expected_frames[i].pixels, "frame " + String(i))
        if i == 0:
            base_ptr = ptr_addr(out)
            base_cap = out.capacity()
            assert_true(base_ptr != 0)
        else:
            assert_equal(ptr_addr(out), base_ptr, "frame " + String(i) + " reallocated")
            assert_equal(out.capacity(), base_cap)
    var final_snap = out.copy()
    assert_true(not Bool(dec.next_frame_into(AlphaMode.Straight, out)))
    assert_bytes_equal(out, final_snap, "unchanged at end")

    # Thumbnail-only IDAT with small-then-large-then-large growth and steady reuse.
    var thumb = List[UInt8](length=16 * 16 * 4, fill=0)
    var small = prng_bytes(55, 4 * 4 * 4)
    var big0 = prng_bytes(66, 16 * 16 * 4)
    var big1 = prng_bytes(77, 16 * 16 * 4)
    var grow = apng_head(16, 16, 3, 0)
    grow.extend(make_chunk("IDAT", compress_zlib(filter_up_rows(thumb, 64, 16), 1)))
    grow.extend(make_chunk("fcTL", fctl_payload(0, 4, 4, 1, 2)))
    push_fdat(grow, 1, compress_zlib(filter_up_rows(small, 16, 4), 1))
    grow.extend(make_chunk("fcTL", fctl_payload(2, 16, 16, 0, 0)))
    push_fdat(grow, 3, compress_zlib(filter_up_rows(big0, 64, 16), 1))
    grow.extend(make_chunk("fcTL", fctl_payload(4, 16, 16, 0, 0)))
    push_fdat(grow, 5, compress_zlib(filter_up_rows(big1, 64, 16), 1))
    grow.extend(make_chunk("IEND", List[UInt8]()))

    var gdec = ApngDecoder(grow^, limits)
    var gout = List[UInt8]()
    var fc0 = gdec.next_frame_into(AlphaMode.Straight, gout)
    assert_true(
        fc_eq(
            fc0.value(),
            FrameControl(0, 4, 4, 1, 2, 10, 100, DisposeOp.None_, BlendOp.Source),
        )
    )
    assert_bytes_equal(gout, small)
    assert_true(Bool(gdec.next_frame_into(AlphaMode.Premultiplied, gout)))
    var big_ptr = ptr_addr(gout)
    var big_cap = gout.capacity()
    var exp_big1 = big1.copy()
    premultiply_rgba8(exp_big1)
    assert_true(Bool(gdec.next_frame_into(AlphaMode.Premultiplied, gout)))
    assert_equal(ptr_addr(gout), big_ptr)
    assert_equal(gout.capacity(), big_cap)
    assert_bytes_equal(gout, exp_big1)

    # > 32 KiB non-interlaced RGBA8 APNG (100x100) reuses allocation.
    var h0 = prng_bytes(81, 100 * 100 * 4)
    var h1 = prng_bytes(82, 100 * 100 * 4)
    var wide = png_signature()
    wide.extend(make_chunk("IHDR", ihdr_payload(100, 100, 8, 6, 0)))
    wide.extend(make_chunk("acTL", [UInt8(0), 0, 0, 2, 0, 0, 0, 0]))
    wide.extend(make_chunk("fcTL", fctl_payload(0, 100, 100, 0, 0)))
    wide.extend(make_chunk("IDAT", compress_zlib(filter_up_rows(h0, 400, 100), 1)))
    wide.extend(make_chunk("fcTL", fctl_payload(1, 100, 100, 0, 0)))
    push_fdat(wide, 2, compress_zlib(filter_up_rows(h1, 400, 100), 1))
    wide.extend(make_chunk("IEND", List[UInt8]()))
    var wdec = ApngDecoder(wide^, limits)
    var wout = List[UInt8]()
    premultiply_rgba8(h0)
    premultiply_rgba8(h1)
    assert_true(Bool(wdec.next_frame_into(AlphaMode.Premultiplied, wout)))
    assert_bytes_equal(wout, h0)
    var wptr = ptr_addr(wout)
    var wcap = wout.capacity()
    assert_true(Bool(wdec.next_frame_into(AlphaMode.Premultiplied, wout)))
    assert_equal(ptr_addr(wout), wptr)
    assert_equal(wout.capacity(), wcap)
    assert_bytes_equal(wout, h1)


@fieldwise_init
struct ApngFrameCopy(Copyable):
    var control: FrameControl
    var pixels: List[UInt8]


def mem_err(needed: Int, max_bytes: Int) -> String:
    return "MemoryLimitExceeded { needed: Some(" + String(needed) + "), max: " + String(max_bytes) + " }"


def frame_err(mut dec: ApngDecoder, alpha: AlphaMode, mut out: List[UInt8]) -> String:
    try:
        _ = dec.next_frame_into(alpha, out)
        return "ok"
    except e:
        return String(e)


def test_apng_next_frame_into_enforces_max_bytes_with_prereserved_buffer_and_clears_on_error() raises:
    var thumb = List[UInt8](length=8 * 8 * 4, fill=0)
    var f0 = prng_bytes(88, 4 * 4 * 4)
    var f1 = prng_bytes(99, 8 * 8 * 4)
    var apng = png_signature()
    apng.extend(make_chunk("IHDR", ihdr_payload(8, 8, 8, 6, 0)))
    apng.extend(make_chunk("acTL", [UInt8(0), 0, 0, 2, 0, 0, 0, 0]))
    apng.extend(make_chunk("IDAT", compress_zlib(filter_up_rows(thumb, 32, 8), 1)))
    apng.extend(make_chunk("fcTL", fctl_payload(0, 4, 4, 0, 0)))
    push_fdat(apng, 1, compress_zlib(filter_up_rows(f0, 16, 4), 1))
    apng.extend(make_chunk("fcTL", fctl_payload(2, 8, 8, 0, 0)))
    push_fdat(apng, 3, compress_zlib(filter_up_rows(f1, 32, 8), 1))
    apng.extend(make_chunk("IEND", List[UInt8]()))

    var maxes = [63, 67]
    var neededs = [64, 68]
    for k in range(2):
        var max_bytes = maxes[k]
        var needed = neededs[k]
        var limits = DecodeLimits(8, 8, 64, max_bytes)
        var out = List[UInt8](length=4096, fill=0xAA)
        var cap = out.capacity()
        var dec = ApngDecoder(apng.copy(), limits)
        assert_equal(frame_err(dec, AlphaMode.Premultiplied, out), mem_err(needed, max_bytes))
        assert_equal(len(out), 0)
        assert_equal(out.capacity(), cap)
        out.extend([UInt8(1), 2, 3, 4])
        assert_equal(frame_err(dec, AlphaMode.Straight, out), mem_err(needed, max_bytes))
        assert_equal(len(out), 0)

        var odec = ApngDecoder(apng.copy(), limits)
        out.extend([UInt8(9), 9, 9, 9])
        assert_equal(frame_err(odec, AlphaMode.Straight, out), mem_err(needed, max_bytes))
        assert_equal(len(out), 0)

    var out = List[UInt8](capacity=4096)
    var ptr = ptr_addr(out)
    var dec = ApngDecoder(apng.copy(), DecodeLimits(8, 8, 64, 68))
    assert_true(Bool(dec.next_frame_into(AlphaMode.Straight, out)))
    assert_bytes_equal(out, f0)
    assert_equal(ptr_addr(out), ptr)
    assert_equal(frame_err(dec, AlphaMode.Straight, out), mem_err(256, 68))
    assert_equal(len(out), 0)
    assert_equal(ptr_addr(out), ptr)

    var bad_raw = filter_up_rows(f0, 16, 4)
    bad_raw[17] = 9
    var bad = png_signature()
    bad.extend(make_chunk("IHDR", ihdr_payload(4, 4, 8, 6, 0)))
    bad.extend(make_chunk("acTL", [UInt8(0), 0, 0, 2, 0, 0, 0, 0]))
    bad.extend(make_chunk("fcTL", fctl_payload(0, 4, 4, 0, 0)))
    bad.extend(make_chunk("IDAT", compress_zlib(filter_up_rows(f0, 16, 4), 1)))
    bad.extend(make_chunk("fcTL", fctl_payload(1, 4, 4, 0, 0)))
    push_fdat(bad, 2, compress_zlib(bad_raw, 1))
    bad.extend(make_chunk("IEND", List[UInt8]()))

    var bdec = ApngDecoder(bad^, DecodeLimits.default())
    var bout = List[UInt8]()
    assert_true(Bool(bdec.next_frame_into(AlphaMode.Premultiplied, bout)))
    assert_true(len(bout) > 0)
    assert_equal(frame_err(bdec, AlphaMode.Premultiplied, bout), "InvalidFilter(9)")
    assert_equal(len(bout), 0)
    assert_equal(frame_err(bdec, AlphaMode.Premultiplied, bout), "InvalidFilter(9)")


def build_two_frame(ihdr: List[UInt8], z0: List[UInt8], z1: List[UInt8]) -> List[UInt8]:
    var w = Int(ihdr[3]) | (Int(ihdr[2]) << 8) | (Int(ihdr[1]) << 16) | (Int(ihdr[0]) << 24)
    var h = Int(ihdr[7]) | (Int(ihdr[6]) << 8) | (Int(ihdr[5]) << 16) | (Int(ihdr[4]) << 24)
    var d = png_signature()
    d.extend(make_chunk("IHDR", ihdr))
    d.extend(make_chunk("acTL", [UInt8(0), 0, 0, 2, 0, 0, 0, 0]))
    d.extend(make_chunk("fcTL", fctl_payload(0, w, h, 0, 0)))
    d.extend(make_chunk("IDAT", z0))
    d.extend(make_chunk("fcTL", fctl_payload(1, w, h, 0, 0)))
    push_fdat(d, 2, z1)
    d.extend(make_chunk("IEND", List[UInt8]()))
    return d^


def test_apng_row_pump_scratch_isolates_prev_row_across_frames() raises:
    var limits = DecodeLimits.default()

    # 1. Narrow RGB8.
    var r0 = List[UInt8](length=8 * 4 * 3, fill=0xA5)
    var r1 = prng_bytes(201, 8 * 4 * 3)
    var rgb_apng = build_two_frame(
        ihdr_payload(8, 4, 8, 2, 0),
        compress_zlib(filter_up_rows(r0, 24, 4), 1),
        compress_zlib(filter_up_rows(r1, 24, 4), 1),
    )
    var out = List[UInt8]()
    var dec = ApngDecoder(rgb_apng^, limits)
    assert_true(Bool(dec.next_frame_into(AlphaMode.Straight, out)))
    var ptr = ptr_addr(out)
    assert_true(Bool(dec.next_frame_into(AlphaMode.Straight, out)))
    assert_equal(ptr_addr(out), ptr)
    var exp_rgb = List[UInt8]()
    for i in range(len(r1) // 3):
        exp_rgb.append(r1[i * 3])
        exp_rgb.append(r1[i * 3 + 1])
        exp_rgb.append(r1[i * 3 + 2])
        exp_rgb.append(255)
    assert_bytes_equal(out, exp_rgb)

    # 2. Wide RGBA16: buffered and streamed.
    var ws = [8, 64]
    var hs = [4, 80]
    var seeds: List[UInt64] = [301, 302]
    for k in range(2):
        var w = ws[k]
        var h = hs[k]
        var n = w * h * 8
        var a0 = List[UInt8](length=n, fill=0xCC)
        var a1 = prng_bytes(seeds[k], n)
        var apng = build_two_frame(
            ihdr_payload(w, h, 16, 6, 0),
            compress_zlib(filter_up_rows(a0, w * 8, h), 1),
            compress_zlib(filter_up_rows(a1, w * 8, h), 1),
        )
        var exp = List[UInt8]()
        for i in range(n // 2):
            exp.append(round_u16_to_u8((Int(a1[2 * i]) << 8) | Int(a1[2 * i + 1])))
        premultiply_rgba8(exp)
        var buf = List[UInt8]()
        var odec = ApngDecoder(apng^, limits)
        assert_true(Bool(odec.next_frame_into(AlphaMode.Premultiplied, buf)))
        var p0 = ptr_addr(buf)
        assert_true(Bool(odec.next_frame_into(AlphaMode.Premultiplied, buf)))
        assert_equal(ptr_addr(buf), p0)
        assert_bytes_equal(buf, exp)

    # 3. Adam7 RGBA8: buffered and streamed.
    var ws3 = [9, 100]
    var seeds3: List[UInt64] = [401, 402]
    for k in range(2):
        var w = ws3[k]
        var h = ws3[k]
        var n = w * h * 4
        var a0 = List[UInt8](length=n, fill=0x7E)
        var a1 = prng_bytes(seeds3[k], n)
        var apng = build_two_frame(
            ihdr_payload(w, h, 8, 6, 1),
            compress_zlib(filter_adam7_up(a0, w, h, 4), 1),
            compress_zlib(filter_adam7_up(a1, w, h, 4), 1),
        )
        var exp = a1.copy()
        premultiply_rgba8(exp)
        var buf = List[UInt8]()
        var d = ApngDecoder(apng^, limits)
        assert_true(Bool(d.next_frame_into(AlphaMode.Straight, buf)))
        var p0 = ptr_addr(buf)
        assert_true(Bool(d.next_frame_into(AlphaMode.Premultiplied, buf)))
        assert_equal(ptr_addr(buf), p0)
        assert_bytes_equal(buf, exp)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
