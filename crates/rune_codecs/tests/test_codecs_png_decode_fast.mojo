# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/decode_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_png_decode_fast.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_deflate.container import compress_zlib
from rune_codecs.codecs_error import AlphaMode, DecodeLimits, premultiply_channel
from rune_codecs.codecs_png_decode import (
    PngRowReader,
    decode_premultiplied_rgba8,
    decode_raw,
    decode_rgb8,
    decode_rgba8,
    unfilter_in_place_rows,
)
from rune_codecs.codecs_png_encode import (
    EncodeOptions,
    FilterStrategy,
    encode_raw,
    encode_rgb8_with_options,
    encode_rgba8_with_options,
)
from rune_codecs.codecs_png_filter import F_PAETH, filter_row, paeth_predictor, rptr, unfilter_row
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_types import BitDepth, ColorType, png_signature
from rune_codecs.tests.codecs_test_util import (
    assert_bytes_equal,
    assert_err_eq,
    ihdr_payload,
    make_chunk,
    slice_list,
)


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
    var s = seed
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        s = s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        out.append(UInt8((s >> 33) & 255))
    return out^


def strategies() -> List[FilterStrategy]:
    return [FilterStrategy.None_, FilterStrategy.Sub, FilterStrategy.Up, FilterStrategy.Average, FilterStrategy.Paeth]


def opts_of(compression: Int, filter: FilterStrategy) -> EncodeOptions:
    var o = EncodeOptions()
    o.compression = compression
    o.filter = filter
    return o^


def ref_unfilter_row(filter: Int, bpp: Int, prev: List[UInt8], src: List[UInt8]) -> List[UInt8]:
    var n = len(src)
    var dst = List[UInt8](length=n, fill=0)
    for i in range(n):
        var a = Int(dst[i - bpp]) if i >= bpp else 0
        var b = Int(prev[i]) if len(prev) > 0 else 0
        var c = Int(prev[i - bpp]) if (i >= bpp and len(prev) > 0) else 0
        var pred = 0
        if filter == 1:
            pred = a
        elif filter == 2:
            pred = b
        elif filter == 3:
            pred = (a + b) >> 1
        elif filter == 4:
            pred = paeth_predictor(a, b, c)
        dst[i] = UInt8((Int(src[i]) + pred) & 255)
    return dst^


def build_png(
    w: Int,
    h: Int,
    depth: BitDepth,
    ct: ColorType,
    interlace: Int,
    palette: Optional[List[UInt8]],
    trns: Optional[List[UInt8]],
    filtered: List[UInt8],
) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr_payload(w, h, depth.bits(), ct.code(), interlace)))
    if palette:
        out.extend(make_chunk("PLTE", palette.value()))
    if trns:
        out.extend(make_chunk("tRNS", trns.value()))
    out.extend(make_chunk("IDAT", compress_zlib(filtered, 1)))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def build_adam7_filtered(w: Int, h: Int, ct: ColorType, depth: BitDepth, native: List[UInt8]) -> List[UInt8]:
    var px0 = [0, 4, 0, 2, 0, 1, 0]
    var py0 = [0, 0, 4, 0, 2, 0, 1]
    var pdx = [8, 8, 4, 4, 2, 2, 1]
    var pdy = [8, 8, 8, 4, 4, 2, 2]
    var bpp = (ct.channels() * depth.bits() + 7) // 8
    var full_rb = w * bpp
    var filtered = List[UInt8]()
    var row_idx = 0
    for p in range(7):
        if w <= px0[p] or h <= py0[p]:
            continue
        var pw = (w - 1 - px0[p]) // pdx[p] + 1
        var ph = (h - 1 - py0[p]) // pdy[p] + 1
        var prb = pw * bpp
        var prev = List[UInt8]()
        for py in range(ph):
            var y = py0[p] + py * pdy[p]
            var cur = List[UInt8](length=prb, fill=0)
            for px in range(pw):
                var x = px0[p] + px * pdx[p]
                for k in range(bpp):
                    cur[px * bpp + k] = native[y * full_rb + x * bpp + k]
            var rf = row_idx % 5
            filtered.append(UInt8(rf))
            var frow = List[UInt8](length=prb, fill=0)
            filter_row(rf, bpp, rptr(prev), len(prev) > 0, rptr(cur), rptr(frow), prb)
            filtered.extend(frow^)
            prev = cur^
            row_idx += 1
    return filtered^


def unfilter_err(f: Int, bpp: Int, prev: List[UInt8], src: List[UInt8], mut dst: List[UInt8]) -> String:
    try:
        unfilter_row(f, bpp, rptr(prev), len(prev) > 0, rptr(src), rptr(dst), len(src))
        return "ok"
    except e:
        return String(e)


def test_unfilter_row_and_shifted_match_scalar_reference() raises:
    var seed = UInt64(0x51A72026C0DECAFE)
    var bpps = [1, 2, 3, 4, 6, 8]
    var lens = [0, 1, 2, 3, 4, 5, 6, 7, 8, 12, 15, 16, 17, 31, 32, 33, 64, 97]
    var shifts = [1, 2, 3, 4, 5, 7, 8, 15, 16, 17, 32]
    for bi in range(6):
        var bpp = bpps[bi]
        for li in range(18):
            var n = lens[li]
            seed += 1
            var src = prng_bytes(seed, n)
            var prev = prng_bytes(seed * 3, n)
            for f in range(5):
                for use_prev in range(2):
                    var p = prev.copy() if use_prev == 1 else List[UInt8]()
                    var expected = ref_unfilter_row(f, bpp, p, src)
                    var dst = List[UInt8](length=n, fill=0xEE)
                    unfilter_row(f, bpp, rptr(p), use_prev == 1, rptr(src), rptr(dst), n)
                    assert_bytes_equal(dst, expected, "row f=" + String(f) + " bpp=" + String(bpp) + " len=" + String(n))
                    # Shifted (overlapping, dst < src) variant.
                    for si in range(12):
                        var shift = shifts[si] if si < 11 else max(n, 1) + 2
                        var buf = List[UInt8](length=shift + n, fill=0xAA)
                        for i in range(n):
                            buf[shift + i] = src[i]
                        var bp = rptr(buf)
                        unfilter_row(f, bpp, rptr(p), use_prev == 1, bp.unsafe_offset(shift), bp, n)
                        assert_bytes_equal(
                            slice_list(buf, 0, n),
                            expected,
                            "shifted f=" + String(f) + " bpp=" + String(bpp) + " len=" + String(n) + " shift=" + String(shift),
                        )
            var d0 = List[UInt8](length=n, fill=0)
            assert_equal(unfilter_err(5, bpp, List[UInt8](), src, d0), "InvalidFilter(5)")
            var bad = List[UInt8](length=n + 1, fill=0)
            var bp = rptr(bad)
            var got = String("ok")
            try:
                unfilter_row(255, bpp, rptr(prev), True, bp.unsafe_offset(1), bp, n)
            except e:
                got = String(e)
            assert_equal(got, "InvalidFilter(255)")


def inplace_err(mut inflated: List[UInt8], height: Int, row_bytes: Int, bpp: Int) -> String:
    try:
        unfilter_in_place_rows(inflated, height, row_bytes, bpp)
        return "ok"
    except e:
        return String(e)


def test_unfilter_in_place_rows_covers_overlap_and_disjoint_shapes() raises:
    var seed = UInt64(0x9988776655443322)
    var bpps = [1, 2, 3, 4, 6, 8]
    var rbs = [0, 0, 1, 1, 1, 3, 4, 4, 5, 6, 8, 12, 16, 17, 37]
    var hs = [0, 4, 0, 1, 12, 10, 1, 12, 20, 15, 18, 4, 20, 3, 25]
    for bi in range(6):
        var bpp = bpps[bi]
        for ci in range(15):
            var row_bytes = rbs[ci]
            var height = hs[ci]
            seed += 17
            var raw = prng_bytes(seed, row_bytes * height)
            for mode in range(6):
                var inflated = List[UInt8](capacity=height * (row_bytes + 1))
                for y in range(height):
                    var rf = mode if mode < 5 else (y * 3 + mode + bpp) % 5
                    var cur = slice_list(raw, y * row_bytes, (y + 1) * row_bytes)
                    var prev = List[UInt8]()
                    if y > 0:
                        prev = slice_list(raw, (y - 1) * row_bytes, y * row_bytes)
                    inflated.append(UInt8(rf))
                    var frow = List[UInt8](length=row_bytes, fill=0)
                    filter_row(rf, bpp, rptr(prev), y > 0, rptr(cur), rptr(frow), row_bytes)
                    inflated.extend(frow^)
                unfilter_in_place_rows(inflated, height, row_bytes, bpp)
                assert_bytes_equal(
                    slice_list(inflated, 0, row_bytes * height),
                    raw,
                    "bpp=" + String(bpp) + " rb=" + String(row_bytes) + " h=" + String(height) + " mode=" + String(mode),
                )

    var short = List[UInt8](length=4, fill=0)
    assert_equal(inplace_err(short, 2, 2, 1), "InvalidBufferLength { expected: 6, actual: 4 }")
    var bad_first: List[UInt8] = [9, 1, 2, 3, 4]
    assert_equal(inplace_err(bad_first, 1, 4, 4), "InvalidFilter(9)")
    var bad_empty_row: List[UInt8] = [0, 7]
    assert_equal(inplace_err(bad_empty_row, 2, 0, 1), "InvalidFilter(7)")
    var bad_disjoint = List[UInt8](length=20, fill=0)
    bad_disjoint[18] = 12
    assert_equal(inplace_err(bad_disjoint, 10, 1, 1), "InvalidFilter(12)")


def test_identity_rgba8_rgb8_and_raw_match_row_readers_and_alpha_modes() raises:
    var limits = DecodeLimits.default()
    var ws = [1, 1, 2, 3, 7, 65, 70]
    var hs = [1, 12, 20, 19, 5, 3, 22]
    for di in range(7):
        var w = ws[di]
        var h = hs[di]
        var rgba = prng_bytes(UInt64(w * 101 + h), w * h * 4)
        var expected_premul = List[UInt8]()
        for i in range(w * h):
            var a = rgba[i * 4 + 3]
            if a == 0:
                expected_premul.extend([UInt8(0), 0, 0, 0])
            elif a == 255:
                expected_premul.extend([rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], UInt8(255)])
            else:
                expected_premul.append(premultiply_channel(rgba[i * 4], a))
                expected_premul.append(premultiply_channel(rgba[i * 4 + 1], a))
                expected_premul.append(premultiply_channel(rgba[i * 4 + 2], a))
                expected_premul.append(a)
        var ss = strategies()
        for fi in range(5):
            var png = encode_rgba8_with_options(w, h, rgba, opts_of(1, ss[fi]))
            assert_bytes_equal(decode_rgba8(png, limits).pixels, rgba)
            assert_bytes_equal(decode_raw(png, limits).pixels, rgba)
            assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, expected_premul)
            var rr = PngRowReader(png, limits)
            var sr = PngStreamReader(png.copy(), limits)
            var rr_buf = List[UInt8]()
            var sr_buf = List[UInt8]()
            var row = List[UInt8](length=w * 4, fill=0)
            while rr.next_row_rgba8(AlphaMode.Straight, row):
                rr_buf.extend(row.copy())
            while sr.next_row_rgba8(AlphaMode.Straight, row):
                sr_buf.extend(row.copy())
            assert_bytes_equal(rr_buf, rgba)
            assert_bytes_equal(sr_buf, rgba)

        var rgb = prng_bytes(UInt64(w * 211 + h), w * h * 3)
        for fi in range(5):
            var png = encode_rgb8_with_options(w, h, rgb, opts_of(1, ss[fi]))
            assert_bytes_equal(decode_rgb8(png, limits).pixels, rgb)
            assert_bytes_equal(decode_raw(png, limits).pixels, rgb)
            var rr = PngRowReader(png, limits)
            var sr = PngStreamReader(png.copy(), limits)
            var raw_reader = PngRowReader(png, limits)
            var rr_buf = List[UInt8]()
            var sr_buf = List[UInt8]()
            var raw_buf = List[UInt8]()
            var row = List[UInt8](length=w * 3, fill=0)
            while rr.next_row_rgb8(row):
                rr_buf.extend(row.copy())
            while sr.next_row_rgb8(row):
                sr_buf.extend(row.copy())
            while raw_reader.next_row_raw(row):
                raw_buf.extend(row.copy())
            assert_bytes_equal(rr_buf, rgb)
            assert_bytes_equal(sr_buf, rgb)
            assert_bytes_equal(raw_buf, rgb)


def assert_matches_row_reader_rgba8(png: List[UInt8], w: Int, alpha: AlphaMode) raises:
    var limits = DecodeLimits.default()
    var decoded: List[UInt8]
    if alpha == AlphaMode.Straight:
        decoded = decode_rgba8(png, limits).pixels.copy()
    else:
        decoded = decode_premultiplied_rgba8(png, limits).pixels.copy()
    var reader = PngRowReader(png, limits)
    var expected = List[UInt8]()
    var row = List[UInt8](length=w * 4, fill=0)
    while reader.next_row_rgba8(alpha, row):
        expected.extend(row.copy())
    assert_bytes_equal(decoded, expected)


def assert_matches_row_reader_rgb8(png: List[UInt8], w: Int) raises:
    var limits = DecodeLimits.default()
    var decoded = decode_rgb8(png, limits).pixels.copy()
    var reader = PngRowReader(png, limits)
    var expected = List[UInt8]()
    var row = List[UInt8](length=w * 3, fill=0)
    while reader.next_row_rgb8(row):
        expected.extend(row.copy())
    assert_bytes_equal(decoded, expected)


def test_expanding_formats_trns_and_sub_byte_match_row_reader() raises:
    var limits = DecodeLimits.default()
    var opts = EncodeOptions()
    opts.compression = 1
    var palette: List[UInt8] = [10, 20, 30, 200, 100, 50, 0, 255, 128, 77, 88, 99, 250, 240, 230]
    var pal_trns: List[UInt8] = [0, 128, 255]
    var ws = [1, 13, 64, 67, 256, 259]
    var hs = [3, 5, 2, 4, 2, 2]
    for di in range(6):
        var w = ws[di]
        var h = hs[di]
        var rgb = prng_bytes(UInt64(w * 31 + h), w * h * 3)
        var rgb_png = encode_rgb8_with_options(w, h, rgb, opts)
        var expected_rgb_rgba = List[UInt8]()
        for i in range(w * h):
            expected_rgb_rgba.extend([rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2], UInt8(255)])
        assert_bytes_equal(decode_rgba8(rgb_png, limits).pixels, expected_rgb_rgba)
        assert_bytes_equal(decode_premultiplied_rgba8(rgb_png, limits).pixels, expected_rgb_rgba)

        var trns_rgb: List[UInt8] = [0, rgb[0], 0, rgb[1], 0, rgb[2]]
        var rgb_trns_png = encode_raw(w, h, ColorType.Rgb, BitDepth.Eight, rgb, None, Optional[List[UInt8]](trns_rgb^), opts)
        assert_matches_row_reader_rgba8(rgb_trns_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgba8(rgb_trns_png, w, AlphaMode.Premultiplied)

        var gray = prng_bytes(UInt64(w * 43 + h), w * h)
        var gray_png = encode_raw(w, h, ColorType.Grayscale, BitDepth.Eight, gray, None, None, opts)
        assert_matches_row_reader_rgba8(gray_png, w, AlphaMode.Straight)
        var expected_gray_rgb = List[UInt8]()
        for i in range(len(gray)):
            expected_gray_rgb.extend([gray[i], gray[i], gray[i]])
        assert_bytes_equal(decode_rgb8(gray_png, limits).pixels, expected_gray_rgb)

        var trns_gray: List[UInt8] = [0, gray[0]]
        var gray_trns_png = encode_raw(w, h, ColorType.Grayscale, BitDepth.Eight, gray, None, Optional[List[UInt8]](trns_gray^), opts)
        assert_matches_row_reader_rgba8(gray_trns_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgba8(gray_trns_png, w, AlphaMode.Premultiplied)

        var idx = prng_bytes(UInt64(w * 59 + h), w * h)
        for i in range(len(idx)):
            idx[i] = idx[i] % 5
        var idx_png = encode_raw(w, h, ColorType.Indexed, BitDepth.Eight, idx, Optional[List[UInt8]](palette.copy()), None, opts)
        assert_matches_row_reader_rgba8(idx_png, w, AlphaMode.Straight)
        var expected_idx_rgb = List[UInt8]()
        for i in range(len(idx)):
            var k = Int(idx[i])
            expected_idx_rgb.extend([palette[k * 3], palette[k * 3 + 1], palette[k * 3 + 2]])
        assert_bytes_equal(decode_rgb8(idx_png, limits).pixels, expected_idx_rgb)

        var idx_trns_png = encode_raw(
            w, h, ColorType.Indexed, BitDepth.Eight, idx, Optional[List[UInt8]](palette.copy()), Optional[List[UInt8]](pal_trns.copy()), opts
        )
        assert_matches_row_reader_rgba8(idx_trns_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgba8(idx_trns_png, w, AlphaMode.Premultiplied)

        var depths = [BitDepth.One, BitDepth.Two, BitDepth.Four]
        var muls: List[UInt64] = [71, 73, 79]
        for k in range(3):
            var depth = depths[k]
            var rb = (w * depth.bits() + 7) // 8
            var g = prng_bytes(UInt64(w) * muls[k] + UInt64(h), rb * h)
            var g_png = encode_raw(w, h, ColorType.Grayscale, depth, g, None, None, opts)
            assert_matches_row_reader_rgba8(g_png, w, AlphaMode.Straight)
            assert_matches_row_reader_rgb8(g_png, w)
        var i4_rb = (w + 1) // 2
        var i4 = prng_bytes(UInt64(w * 89 + h), i4_rb * h)
        for i in range(len(i4)):
            var b = Int(i4[i])
            i4[i] = UInt8(((b & 0x03) << 4) | ((b >> 4) & 0x03))
        var i4_png = encode_raw(
            w, h, ColorType.Indexed, BitDepth.Four, i4, Optional[List[UInt8]](slice_list(palette, 0, 12)), Optional[List[UInt8]](pal_trns.copy()), opts
        )
        assert_matches_row_reader_rgba8(i4_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgba8(i4_png, w, AlphaMode.Premultiplied)

        var ga8 = prng_bytes(UInt64(w * 83 + h), w * h * 2)
        var ga8_png = encode_raw(w, h, ColorType.GrayscaleAlpha, BitDepth.Eight, ga8, None, None, opts)
        assert_matches_row_reader_rgba8(ga8_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgba8(ga8_png, w, AlphaMode.Premultiplied)

        var g16 = prng_bytes(UInt64(w * 97 + h), w * h * 2)
        var g16_png = encode_raw(w, h, ColorType.Grayscale, BitDepth.Sixteen, g16, None, None, opts)
        assert_matches_row_reader_rgba8(g16_png, w, AlphaMode.Straight)
        assert_matches_row_reader_rgb8(g16_png, w)


def test_adam7_interlaced_and_limits_and_invalid_filters() raises:
    var limits = DecodeLimits.default()
    var ws = [1, 5, 17]
    var hs = [1, 7, 13]
    for di in range(3):
        var w = ws[di]
        var h = hs[di]
        var rgba = prng_bytes(UInt64(w * 131 + h), w * h * 4)
        var filtered = build_adam7_filtered(w, h, ColorType.Rgba, BitDepth.Eight, rgba)
        var png = build_png(w, h, BitDepth.Eight, ColorType.Rgba, 1, None, None, filtered)
        assert_bytes_equal(decode_rgba8(png, limits).pixels, rgba)
        assert_bytes_equal(decode_raw(png, limits).pixels, rgba)

        var rgb = prng_bytes(UInt64(w * 149 + h), w * h * 3)
        var filtered_rgb = build_adam7_filtered(w, h, ColorType.Rgb, BitDepth.Eight, rgb)
        var png_rgb = build_png(w, h, BitDepth.Eight, ColorType.Rgb, 1, None, None, filtered_rgb)
        assert_bytes_equal(decode_rgb8(png_rgb, limits).pixels, rgb)

    var bad_rgba = build_png(2, 2, BitDepth.Eight, ColorType.Rgba, 0, None, None, [UInt8(0), 1, 2, 3, 4, 5, 6, 7, 8, 9, 1, 2, 3, 4, 5, 6, 7, 8])
    assert_equal(dec_err(bad_rgba, limits, 0), "InvalidFilter(9)")
    var bad_rgb = build_png(1, 2, BitDepth.Eight, ColorType.Rgb, 0, None, None, [UInt8(0), 1, 2, 3, 6, 4, 5, 6])
    assert_equal(dec_err(bad_rgb, limits, 1), "InvalidFilter(6)")

    var pal: List[UInt8] = [10, 20, 30, 40, 50, 60]
    var idx_native: List[UInt8] = [0, 1, 1, 0, 1, 0, 0, 1, 0]
    var idx_a7 = build_adam7_filtered(3, 3, ColorType.Indexed, BitDepth.Eight, idx_native)
    var idx_a7_png = build_png(3, 3, BitDepth.Eight, ColorType.Indexed, 1, Optional[List[UInt8]](pal.copy()), Optional[List[UInt8]]([UInt8(0)]), idx_a7)
    var expected_a7 = List[UInt8]()
    for i in range(len(idx_native)):
        if idx_native[i] == 0:
            expected_a7.extend([UInt8(10), 20, 30, 0])
        else:
            expected_a7.extend([UInt8(40), 50, 60, 255])
    assert_bytes_equal(decode_rgba8(idx_a7_png, limits).pixels, expected_a7)

    var bad_pal_png = build_png(2, 1, BitDepth.Eight, ColorType.Indexed, 0, Optional[List[UInt8]](pal.copy()), None, [UInt8(0), 0, 2])
    assert_equal(dec_err(bad_pal_png, limits, 0), "InvalidPalette")
    assert_equal(dec_err(bad_pal_png, limits, 1), "InvalidPalette")

    var rgba_trns = build_png(1, 1, BitDepth.Eight, ColorType.Rgba, 0, None, Optional[List[UInt8]]([UInt8(0)]), [UInt8(0), 1, 2, 3, 4])
    assert_equal(dec_err(rgba_trns, limits, 0), "InvalidTransparency")

    var opts = EncodeOptions()
    opts.compression = 1
    var cts = [ColorType.Rgb, ColorType.Rgba]
    var bpps = [6, 8]
    for k in range(2):
        var raw16 = prng_bytes(UInt64(bpps[k] * 999), 5 * 19 * bpps[k])
        var png16 = encode_raw(5, 19, cts[k], BitDepth.Sixteen, raw16, None, None, opts)
        assert_bytes_equal(decode_raw(png16, limits).pixels, raw16)

    var tight_rgb = encode_rgb8_with_options(4, 4, List[UInt8](length=48, fill=0), EncodeOptions())
    assert_true(dec_err(tight_rgb, DecodeLimits(16, 16, 256, 63), 0).startswith("MemoryLimitExceeded"))
    assert_equal(dec_err(tight_rgb, DecodeLimits(16, 16, 256, 64), 0), "ok")
    var tight_rgba = encode_rgba8_with_options(4, 4, List[UInt8](length=64, fill=0), EncodeOptions())
    assert_true(dec_err(tight_rgba, DecodeLimits(16, 16, 256, 67), 0).startswith("MemoryLimitExceeded"))
    assert_equal(dec_err(tight_rgba, DecodeLimits(16, 16, 256, 68), 0), "ok")


def dec_err(png: List[UInt8], lim: DecodeLimits, mode: Int) -> String:
    try:
        if mode == 0:
            _ = decode_rgba8(png, lim)
        else:
            _ = decode_rgb8(png, lim)
        return "ok"
    except e:
        return String(e)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
