# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/pixel_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_png_pixel_fast.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_error import AlphaMode, premultiply_channel
from rune_codecs.codecs_png_adam7 import scatter_row_bytes, scatter_row_native
from rune_codecs.codecs_png_filter import rptr
from rune_codecs.codecs_png_pixel import (
    PaletteLut,
    PixelCtx,
    expand_row_rgb8,
    expand_row_rgba8,
    premultiply_rgba8_in_place,
)
from rune_codecs.codecs_png_types import (
    BitDepth,
    ColorType,
    InterlaceMethod,
    PngHeader,
    PngInfo,
    Transparency,
    pass_height,
    pass_width,
)
from rune_codecs.tests.codecs_test_util import assert_bytes_equal, slice_list

comptime SENTINEL: UInt8 = 0xAA
comptime GUARD: Int = 19


def pass_x0(p: Int) -> Int:
    var t = [0, 4, 0, 2, 0, 1, 0]
    return t[p]


def pass_y0(p: Int) -> Int:
    var t = [0, 0, 4, 0, 2, 0, 1]
    return t[p]


def pass_dx(p: Int) -> Int:
    var t = [8, 8, 4, 4, 2, 2, 1]
    return t[p]


def pass_dy(p: Int) -> Int:
    var t = [8, 8, 8, 4, 4, 2, 2]
    return t[p]


def next_byte(mut state: UInt64) -> UInt8:
    state = state * UInt64(6364136223846793005) + UInt64(1442695040888963407)
    return UInt8((state >> 56) & 255)


def prng_bytes(seed: UInt64, n: Int) -> List[UInt8]:
    var state = seed
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        out.append(next_byte(state))
    return out^


def ref_premul(src: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n // 4):
        var a = src[i * 4 + 3]
        out.append(premultiply_channel(src[i * 4], a))
        out.append(premultiply_channel(src[i * 4 + 1], a))
        out.append(premultiply_channel(src[i * 4 + 2], a))
        out.append(a)
    return out^


def premul_px(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> List[UInt8]:
    return [premultiply_channel(r, a), premultiply_channel(g, a), premultiply_channel(b, a), a]


def all_sentinel(b: List[UInt8], start: Int) -> Bool:
    for i in range(start, len(b)):
        if b[i] != SENTINEL:
            return False
    return True


def expand_rgba_err(ctx: PixelCtx, width: Int, src: List[UInt8], mut dst: List[UInt8]) -> String:
    try:
        expand_row_rgba8(ctx, width, rptr(src), rptr(dst))
        return "ok"
    except e:
        return String(e)


def expand_rgb_err(ctx: PixelCtx, width: Int, src: List[UInt8], mut dst: List[UInt8]) -> String:
    try:
        expand_row_rgb8(ctx, width, rptr(src), rptr(dst))
        return "ok"
    except e:
        return String(e)


def rgba_ctx(alpha: AlphaMode) -> PixelCtx:
    return PixelCtx(ColorType.Rgba, BitDepth.Eight, None, None, alpha)


def test_rgba8_swar_alpha_all_256_quads_and_tails() raises:
    var cs: List[UInt8] = [0, 1, 63, 128, 254, 255]
    for k in range(6):
        var c = cs[k]
        var want: List[UInt8] = [c, 255 - c, c ^ 0x5A, 255]
        assert_bytes_equal(premul_px(c, 255 - c, c ^ 0x5A, 255), want)
        var zero: List[UInt8] = [0, 0, 0, 0]
        assert_bytes_equal(premul_px(c, 255 - c, c ^ 0x5A, 0), zero)
    var alphas: List[UInt8] = [0, 1, 128, 255]
    var state = UInt64(0x12345678)
    for i0 in range(4):
        for i1 in range(4):
            for i2 in range(4):
                for i3 in range(4):
                    var src = List[UInt8]()
                    var four: List[UInt8] = [alphas[i0], alphas[i1], alphas[i2], alphas[i3]]
                    for k in range(4):
                        src.append(next_byte(state))
                        src.append(next_byte(state))
                        src.append(next_byte(state))
                        src.append(four[k])
                    var expected = ref_premul(src, 16)
                    src.resize(16 + GUARD, SENTINEL)

                    var dst = List[UInt8](length=16 + GUARD, fill=SENTINEL)
                    assert_equal(expand_rgba_err(rgba_ctx(AlphaMode.Premultiplied), 4, src, dst), "ok")
                    assert_bytes_equal(slice_list(dst, 0, 16), expected)
                    assert_true(all_sentinel(dst, 16))

                    for rem in range(4):
                        var inplace = slice_list(src, 0, 16)
                        inplace.resize(16 + rem, SENTINEL)
                        premultiply_rgba8_in_place(rptr(inplace), 16)
                        assert_bytes_equal(slice_list(inplace, 0, 16), expected)
                        assert_true(all_sentinel(inplace, 16))

    for width in range(34):
        for mode in range(3):
            var src = prng_bytes(UInt64(0xA000 + width * 7 + mode), width * 4)
            for i in range(width):
                if mode == 0:
                    src[i * 4 + 3] = 255
                elif mode == 1:
                    src[i * 4 + 3] = 0
                else:
                    src[i * 4 + 3] = alphas[(Int(src[i * 4 + 3]) + i) & 3]
            var expected = ref_premul(src, width * 4)
            src.resize(width * 4 + GUARD, SENTINEL)

            var dst = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
            assert_equal(expand_rgba_err(rgba_ctx(AlphaMode.Premultiplied), width, src, dst), "ok")
            assert_bytes_equal(slice_list(dst, 0, width * 4), expected)
            assert_true(all_sentinel(dst, width * 4))

            var straight = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
            assert_equal(expand_rgba_err(rgba_ctx(AlphaMode.Straight), width, src, straight), "ok")
            assert_bytes_equal(slice_list(straight, 0, width * 4), slice_list(src, 0, width * 4))
            assert_true(all_sentinel(straight, width * 4))

            for rem in range(4):
                var inplace = slice_list(src, 0, width * 4)
                inplace.resize(width * 4 + rem, SENTINEL)
                premultiply_rgba8_in_place(rptr(inplace), width * 4)
                assert_bytes_equal(slice_list(inplace, 0, width * 4), expected)
                assert_true(all_sentinel(inplace, width * 4))


def test_rgb8_opaque_and_trns_widths_and_sentinels() raises:
    for width in range(34):
        var src = prng_bytes(UInt64(0xB000 + width), width * 3)
        for i in range(width):
            if i == 0 or i + 1 == width or i == 4:
                src[i * 3] = 10
                src[i * 3 + 1] = 20
                src[i * 3 + 2] = 30
            elif i == 5:
                src[i * 3] = 10
                src[i * 3 + 1] = 20
                src[i * 3 + 2] = 31
        src.resize(width * 3 + GUARD, SENTINEL)
        for kind in range(3):
            var trns = Optional[Transparency]()
            if kind == 1:
                trns = Optional[Transparency](Transparency.Rgb(10, 20, 30))
            elif kind == 2:
                trns = Optional[Transparency](Transparency.Rgb(10, 20, 256))
            for ai in range(2):
                var alpha = AlphaMode.Straight if ai == 0 else AlphaMode.Premultiplied
                var ctx = PixelCtx(ColorType.Rgb, BitDepth.Eight, trns.copy(), None, alpha)
                var dst = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
                assert_equal(expand_rgba_err(ctx, width, src, dst), "ok")
                var expected = List[UInt8]()
                for i in range(width):
                    var r = src[i * 3]
                    var g = src[i * 3 + 1]
                    var b = src[i * 3 + 2]
                    var hit = kind == 1 and Int(r) == 10 and Int(g) == 20 and Int(b) == 30
                    if hit and ai == 1:
                        expected.extend([UInt8(0), 0, 0, 0])
                    elif hit:
                        expected.extend([r, g, b, UInt8(0)])
                    else:
                        expected.extend([r, g, b, UInt8(255)])
                assert_bytes_equal(slice_list(dst, 0, width * 4), expected)
                assert_true(all_sentinel(dst, width * 4))


def depth_of(bits: Int) -> BitDepth:
    return BitDepth.from_byte(UInt8(bits)).value()


def indexed_ctx(depth: BitDepth, entries: List[UInt8], trns: Optional[Transparency], alpha: AlphaMode) raises -> PixelCtx:
    var header = PngHeader(1, 1, depth, ColorType.Indexed, InterlaceMethod.None_)
    var info = PngInfo(header)
    info.palette = Optional[List[UInt8]](entries.copy())
    info.trns = trns.copy()
    var lut = PaletteLut.from_info(info, alpha)
    return PixelCtx(ColorType.Indexed, depth, trns.copy(), lut, alpha)


def test_indexed_rows_all_depths_and_out_of_range_tail() raises:
    var cbits = [1, 1, 2, 2, 4, 4, 8, 8]
    var clens = [2, 1, 4, 3, 16, 11, 256, 173]
    var ctrns = [1, 0, 2, 1, 7, 5, 129, 40]
    for ci in range(8):
        var depth = depth_of(cbits[ci])
        var length = clens[ci]
        var trns_len = ctrns[ci]
        var bits = cbits[ci]
        var ppb = 8 // bits
        var max_vals = 1 << bits
        var state = UInt64(0x51A7) ^ (UInt64(bits) << 8) ^ UInt64(length)
        var entries = List[UInt8]()
        for _ in range(length * 3):
            entries.append(next_byte(state))
        var alphas = List[UInt8]()
        var trns = Optional[Transparency]()
        if trns_len > 0:
            for _ in range(trns_len):
                alphas.append(next_byte(state))
            trns = Optional[Transparency](Transparency.Indexed(alphas.copy()))
        var ctx_s = indexed_ctx(depth, entries, trns, AlphaMode.Straight)
        var ctx_p = indexed_ctx(depth, entries, trns, AlphaMode.Premultiplied)

        for width in range(34):
            var row_bytes = (width + ppb - 1) // ppb
            var src = List[UInt8](length=row_bytes + GUARD, fill=0)
            for i in range(row_bytes, len(src)):
                src[i] = SENTINEL
            var exp_s = List[UInt8]()
            var exp_p = List[UInt8]()
            var exp_rgb = List[UInt8]()
            for i in range(width):
                var idx = (i * 13 + length - 1) % length
                var shift = 8 - bits - (i % ppb) * bits
                src[i // ppb] = src[i // ppb] | UInt8(idx << shift)
                var r = entries[idx * 3]
                var g = entries[idx * 3 + 1]
                var b = entries[idx * 3 + 2]
                var pa = alphas[idx] if idx < len(alphas) else UInt8(255)
                exp_s.extend([r, g, b, pa])
                exp_p.extend(premul_px(r, g, b, pa))
                exp_rgb.extend([r, g, b])
            var rem_bits = (width % ppb) * bits
            if rem_bits > 0:
                src[row_bytes - 1] = src[row_bytes - 1] | UInt8(0xFF >> rem_bits)

            var dst_s = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
            assert_equal(expand_rgba_err(ctx_s, width, src, dst_s), "ok")
            assert_bytes_equal(slice_list(dst_s, 0, width * 4), exp_s)
            assert_true(all_sentinel(dst_s, width * 4))

            var dst_p = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
            assert_equal(expand_rgba_err(ctx_p, width, src, dst_p), "ok")
            assert_bytes_equal(slice_list(dst_p, 0, width * 4), exp_p)
            assert_true(all_sentinel(dst_p, width * 4))

            var dst_rgb = List[UInt8](length=width * 3 + GUARD, fill=SENTINEL)
            assert_equal(expand_rgb_err(ctx_s, width, src, dst_rgb), "ok")
            assert_bytes_equal(slice_list(dst_rgb, 0, width * 3), exp_rgb)
            assert_true(all_sentinel(dst_rgb, width * 3))

            if width > 0 and length < max_vals:
                var last = width - 1
                var shift = 8 - bits - (last % ppb) * bits
                var slot_mask = ((1 << bits) - 1) << shift
                src[last // ppb] = UInt8((Int(src[last // ppb]) & ~slot_mask) | (length << shift))
                var untouched = List[UInt8](length=width * 4 + GUARD, fill=SENTINEL)
                assert_equal(expand_rgba_err(ctx_s, width, src, untouched), "InvalidPalette")
                assert_true(all_sentinel(untouched, 0))


def ref_scatter_bytes(pass_: Int, py: Int, pw: Int, fw: Int, bpp: Int, src: List[UInt8], mut dst: List[UInt8]):
    var y = pass_y0(pass_) + py * pass_dy(pass_)
    for px in range(pw):
        var s = px * bpp
        var d = (y * fw + pass_x0(pass_) + px * pass_dx(pass_)) * bpp
        for k in range(bpp):
            dst[d + k] = src[s + k]


def ref_scatter_subbyte(pass_: Int, py: Int, pw: Int, full_row_bytes: Int, depth: BitDepth, src: List[UInt8], mut dst: List[UInt8]):
    var bits = depth.bits()
    var ppb = 8 // bits
    var mask = (1 << bits) - 1
    var y = pass_y0(pass_) + py * pass_dy(pass_)
    for px in range(pw):
        var v = (Int(src[px // ppb]) >> (8 - bits - (px % ppb) * bits)) & mask
        var x = pass_x0(pass_) + px * pass_dx(pass_)
        var o = y * full_row_bytes + x // ppb
        dst[o] = dst[o] | UInt8(v << (8 - bits - (x % ppb) * bits))


def test_adam7_scatter_bytes_and_native_prime_dims() raises:
    var noop = List[UInt8](length=16, fill=SENTINEL)
    scatter_row_bytes(6, 0, 0, 4, 4, rptr(List[UInt8]()), rptr(noop))
    assert_true(all_sentinel(noop, 0))

    var f_ct = [0, 0, 0, 3, 3, 3, 0, 0, 4, 2, 6, 2, 6]
    var f_bits = [1, 2, 4, 1, 2, 4, 8, 16, 8, 8, 8, 16, 16]
    var ws = [1, 2, 7, 8, 13, 65]
    var hs = [1, 2, 9, 4, 17, 33]
    for di in range(6):
        var w = ws[di]
        var h = hs[di]
        for fi in range(13):
            var color_type = ColorType.from_byte(UInt8(f_ct[fi])).value()
            var depth = depth_of(f_bits[fi])
            var header = PngHeader(w, h, depth, color_type, InterlaceMethod.Adam7)
            var full_rb = header.row_bytes(w)
            var full_len = full_rb * h
            var fill = UInt8(0x3C) if depth.bits() >= 8 else UInt8(0)
            var got = List[UInt8](length=full_len + GUARD, fill=fill)
            var want = List[UInt8](length=full_len + GUARD, fill=fill)
            for i in range(full_len, len(got)):
                got[i] = SENTINEL
                want[i] = SENTINEL
            var seed = UInt64(0xC000) ^ UInt64(w) ^ (UInt64(h) << 12) ^ (UInt64(depth.bits()) << 24)
            for p in range(7):
                var pw = pass_width(p, w, h)
                var ph = pass_height(p, w, h)
                if pw == 0 or ph == 0:
                    continue
                var prb = header.row_bytes(pw)
                for py in range(ph):
                    seed += 1
                    var row = prng_bytes(seed, prb)
                    row.resize(prb + GUARD, SENTINEL)
                    scatter_row_native(p, py, pw, w, full_rb, color_type, depth, rptr(row), rptr(got))
                    if depth.bits() >= 8:
                        var bpp = color_type.channels() * (depth.bits() // 8)
                        ref_scatter_bytes(p, py, pw, w, bpp, row, want)
                    else:
                        ref_scatter_subbyte(p, py, pw, full_rb, depth, row, want)
            assert_bytes_equal(got, want, "scatter " + String(w) + "x" + String(h) + " fmt " + String(fi))

    var dbits = [1, 2, 4]
    for di in range(3):
        var bits = dbits[di]
        var depth = depth_of(bits)
        var ppb = 8 // bits
        for w in range(1, 18):
            var full_rb = (w + ppb - 1) // ppb
            var rem_bits = (w % ppb) * bits
            var dst = List[UInt8](length=full_rb * 2 + GUARD, fill=0)
            for i in range(full_rb):
                dst[i] = 0x55
            for i in range(full_rb * 2, len(dst)):
                dst[i] = SENTINEL
            if rem_bits > 0:
                var mask = (0xFF << (8 - rem_bits)) & 0xFF
                dst[full_rb * 2 - 1] = UInt8(0x5A & ~mask)
            var want = dst.copy()
            var src = prng_bytes(UInt64(0xD000 + w * 11 + bits), full_rb)
            if rem_bits > 0:
                var mask = (0xFF << (8 - rem_bits)) & 0xFF
                src[full_rb - 1] = UInt8((Int(src[full_rb - 1]) & mask) | (0xA5 & ~mask))
            scatter_row_native(6, 0, w, w, full_rb, ColorType.Grayscale, depth, rptr(src), rptr(dst))
            ref_scatter_subbyte(6, 0, w, full_rb, depth, src, want)
            assert_bytes_equal(dst, want, "subbyte w=" + String(w))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
