# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/alpha_anim_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported differential tests for ALPH unfiltering, premultiplication, compositing and AnimDecoder (5).
Run: `pixi run mojo run --Werror -I webp webp/test_webp_alpha_anim.mojo`.
The Mojo helpers are scalar, so these compare against the independent two-pass references in the Rust tests."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp_alpha import apply_raw_alpha_rgba8, extract_and_unfilter_rgba8
from rune_webp.webp_anim import (
    AnimDecoder,
    BLEND_ALPHA,
    BLEND_NONE,
    DISPOSE_BACKGROUND,
    DISPOSE_NONE,
    FrameInfo,
    blend_over,
    composite_rect,
)
from rune_webp.webp_core import ALPHA_PREMULTIPLIED, ALPHA_STRAIGHT, premultiply_channel, premultiply_rgba8, premultiply_rgba8_into
from rune_webp.webp_error import DecodeLimits


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed | 1

    def next(mut self) -> UInt32:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return UInt32((x >> 16) & 0xFFFFFFFF)


def fill_bytes(n: Int, seed: UInt64) -> List[UInt8]:
    var r = Rng(seed)
    var out = List[UInt8]()
    for _ in range(n):
        out.append(UInt8(Int(r.next()) & 255))
    return out^


def lcg(seed: UInt64, mul: UInt64, add: UInt64) -> UInt64:
    return seed * mul + add


def ref_unfilter_alpha(mut rgba: List[UInt8], w: Int, h: Int, filter: Int):
    if w == 0 or h == 0 or filter == 0:
        return
    if filter == 1:
        for y in range(h):
            var row = y * w
            if y > 0:
                rgba[row * 4 + 3] = UInt8((Int(rgba[row * 4 + 3]) + Int(rgba[(row - w) * 4 + 3])) & 255)
            for x in range(1, w):
                rgba[(row + x) * 4 + 3] = UInt8((Int(rgba[(row + x) * 4 + 3]) + Int(rgba[(row + x - 1) * 4 + 3])) & 255)
        return
    for x in range(1, w):
        rgba[x * 4 + 3] = UInt8((Int(rgba[x * 4 + 3]) + Int(rgba[(x - 1) * 4 + 3])) & 255)
    for y in range(1, h):
        var row = y * w
        if filter == 2:
            for x in range(w):
                rgba[(row + x) * 4 + 3] = UInt8((Int(rgba[(row + x) * 4 + 3]) + Int(rgba[(row - w + x) * 4 + 3])) & 255)
        else:
            rgba[row * 4 + 3] = UInt8((Int(rgba[row * 4 + 3]) + Int(rgba[(row - w) * 4 + 3])) & 255)
            for x in range(1, w):
                var l = Int(rgba[(row + x - 1) * 4 + 3])
                var t = Int(rgba[(row - w + x) * 4 + 3])
                var tl = Int(rgba[(row - w + x - 1) * 4 + 3])
                var p = l + t - tl
                if p < 0:
                    p = 0
                if p > 255:
                    p = 255
                rgba[(row + x) * 4 + 3] = UInt8((Int(rgba[(row + x) * 4 + 3]) + p) & 255)


def ref_premultiply_rgba8(mut rgba: List[UInt8]):
    for i in range(len(rgba) // 4):
        var a = Int(rgba[i * 4 + 3])
        if a == 0:
            for c in range(3):
                rgba[i * 4 + c] = 0
        elif a != 255:
            for c in range(3):
                rgba[i * 4 + c] = UInt8(premultiply_channel(Int(rgba[i * 4 + c]), a))


def ref_blend_over(mut dst: List[Int], src: List[Int]):
    var sa = src[3]
    var da = dst[3]
    if sa == 0:
        return
    if sa == 255 or da == 0:
        for c in range(4):
            dst[c] = src[c]
        return
    var sa_255 = sa * 255
    var da_eff = da * (255 - sa)
    var out_a_255 = sa_255 + da_eff
    var half = out_a_255 // 2
    for c in range(3):
        dst[c] = (src[c] * sa_255 + dst[c] * da_eff + half) // out_a_255
    dst[3] = (out_a_255 + 127) // 255


def ref_composite_rect(mut canvas: List[UInt8], cw: Int, info: FrameInfo, src: List[UInt8]):
    for row in range(info.height):
        for x in range(info.width):
            var di = ((info.y + row) * cw + info.x + x) * 4
            var si = (row * info.width + x) * 4
            var s: List[Int] = [Int(src[si]), Int(src[si + 1]), Int(src[si + 2]), Int(src[si + 3])]
            if info.blend == BLEND_NONE:
                for c in range(4):
                    canvas[di + c] = UInt8(s[c])
            else:
                var d: List[Int] = [Int(canvas[di]), Int(canvas[di + 1]), Int(canvas[di + 2]), Int(canvas[di + 3])]
                ref_blend_over(d, s)
                for c in range(4):
                    canvas[di + c] = UInt8(d[c])


def err_apply(mut dst: List[UInt8], w: Int, h: Int, filter: Int, payload: List[UInt8]) -> String:
    try:
        apply_raw_alpha_rgba8(dst, w, h, filter, payload)
    except e:
        return String(e)
    return String("OK")


def err_extract(mut dst: List[UInt8], w: Int, h: Int, filter: Int) -> String:
    try:
        extract_and_unfilter_rgba8(dst, w, h, filter)
    except e:
        return String(e)
    return String("OK")


def test_alpha_raw_and_green_match_two_pass_reference() raises:
    var seed: UInt64 = 0x51A79C3D
    var ws: List[Int] = [0, 1, 2, 3, 4, 7, 15, 16, 17, 65]
    var hs: List[Int] = [0, 1, 2, 5, 17]
    for w in ws:
        for h in hs:
            for filter in range(5):
                seed = lcg(seed, 6364136223846793005, 1)
                var init = fill_bytes(w * h * 4, seed ^ 0x1111)
                var payload = fill_bytes(w * h, seed ^ 0x2222)
                var raw_got = init.copy()
                var green_got = init.copy()
                if filter > 3:
                    assert_equal(err_apply(raw_got, w, h, filter, payload), "InvalidAlpha")
                    assert_equal(err_extract(green_got, w, h, filter), "InvalidAlpha")
                    assert_true(raw_got == init and green_got == init)
                    continue
                var raw_ref = init.copy()
                for i in range(w * h):
                    raw_ref[i * 4 + 3] = payload[i]
                ref_unfilter_alpha(raw_ref, w, h, filter)
                assert_equal(err_apply(raw_got, w, h, filter, payload), "OK")
                assert_true(raw_got == raw_ref)
                var green_ref = init.copy()
                for i in range(w * h):
                    green_ref[i * 4 + 3] = green_ref[i * 4 + 1]
                ref_unfilter_alpha(green_ref, w, h, filter)
                assert_equal(err_extract(green_got, w, h, filter), "OK")
                assert_true(green_got == ref_unfilter_alpha_copy(green_ref))

    var sentinel = List[UInt8](length=16, fill=0x5A)
    assert_equal(err_apply(sentinel, 2, 2, 255, u8s([1, 2, 3, 4])), "InvalidAlpha")
    var s12 = List[UInt8](length=12, fill=0x5A)
    assert_equal(err_apply(s12, 2, 2, 0, u8s([1, 2, 3, 4])), "InvalidBufferLength { expected: 16, actual: 12 }")
    assert_equal(err_apply(sentinel, 2, 2, 1, u8s([1, 2, 3])), "UnexpectedEof")
    assert_equal(err_extract(s12, 2, 2, 3), "InvalidBufferLength { expected: 16, actual: 12 }")
    assert_true(sentinel == List[UInt8](length=16, fill=0x5A))
    var empty = List[UInt8]()
    assert_equal(err_apply(empty, Int.max, 2, 0, List[UInt8]()), "InvalidAlpha")
    assert_equal(err_extract(empty, Int.max // 2, 1, 0), "InvalidAlpha")
    assert_equal(err_apply(sentinel, 2, 2, 0, u8s([10, 20, 30, 40, 99])), "OK")
    assert_true(u8s([Int(sentinel[3]), Int(sentinel[7]), Int(sentinel[11]), Int(sentinel[15])]) == u8s([10, 20, 30, 40]))

    var dst_neg = List[UInt8](length=16, fill=0x33)
    assert_equal(err_apply(dst_neg, 2, 2, 3, u8s([255, 1, 1, 77])), "OK")
    assert_true(u8s([Int(dst_neg[3]), Int(dst_neg[7]), Int(dst_neg[11]), Int(dst_neg[15])]) == u8s([255, 0, 0, 77]))
    var green_pos = u8s([10, 0, 20, 99, 30, 255, 40, 88, 50, 255, 60, 77, 70, 5, 80, 66])
    assert_equal(err_extract(green_pos, 2, 2, 3), "OK")
    assert_true(u8s([Int(green_pos[3]), Int(green_pos[7]), Int(green_pos[11]), Int(green_pos[15])]) == u8s([0, 255, 255, 4]))
    assert_true(u8s([Int(green_pos[0]), Int(green_pos[1]), Int(green_pos[2]), Int(green_pos[12])]) == u8s([10, 0, 20, 70]))


def ref_unfilter_alpha_copy(v: List[UInt8]) -> List[UInt8]:
    return v.copy()


def assert_blend_eq(src: List[Int], dst: List[Int]) raises:
    var got_buf = u8s(dst)
    var s_buf = u8s(src)
    blend_over(got_buf, 0, s_buf, 0)
    var expected = dst.copy()
    ref_blend_over(expected, src)
    assert_true(got_buf == u8s(expected))


def test_blend_over_exhaustive_opaque_dst_and_random_translucent() raises:
    var edges: List[Int] = [0, 1, 2, 63, 64, 127, 128, 129, 191, 253, 254, 255]
    var dcs: List[Int] = [0, 1, 127, 128, 254, 255]
    for sa in range(256):
        for sc in edges:
            for dc in edges:
                assert_blend_eq([sc, 255 - sc, sc ^ dc, sa], [dc, 255 - dc, (dc + 17) & 255, 255])
        for sc in range(256):
            for dc in dcs:
                assert_blend_eq([sc, sc, 255 - sc, sa], [dc, 255 - dc, dc, 255])
    var rng = Rng(0xDEADBEEFCAFEBABD)
    for i in range(16384):
        var s = rng.next()
        var d = rng.next()
        var src: List[Int] = [Int(s & 255), Int((s >> 8) & 255), Int((s >> 16) & 255), Int((s >> 24) & 255)]
        var dst: List[Int] = [Int(d & 255), Int((d >> 8) & 255), Int((d >> 16) & 255), Int((d >> 24) & 255)]
        var m = i & 15
        if m == 0:
            dst[3] = 255
        elif m == 1:
            dst[3] = 0
        elif m == 2:
            src[3] = 0
        elif m == 3:
            src[3] = 255
        assert_blend_eq(src, dst)


def test_composite_rect_swar_block_skip_and_tails() raises:
    var cw = 25
    var ch = 6
    var seed: UInt64 = 0x9E3779B9
    for fw in range(21):
        for fh in range(4):
            for pat in range(6):
                seed = lcg(seed, 2862933555777941757, 3)
                var src = fill_bytes(fw * fh * 4, seed ^ 0xAA)
                for i in range(fw * fh):
                    var a = Int(src[i * 4 + 3])
                    if pat == 0:
                        a = 0
                    elif pat == 1:
                        a = 255
                    elif pat == 2:
                        a = 128 if (i & 3) == 0 else 255
                    elif pat == 3:
                        a = 73 if (i & 3) == 3 else 0
                    elif pat == 4:
                        a = 255 if ((i >> 2) & 1) == 1 else 0
                    src[i * 4 + 3] = UInt8(a)
                var base = fill_bytes(cw * ch * 4, seed ^ 0x55)
                for bl in range(2):
                    var info = FrameInfo(2, 2, fw, fh, 16, BLEND_ALPHA if bl == 0 else BLEND_NONE, DISPOSE_NONE)
                    var got = base.copy()
                    var expected = base.copy()
                    composite_rect(got, cw, info, src)
                    ref_composite_rect(expected, cw, info, src)
                    assert_true(got == expected)


def test_premultiply_in_place_and_into_all_lengths_and_tails() raises:
    var seed: UInt64 = 0x123456789ABC
    for px_len in range(21):
        for trail in range(4):
            var aligned = px_len * 4
            for mode in range(7):
                seed = lcg(seed, 6364136223846793005, 1)
                var src = fill_bytes(aligned + trail, seed)
                for i in range(px_len):
                    var a = Int(src[i * 4 + 3])
                    if mode == 0:
                        a = 255
                    elif mode == 1:
                        a = 0
                    elif mode == 2:
                        a = [255, 0, 255, 255][i & 3]
                    elif mode == 3:
                        a = [255, 255, 137, 255][i & 3]
                    elif mode == 4:
                        a = [0, 0, 0, 255][i & 3]
                    elif mode == 5:
                        a = [19, 0, 0, 0][i & 3]
                    src[i * 4 + 3] = UInt8(a)
                var expected = src.copy()
                ref_premultiply_rgba8(expected)
                var in_place = src.copy()
                premultiply_rgba8(in_place)
                assert_true(in_place == expected)
                var out = List[UInt8](length=aligned + trail, fill=0xA5)
                premultiply_rgba8_into(src, out)
                for i in range(aligned):
                    assert_equal(out[i], expected[i])
                for i in range(aligned, aligned + trail):
                    assert_equal(out[i], 0xA5)
    var dst_long = List[UInt8](length=24, fill=0x7E)
    premultiply_rgba8_into(u8s([200, 100, 50, 128, 10, 20, 30, 0, 1, 2]), dst_long)
    assert_true(
        slice_of(dst_long, 0, 8)
        == u8s([premultiply_channel(200, 128), premultiply_channel(100, 128), premultiply_channel(50, 128), 128, 0, 0, 0, 0])
    )
    for i in range(8, 24):
        assert_equal(dst_long[i], 0x7E)
    var dst_short = List[UInt8](length=7, fill=0x99)
    premultiply_rgba8_into(u8s([100, 150, 200, 255, 1, 2, 3, 4]), dst_short)
    assert_true(dst_short == u8s([100, 150, 200, 255, 0x99, 0x99, 0x99]))


def make_anmf_flat(info: FrameInfo, rgba: List[UInt8]) -> List[UInt8]:
    var bw = BitWriter()
    bw.write(0, 3)
    for k in range(4):
        var is_green = k == 0
        bw.write(0, 1)
        bw.write(8, 4)
        for i in range(12):
            bw.write(1 if i == 11 else 0, 3)
        bw.write(1 if is_green else 0, 1)
        if is_green:
            bw.write(3, 3)
            bw.write(254, 8)
    bw.write(0b0001, 4)
    for i in range(len(rgba) // 4):
        for ch in [Int(rgba[i * 4 + 1]), Int(rgba[i * 4]), Int(rgba[i * 4 + 2]), Int(rgba[i * 4 + 3])]:
            bw.write(rev8(ch), 8)
    var vp8l = make_vp8l_chunk(info.width, info.height, True, bw.finish())
    # make_vp8l_chunk matches the 5-byte header written inline in the Rust test.
    return make_anmf(info.x, info.y, info.width, info.height, info.duration_ms, info.blend == BLEND_NONE, info.dispose == DISPOSE_BACKGROUND, [Ch("VP8L", vp8l^)])


def test_anim_decoder_read_frame_into_multiframe_premul_and_straight() raises:
    var cw = 17
    var ch = 5
    var bg: List[UInt8] = u8s([120, 80, 40, 255])
    var vp8x = make_vp8x((1 << 4) | (1 << 1), cw, ch)

    var f0 = fill_bytes(cw * ch * 4, 0x101)
    for i in range(cw * ch):
        f0[i * 4 + 3] = UInt8([255, 0, 111, 255, 200][(i % cw) // 4])
    var f1 = fill_bytes(11 * 3 * 4, 0x202)
    for i in range(33):
        f1[i * 4 + 3] = UInt8([0, 255, 150][(i % 11) // 4])
    var f2 = fill_bytes(9 * 3 * 4, 0x303)
    var infos: List[FrameInfo] = [
        FrameInfo(0, 0, 17, 5, 40, BLEND_NONE, DISPOSE_NONE),
        FrameInfo(2, 2, 11, 3, 60, BLEND_ALPHA, DISPOSE_BACKGROUND),
        FrameInfo(4, 0, 9, 3, 80, BLEND_ALPHA, DISPOSE_NONE),
    ]
    var pxs: List[List[UInt8]] = [f0^, f1^, f2^]

    var chunks: List[Ch] = [Ch("VP8X", vp8x^), Ch("ANIM", u8s([Int(bg[2]), Int(bg[1]), Int(bg[0]), Int(bg[3]), 0, 0]))]
    for i in range(3):
        chunks.append(Ch("ANMF", make_anmf_flat(infos[i], pxs[i])))
    var webp = wrap_riff(chunks)

    var limits = DecodeLimits.default()
    var dec_s = AnimDecoder.new(webp, limits)
    var dec_p = AnimDecoder.new(webp, limits)
    var dec_alloc = AnimDecoder.new(webp, limits)
    var canvas = List[UInt8]()
    for _ in range(cw * ch):
        extend(canvas, bg)
    var buf_s = List[UInt8](length=cw * ch * 4, fill=0x5A)
    var buf_p = List[UInt8](length=cw * ch * 4, fill=0xC3)
    var short = List[UInt8](length=4, fill=0xC3)
    var got = False
    try:
        _ = dec_p.read_frame_into(short, ALPHA_PREMULTIPLIED)
    except e:
        got = True
        assert_equal(String(e), "InvalidBufferLength { expected: 340, actual: 4 }")
    assert_true(got)
    for idx in range(3):
        if idx == 2:
            for y in range(2, 5):
                for x in range(2, 13):
                    for c in range(4):
                        canvas[(y * cw + x) * 4 + c] = bg[c]
        ref_composite_rect(canvas, cw, infos[idx], pxs[idx])
        var expected_p = canvas.copy()
        ref_premultiply_rgba8(expected_p)
        for i in range(len(buf_s)):
            buf_s[i] = 0x5A
            buf_p[i] = 0xC3
        assert_equal(dec_s.read_frame_into(buf_s, ALPHA_STRAIGHT), infos[idx].duration_ms)
        assert_equal(dec_p.read_frame_into(buf_p, ALPHA_PREMULTIPLIED), infos[idx].duration_ms)
        var _o_cf = dec_alloc.next_composited(ALPHA_PREMULTIPLIED)
        var cf = _o_cf.take()
        assert_true(buf_s == canvas)
        assert_true(buf_p == expected_p)
        assert_true(cf.pixels == expected_p)
    assert_equal(dec_s.read_frame_into(buf_s, ALPHA_STRAIGHT), -1)
    assert_equal(dec_p.read_frame_into(buf_p, ALPHA_PREMULTIPLIED), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
