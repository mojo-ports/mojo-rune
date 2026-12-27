# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/streaming.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_streaming.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_deflate.container import compress_zlib
from rune_codecs.codecs_error import AlphaMode, DecodeLimits
from rune_codecs.codecs_png_apng import ApngDecoder
from rune_codecs.codecs_png_decode import (
    PngRowReader,
    decode_premultiplied_rgba8,
    decode_raw,
    decode_rgb8,
    decode_rgba8,
    read_info,
)
from rune_codecs.codecs_png_encode import EncodeOptions, FilterStrategy, encode_raw, encode_rgba8_with_options
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_types import BitDepth, ColorType, png_signature
from rune_codecs.tests.codecs_test_util import (
    assert_bytes_equal,
    assert_err_eq,
    be32_at,
    filter_scanline,
    make_chunk,
    push_be16,
    push_be32,
    slice_list,
    split_idat,
)


def ihdr_p(w: Int, h: Int, depth: Int, ct: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, w)
    push_be32(d, h)
    d.append(UInt8(depth))
    d.append(UInt8(ct))
    d.append(0)
    d.append(0)
    d.append(0)
    return d^


def fctl_p(seq: Int, w: Int, h: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, seq)
    push_be32(d, w)
    push_be32(d, h)
    push_be32(d, 0)
    push_be32(d, 0)
    push_be16(d, 10)
    push_be16(d, 100)
    d.append(0)
    d.append(0)
    return d^


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
    var s = seed
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        s = s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        out.append(UInt8((s >> 33) & 255))
    return out^


def opts_of(compression: Int, filter: FilterStrategy) -> EncodeOptions:
    var o = EncodeOptions()
    o.compression = compression
    o.filter = filter
    return o^


def sbytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def actl_c(frames: Int, plays: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, frames)
    push_be32(d, plays)
    return make_chunk("acTL", d)


def seq_payload(seq: Int, data: List[UInt8]) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, seq)
    d.extend(data.copy())
    return d^


# Error text helpers.
def r_rgba(mut r: PngStreamReader, alpha: AlphaMode, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_rgba8(alpha, buf))
    except e:
        return String(e)


def r_rgb(mut r: PngStreamReader, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_rgb8(buf))
    except e:
        return String(e)


def rr_rgba(mut r: PngRowReader, alpha: AlphaMode, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_rgba8(alpha, buf))
    except e:
        return String(e)


def rr_rgb(mut r: PngRowReader, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_rgb8(buf))
    except e:
        return String(e)


def rr_raw(mut r: PngRowReader, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_raw(buf))
    except e:
        return String(e)


def sr_raw(mut r: PngStreamReader, mut buf: List[UInt8]) -> String:
    try:
        return "ok:" + String(r.next_row_raw(buf))
    except e:
        return String(e)


def frame_next(mut d: ApngDecoder, alpha: AlphaMode) -> String:
    try:
        var f = d.next_frame(alpha)
        return "ok:" + String(Bool(f))
    except e:
        return String(e)


def dec_rgba_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_rgba8(png, lim)
        return "ok"
    except e:
        return String(e)


def dec_premul_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_premultiplied_rgba8(png, lim)
        return "ok"
    except e:
        return String(e)


def dec_rgb_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_rgb8(png, lim)
        return "ok"
    except e:
        return String(e)


def dec_raw_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_raw(png, lim)
        return "ok"
    except e:
        return String(e)


def rowreader_new_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = PngRowReader(png, lim)
        return "ok"
    except e:
        return String(e)


def apng_new_err(png: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = ApngDecoder(png.copy(), lim)
        return "ok"
    except e:
        return String(e)


def collect_stream_rgba(png: List[UInt8], lim: DecodeLimits, alpha: AlphaMode, w: Int) raises -> List[UInt8]:
    var reader = PngStreamReader(png.copy(), lim)
    var got = List[UInt8]()
    var row = List[UInt8](length=w * 4, fill=0)
    while reader.next_row_rgba8(alpha, row):
        got.extend(row.copy())
    return got^


def test_many_idat_chunks_stream_and_read_info_without_span_table_allocation() raises:
    var rgba = prng_bytes(42, 32 * 32 * 4)
    var base = encode_rgba8_with_options(32, 32, rgba, opts_of(1, FilterStrategy.None_))
    var chunk_size = max(len(base) // 80, 1)
    var multi = split_idat(base, chunk_size)
    var idat_count = 0
    var pos = 8
    while pos + 12 <= len(multi):
        var ln = be32_at(multi, pos)
        if multi[pos + 4] == 73 and multi[pos + 5] == 68 and multi[pos + 6] == 65 and multi[pos + 7] == 84:
            idat_count += 1
        pos += 12 + ln
    assert_true(idat_count >= 65, "expected >= 65 IDAT chunks, got " + String(idat_count))

    var tight = DecodeLimits(32, 32, 1024, 1024)
    var info = read_info(multi, tight)
    assert_equal(info.width, 32)
    assert_equal(info.height, 32)
    assert_bytes_equal(collect_stream_rgba(multi, tight, AlphaMode.Straight, 32), rgba)


def test_two_idat_incompressible_64x64_rgba8_decodes_at_exact_filtered_budget() raises:
    var rgba = prng_bytes(99, 64 * 64 * 4)
    var base = encode_rgba8_with_options(64, 64, rgba, opts_of(0, FilterStrategy.None_))
    var split = split_idat(base, (64 * 64 * 4) // 2)
    var exact_filtered = 64 * (64 * 4 + 1)
    var limits = DecodeLimits(64, 64, 64 * 64, exact_filtered)
    assert_bytes_equal(decode_rgba8(split, limits).pixels, rgba)

    var iend = len(split) - 12
    var with_tail = slice_list(split, 0, iend)
    with_tail.extend(make_chunk("IDAT", [UInt8(0)]))
    with_tail.extend(slice_list(split, iend, len(split)))
    assert_equal(dec_rgba_err(with_tail, limits), "TrailingData")


def test_apng_decoder_fast_rejects_still_png_before_crc_checking_idat() raises:
    var still = png_signature()
    still.extend(make_chunk("IHDR", ihdr_p(4, 4, 8, 6)))
    var bad_idat = make_chunk("IDAT", [UInt8(0xDE), 0xAD, 0xBE, 0xEF])
    bad_idat[len(bad_idat) - 1] = bad_idat[len(bad_idat) - 1] ^ 0xFF
    still.extend(bad_idat^)
    still.extend(make_chunk("IEND", List[UInt8]()))
    assert_equal(apng_new_err(still, DecodeLimits.default()), "MissingData")


def test_stream_reader_verifies_idat_crc_as_visited() raises:
    var rgba = prng_bytes(7, 8 * 8 * 4)
    var base = encode_rgba8_with_options(8, 8, rgba, opts_of(1, FilterStrategy.None_))
    var split = split_idat(base, 32)
    var bad_crc = split.copy()
    var iend = len(bad_crc) - 12
    bad_crc[iend - 1] = bad_crc[iend - 1] ^ 1
    var reader = PngStreamReader(bad_crc^, DecodeLimits.default())
    var row = List[UInt8](length=8 * 4, fill=0)
    var err = String()
    while err.byte_length() == 0:
        try:
            if not reader.next_row_rgba8(AlphaMode.Straight, row):
                break
        except e:
            err = String(e)
    assert_true(err.startswith("CrcMismatch { chunk: [73, 68, 65, 84]"), err)


def two_row_png(ihdr: List[UInt8], extra: List[List[UInt8]], z: List[UInt8]) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr))
    for i in range(len(extra)):
        out.extend(extra[i].copy())
    out.extend(make_chunk("IDAT", z))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def test_stream_and_row_readers_latch_crc_filter_and_palette_errors_without_swallowing_or_corrupting() raises:
    var limits = DecodeLimits.default()
    var small_rgba = prng_bytes(11, 2 * 2 * 4)
    var good_png = encode_rgba8_with_options(2, 2, small_rgba, opts_of(1, FilterStrategy.None_))
    var sr_ok = PngStreamReader(good_png^, limits)
    var b7 = List[UInt8](length=7, fill=0)
    assert_equal(r_rgba(sr_ok, AlphaMode.Straight, b7), "InvalidBufferLength { expected: 8, actual: 7 }")
    var b6 = List[UInt8](length=6, fill=0)
    assert_equal(r_rgb(sr_ok, b6), "UnsupportedFormat")
    var row8 = List[UInt8](length=8, fill=0)
    assert_true(sr_ok.next_row_rgba8(AlphaMode.Straight, row8))
    assert_bytes_equal(row8, slice_list(small_rgba, 0, 8))
    assert_true(sr_ok.next_row_rgba8(AlphaMode.Straight, row8))
    assert_bytes_equal(row8, slice_list(small_rgba, 8, 16))
    assert_true(not sr_ok.next_row_rgba8(AlphaMode.Straight, row8))

    var rgba = prng_bytes(17, 8 * 8 * 4)
    var base = encode_rgba8_with_options(8, 8, rgba, opts_of(1, FilterStrategy.None_))
    var bad_crc = split_idat(base, 32)
    var iend = len(bad_crc) - 12
    bad_crc[iend - 1] = bad_crc[iend - 1] ^ 1
    var sr_crc = PngStreamReader(bad_crc^, limits)
    var row32 = List[UInt8](length=32, fill=0)
    var crc_err = String()
    for _ in range(8):
        var r = r_rgba(sr_crc, AlphaMode.Straight, row32)
        if r == "ok:True":
            continue
        assert_true(r != "ok:False", "expected CrcMismatch before EOF")
        crc_err = r
        break
    assert_true(crc_err.startswith("CrcMismatch { chunk: [73, 68, 65, 84]"), crc_err)
    var row1 = List[UInt8](length=1, fill=0)
    assert_equal(r_rgba(sr_crc, AlphaMode.Straight, row1), "InvalidBufferLength { expected: 32, actual: 1 }")
    assert_equal(r_rgba(sr_crc, AlphaMode.Straight, row32), crc_err)
    assert_equal(r_rgba(sr_crc, AlphaMode.Straight, row32), crc_err)

    var trailing = png_signature()
    trailing.extend(make_chunk("IHDR", ihdr_p(1, 1, 8, 6)))
    trailing.extend(make_chunk("IDAT", compress_zlib([UInt8(0), 1, 2, 3, 4], 1)))
    trailing.extend(make_chunk("IDAT", [UInt8(0)]))
    trailing.extend(make_chunk("IEND", List[UInt8]()))
    var sr_tail = PngStreamReader(trailing^, limits)
    var px4 = List[UInt8](length=4, fill=0)
    assert_equal(r_rgba(sr_tail, AlphaMode.Straight, px4), "TrailingData")
    assert_equal(r_rgba(sr_tail, AlphaMode.Straight, px4), "TrailingData")

    var bad_filter = png_signature()
    bad_filter.extend(make_chunk("IHDR", ihdr_p(1, 2, 8, 2)))
    bad_filter.extend(make_chunk("IDAT", compress_zlib([UInt8(5), 10, 20, 30, 0, 40, 50, 60], 1)))
    bad_filter.extend(make_chunk("IEND", List[UInt8]()))
    var px3 = List[UInt8](length=3, fill=0)
    var sr_flt = PngStreamReader(bad_filter.copy(), limits)
    assert_equal(r_rgba(sr_flt, AlphaMode.Straight, px4), "InvalidFilter(5)")
    assert_equal(r_rgba(sr_flt, AlphaMode.Straight, px4), "InvalidFilter(5)")
    assert_equal(r_rgb(sr_flt, px3), "InvalidFilter(5)")

    var rr_flt = PngRowReader(bad_filter, limits)
    assert_equal(rr_raw(rr_flt, px3), "InvalidFilter(5)")
    assert_equal(rr_raw(rr_flt, px3), "InvalidFilter(5)")
    assert_equal(rr_rgba(rr_flt, AlphaMode.Straight, px4), "InvalidFilter(5)")
    assert_equal(rr_rgb(rr_flt, px3), "InvalidFilter(5)")

    for k in range(2):
        var h = 2 if k == 0 else 1
        var raw_rows: List[UInt8] = [0, 5, 2, 0] if k == 0 else [0, 5]
        var bad_pal = png_signature()
        bad_pal.extend(make_chunk("IHDR", ihdr_p(1, h, 8, 3)))
        bad_pal.extend(make_chunk("PLTE", [UInt8(1), 2, 3, 4, 5, 6]))
        bad_pal.extend(make_chunk("IDAT", compress_zlib(raw_rows, 1)))
        bad_pal.extend(make_chunk("IEND", List[UInt8]()))

        var sr_pal = PngStreamReader(bad_pal.copy(), limits)
        assert_equal(r_rgba(sr_pal, AlphaMode.Straight, px4), "InvalidPalette")
        assert_equal(r_rgba(sr_pal, AlphaMode.Straight, px4), "InvalidPalette")
        assert_equal(r_rgb(sr_pal, px3), "InvalidPalette")

        var sr_pal_rgb = PngStreamReader(bad_pal.copy(), limits)
        assert_equal(r_rgb(sr_pal_rgb, px3), "InvalidPalette")
        assert_equal(r_rgb(sr_pal_rgb, px3), "InvalidPalette")
        assert_equal(r_rgba(sr_pal_rgb, AlphaMode.Straight, px4), "InvalidPalette")

        var raw1 = List[UInt8](length=1, fill=0)
        var rr_pal = PngRowReader(bad_pal, limits)
        assert_equal(rr_rgba(rr_pal, AlphaMode.Straight, px4), "InvalidPalette")
        assert_equal(rr_rgba(rr_pal, AlphaMode.Straight, px4), "InvalidPalette")
        assert_equal(rr_raw(rr_pal, raw1), "InvalidPalette")

        var rr_pal_rgb = PngRowReader(bad_pal, limits)
        assert_equal(rr_rgb(rr_pal_rgb, px3), "InvalidPalette")
        assert_equal(rr_rgb(rr_pal_rgb, px3), "InvalidPalette")


def test_apng_decoder_latches_trailing_chunk_errors_instead_of_returning_none_on_retry() raises:
    var limits = DecodeLimits.default()
    var idat = compress_zlib([UInt8(0), 10, 20, 30, 40], 1)
    var expected = ["UnsupportedCriticalChunk([65, 98, 67, 100])", "InvalidAnimation", "TrailingData"]
    for k in range(3):
        var tail = List[UInt8]()
        var extra = False
        if k == 0:
            tail.extend(make_chunk("AbCd", List[UInt8]()))
        elif k == 1:
            tail.extend(make_chunk("fcTL", fctl_p(1, 1, 1)))
        else:
            tail.extend(make_chunk("tEXt", [UInt8(107), 0, 118]))
            extra = True
        tail.extend(make_chunk("IEND", List[UInt8]()))
        var apng = png_signature()
        apng.extend(make_chunk("IHDR", ihdr_p(1, 1, 8, 6)))
        apng.extend(actl_c(1, 0))
        apng.extend(make_chunk("fcTL", fctl_p(0, 1, 1)))
        apng.extend(make_chunk("IDAT", idat))
        apng.extend(tail^)
        if extra:
            apng.append(0)
        var dec = ApngDecoder(apng^, limits)
        var f = dec.next_frame(AlphaMode.Straight)
        var want: List[UInt8] = [10, 20, 30, 40]
        assert_bytes_equal(f.value().pixels, want)
        assert_equal(frame_next(dec, AlphaMode.Straight), expected[k])
        assert_equal(frame_next(dec, AlphaMode.Straight), expected[k])
        assert_equal(frame_next(dec, AlphaMode.Premultiplied), expected[k])
        assert_equal(dec.decoded_frames, 1)

    var bad_seq = png_signature()
    bad_seq.extend(make_chunk("IHDR", ihdr_p(1, 1, 8, 6)))
    bad_seq.extend(actl_c(2, 0))
    bad_seq.extend(make_chunk("fcTL", fctl_p(0, 1, 1)))
    bad_seq.extend(make_chunk("IDAT", idat))
    bad_seq.extend(make_chunk("fcTL", fctl_p(2, 1, 1)))
    bad_seq.extend(make_chunk("IEND", List[UInt8]()))
    var dec = ApngDecoder(bad_seq^, limits)
    assert_equal(frame_next(dec, AlphaMode.Straight), "ok:True")
    assert_equal(frame_next(dec, AlphaMode.Straight), "InvalidAnimation")
    assert_equal(frame_next(dec, AlphaMode.Straight), "InvalidAnimation")
    assert_equal(dec.decoded_frames, 1)


def test_multi_idat_wide_png_streams_across_window_and_chunk_boundaries() raises:
    var w = 128
    var h = 96
    var rgba = prng_bytes(2026, w * h * 4)
    for y in range(h):
        if y % 6 == 0:
            var row = y * w * 4
            for i in range(256):
                rgba[row + i] = UInt8(y & 255)
    var limits = DecodeLimits.default()
    var comps = [1, 6]
    var chunk_sizes = [15, 16, 17, 257, 258, 1024]
    for ci in range(2):
        var base = encode_rgba8_with_options(w, h, rgba, opts_of(comps[ci], FilterStrategy.Sub))
        for si in range(6):
            var split = split_idat(base, chunk_sizes[si])
            assert_bytes_equal(collect_stream_rgba(split, limits, AlphaMode.Straight, w), rgba, "stream")
            assert_bytes_equal(decode_rgba8(split, limits).pixels, rgba, "full")


def collect_idat_lengths(png: List[UInt8], mut payload: List[UInt8]) raises -> List[Int]:
    var pos = 8
    var lengths = List[Int]()
    while pos + 12 <= len(png):
        var ln = be32_at(png, pos)
        if png[pos + 4] == 73 and png[pos + 5] == 68 and png[pos + 6] == 65 and png[pos + 7] == 84:
            lengths.append(ln)
            payload.extend(slice_list(png, pos + 8, pos + 8 + ln))
        pos += 12 + ln
    assert_equal(pos, len(png))
    return lengths^


def test_streaming_encode_matches_one_shot_zlib_across_window_and_filters() raises:
    var w = 256
    var h = 320
    var row_bytes = w * 4
    var rgba = prng_bytes(77777, row_bytes * h)
    for y in range(80):
        for i in range(row_bytes):
            rgba[y * row_bytes + i] = 0x20
    for y in range(160, 240):
        for i in range(row_bytes):
            rgba[y * row_bytes + i] = rgba[(y - 31) * row_bytes + i]
    var raw_filtered = List[UInt8]()
    for y in range(h):
        raw_filtered.append(0)
        raw_filtered.extend(slice_list(rgba, y * row_bytes, (y + 1) * row_bytes))
    var limits = DecodeLimits.default()
    var levels = [0, 1, 3, 6]
    for li in range(4):
        var png = encode_rgba8_with_options(w, h, rgba, opts_of(levels[li], FilterStrategy.None_))
        var idat = List[UInt8]()
        var lengths = collect_idat_lengths(png, idat)
        assert_equal(len(lengths), 1)
        assert_bytes_equal(idat, compress_zlib(raw_filtered, levels[li]), "level " + String(levels[li]))
        assert_bytes_equal(decode_rgba8(png, limits).pixels, rgba)
    var fs = [FilterStrategy.Sub, FilterStrategy.Up, FilterStrategy.Average, FilterStrategy.Paeth, FilterStrategy.Adaptive]
    for fi in range(5):
        var o = opts_of(1, fs[fi])
        var icc = sbytes("fake-icc-profile-bytes")
        if fs[fi] == FilterStrategy.Adaptive:
            o.iccp_name = Optional[String]("sRGB")
            o.iccp_data = icc.copy()
        var png = encode_rgba8_with_options(w, h, rgba, o)
        var decoded = decode_rgba8(png, limits)
        assert_bytes_equal(decoded.pixels, rgba, "filter " + String(fi))
        if fs[fi] == FilterStrategy.Adaptive:
            assert_bytes_equal(decoded.info.iccp.value().data, icc)


def test_streaming_encode_splits_idat_chunks_at_16_mib_boundary() raises:
    var w = 2048
    var h = 2048
    var rgba = List[UInt8](capacity=w * h * 4)
    for i in range(w * h * 4):
        rgba.append(UInt8(((i * 31) >> 3) & 255))
    var png = encode_rgba8_with_options(w, h, rgba, opts_of(0, FilterStrategy.None_))
    var max_idat = 16 * 1024 * 1024
    var filtered_len = (w * 4 + 1) * h
    var expected_zlib = 2 + filtered_len + ((filtered_len + 65534) // 65535) * 5 + 4
    var idat = List[UInt8]()
    var lengths = collect_idat_lengths(png, idat)
    assert_equal(len(lengths), 2)
    assert_equal(lengths[0], max_idat)
    assert_equal(lengths[1], expected_zlib - max_idat)
    assert_equal(len(idat), expected_zlib)
    assert_bytes_equal(decode_rgba8(png, DecodeLimits.default()).pixels, rgba)


def row_reader_rgba8(png: List[UInt8], alpha: AlphaMode, w: Int, h: Int) raises -> List[UInt8]:
    var reader = PngRowReader(png, DecodeLimits.default())
    var row_len = w * 4
    var out = List[UInt8]()
    var row = List[UInt8](length=row_len, fill=0)
    while reader.next_row_rgba8(alpha, row):
        out.extend(row.copy())
    assert_equal(len(out), row_len * h)
    return out^


def row_reader_rgb8(png: List[UInt8], w: Int, h: Int) raises -> List[UInt8]:
    var reader = PngRowReader(png, DecodeLimits.default())
    var row_len = w * 3
    var out = List[UInt8]()
    var row = List[UInt8](length=row_len, fill=0)
    while reader.next_row_rgb8(row):
        out.extend(row.copy())
    assert_equal(len(out), row_len * h)
    return out^


def build_raw_idat_png(w: Int, h: Int, depth: Int, ct: Int, parts: List[List[UInt8]]) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr_p(w, h, depth, ct)))
    for i in range(len(parts)):
        out.extend(make_chunk("IDAT", parts[i]))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def one_part(z: List[UInt8]) -> List[List[UInt8]]:
    var p = List[List[UInt8]]()
    p.append(z.copy())
    return p^


def two_parts(a: List[UInt8], b: List[UInt8]) -> List[List[UInt8]]:
    var p = List[List[UInt8]]()
    p.append(a.copy())
    p.append(b.copy())
    return p^


def color_from_code(c: Int) -> ColorType:
    return ColorType.from_byte(UInt8(c)).value()


def depth_from(bits: Int) -> BitDepth:
    return BitDepth.from_byte(UInt8(bits)).value()


def test_tail_inflate_matches_row_reader_across_narrow_formats_filters_and_chunks() raises:
    var limits = DecodeLimits.default()
    var f_ct = [2, 2, 4, 0, 0, 0, 0, 0, 0, 3, 3, 3, 3]
    var f_bits = [8, 8, 8, 1, 2, 4, 8, 8, 16, 1, 4, 8, 8]
    var f_trns = [False, True, False, False, False, False, False, True, False, True, True, False, True]
    var dims_w = [1, 1, 2, 17, 17]
    var dims_h = [1, 5, 1, 1, 9]
    var filters = [FilterStrategy.None_, FilterStrategy.Sub, FilterStrategy.Up, FilterStrategy.Average, FilterStrategy.Paeth]
    var pal256 = List[UInt8]()
    var trns_idx_all = List[UInt8]()
    for i in range(256):
        pal256.append(UInt8((i * 37) & 255))
        pal256.append(UInt8(((i * 91) ^ 0x5A) & 255))
        pal256.append(UInt8(255 - i))
        trns_idx_all.append(UInt8(0) if i % 7 == 0 else UInt8((i * 19) & 255))
    var trns_gray: List[UInt8] = [0x00, 0x2A]
    var trns_rgb: List[UInt8] = [0x00, 0x11, 0x00, 0x22, 0x00, 0x33]

    var seed = UInt64(1001)
    for fi in range(13):
        var ct = color_from_code(f_ct[fi])
        var depth = depth_from(f_bits[fi])
        var with_trns = f_trns[fi]
        var pal = Optional[List[UInt8]]()
        if ct == ColorType.Indexed:
            pal = Optional[List[UInt8]](slice_list(pal256, 0, (1 << depth.bits()) * 3))
        var trns = Optional[List[UInt8]]()
        if with_trns:
            if ct == ColorType.Indexed:
                trns = Optional[List[UInt8]](slice_list(trns_idx_all, 0, 1 << depth.bits()))
            elif ct == ColorType.Grayscale:
                trns = Optional[List[UInt8]](trns_gray.copy())
            elif ct == ColorType.Rgb:
                trns = Optional[List[UInt8]](trns_rgb.copy())
        var is_opaque = (not ct.has_alpha()) and (not trns)
        for di in range(5):
            var w = dims_w[di]
            var h = dims_h[di]
            var row_bytes = (w * ct.channels() * depth.bits() + 7) // 8
            seed += 1
            var raw = prng_bytes(seed, row_bytes * h)
            if with_trns and ct == ColorType.Grayscale and len(raw) > 0:
                raw[0] = 0x2A
            elif with_trns and ct == ColorType.Rgb and len(raw) >= 3:
                raw[0] = 0x11
                raw[1] = 0x22
                raw[2] = 0x33
            for fk in range(5):
                var opts = opts_of(1, filters[fk])
                var single = encode_raw(w, h, ct, depth, raw, pal.copy(), trns.copy(), opts)
                var multi = split_idat(single, 7)
                var exp_straight = row_reader_rgba8(single, AlphaMode.Straight, w, h)
                var exp_premul = row_reader_rgba8(single, AlphaMode.Premultiplied, w, h)
                for kind in range(2):
                    var png = single.copy() if kind == 0 else multi.copy()
                    var label = String("single" if kind == 0 else "multi") + " fmt=" + String(fi) + " " + String(w) + "x" + String(h)
                    assert_bytes_equal(decode_rgba8(png, limits).pixels, exp_straight, label)
                    assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, exp_premul, label + " premul")
                    if is_opaque:
                        assert_bytes_equal(decode_rgb8(png, limits).pixels, row_reader_rgb8(single, w, h), label + " rgb")

    var lw = 160
    var lh = 160
    var big_rgb = prng_bytes(8888, lw * lh * 3)
    var big_single = encode_raw(lw, lh, ColorType.Rgb, BitDepth.Eight, big_rgb, None, None, opts_of(1, FilterStrategy.Paeth))
    var big_multi = split_idat(big_single, 512)
    var exp_big = row_reader_rgba8(big_single, AlphaMode.Straight, lw, lh)
    assert_bytes_equal(decode_rgba8(big_single, limits).pixels, exp_big)
    assert_bytes_equal(decode_rgba8(big_multi, limits).pixels, exp_big)

    var sub_raw: List[UInt8] = [0, 10, 20, 30, 40, 50, 60, 0, 70, 80, 90, 100, 110, 120]
    var sub_z = compress_zlib(sub_raw, 1)
    var mid = len(sub_z) // 2
    var apng = png_signature()
    apng.extend(make_chunk("IHDR", ihdr_p(4, 3, 8, 2)))
    apng.extend(actl_c(1, 0))
    apng.extend(make_chunk("IDAT", compress_zlib(List[UInt8](length=3 * 13, fill=0), 1)))
    apng.extend(make_chunk("fcTL", fctl_p(0, 2, 2)))
    apng.extend(make_chunk("fdAT", seq_payload(1, slice_list(sub_z, 0, mid))))
    apng.extend(make_chunk("tEXt", [UInt8(107), 0, 118]))
    apng.extend(make_chunk("fdAT", seq_payload(2, slice_list(sub_z, mid, len(sub_z)))))
    apng.extend(make_chunk("IEND", List[UInt8]()))
    var adec = ApngDecoder(apng^, limits)
    var fo = adec.next_frame(AlphaMode.Straight)
    var frame = fo.take()
    var want: List[UInt8] = [10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255, 100, 110, 120, 255]
    assert_bytes_equal(frame.pixels, want)


def test_tail_inflate_error_parity_single_and_multi_chunk_and_lz77_isolation() raises:
    var limits = DecodeLimits.default()
    var valid_z = compress_zlib(List[UInt8](length=26, fill=0), 1)
    var half = len(valid_z) // 2
    var z_a = slice_list(valid_z, 0, half)
    var z_b = slice_list(valid_z, half, len(valid_z))
    var ok_single = build_raw_idat_png(4, 2, 8, 2, one_part(valid_z))
    var ok_multi = build_raw_idat_png(4, 2, 8, 2, two_parts(z_a, z_b))
    assert_err_eq(dec_rgba_err(ok_single, DecodeLimits(4, 2, 8, 31)), "MemoryLimitExceeded { needed: Some(32), max: 31 }")
    assert_equal(len(decode_rgba8(ok_single, DecodeLimits(4, 2, 8, 32)).pixels), 32)
    assert_equal(len(decode_rgba8(ok_multi, DecodeLimits(4, 2, 8, 32)).pixels), 32)

    assert_equal(dec_rgba_err(build_raw_idat_png(4, 2, 8, 2, one_part(List[UInt8]())), limits), "UnexpectedEof")
    check_rgb_err(slice_list(valid_z, 0, len(valid_z) - 1), "UnexpectedEof", "truncated")
    check_rgb_err(compress_zlib(List[UInt8](length=25, fill=0), 1), "UnexpectedEof", "short")
    check_rgb_err(compress_zlib(List[UInt8](length=27, fill=0), 0), "MemoryLimitExceeded { needed: Some(27), max: 26 }", "oversized_stored")
    var over_huff = compress_zlib(List[UInt8](length=27, fill=0), 1)
    var over_single = build_raw_idat_png(4, 2, 8, 2, one_part(over_huff))
    var over_split = split_idat(over_single, 3)
    assert_equal(dec_rgba_err(over_single, limits), rowreader_new_err(over_single, limits))
    assert_equal(dec_rgba_err(over_split, limits), rowreader_new_err(over_split, limits))

    var trailing_z = valid_z.copy()
    trailing_z.append(0)
    check_rgb_err(trailing_z, "TrailingData", "trailing_inline")
    assert_equal(
        dec_rgba_err(build_raw_idat_png(4, 2, 8, 2, two_parts(valid_z, [UInt8(0)])), limits), "TrailingData"
    )

    var bad_adler = valid_z.copy()
    bad_adler[len(bad_adler) - 1] = bad_adler[len(bad_adler) - 1] ^ 0xFF
    check_rgb_err(bad_adler, "Deflate(ChecksumMismatch)", "bad_adler")

    for k in range(2):
        var bad_crc = ok_single.copy() if k == 0 else ok_multi.copy()
        var p = len(bad_crc) - 13
        bad_crc[p] = bad_crc[p] ^ 0xFF
        var e = dec_rgba_err(bad_crc, limits)
        assert_true(e.startswith("CrcMismatch { chunk: [73, 68, 65, 84]"), e)

    var backref_at_zero: List[UInt8] = [0x78, 0x01, 0x03, 0x02, 0x00, 0x00, 0x00, 0x00, 0x01]
    check_rgb_err(backref_at_zero, "Deflate(InvalidDistance)", "lz77_zero")
    var backref_fast: List[UInt8] = [
        0x78, 0x01, 0x63, 0x00, 0x42, 0x06, 0x06, 0x06, 0x06, 0x06, 0x06, 0x06, 0x06, 0x06,
        0x06, 0x06, 0x06, 0x06, 0x06, 0x06, 0x06, 0x00, 0x00, 0x00, 0x00, 0x01,
    ]
    var fa = slice_list(backref_fast, 0, len(backref_fast) // 2)
    var fb = slice_list(backref_fast, len(backref_fast) // 2, len(backref_fast))
    assert_equal(dec_rgba_err(build_raw_idat_png(20, 10, 8, 2, one_part(backref_fast)), limits), "Deflate(InvalidDistance)")
    assert_equal(dec_rgba_err(build_raw_idat_png(20, 10, 8, 2, two_parts(fa, fb)), limits), "Deflate(InvalidDistance)")

    assert_err_eq(
        dec_rgb_err(build_raw_idat_png(4, 2, 8, 0, one_part(compress_zlib(List[UInt8](length=11, fill=0), 0))), limits),
        "MemoryLimitExceeded { needed: Some(11), max: 10 }",
    )
    assert_equal(
        dec_rgb_err(build_raw_idat_png(4, 2, 8, 0, one_part(compress_zlib(List[UInt8](length=9, fill=0), 1))), limits),
        "UnexpectedEof",
    )
    assert_equal(
        dec_rgb_err(build_raw_idat_png(4, 2, 8, 0, one_part(backref_at_zero)), limits), "Deflate(InvalidDistance)"
    )


def check_rgb_err(z: List[UInt8], expected: String, label: String) raises:
    var limits = DecodeLimits.default()
    var single = build_raw_idat_png(4, 2, 8, 2, one_part(z))
    assert_err_eq(dec_rgba_err(single, limits), expected, "single " + label)
    assert_err_eq(rowreader_new_err(single, limits), expected, "ref single " + label)
    if len(z) >= 2:
        var a = slice_list(z, 0, len(z) // 2)
        var b = slice_list(z, len(z) // 2, len(z))
        var multi = build_raw_idat_png(4, 2, 8, 2, two_parts(a, b))
        assert_err_eq(dec_rgba_err(multi, limits), expected, "multi " + label)
        assert_err_eq(rowreader_new_err(multi, limits), expected, "ref multi " + label)


def with_empty_idats(png: List[UInt8]) -> List[UInt8]:
    var out = png_signature()
    var pos = 8
    var saw = False
    while pos + 12 <= len(png):
        var ln = be32_at(png, pos)
        var is_idat = png[pos + 4] == 73 and png[pos + 5] == 68 and png[pos + 6] == 65 and png[pos + 7] == 84
        if is_idat and not saw:
            out.extend(make_chunk("IDAT", List[UInt8]()))
            saw = True
        out.extend(slice_list(png, pos, pos + 12 + ln))
        if is_idat:
            out.extend(make_chunk("IDAT", List[UInt8]()))
        pos += 12 + ln
    return out^


def build_adam7_filtered(w: Int, h: Int, ct: ColorType, depth: BitDepth, native: List[UInt8]) -> List[UInt8]:
    var px0 = [0, 4, 0, 2, 0, 1, 0]
    var py0 = [0, 0, 4, 0, 2, 0, 1]
    var pdx = [8, 8, 4, 4, 2, 2, 1]
    var pdy = [8, 8, 8, 4, 4, 2, 2]
    var bits = depth.bits()
    var ch = ct.channels()
    var full_rb = (w * ch * bits + 7) // 8
    var bpp = (ch * bits + 7) // 8
    var filtered = List[UInt8]()
    var row_idx = 1
    for p in range(7):
        var x0 = px0[p]
        var y0 = py0[p]
        var dx = pdx[p]
        var dy = pdy[p]
        if w <= x0 or h <= y0:
            continue
        var pw = (w - 1 - x0) // dx + 1
        var ph = (h - 1 - y0) // dy + 1
        var prb = (pw * ch * bits + 7) // 8
        var prev = List[UInt8]()
        for py in range(ph):
            var src = (y0 + py * dy) * full_rb
            var cur = List[UInt8](length=prb, fill=0)
            for px in range(pw):
                var x = x0 + px * dx
                if bits >= 8:
                    var pb = ch * (bits // 8)
                    for k in range(pb):
                        cur[px * pb + k] = native[src + x * pb + k]
                else:
                    var mask = (1 << bits) - 1
                    var ppb = 8 // bits
                    var v = (Int(native[src + x // ppb]) >> (bits * (ppb - 1 - (x % ppb)))) & mask
                    cur[px // ppb] = cur[px // ppb] | UInt8(v << (bits * (ppb - 1 - (px % ppb))))
            filter_scanline(row_idx % 5, bpp, prev, cur, filtered)
            prev = cur^
            row_idx = (row_idx + 1) & 255
    return filtered^


def build_png_chunks(ihdr: List[UInt8], extra_kinds: List[String], extra_data: List[List[UInt8]], idats: List[List[UInt8]]) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr))
    for i in range(len(extra_kinds)):
        out.extend(make_chunk(extra_kinds[i], extra_data[i]))
    for i in range(len(idats)):
        out.extend(make_chunk("IDAT", idats[i]))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def test_wide_stream_and_row_reader_match_across_formats_filters_and_chunks() raises:
    var limits = DecodeLimits.default()
    var trns_rgb16: List[UInt8] = [0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC]
    var trns_gray16: List[UInt8] = [0xAB, 0xCD]
    var f_ct = [6, 6, 2, 2, 4, 0, 0]
    var f_bits = [8, 16, 16, 16, 16, 16, 16]
    var f_tr = [0, 0, 0, 1, 0, 0, 2]
    var sw = [1, 3, 17]
    var sh = [1, 5, 9]
    var filters = [FilterStrategy.None_, FilterStrategy.Sub, FilterStrategy.Up, FilterStrategy.Average, FilterStrategy.Paeth]
    var seed = UInt64(3301)
    for fi in range(7):
        var ct = color_from_code(f_ct[fi])
        var depth = depth_from(f_bits[fi])
        var trns = Optional[List[UInt8]]()
        if f_tr[fi] == 1:
            trns = Optional[List[UInt8]](trns_rgb16.copy())
        elif f_tr[fi] == 2:
            trns = Optional[List[UInt8]](trns_gray16.copy())
        var opaque = (not ct.has_alpha()) and (not trns)
        for di in range(3):
            var w = sw[di]
            var h = sh[di]
            var rb = (w * ct.channels() * depth.bits() + 7) // 8
            seed += 1
            var raw = prng_bytes(seed, rb * h)
            if trns:
                for i in range(len(trns.value())):
                    raw[i] = trns.value()[i]
            for fk in range(5):
                var opts = opts_of(1, filters[fk])
                var single = encode_raw(w, h, ct, depth, raw, None, trns.copy(), opts)
                var multi = split_idat(single, 7)
                var padded = with_empty_idats(multi)
                var exp_s = row_reader_rgba8(single, AlphaMode.Straight, w, h)
                var exp_p = row_reader_rgba8(single, AlphaMode.Premultiplied, w, h)
                assert_bytes_equal(row_reader_rgba8(multi, AlphaMode.Straight, w, h), exp_s)
                assert_bytes_equal(collect_stream_rgba(padded, limits, AlphaMode.Premultiplied, w), exp_p, "stream padded")
                for k in range(3):
                    var png = single.copy()
                    if k == 1:
                        png = multi.copy()
                    elif k == 2:
                        png = padded.copy()
                    assert_bytes_equal(decode_rgba8(png, limits).pixels, exp_s)
                    assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, exp_p)
                    assert_bytes_equal(decode_raw(png, limits).pixels, raw)
                    if opaque:
                        assert_bytes_equal(decode_rgb8(png, limits).pixels, row_reader_rgb8(multi, w, h))
    var raw16 = prng_bytes(3399, 64 * 80 * 8)
    var big = encode_raw(64, 80, ColorType.Rgba, BitDepth.Sixteen, raw16, None, None, opts_of(1, FilterStrategy.Paeth))
    var big_m = split_idat(big, 1024)
    var exp_big = row_reader_rgba8(big, AlphaMode.Premultiplied, 64, 80)
    assert_bytes_equal(decode_premultiplied_rgba8(big, limits).pixels, exp_big)
    assert_bytes_equal(decode_premultiplied_rgba8(big_m, limits).pixels, exp_big)
    var rr = PngRowReader(big_m, limits)
    var rr_all = List[UInt8]()
    var rbuf = List[UInt8](length=64 * 8, fill=0)
    while rr.next_row_raw(rbuf):
        rr_all.extend(rbuf.copy())
    assert_bytes_equal(rr_all, raw16)


def test_adam7_stream_matches_non_interlaced_across_sizes_depths_trns_and_apng() raises:
    var limits = DecodeLimits.default()
    var pal_flat: List[UInt8] = [10, 20, 30, 40, 80, 120, 200, 150, 50, 5, 250, 128]
    var trns_idx: List[UInt8] = [0, 128, 255]
    var trns_rgb16: List[UInt8] = [1, 2, 3, 4, 5, 6]
    var trns_gray16: List[UInt8] = [0, 0x7F]
    var opts = opts_of(1, FilterStrategy.None_)
    var seed = UInt64(4401)
    var f_ct = [6, 6, 2, 2, 0, 0, 0, 3]
    var f_bits = [8, 16, 16, 16, 16, 16, 4, 8]
    var f_pal = [False, False, False, False, False, False, False, True]
    var f_tr = [0, 0, 0, 1, 0, 2, 0, 3]
    var sw = [1, 3, 8, 9]
    var sh = [1, 5, 8, 9]
    for fi in range(8):
        var ct = color_from_code(f_ct[fi])
        var depth = depth_from(f_bits[fi])
        var with_pal = f_pal[fi]
        var trns = Optional[List[UInt8]]()
        if f_tr[fi] == 1:
            trns = Optional[List[UInt8]](trns_rgb16.copy())
        elif f_tr[fi] == 2:
            trns = Optional[List[UInt8]](trns_gray16.copy())
        elif f_tr[fi] == 3:
            trns = Optional[List[UInt8]](trns_idx.copy())
        for di in range(4):
            var w = sw[di]
            var h = sh[di]
            var rb = (w * ct.channels() * depth.bits() + 7) // 8
            seed += 1
            var raw = prng_bytes(seed, rb * h)
            if with_pal:
                for i in range(len(raw)):
                    raw[i] = raw[i] % 4
            elif trns:
                for i in range(len(trns.value())):
                    raw[i] = trns.value()[i]
            if depth == BitDepth.Four and w % 2 == 1:
                for y in range(h):
                    raw[y * rb + rb - 1] = raw[y * rb + rb - 1] & 0xF0
            var pal_arg = Optional[List[UInt8]](pal_flat.copy()) if with_pal else Optional[List[UInt8]]()
            var flat = encode_raw(w, h, ct, depth, raw, pal_arg, trns.copy(), opts)
            var ihdr = ihdr_p(w, h, depth.bits(), ct.code())
            ihdr[12] = 1
            var kinds = List[String]()
            var datas = List[List[UInt8]]()
            if with_pal:
                kinds.append("PLTE")
                datas.append(pal_flat.copy())
            if trns:
                kinds.append("tRNS")
                datas.append(trns.value().copy())
            var z = compress_zlib(build_adam7_filtered(w, h, ct, depth, raw), 2)
            var single = build_png_chunks(ihdr, kinds, datas, one_part(z))
            var multi = with_empty_idats(split_idat(single, 11))
            var exp_s = row_reader_rgba8(flat, AlphaMode.Straight, w, h)
            var exp_p = row_reader_rgba8(flat, AlphaMode.Premultiplied, w, h)
            var opaque = (not ct.has_alpha()) and (not trns)
            for k in range(2):
                var png = single.copy() if k == 0 else multi.copy()
                assert_bytes_equal(decode_rgba8(png, limits).pixels, exp_s)
                assert_bytes_equal(decode_premultiplied_rgba8(png, limits).pixels, exp_p)
                assert_bytes_equal(decode_raw(png, limits).pixels, raw)
                if opaque:
                    assert_bytes_equal(decode_rgb8(png, limits).pixels, row_reader_rgb8(flat, w, h))

    var sub = prng_bytes(4499, 3 * 5 * 8)
    var def_raw = List[UInt8](length=5 * 6 * 8, fill=0)
    var def_z = compress_zlib(build_adam7_filtered(5, 6, ColorType.Rgba, BitDepth.Sixteen, def_raw), 1)
    var sub_z = compress_zlib(build_adam7_filtered(3, 5, ColorType.Rgba, BitDepth.Sixteen, sub), 1)
    var mid = len(sub_z) // 2
    var ihdr = ihdr_p(5, 6, 16, 6)
    ihdr[12] = 1
    var apng = png_signature()
    apng.extend(make_chunk("IHDR", ihdr))
    apng.extend(actl_c(1, 0))
    apng.extend(make_chunk("IDAT", def_z))
    apng.extend(make_chunk("fcTL", fctl_p(0, 3, 5)))
    apng.extend(make_chunk("fdAT", seq_payload(1, slice_list(sub_z, 0, mid))))
    apng.extend(make_chunk("fdAT", seq_payload(2, List[UInt8]())))
    apng.extend(make_chunk("tEXt", [UInt8(107), 0, 118]))
    apng.extend(make_chunk("fdAT", seq_payload(3, slice_list(sub_z, mid, len(sub_z)))))
    apng.extend(make_chunk("IEND", List[UInt8]()))
    var exp_sub = encode_raw(3, 5, ColorType.Rgba, BitDepth.Sixteen, sub, None, None, opts)
    var adec = ApngDecoder(apng^, limits)
    var go = adec.next_frame(AlphaMode.Premultiplied)
    var got = go.take()
    assert_bytes_equal(got.pixels, row_reader_rgba8(exp_sub, AlphaMode.Premultiplied, 3, 5))


def run_mode(png: List[UInt8], limits: DecodeLimits, mode: Int) -> String:
    if mode == 0:
        return dec_rgba_err(png, limits)
    if mode == 1:
        return dec_premul_err(png, limits)
    if mode == 2:
        return dec_rgb_err(png, limits)
    if mode == 3:
        return dec_raw_err(png, limits)
    return rowreader_new_err(png, limits)


def check_cases(ihdr: List[UInt8], raw_len: Int, mode: Int) raises:
    var limits = DecodeLimits.default()
    var none_k = List[String]()
    var none_d = List[List[UInt8]]()
    var ok_z = compress_zlib(List[UInt8](length=raw_len, fill=0), 1)
    assert_equal(run_mode(build_png_chunks(ihdr, none_k, none_d, one_part(List[UInt8]())), limits, mode), "UnexpectedEof")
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
    expected.append("MemoryLimitExceeded { needed: Some(" + String(raw_len + 1) + "), max: " + String(raw_len) + " }")
    expected.append("TrailingData")
    expected.append("Deflate(ChecksumMismatch)")
    for i in range(5):
        var z = zs[i].copy()
        var a = slice_list(z, 0, len(z) // 2)
        var b = slice_list(z, len(z) // 2, len(z))
        assert_err_eq(run_mode(build_png_chunks(ihdr, none_k, none_d, one_part(z)), limits, mode), expected[i], "mode=" + String(mode) + " single " + String(i))
        assert_err_eq(run_mode(build_png_chunks(ihdr, none_k, none_d, two_parts(a, b)), limits, mode), expected[i], "mode=" + String(mode) + " split " + String(i))
    var over_h = compress_zlib(List[UInt8](length=raw_len + 1, fill=0), 1)
    var oe = run_mode(build_png_chunks(ihdr, none_k, none_d, one_part(over_h)), limits, mode)
    assert_true(oe.startswith("MemoryLimitExceeded") and oe.endswith("max: " + String(raw_len) + " }"), oe)
    assert_equal(run_mode(build_png_chunks(ihdr, none_k, none_d, two_parts(ok_z, [UInt8(0)])), limits, mode), "TrailingData")
    var a2 = slice_list(ok_z, 0, len(ok_z) // 2)
    var b2 = slice_list(ok_z, len(ok_z) // 2, len(ok_z))
    var bad_crc = build_png_chunks(ihdr, none_k, none_d, two_parts(a2, b2))
    var crc_pos = len(bad_crc) - 13
    bad_crc[crc_pos] = bad_crc[crc_pos] ^ 0xFF
    var ce = run_mode(bad_crc, limits, mode)
    assert_true(ce.startswith("CrcMismatch { chunk: [73, 68, 65, 84]"), ce)


def test_wide_adam7_and_row_reader_reject_corrupt_streams() raises:
    var limits = DecodeLimits.default()
    var a7_rgba16 = ihdr_p(3, 3, 16, 6)
    var a7_rgb16 = ihdr_p(3, 3, 16, 2)
    var a7_big = ihdr_p(64, 64, 16, 6)
    a7_rgba16[12] = 1
    a7_rgb16[12] = 1
    a7_big[12] = 1
    check_cases(ihdr_p(2, 2, 16, 6), 34, 0)
    check_cases(ihdr_p(2, 2, 8, 6), 18, 1)
    check_cases(ihdr_p(2, 2, 16, 2), 26, 2)
    check_cases(a7_rgba16, 78, 0)
    check_cases(a7_rgba16, 78, 3)
    check_cases(a7_rgb16, 60, 2)
    check_cases(ihdr_p(2, 2, 16, 6), 34, 4)
    check_cases(ihdr_p(64, 80, 16, 6), 41040, 0)
    check_cases(a7_big, 32888, 0)
    var ok1 = compress_zlib([UInt8(0), 1, 2, 3, 4], 1)
    var none_k = List[String]()
    var none_d = List[List[UInt8]]()
    var bad_empty = build_png_chunks(ihdr_p(1, 1, 8, 6), none_k, none_d, two_parts(ok1, List[UInt8]()))
    var bad_len = len(bad_empty)
    bad_empty[bad_len - 13] = bad_empty[bad_len - 13] ^ 0xFF
    var sr = PngStreamReader(bad_empty^, limits)
    var px4 = List[UInt8](length=4, fill=0)
    var e = r_rgba(sr, AlphaMode.Straight, px4)
    assert_true(e.startswith("CrcMismatch { chunk: [73, 68, 65, 84]"), e)


def test_tight_budget_uses_single_shot_and_rejects_oversized_wide_and_adam7() raises:
    var opts = opts_of(1, FilterStrategy.None_)
    var wide1 = encode_raw(1, 1, ColorType.Rgba, BitDepth.Sixteen, [UInt8(1), 2, 3, 4, 5, 6, 7, 8], None, None, opts)
    var want: List[UInt8] = [1, 3, 5, 7]
    assert_bytes_equal(decode_rgba8(wide1, DecodeLimits(1, 1, 1, 9)).pixels, want)
    assert_equal(dec_rgba_err(wide1, DecodeLimits(1, 1, 1, 8)), "MemoryLimitExceeded { needed: Some(9), max: 8 }")
    var a7_ihdr = ihdr_p(1, 1, 8, 6)
    a7_ihdr[12] = 1
    var none_k = List[String]()
    var none_d = List[List[UInt8]]()
    var a7_1 = build_png_chunks(a7_ihdr, none_k, none_d, one_part(compress_zlib([UInt8(0), 10, 20, 30, 40], 1)))
    var want2: List[UInt8] = [10, 20, 30, 40]
    assert_bytes_equal(decode_rgba8(a7_1, DecodeLimits(1, 1, 1, 5)).pixels, want2)
    assert_equal(dec_rgba_err(a7_1, DecodeLimits(1, 1, 1, 4)), "MemoryLimitExceeded { needed: Some(5), max: 4 }")
    var big_z = compress_zlib(List[UInt8](length=41040, fill=0), 1)
    var big = build_png_chunks(ihdr_p(64, 80, 16, 6), none_k, none_d, one_part(big_z))
    assert_true(dec_rgba_err(big, DecodeLimits(64, 80, 5120, 20000)).startswith("MemoryLimitExceeded"))
    assert_err_eq(dec_rgba_err(big, DecodeLimits(64, 80, 5120, 41039)), "MemoryLimitExceeded { needed: Some(41040), max: 41039 }")
    assert_equal(len(decode_rgba8(big, DecodeLimits(64, 80, 5120, 41040)).pixels), 20480)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
