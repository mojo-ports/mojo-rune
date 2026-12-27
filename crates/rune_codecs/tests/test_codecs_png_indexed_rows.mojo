# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/tests/png_indexed_rows.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_png_indexed_rows.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_error import AlphaMode, DecodeLimits, premultiply_channel
from rune_codecs.codecs_png_decode import decode_premultiplied_rgba8, decode_rgb8, decode_rgba8
from rune_codecs.codecs_png_encode import EncodeOptions, FilterStrategy, encode_raw
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_types import BitDepth, ColorType
from rune_codecs.tests.codecs_test_util import assert_bytes_equal, rgb_err, rgba_err, slice_list


def pack_row(bits: Int, indices: List[Int], pad_ones: Bool) -> List[UInt8]:
    var ppb = 8 // bits
    var out = List[UInt8](length=(len(indices) + ppb - 1) // ppb, fill=0)
    for x in range(len(indices)):
        var shift = 8 - bits * ((x % ppb) + 1)
        out[x // ppb] = out[x // ppb] | UInt8(indices[x] << shift)
    if pad_ones:
        var rem = len(indices) % ppb
        if rem > 0:
            var pad_bits = 8 - bits * rem
            out[len(out) - 1] = out[len(out) - 1] | UInt8((1 << pad_bits) - 1)
    return out^


def make_palette(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((i * 53 + 17) & 255))
        out.append(UInt8((i * 97 + 41) & 255))
        out.append(UInt8((i * 29 + 113) & 255))
    return out^


def depths() -> List[BitDepth]:
    return [BitDepth.One, BitDepth.Two, BitDepth.Four, BitDepth.Eight]


def test_indexed_subbyte_and_8bit_expand_and_next_row_raw_parity() raises:
    var lim = DecodeLimits.default()
    var opts = EncodeOptions()
    opts.compression = 1
    opts.filter = FilterStrategy.Sub
    var ds = depths()
    for di in range(4):
        var depth = ds[di]
        var bits = depth.bits()
        var plen = 1 << bits
        var pal = make_palette(plen)
        var ws = [1, 2, 3, 5, 7, 8, 9, 13, 17]
        for wi in range(len(ws)):
            var w = ws[wi]
            var h = 3
            var packed = List[UInt8]()
            var rows = List[List[UInt8]]()
            var exp_rgb = List[UInt8]()
            var exp_rgba = List[UInt8]()
            for y in range(h):
                var idxs = List[Int]()
                for x in range(w):
                    idxs.append((x * 5 + y * 3 + 1) % plen)
                for k in range(len(idxs)):
                    var idx = idxs[k]
                    for c in range(3):
                        exp_rgb.append(pal[idx * 3 + c])
                        exp_rgba.append(pal[idx * 3 + c])
                    exp_rgba.append(255)
                var row = pack_row(bits, idxs, True)
                packed.extend(row.copy())
                rows.append(row^)
            var png = encode_raw(w, h, ColorType.Indexed, depth, packed, Optional[List[UInt8]](pal.copy()), None, opts)
            assert_bytes_equal(decode_rgb8(png, lim).pixels, exp_rgb, "rgb8")
            assert_bytes_equal(decode_rgba8(png, lim).pixels, exp_rgba, "rgba8")

            var raw_r = PngStreamReader(png.copy(), lim)
            var rgb_r = PngStreamReader(png.copy(), lim)
            var rgb_row = List[UInt8](length=w * 3, fill=0)
            var raw_row = List[UInt8](length=len(rows[0]), fill=0)
            assert_equal(raw_r.raw_row_bytes(), len(rows[0]))
            for y in range(len(rows)):
                assert_true(raw_r.next_row_raw(raw_row))
                assert_bytes_equal(raw_row, rows[y])
                assert_true(rgb_r.next_row_rgb8(rgb_row))
                assert_bytes_equal(rgb_row, slice_list(exp_rgb, y * w * 3, (y + 1) * w * 3))
            assert_true(not raw_r.next_row_raw(raw_row))
            assert_true(not raw_r.next_row_raw(raw_row))


def test_indexed_short_palette_ignores_padding_and_rejects_oob_index() raises:
    var lim = DecodeLimits.default()
    var opts = EncodeOptions()
    opts.compression = 1
    opts.filter = FilterStrategy.None_
    var ds = depths()
    for di in range(4):
        var depth = ds[di]
        var bits = depth.bits()
        var plen = (1 << bits) - 1
        var pal = make_palette(plen)
        var ok_idxs = List[Int]()
        for x in range(5):
            ok_idxs.append(x % plen)
        var ok_png = encode_raw(5, 1, ColorType.Indexed, depth, pack_row(bits, ok_idxs, True), Optional[List[UInt8]](pal.copy()), None, opts)
        assert_equal(rgb_err(ok_png, lim), "ok")
        assert_equal(rgba_err(ok_png, lim), "ok")

        var ws = [10, 5]
        var poss = [0, 4]
        for k in range(2):
            var w = ws[k]
            var idxs = List[Int](length=w, fill=0)
            idxs[poss[k]] = plen
            var bad_png = encode_raw(w, 1, ColorType.Indexed, depth, pack_row(bits, idxs, False), Optional[List[UInt8]](pal.copy()), None, opts)
            assert_equal(rgb_err(bad_png, lim), "InvalidPalette")
            assert_equal(rgba_err(bad_png, lim), "InvalidPalette")
            var r = PngStreamReader(bad_png.copy(), lim)
            var buf = List[UInt8](length=w * 3, fill=0)
            var got = String("ok")
            try:
                _ = r.next_row_rgb8(buf)
            except e:
                got = String(e)
            assert_equal(got, "InvalidPalette")
            got = String("ok")
            var rawb = List[UInt8](length=r.raw_row_bytes(), fill=0)
            try:
                _ = r.next_row_raw(rawb)
            except e:
                got = String(e)
            assert_equal(got, "InvalidPalette")


def test_indexed_short_trns_and_grayscale_subbyte_expand() raises:
    var lim = DecodeLimits.default()
    var opts = EncodeOptions()
    opts.compression = 1
    opts.filter = FilterStrategy.None_
    var pal = make_palette(6)
    var trns: List[UInt8] = [0, 64, 192]
    var idxs: List[Int] = [0, 1, 2, 3, 4, 5, 2]
    var png = encode_raw(7, 1, ColorType.Indexed, BitDepth.Four, pack_row(4, idxs, True), Optional[List[UInt8]](pal.copy()), Optional[List[UInt8]](trns.copy()), opts)
    var straight = decode_rgba8(png, lim).pixels.copy()
    var premul = decode_premultiplied_rgba8(png, lim).pixels.copy()
    for i in range(len(idxs)):
        var idx = idxs[i]
        var r = pal[idx * 3]
        var g = pal[idx * 3 + 1]
        var b = pal[idx * 3 + 2]
        var a = trns[idx] if idx < len(trns) else UInt8(255)
        assert_equal(straight[i * 4], r)
        assert_equal(straight[i * 4 + 1], g)
        assert_equal(straight[i * 4 + 2], b)
        assert_equal(straight[i * 4 + 3], a)
        var pr = UInt8(0)
        var pg = UInt8(0)
        var pb = UInt8(0)
        if a == 255:
            pr = r
            pg = g
            pb = b
        elif a != 0:
            pr = premultiply_channel(r, a)
            pg = premultiply_channel(g, a)
            pb = premultiply_channel(b, a)
        assert_equal(premul[i * 4], pr)
        assert_equal(premul[i * 4 + 1], pg)
        assert_equal(premul[i * 4 + 2], pb)
        assert_equal(premul[i * 4 + 3], a)
    var ds = [BitDepth.One, BitDepth.Two, BitDepth.Four]
    var scales = [255, 85, 17]
    for di in range(3):
        var depth = ds[di]
        var vals = List[Int]()
        for x in range(13):
            vals.append(x % (1 << depth.bits()))
        var raw = pack_row(depth.bits(), vals, True)
        var op = encode_raw(13, 1, ColorType.Grayscale, depth, raw, None, None, opts)
        var tr = encode_raw(13, 1, ColorType.Grayscale, depth, raw, None, Optional[List[UInt8]]([UInt8(0), UInt8(1)]), opts)
        var rgb = decode_rgb8(op, lim).pixels.copy()
        var rgba = decode_rgba8(tr, lim).pixels.copy()
        for i in range(len(vals)):
            var gv = UInt8(vals[i] * scales[di])
            for c in range(3):
                assert_equal(rgb[i * 3 + c], gv)
                assert_equal(rgba[i * 4 + c], gv)
            assert_equal(rgba[i * 4 + 3], UInt8(0) if vals[i] == 1 else UInt8(255))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
