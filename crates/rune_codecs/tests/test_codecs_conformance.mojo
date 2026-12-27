# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_conformance.mojo."""

from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true

from rune_deflate.container import compress_zlib
from rune_deflate.inflate import InflateScratch
from rune_codecs.codecs_error import AlphaMode, DecodeLimits, premultiply_channel, premultiply_rgba8
from rune_codecs.codecs_png_apng import ApngDecoder
from rune_codecs.codecs_png_decode import (
    PngRowReader,
    decode_premultiplied_rgba8,
    decode_raw,
    decode_rgb8,
    decode_rgba8,
    decode_with_scratch,
    read_header,
    read_info,
)
from rune_codecs.codecs_png_encode import (
    EncodeOptions,
    FilterStrategy,
    encode_gray8,
    encode_raw,
    encode_rgb8,
    encode_rgba16_with_options,
    encode_rgba8,
    encode_rgba8_with_options,
)
from rune_codecs.codecs_png_types import (
    ApngFrame,
    BitDepth,
    BlendOp,
    Chromaticities,
    Cicp,
    ColorType,
    DisposeOp,
    FrameControl,
    InterlaceMethod,
    PixelDimensions,
    SrgbIntent,
    Transparency,
    Unit,
    png_signature,
)
from rune_codecs.tests.codecs_test_util import (
    assert_bytes_equal,
    be32_at,
    ihdr_payload,
    make_chunk,
    push_be16,
    push_be32,
    rgba_err,
    slice_list,
)


def paeth(a: Int, b: Int, c: Int) -> Int:
    var p = a + b - c
    var pa = abs(p - a)
    var pb = abs(p - b)
    var pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def filter_scanline(ftype: Int, bpp: Int, prev: List[UInt8], row: List[UInt8], mut out: List[UInt8]):
    out.append(UInt8(ftype))
    for i in range(len(row)):
        var a = Int(row[i - bpp]) if i >= bpp else 0
        var b = Int(prev[i]) if len(prev) > 0 else 0
        var c = Int(prev[i - bpp]) if (i >= bpp and len(prev) > 0) else 0
        var pred = 0
        if ftype == 1:
            pred = a
        elif ftype == 2:
            pred = b
        elif ftype == 3:
            pred = (a + b) >> 1
        elif ftype == 4:
            pred = paeth(a, b, c)
        out.append(UInt8((Int(row[i]) - pred) & 255))


def build_adam7_filtered(w: Int, h: Int, ct: ColorType, depth: BitDepth, native: List[UInt8]) -> List[UInt8]:
    var x0 = [0, 4, 0, 2, 0, 1, 0]
    var y0 = [0, 0, 4, 0, 2, 0, 1]
    var dx = [8, 8, 4, 4, 2, 2, 1]
    var dy = [8, 8, 8, 4, 4, 2, 2]
    var bits = depth.bits()
    var ch = ct.channels()
    var full_rb = (w * ch * bits + 7) // 8
    var bpp = (ch * bits + 7) // 8
    var filtered = List[UInt8]()
    var row_idx = 0
    for pass_ in range(7):
        if w <= x0[pass_] or h <= y0[pass_]:
            continue
        var pw = (w - 1 - x0[pass_]) // dx[pass_] + 1
        var ph = (h - 1 - y0[pass_]) // dy[pass_] + 1
        var prb = (pw * ch * bits + 7) // 8
        var prev = List[UInt8]()
        for py in range(ph):
            var y = y0[pass_] + py * dy[pass_]
            var cur = List[UInt8](length=prb, fill=0)
            if bits >= 8:
                var pb = ch * (bits // 8)
                for px in range(pw):
                    var x = x0[pass_] + px * dx[pass_]
                    for k in range(pb):
                        cur[px * pb + k] = native[y * full_rb + x * pb + k]
            else:
                var mask = (1 << bits) - 1
                var ppb = 8 // bits
                for px in range(pw):
                    var x = x0[pass_] + px * dx[pass_]
                    var v = (Int(native[y * full_rb + x // ppb]) >> (bits * (ppb - 1 - (x % ppb)))) & mask
                    cur[px // ppb] = cur[px // ppb] | UInt8(v << (bits * (ppb - 1 - (px % ppb))))
            filter_scanline(row_idx % 5, bpp, prev, cur, filtered)
            prev = cur^
            row_idx = (row_idx + 1) & 255
    return filtered^


def build_adam7_png(
    w: Int,
    h: Int,
    ct: ColorType,
    depth: BitDepth,
    native: List[UInt8],
    palette: Optional[List[UInt8]],
    trns: Optional[List[UInt8]],
) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr_payload(w, h, depth.bits(), ct.code(), 1)))
    if palette:
        out.extend(make_chunk("PLTE", palette.value()))
    if trns:
        out.extend(make_chunk("tRNS", trns.value()))
    var z = compress_zlib(build_adam7_filtered(w, h, ct, depth, native), 4)
    out.extend(make_chunk("IDAT", z))
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
    var s = seed
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        s = s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        out.append(UInt8((s >> 33) & 255))
    return out^


def round16(v: Int) -> UInt8:
    return UInt8((v + 128) // 257)


def test_premultiply_channel_exhaustive_exact_rounding() raises:
    for c in range(256):
        for a in range(256):
            var expected = UInt8((c * a * 2 + 255) // 510)
            assert_equal(premultiply_channel(UInt8(c), UInt8(a)), expected, "c=" + String(c) + " a=" + String(a))
    var buf: List[UInt8] = [255, 128, 64, 0, 200, 100, 50, 255, 128, 128, 128, 128, 99]
    premultiply_rgba8(buf)
    var want: List[UInt8] = [0, 0, 0, 0, 200, 100, 50, 255, 64, 64, 64, 128, 99]
    assert_bytes_equal(buf, want)


def depth_from_bits(b: Int) -> BitDepth:
    if b == 1:
        return BitDepth.One
    if b == 2:
        return BitDepth.Two
    if b == 4:
        return BitDepth.Four
    if b == 8:
        return BitDepth.Eight
    return BitDepth.Sixteen


def test_png_all_color_types_bit_depths_and_filters() raises:
    var limits = DecodeLimits.default()
    var filters = [
        FilterStrategy.None_,
        FilterStrategy.Sub,
        FilterStrategy.Up,
        FilterStrategy.Average,
        FilterStrategy.Paeth,
        FilterStrategy.Adaptive,
    ]
    var gray_bits = [1, 2, 4, 8, 16]
    var sizes_w = [1, 3, 7, 13]
    var sizes_h = [1, 2, 5, 9]
    for di in range(5):
        var bits = gray_bits[di]
        var depth = depth_from_bits(bits)
        var max_v = (1 << bits) - 1
        for si in range(4):
            var w = sizes_w[si]
            var h = sizes_h[si]
            var rb = (w * bits + 7) // 8
            var raw = List[UInt8](length=rb * h, fill=0)
            var expected = List[UInt8]()
            for y in range(h):
                for x in range(w):
                    var v = (x * 37 + y * 91 + bits * 13) % (max_v + 1)
                    var g8: UInt8
                    if bits == 1:
                        g8 = UInt8(v * 255)
                    elif bits == 2:
                        g8 = UInt8(v * 85)
                    elif bits == 4:
                        g8 = UInt8(v * 17)
                    elif bits == 8:
                        g8 = UInt8(v)
                    else:
                        g8 = round16(v)
                    if bits == 16:
                        raw[y * rb + x * 2] = UInt8((v >> 8) & 255)
                        raw[y * rb + x * 2 + 1] = UInt8(v & 255)
                    else:
                        var ppb = 8 // bits
                        raw[y * rb + x // ppb] = raw[y * rb + x // ppb] | UInt8(v << (bits * (ppb - 1 - (x % ppb))))
                    expected.append(g8)
                    expected.append(g8)
                    expected.append(g8)
                    expected.append(255)
            var enc = encode_raw(w, h, ColorType.Grayscale, depth, raw, None, None, EncodeOptions())
            var dec = decode_rgba8(enc, limits)
            assert_bytes_equal(dec.pixels, expected, "gray depth=" + String(bits))
            assert_bytes_equal(decode_raw(enc, limits).pixels, raw)
            assert_equal(len(decode_rgb8(enc, limits).pixels), w * h * 3)

    var full_pal = List[UInt8]()
    for i in range(256):
        full_pal.append(UInt8((i * 7) & 255))
        full_pal.append(UInt8((i * 19) & 255))
        full_pal.append(UInt8((i * 43) & 255))
    var ibits = [1, 2, 4, 8]
    for di in range(4):
        var bits = ibits[di]
        var depth = depth_from_bits(bits)
        var plen = max((1 << bits) - 1, 2)
        var pal = slice_list(full_pal, 0, plen * 3)
        var trns = List[UInt8]()
        for i in range(plen // 2):
            trns.append(UInt8((i * 53) & 255))
        var w = 11
        var h = 7
        var rb = (w * bits + 7) // 8
        var ppb = 8 // bits
        var raw = List[UInt8](length=rb * h, fill=0)
        var expected = List[UInt8]()
        for y in range(h):
            for x in range(w):
                var idx = (x * 5 + y * 11) % plen
                raw[y * rb + x // ppb] = raw[y * rb + x // ppb] | UInt8(idx << (bits * (ppb - 1 - (x % ppb))))
                expected.append(pal[idx * 3])
                expected.append(pal[idx * 3 + 1])
                expected.append(pal[idx * 3 + 2])
                expected.append(trns[idx] if idx < len(trns) else UInt8(255))
        var enc = encode_raw(w, h, ColorType.Indexed, depth, raw, Optional[List[UInt8]](pal.copy()), Optional[List[UInt8]](trns.copy()), EncodeOptions())
        var dec = decode_rgba8(enc, limits)
        assert_bytes_equal(dec.pixels, expected)
        assert_true(Bool(dec.info.trns))
        match dec.info.trns.value():
            case Transparency.Indexed(t):
                assert_bytes_equal(t, trns)
            case _:
                assert_true(False, "expected indexed tRNS")
        assert_true(not dec.info.is_opaque())
        assert_equal(rgb_err_text(enc, limits), "UnsupportedFormat")
        var exp_pre = expected.copy()
        premultiply_rgba8(exp_pre)
        assert_bytes_equal(decode_premultiplied_rgba8(enc, limits).pixels, exp_pre)

    var cts = [ColorType.Rgb, ColorType.Rgba, ColorType.GrayscaleAlpha, ColorType.Rgb, ColorType.GrayscaleAlpha, ColorType.Rgba]
    var dps = [BitDepth.Eight, BitDepth.Eight, BitDepth.Eight, BitDepth.Sixteen, BitDepth.Sixteen, BitDepth.Sixteen]
    for k in range(6):
        var ct = cts[k]
        var depth = dps[k]
        var w = 19
        var h = 13
        var bpp = ct.channels() * (depth.bits() // 8)
        var raw = prng_bytes(UInt64(0xC0DE0000 + bpp), w * h * bpp)
        var baseline = List[UInt8]()
        var have = False
        for fi in range(6):
            var opts = EncodeOptions()
            opts.filter = filters[fi]
            opts.compression = 1
            var enc = encode_raw(w, h, ct, depth, raw, None, None, opts)
            assert_bytes_equal(decode_raw(enc, limits).pixels, raw, "raw roundtrip")
            var dec = decode_rgba8(enc, limits)
            if have:
                assert_bytes_equal(dec.pixels, baseline)
            else:
                baseline = dec.pixels.copy()
                have = True
            var exp_pre = dec.pixels.copy()
            premultiply_rgba8(exp_pre)
            assert_bytes_equal(decode_premultiplied_rgba8(enc, limits).pixels, exp_pre)

    var vals = [0, 128, 129, 256, 257, 32896, 65407, 65535]
    var be = List[UInt8]()
    for i in range(8):
        push_be16(be, vals[i])
    var enc16 = encode_rgba16_with_options(2, 1, be, EncodeOptions())
    var want: List[UInt8] = [0, 0, 1, 1, 1, 128, 255, 255]
    assert_bytes_equal(decode_rgba8(enc16, limits).pixels, want)
    assert_bytes_equal(decode_raw(enc16, limits).pixels, be)

    var g = prng_bytes(1, 35)
    assert_bytes_equal(decode_raw(encode_gray8(7, 5, g), limits).pixels, g)
    var rgb = prng_bytes(2, 35 * 3)
    assert_bytes_equal(decode_rgb8(encode_rgb8(7, 5, rgb), limits).pixels, rgb)
    var rgba = prng_bytes(3, 35 * 4)
    assert_bytes_equal(decode_rgba8(encode_rgba8(7, 5, rgba), limits).pixels, rgba)


def rgb_err_text(png: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_rgb8(png, limits)
        return "ok"
    except e:
        return String(e)


def test_png_adam7_interlacing_all_edge_sizes() raises:
    var limits = DecodeLimits.default()
    var pal: List[UInt8] = [10, 20, 30, 200, 100, 50, 5, 250, 120, 90, 90, 90]
    var trns_idx: List[UInt8] = [0, 128]
    var ws = [1, 1, 2, 2, 3, 4, 5, 7, 8, 17]
    var hs = [1, 2, 1, 2, 5, 4, 3, 9, 8, 13]
    var cts = [ColorType.Grayscale, ColorType.Grayscale, ColorType.Grayscale, ColorType.Indexed, ColorType.Rgb, ColorType.Rgba, ColorType.Rgba]
    var dps = [BitDepth.One, BitDepth.Four, BitDepth.Sixteen, BitDepth.Two, BitDepth.Eight, BitDepth.Eight, BitDepth.Sixteen]
    var use_pals = [False, False, False, True, False, False, False]
    for si in range(len(ws)):
        var w = ws[si]
        var h = hs[si]
        for ci in range(7):
            var ct = cts[ci]
            var depth = dps[ci]
            var bits = depth.bits()
            var rb = (w * ct.channels() * bits + 7) // 8
            var raw = prng_bytes(UInt64(w * 97 + h * 31 + bits), rb * h)
            if bits < 8:
                var used = (w * bits) % 8
                if used != 0:
                    var mask = (~((1 << (8 - used)) - 1)) & 255
                    for y in range(h):
                        raw[(y + 1) * rb - 1] = raw[(y + 1) * rb - 1] & UInt8(mask)
            var p_opt = Optional[List[UInt8]](pal.copy()) if use_pals[ci] else Optional[List[UInt8]]()
            var t_opt = Optional[List[UInt8]](trns_idx.copy()) if use_pals[ci] else Optional[List[UInt8]]()
            var plain = encode_raw(w, h, ct, depth, raw, p_opt.copy(), t_opt.copy(), EncodeOptions())
            var inter = build_adam7_png(w, h, ct, depth, raw, p_opt, t_opt)
            var d_plain = decode_rgba8(plain, limits)
            var d_inter = decode_rgba8(inter, limits)
            assert_true(d_inter.info.interlace == InterlaceMethod.Adam7)
            assert_bytes_equal(d_inter.pixels, d_plain.pixels, "adam7 " + String(w) + "x" + String(h))
            assert_bytes_equal(decode_raw(inter, limits).pixels, raw)
            assert_bytes_equal(
                decode_premultiplied_rgba8(inter, limits).pixels, decode_premultiplied_rgba8(plain, limits).pixels
            )
            if d_plain.info.is_opaque():
                assert_bytes_equal(decode_rgb8(inter, limits).pixels, decode_rgb8(plain, limits).pixels)


def test_png_trns_gray_and_rgb_exact_raw_comparison() raises:
    var limits = DecodeLimits.default()
    var g16 = List[UInt8]()
    push_be16(g16, 0x0000)
    push_be16(g16, 0x0001)
    push_be16(g16, 0x8080)
    var t1 = List[UInt8]()
    push_be16(t1, 1)
    var enc = encode_raw(3, 1, ColorType.Grayscale, BitDepth.Sixteen, g16, None, Optional[List[UInt8]](t1.copy()), EncodeOptions())
    var want1: List[UInt8] = [0, 0, 0, 255, 0, 0, 0, 0, 128, 128, 128, 255]
    assert_bytes_equal(decode_rgba8(enc, limits).pixels, want1)

    var rgb16 = List[UInt8]()
    var trns = List[UInt8]()
    for v in [0x1234, 0x5678, 0x9ABC, 0x1235, 0x5678, 0x9ABC]:
        push_be16(rgb16, v)
    for v in [0x1234, 0x5678, 0x9ABC]:
        push_be16(trns, v)
    enc = encode_raw(2, 1, ColorType.Rgb, BitDepth.Sixteen, rgb16, None, Optional[List[UInt8]](trns.copy()), EncodeOptions())
    var want2: List[UInt8] = [round16(0x1234), round16(0x5678), round16(0x9ABC), 0, round16(0x1235), round16(0x5678), round16(0x9ABC), 255]
    assert_bytes_equal(decode_rgba8(enc, limits).pixels, want2)
    var want3: List[UInt8] = [0, 0, 0, 0, round16(0x1235), round16(0x5678), round16(0x9ABC), 255]
    assert_bytes_equal(decode_premultiplied_rgba8(enc, limits).pixels, want3)

    var t2 = List[UInt8]()
    push_be16(t2, 2)
    enc = encode_raw(4, 1, ColorType.Grayscale, BitDepth.Two, [UInt8(0b00011011)], None, Optional[List[UInt8]](t2.copy()), EncodeOptions())
    var want4: List[UInt8] = [0, 0, 0, 255, 85, 85, 85, 255, 170, 170, 170, 0, 255, 255, 255, 255]
    assert_bytes_equal(decode_rgba8(enc, limits).pixels, want4)


def filter_scanline_none(rows: List[UInt8], rb: Int, h: Int, bpp: Int) -> List[UInt8]:
    var filtered = List[UInt8]()
    for y in range(h):
        filter_scanline(0, bpp, List[UInt8](), slice_list(rows, y * rb, (y + 1) * rb), filtered)
    return filtered^


def test_png_metadata_split_idat_post_idat_exif_and_row_reader() raises:
    var limits = DecodeLimits.default()
    var icc = prng_bytes(42, 4096)
    var cicp = Cicp(12, 13, 0, True)
    var chrm = Chromaticities(31270, 32900, 64000, 33000, 30000, 60000, 15000, 6000)
    var phys = PixelDimensions(5669, 5669, Unit.Meter)
    var exif: List[UInt8] = [77, 77, 0, 42, 0, 0, 0, 8, 0, 0]
    var rgba = prng_bytes(77, 8 * 6 * 4)
    var opts = EncodeOptions()
    opts.compression = 6
    opts.filter = FilterStrategy.Adaptive
    opts.srgb = Optional[SrgbIntent](SrgbIntent.RelativeColorimetric)
    opts.iccp_name = Optional[String]("Display P3\u00E9")
    opts.iccp_data = icc.copy()
    opts.cicp = Optional[Cicp](cicp)
    opts.gamma = Optional[Int](45455)
    opts.chrm = Optional[Chromaticities](chrm)
    opts.phys = Optional[PixelDimensions](phys)
    opts.exif = Optional[List[UInt8]](exif.copy())
    var enc = encode_rgba8_with_options(8, 6, rgba, opts)
    var info = read_info(enc, limits)
    assert_true(info.srgb.value() == SrgbIntent.RelativeColorimetric)
    var name = info.iccp.value().name.copy()
    var want_name: List[UInt8] = [68, 105, 115, 112, 108, 97, 121, 32, 80, 51, 0xE9]
    assert_bytes_equal(name, want_name)
    assert_bytes_equal(info.iccp.value().data, icc)
    assert_equal(info.cicp.value().color_primaries, 12)
    assert_true(info.cicp.value().video_full_range)
    assert_equal(info.gamma.value(), 45455)
    assert_equal(info.chrm.value().blue_y, 6000)
    assert_equal(info.chrm.value().white_x, 31270)
    assert_equal(info.phys.value().x_per_unit, 5669)
    assert_true(info.phys.value().unit == Unit.Meter)
    assert_bytes_equal(info.exif.value(), exif)

    var filtered = filter_scanline_none(rgba, 32, 6, 4)
    var z = compress_zlib(filtered, 6)
    var split = png_signature()
    split.extend(make_chunk("IHDR", ihdr_payload(8, 6, 8, 6, 0)))
    split.extend(make_chunk("IDAT", List[UInt8]()))
    for i in range(len(z)):
        split.extend(make_chunk("IDAT", [z[i]]))
    split.extend(make_chunk("IDAT", List[UInt8]()))
    var text = String("Comment\0ignored ancillary")
    var text_b = List[UInt8]()
    for b in text.as_bytes():
        text_b.append(b)
    split.extend(make_chunk("tEXt", text_b))
    split.extend(make_chunk("eXIf", exif))
    split.extend(make_chunk("IEND", List[UInt8]()))

    var scratch = InflateScratch()
    var dec = decode_with_scratch(split, limits, AlphaMode.Straight, scratch)
    assert_bytes_equal(dec.pixels, rgba)
    assert_bytes_equal(dec.info.exif.value(), exif)

    var rr = PngRowReader(split.copy(), limits)
    assert_equal(rr.raw_row_bytes(), 32)
    var bad_row = List[UInt8](length=31, fill=0)
    var got = String("ok")
    try:
        _ = rr.next_row_rgba8(AlphaMode.Straight, bad_row)
    except e:
        got = String(e)
    assert_equal(got, "InvalidBufferLength { expected: 32, actual: 31 }")
    got = String("ok")
    var b24 = List[UInt8](length=24, fill=0)
    try:
        _ = rr.next_row_rgb8(b24)
    except e:
        got = String(e)
    assert_equal(got, "UnsupportedFormat")
    var row = List[UInt8](length=32, fill=0)
    for y in range(6):
        assert_true(rr.next_row_rgba8(AlphaMode.Straight, row))
        assert_bytes_equal(row, slice_list(rgba, y * 32, (y + 1) * 32))
    assert_true(not rr.next_row_rgba8(AlphaMode.Straight, row))

    var rgb = prng_bytes(88, 5 * 4 * 3)
    var rgb_png = encode_rgb8(5, 4, rgb)
    var rr_rgb = PngRowReader(rgb_png, limits)
    var rrow = List[UInt8](length=15, fill=0)
    for y in range(4):
        assert_true(rr_rgb.next_row_rgb8(rrow))
        assert_bytes_equal(rrow, slice_list(rgb, y * 15, (y + 1) * 15))
    assert_true(not rr_rgb.next_row_rgb8(rrow))

    var a7 = build_adam7_png(4, 4, ColorType.Rgba, BitDepth.Eight, prng_bytes(9, 64), None, None)
    got = String("ok")
    try:
        _ = PngRowReader(a7, limits)
    except e:
        got = String(e)
    assert_equal(got, "UnsupportedFormat")


def fctl_bytes(fc: FrameControl) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, fc.sequence_number)
    push_be32(d, fc.width)
    push_be32(d, fc.height)
    push_be32(d, fc.x_offset)
    push_be32(d, fc.y_offset)
    push_be16(d, fc.delay_num)
    push_be16(d, fc.delay_den)
    d.append(UInt8(fc.dispose_op.code()))
    d.append(UInt8(fc.blend_op.code()))
    return d^


def zlib_rgba(w: Int, h: Int, rgba: List[UInt8]) -> List[UInt8]:
    return compress_zlib(filter_scanline_none(rgba, w * 4, h, 4), 4)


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


def next_err(mut dec: ApngDecoder, alpha: AlphaMode) -> String:
    try:
        _ = dec.next_frame(alpha)
        return "ok"
    except e:
        return String(e)


def new_apng_err(bytes: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = ApngDecoder(bytes.copy(), limits)
        return "ok"
    except e:
        return String(e)


def take_frame(mut dec: ApngDecoder, alpha: AlphaMode) raises -> ApngFrame:
    var f = dec.next_frame(alpha)
    return f.take()


def actl_chunk(frames: Int, plays: Int) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, frames)
    push_be32(d, plays)
    return make_chunk("acTL", d)


def seq_payload(seq: Int, data: List[UInt8]) -> List[UInt8]:
    var d = List[UInt8]()
    push_be32(d, seq)
    d.extend(data.copy())
    return d^


def test_apng_multiframe_and_thumbnail_only_and_errors() raises:
    var limits = DecodeLimits.default()
    var f0_px = prng_bytes(101, 4 * 4 * 4)
    var f1_px = prng_bytes(102, 2 * 3 * 4)
    var f2_px = prng_bytes(103, 2 * 4)
    var fc0 = FrameControl(0, 4, 4, 0, 0, 1, 10, DisposeOp.None_, BlendOp.Source)
    var fc1 = FrameControl(1, 2, 3, 2, 1, 5, 0, DisposeOp.Background, BlendOp.Over)
    var fc2 = FrameControl(4, 1, 2, 0, 2, 33, 1000, DisposeOp.Previous, BlendOp.Source)

    var data = png_signature()
    data.extend(make_chunk("IHDR", ihdr_payload(4, 4, 8, 6, 0)))
    data.extend(actl_chunk(3, 7))
    data.extend(make_chunk("fcTL", fctl_bytes(fc0)))
    data.extend(make_chunk("IDAT", zlib_rgba(4, 4, f0_px)))
    data.extend(make_chunk("fcTL", fctl_bytes(fc1)))
    var z1 = zlib_rgba(2, 3, f1_px)
    var mid = len(z1) // 2
    data.extend(make_chunk("fdAT", seq_payload(2, slice_list(z1, 0, mid))))
    data.extend(make_chunk("fdAT", seq_payload(3, slice_list(z1, mid, len(z1)))))
    data.extend(make_chunk("eXIf", [UInt8(73), 73, 42, 0]))
    data.extend(make_chunk("fcTL", fctl_bytes(fc2)))
    data.extend(make_chunk("fdAT", seq_payload(5, zlib_rgba(1, 2, f2_px))))
    data.extend(make_chunk("IEND", List[UInt8]()))

    var dec = ApngDecoder(data.copy(), limits)
    assert_equal(dec.animation_control().num_frames, 3)
    assert_equal(dec.animation_control().num_plays, 7)
    assert_true(not dec.has_default_image_only())
    var fr0 = take_frame(dec, AlphaMode.Straight)
    assert_true(fc_eq(fr0.control, fc0))
    assert_bytes_equal(fr0.pixels, f0_px)
    var fr1 = take_frame(dec, AlphaMode.Straight)
    assert_true(fc_eq(fr1.control, fc1))
    assert_true(abs(fr1.control.delay_ms() - 50.0) < 1e-9)
    assert_bytes_equal(fr1.pixels, f1_px)
    var exp2_pre = f2_px.copy()
    premultiply_rgba8(exp2_pre)
    var fr2 = take_frame(dec, AlphaMode.Premultiplied)
    assert_true(fc_eq(fr2.control, fc2))
    assert_bytes_equal(fr2.pixels, exp2_pre)
    assert_bytes_equal(dec.info.exif.value(), [UInt8(73), 73, 42, 0])
    assert_true(not Bool(dec.next_frame(AlphaMode.Straight)))
    assert_equal(dec.decoded_frames, 3)

    assert_bytes_equal(decode_rgba8(data, limits).pixels, f0_px)

    var thumb = prng_bytes(104, 4 * 4 * 4)
    var data2 = png_signature()
    data2.extend(make_chunk("IHDR", ihdr_payload(4, 4, 8, 6, 0)))
    data2.extend(actl_chunk(1, 0))
    data2.extend(make_chunk("IDAT", zlib_rgba(4, 4, thumb)))
    var fc_sub = FrameControl(0, fc1.width, fc1.height, fc1.x_offset, fc1.y_offset, fc1.delay_num, fc1.delay_den, fc1.dispose_op, fc1.blend_op)
    data2.extend(make_chunk("fcTL", fctl_bytes(fc_sub)))
    data2.extend(make_chunk("fdAT", seq_payload(1, zlib_rgba(2, 3, f1_px))))
    data2.extend(make_chunk("IEND", List[UInt8]()))

    var dec2 = ApngDecoder(data2^, limits)
    assert_true(dec2.has_default_image_only())
    assert_bytes_equal(dec2.read_default_image(AlphaMode.Straight), thumb)
    assert_bytes_equal(dec2.next_frame(AlphaMode.Straight).value().pixels, f1_px)
    assert_true(not Bool(dec2.next_frame(AlphaMode.Straight)))

    var plain = encode_rgba8(2, 2, List[UInt8](length=16, fill=0))
    assert_equal(new_apng_err(plain, limits), "MissingData")

    var bad_seq = png_signature()
    bad_seq.extend(make_chunk("IHDR", ihdr_payload(4, 4, 8, 6, 0)))
    bad_seq.extend(actl_chunk(1, 0))
    bad_seq.extend(make_chunk("IDAT", zlib_rgba(4, 4, thumb)))
    var fcs = FrameControl(1, 4, 4, 0, 0, 1, 10, DisposeOp.None_, BlendOp.Source)
    bad_seq.extend(make_chunk("fcTL", fctl_bytes(fcs)))
    bad_seq.extend(make_chunk("IEND", List[UInt8]()))
    var d3 = ApngDecoder(bad_seq^, limits)
    assert_equal(next_err(d3, AlphaMode.Straight), "InvalidAnimation")

    var bad_rect = png_signature()
    bad_rect.extend(make_chunk("IHDR", ihdr_payload(4, 4, 8, 6, 0)))
    bad_rect.extend(actl_chunk(1, 0))
    bad_rect.extend(make_chunk("IDAT", zlib_rgba(4, 4, thumb)))
    var fcr = FrameControl(0, 2, 4, 3, 0, 1, 10, DisposeOp.None_, BlendOp.Source)
    bad_rect.extend(make_chunk("fcTL", fctl_bytes(fcr)))
    bad_rect.extend(make_chunk("IEND", List[UInt8]()))
    var d4 = ApngDecoder(bad_rect^, limits)
    assert_equal(next_err(d4, AlphaMode.Straight), "InvalidAnimation")


def visit(dir: Path, limits: DecodeLimits, roundtrip: Bool, mut count: Int) raises:
    var entries: List[Path]
    try:
        entries = dir.listdir()
    except:
        return
    for i in range(len(entries)):
        var path = dir / entries[i]
        if path.is_dir():
            visit(path, limits, roundtrip, count)
        elif String(path).endswith(".png"):
            var bytes = path.read_bytes()
            assert_bytes_equal(slice_list(bytes, 0, 8), png_signature())
            var hdr = read_header(bytes)
            assert_true(hdr.width > 0 and hdr.height > 0)
            var dec = decode_rgba8(bytes, limits)
            assert_equal(dec.info.width, hdr.width)
            assert_equal(dec.info.height, hdr.height)
            assert_equal(len(dec.pixels), hdr.width * hdr.height * 4)
            if roundtrip:
                var re = encode_rgba8(hdr.width, hdr.height, dec.pixels)
                var re_dec = decode_rgba8(re, limits)
                assert_bytes_equal(re_dec.pixels, dec.pixels, "roundtrip " + String(path))
            count += 1


def test_real_repository_png_fixtures_decode_and_roundtrip() raises:
    var root = Path("upstream/src")
    var limits = DecodeLimits.default()
    var count = 0
    visit(root / "crates/rune-host/src/input/cursor", limits, True, count)
    visit(root / "crates/rune/tests/coretext", limits, True, count)
    visit(root / "site/public", limits, False, count)
    visit(root / "demo/fx", limits, False, count)
    visit(root / "demo/text", limits, False, count)
    assert_true(count >= 50, "expected >= 50 real repo PNGs, decoded " + String(count))


def mk_png(ihdr: List[UInt8], chunks: List[List[UInt8]]) -> List[UInt8]:
    var out = png_signature()
    out.extend(make_chunk("IHDR", ihdr))
    for i in range(len(chunks)):
        out.extend(chunks[i].copy())
    out.extend(make_chunk("IEND", List[UInt8]()))
    return out^


def str_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def starts(s: String, prefix: String) -> Bool:
    return s.startswith(prefix)


def hdr_err(b: List[UInt8]) -> String:
    try:
        _ = read_header(b)
        return "ok"
    except e:
        return String(e)


def info_err(b: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = read_info(b, lim)
        return "ok"
    except e:
        return String(e)


def enc_err_rgba(w: Int, h: Int, data: List[UInt8], opts: EncodeOptions) -> String:
    try:
        _ = encode_rgba8_with_options(w, h, data, opts)
        return "ok"
    except e:
        return String(e)


def test_adversarial_png_bombs_truncation_and_corruption() raises:
    var limits = DecodeLimits.default()
    var big = 9223372036854775807

    var dim_bomb = mk_png(ihdr_payload(0x7FFFFFFF, 0x7FFFFFFF, 8, 6, 0), List[List[UInt8]]())
    assert_true(starts(rgba_err(dim_bomb, limits), "DimensionsExceeded"))

    var zero_dim = png_signature()
    zero_dim.extend(make_chunk("IHDR", ihdr_payload(0, 10, 8, 6, 0)))
    assert_equal(hdr_err(zero_dim), "InvalidDimensions")

    var px_chunks = List[List[UInt8]]()
    px_chunks.append(make_chunk("IDAT", compress_zlib(List[UInt8](length=4, fill=0), 1)))
    var px_png = mk_png(ihdr_payload(1000, 1000, 8, 6, 0), px_chunks)
    assert_true(starts(rgba_err(px_png, DecodeLimits(2000, 2000, 500000, big)), "PixelsExceeded"))
    assert_true(starts(rgba_err(px_png, DecodeLimits(2000, 2000, 2000000, 4096)), "MemoryLimitExceeded"))

    var zc = List[List[UInt8]]()
    zc.append(make_chunk("IDAT", compress_zlib(List[UInt8](length=65536, fill=0), 6)))
    var z_bomb = mk_png(ihdr_payload(1, 1, 8, 6, 0), zc)
    assert_true(starts(rgba_err(z_bomb, limits), "MemoryLimitExceeded"))

    var iccp_payload = str_bytes("bomb")
    iccp_payload.append(0)
    iccp_payload.append(0)
    iccp_payload.extend(compress_zlib(List[UInt8](length=32768, fill=0), 6))
    var ic = List[List[UInt8]]()
    ic.append(make_chunk("iCCP", iccp_payload))
    ic.append(make_chunk("IDAT", compress_zlib(List[UInt8](length=5, fill=0), 1)))
    var iccp_bomb = mk_png(ihdr_payload(1, 1, 8, 6, 0), ic)
    assert_true(starts(info_err(iccp_bomb, DecodeLimits(16, 16, 256, 1024)), "MemoryLimitExceeded"))

    var valid = encode_rgba8(3, 3, prng_bytes(5, 36))
    for cut in range(len(valid)):
        assert_true(rgba_err(slice_list(valid, 0, cut), limits) != "ok", "prefix " + String(cut) + " must fail")
    var bad_sig = valid.copy()
    bad_sig[0] = bad_sig[0] ^ 1
    assert_equal(rgba_err(bad_sig, limits), "InvalidSignature")

    var flips = [16, 32, len(valid) - 13, len(valid) - 1]
    for k in range(4):
        var bad = valid.copy()
        bad[flips[k]] = bad[flips[k]] ^ 0x80
        assert_true(starts(rgba_err(bad, limits), "CrcMismatch"), "flip " + String(flips[k]))
    var bad_type = valid.copy()
    bad_type[12] = bad_type[12] ^ 0x80
    assert_equal(rgba_err(bad_type, limits), "InvalidChunk")

    var z5 = compress_zlib(List[UInt8](length=5, fill=0), 1)
    var cc = List[List[UInt8]]()
    cc.append(make_chunk("AbCd", List[UInt8]()))
    cc.append(make_chunk("IDAT", z5))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 6, 0), cc), limits), "UnsupportedCriticalChunk([65, 98, 67, 100])")

    var fc = List[List[UInt8]]()
    fc.append(make_chunk("IDAT", compress_zlib([UInt8(5), 0, 0, 0, 0], 1)))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 6, 0), fc), limits), "InvalidFilter(5)")

    var z1 = compress_zlib(List[UInt8](length=5, fill=0), 1)
    var gp = List[List[UInt8]]()
    gp.append(make_chunk("IDAT", slice_list(z1, 0, 2)))
    gp.append(make_chunk("tEXt", [UInt8(97), 0, 98]))
    gp.append(make_chunk("IDAT", slice_list(z1, 2, len(z1))))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 6, 0), gp), limits), "InvalidChunk")

    var oi = List[List[UInt8]]()
    oi.append(make_chunk("PLTE", [UInt8(1), 2, 3, 4, 5, 6]))
    oi.append(make_chunk("IDAT", compress_zlib([UInt8(0), 5], 1)))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 3, 0), oi), limits), "InvalidPalette")

    var kinds = ["sRGB", "cICP", "pHYs", "gAMA", "cHRM", "tRNS", "iCCP"]
    var payloads = List[List[UInt8]]()
    payloads.append([UInt8(4)])
    payloads.append([UInt8(1), 13, 0, 2])
    payloads.append([UInt8(0), 0, 0, 1, 0, 0, 0, 1, 2])
    payloads.append([UInt8(0), 0, 1])
    payloads.append(List[UInt8](length=16, fill=0))
    payloads.append([UInt8(0), 0])
    payloads.append([UInt8(0), 0, 120])
    var expects = ["InvalidMetadata", "InvalidMetadata", "InvalidMetadata", "InvalidMetadata", "InvalidMetadata", "InvalidTransparency", "InvalidMetadata"]
    for k in range(7):
        var gc = List[List[UInt8]]()
        gc.append(make_chunk(kinds[k], payloads[k]))
        gc.append(make_chunk("IDAT", z5))
        assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 6, 0), gc), limits), expects[k], String(kinds[k]))

    var pg = List[List[UInt8]]()
    pg.append(make_chunk("PLTE", [UInt8(1), 2, 3]))
    pg.append(make_chunk("IDAT", compress_zlib([UInt8(0), 0], 1)))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 0, 0), pg), limits), "InvalidPalette")

    var tl = List[List[UInt8]]()
    tl.append(make_chunk("PLTE", [UInt8(1), 2, 3]))
    tl.append(make_chunk("tRNS", [UInt8(255), 128]))
    tl.append(make_chunk("IDAT", compress_zlib([UInt8(0), 0], 1)))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 3, 0), tl), limits), "InvalidTransparency")

    var zt = z5.copy()
    zt.append(0xAA)
    var tr = List[List[UInt8]]()
    tr.append(make_chunk("IDAT", zt))
    assert_equal(rgba_err(mk_png(ihdr_payload(1, 1, 8, 6, 0), tr), limits), "TrailingData")

    # Encode validation errors.
    assert_equal(enc_err_rgba(0, 1, List[UInt8](), EncodeOptions()), "InvalidDimensions")
    assert_true(starts(enc_err_rgba(2, 2, List[UInt8](length=15, fill=0), EncodeOptions()), "InvalidBufferLength"))
    var px4 = List[UInt8](length=4, fill=0)
    var iccs: List[String] = ["", "a\0b", "\u0100"]
    for k in range(3):
        var o = EncodeOptions()
        o.iccp_name = Optional[String](iccs[k])
        o.iccp_data = [UInt8(1)]
        assert_equal(enc_err_rgba(1, 1, px4, o), "InvalidEncodeOptions")
    var oc = EncodeOptions()
    oc.cicp = Optional[Cicp](Cicp(1, 13, 1, True))
    assert_equal(enc_err_rgba(1, 1, px4, oc), "InvalidEncodeOptions")
    var kw79 = String("a") * 79
    var kw80 = String("a") * 80
    var o79 = EncodeOptions()
    o79.iccp_name = Optional[String](kw79)
    o79.iccp_data = [UInt8(1)]
    assert_equal(enc_err_rgba(1, 1, px4, o79), "ok")
    var bad_kws: List[String] = [kw80, " lead", "trail ", "two  spaces", "a\x1Fb", "a\x7Fb", "a\u0085b", "a\u00A0b"]
    for k in range(len(bad_kws)):
        var o = EncodeOptions()
        o.iccp_name = Optional[String](bad_kws[k])
        o.iccp_data = [UInt8(1)]
        assert_equal(enc_err_rgba(1, 1, px4, o), "InvalidEncodeOptions", "bad iCCP keyword " + String(k))

    var with_tail = valid.copy()
    with_tail.append(0)
    assert_equal(rgba_err(with_tail, limits), "TrailingData")
    var dup_iend = valid.copy()
    dup_iend.extend(make_chunk("IEND", List[UInt8]()))
    assert_equal(rgba_err(dup_iend, limits), "TrailingData")

    var fe = List[List[UInt8]]()
    fe.append(actl_chunk(1, 0))
    fe.append(make_chunk("fdAT", [UInt8(0), 0, 0, 0, 1]))
    fe.append(make_chunk("IDAT", z5))
    var fdat_early = mk_png(ihdr_payload(1, 1, 8, 6, 0), fe)
    assert_equal(rgba_err(fdat_early, limits), "InvalidAnimation")
    assert_equal(new_apng_err(fdat_early, limits), "InvalidAnimation")

    var pp = List[List[UInt8]]()
    pp.append(make_chunk("PLTE", [UInt8(1), 2, 3, 4, 5, 6]))
    pp.append(make_chunk("IDAT", compress_zlib([UInt8(0), 0], 1)))
    var pal_png = mk_png(ihdr_payload(1, 1, 8, 3, 0), pp)
    assert_equal(rgba_err(pal_png, DecodeLimits(16, 16, 256, 5)), "MemoryLimitExceeded { needed: Some(6), max: 5 }")
    var ti = List[List[UInt8]]()
    ti.append(make_chunk("IDAT", slice_list(z5, 0, 2)))
    ti.append(make_chunk("IDAT", slice_list(z5, 2, len(z5))))
    var two_idat = mk_png(ihdr_payload(1, 1, 8, 6, 0), ti)
    assert_equal(read_info(two_idat, DecodeLimits(16, 16, 256, 16)).width, 1)


def test_apng_ancillary_between_fdat_and_span_limit_regressions() raises:
    var limits = DecodeLimits.default()
    var f0 = prng_bytes(201, 2 * 2 * 4)
    var f1 = prng_bytes(202, 2 * 2 * 4)
    var fc0 = FrameControl(0, 2, 2, 0, 0, 1, 10, DisposeOp.None_, BlendOp.Source)
    var z1 = zlib_rgba(2, 2, f1)
    var mid = len(z1) // 2
    var fd1 = seq_payload(1, slice_list(z1, 0, mid))
    var fd2 = seq_payload(2, slice_list(z1, mid, len(z1)))
    var good = build_between(f0, fc0, fd1, fd2, "eXIf", [UInt8(73), 73, 42, 0])
    var dec = ApngDecoder(good.copy(), limits)
    assert_bytes_equal(dec.next_frame(AlphaMode.Straight).value().pixels, f1)
    assert_bytes_equal(dec.info.exif.value(), [UInt8(73), 73, 42, 0])
    assert_true(not Bool(dec.next_frame(AlphaMode.Straight)))
    var bad_crit = build_between(f0, fc0, fd1, fd2, "AbCd", List[UInt8]())
    var bd = ApngDecoder(bad_crit^, limits)
    assert_equal(next_err(bd, AlphaMode.Straight), "UnsupportedCriticalChunk([65, 98, 67, 100])")
    var d16 = ApngDecoder(good.copy(), DecodeLimits(16, 16, 256, 16))
    assert_equal(next_err(d16, AlphaMode.Straight), "MemoryLimitExceeded { needed: Some(18), max: 16 }")
    var d18 = ApngDecoder(good.copy(), DecodeLimits(16, 16, 256, 18))
    assert_bytes_equal(d18.next_frame(AlphaMode.Straight).value().pixels, f1)


def build_between(
    f0: List[UInt8], fc0: FrameControl, fd1: List[UInt8], fd2: List[UInt8], mid_chunk: String, mid_data: List[UInt8]
) -> List[UInt8]:
    var d = png_signature()
    d.extend(make_chunk("IHDR", ihdr_payload(2, 2, 8, 6, 0)))
    d.extend(actl_chunk(1, 0))
    d.extend(make_chunk("IDAT", zlib_rgba(2, 2, f0)))
    d.extend(make_chunk("fcTL", fctl_bytes(fc0)))
    d.extend(make_chunk("fdAT", fd1))
    d.extend(make_chunk("tEXt", [UInt8(107), 0, 118]))
    d.extend(make_chunk(mid_chunk, mid_data))
    d.extend(make_chunk("fdAT", fd2))
    d.extend(make_chunk("IEND", List[UInt8]()))
    return d^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
