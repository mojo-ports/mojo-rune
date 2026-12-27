# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/tests/conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported BitWriter-built conformance tests (the two real-vector tests are in test_webp.mojo).
Run: `pixi run mojo run --Werror -I webp webp/test_webp_conformance.mojo`."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp import decode_info, decode_rgba8, decode_rgba8_into
from rune_webp.webp_anim import AnimDecoder, BLEND_ALPHA, BLEND_NONE, DISPOSE_BACKGROUND, DISPOSE_NONE
from rune_webp.webp_core import ALPHA_PREMULTIPLIED, ALPHA_STRAIGHT, premultiply_channel
from rune_webp.webp_error import DecodeLimits
from rune_webp.webp_vectors import unhex, vec_vp8_solid, vec_vp8_tex, vec_vp8_alpha, vec_vp8l_tex


def px_at(p: List[UInt8], i: Int) -> List[Int]:
    return [Int(p[i * 4]), Int(p[i * 4 + 1]), Int(p[i * 4 + 2]), Int(p[i * 4 + 3])]


def avg2_t(a: List[Int], b: List[Int]) -> List[Int]:
    return [(a[0] + b[0]) >> 1, (a[1] + b[1]) >> 1, (a[2] + b[2]) >> 1, (a[3] + b[3]) >> 1]


def cl(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def trunc_div2(d: Int) -> Int:
    if d < 0:
        return -((-d) // 2)
    return d // 2


def expected_11(mode: Int, l: List[Int], t: List[Int], tl: List[Int], tr: List[Int]) -> List[Int]:
    if mode == 0:
        return [0, 0, 0, 255]
    if mode == 1:
        return l.copy()
    if mode == 2:
        return t.copy()
    if mode == 3:
        return tr.copy()
    if mode == 4:
        return tl.copy()
    if mode == 5:
        return avg2_t(avg2_t(l, tr), t)
    if mode == 6:
        return avg2_t(l, tl)
    if mode == 7:
        return avg2_t(l, t)
    if mode == 8:
        return avg2_t(tl, t)
    if mode == 9:
        return avg2_t(t, tr)
    if mode == 10:
        return avg2_t(avg2_t(l, tl), avg2_t(t, tr))
    if mode == 11:
        var diff = 0
        for i in range(4):
            var a = t[i] - tl[i]
            var b = l[i] - tl[i]
            diff += (a if a >= 0 else -a) - (b if b >= 0 else -b)
        return l.copy() if diff < 0 else t.copy()
    if mode == 12:
        return [cl(l[0] + t[0] - tl[0]), cl(l[1] + t[1] - tl[1]), cl(l[2] + t[2] - tl[2]), cl(l[3] + t[3] - tl[3])]
    var a = avg2_t(l, t)
    return [
        cl(a[0] + trunc_div2(a[0] - tl[0])),
        cl(a[1] + trunc_div2(a[1] - tl[1])),
        cl(a[2] + trunc_div2(a[2] - tl[2])),
        cl(a[3] + trunc_div2(a[3] - tl[3])),
    ]


def sub4(a: List[Int], b: List[Int]) -> List[Int]:
    return [(a[0] - b[0]) & 255, (a[1] - b[1]) & 255, (a[2] - b[2]) & 255, (a[3] - b[3]) & 255]


def one(chunk_cc: String, w: Int, h: Int, alpha: Bool, bw: BitWriter) -> List[UInt8]:
    var b2 = bw.copy()
    return wrap_riff([Ch(chunk_cc, make_vp8l_chunk(w, h, alpha, b2.finish()))])


def test_vp8l_simple_unsorted_two_symbol_and_all_14_predictors() raises:
    var limits = DecodeLimits.default()
    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_simple_2(200, 10)
    bw.write_simple_1(5)
    bw.write_simple_1(6)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    bw.write_bit(False)
    bw.write_bit(True)
    var dec = decode_rgba8(one("VP8L", 2, 1, False, bw), limits)
    assert_true(dec.pixels == u8s([5, 200, 6, 255, 5, 10, 6, 255]))

    var tl: List[Int] = [11, 21, 31, 255]
    var t: List[Int] = [10, 20, 30, 255]
    var tr: List[Int] = [45, 55, 65, 250]
    var l: List[Int] = [10, 20, 30, 255]
    for mode in range(14):
        var w = BitWriter()
        w.write_bit(True)
        w.write(0, 2)
        w.write(0, 3)
        write_subimage_single(w, 0, mode, 0, 255)
        w.write_bit(False)
        w.write_bit(False)
        w.write_bit(False)
        w.write_flat_group(280)
        var res: List[List[Int]] = [
            sub4(tl, [0, 0, 0, 255]),
            sub4(t, tl),
            sub4(tr, t),
            sub4(l, tl),
            [1, 2, 3, 0],
            [0, 0, 0, 0],
        ]
        for px in res:
            w.write_rev_u8(px[1])
            w.write_rev_u8(px[0])
            w.write_rev_u8(px[2])
            w.write_rev_u8(px[3])
        var d = decode_rgba8(one("VP8L", 3, 2, True, w), limits)
        var p11 = expected_11(mode, l, t, tl, tr)
        var exp11: List[Int] = [(p11[0] + 1) & 255, (p11[1] + 2) & 255, (p11[2] + 3) & 255, p11[3]]
        var exp21 = expected_11(mode, exp11, tr, t, l)
        assert_true(px_at(d.pixels, 4) == exp11)
        assert_true(px_at(d.pixels, 5) == exp21)

    var w2 = BitWriter()
    w2.write_bit(True)
    w2.write(0, 2)
    w2.write(0, 3)
    write_subimage_single(w2, 0, 11, 0, 255)
    w2.write_bit(False)
    w2.write_bit(False)
    w2.write_bit(False)
    w2.write_flat_group(280)
    var rs: List[List[Int]] = [[50, 50, 50, 0], [10, 0, 0, 0], [246, 0, 0, 0], [0, 0, 0, 0]]
    for px in rs:
        w2.write_rev_u8(px[1])
        w2.write_rev_u8(px[0])
        w2.write_rev_u8(px[2])
        w2.write_rev_u8(px[3])
    var d2 = decode_rgba8(one("VP8L", 2, 2, False, w2), limits)
    assert_true(px_at(d2.pixels, 3) == [60, 50, 50, 255])


def test_vp8l_cross_color_subtract_green_palette_oob_cache_lz77_and_meta() raises:
    var limits = DecodeLimits.default()
    var bw = BitWriter()
    bw.write_bit(True)
    bw.write(1, 2)
    bw.write(0, 3)
    write_subimage_single(bw, 16, 32, (-16) & 255, 255)
    bw.write_bit(True)
    bw.write(2, 2)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_simple_1(20)
    bw.write_simple_1(10)
    bw.write_simple_1(30)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    assert_true(decode_rgba8(one("VP8L", 1, 1, False, bw), limits).pixels == u8s([20, 20, 80, 255]))

    var b2 = BitWriter()
    b2.write_bit(True)
    b2.write(3, 2)
    b2.write(2, 8)
    write_subimage_flat(b2, u8s([10, 20, 30, 255, 5, 5, 5, 0, 5, 5, 5, 0]))
    b2.write_bit(False)
    b2.write_bit(False)
    b2.write_bit(False)
    b2.write_simple_1(228)
    b2.write_simple_1(0)
    b2.write_simple_1(0)
    b2.write_simple_1(255)
    b2.write_simple_1(0)
    assert_true(
        decode_rgba8(one("VP8L", 4, 1, True, b2), limits).pixels
        == u8s([10, 20, 30, 255, 15, 25, 35, 255, 20, 30, 40, 255, 0, 0, 0, 0])
    )

    var b3 = BitWriter()
    b3.write_bit(False)
    b3.write_bit(False)
    b3.write_bit(True)
    b3.write(0, 3)
    write_subimage_flat(b3, u8s([0, 0, 0, 255, 0, 1, 0, 255]))
    for g in [[0, 255, 0, 255, 0], [0, 0, 255, 255, 0]]:
        for s in g:
            b3.write_simple_1(s)
    var d3 = decode_rgba8(one("VP8L", 8, 1, False, b3), limits)
    for x in range(8):
        var exp: List[Int] = [255, 0, 0, 255] if x < 4 else [0, 0, 255, 255]
        assert_true(px_at(d3.pixels, x) == exp)

    var argb0 = (255 << 24) | (10 << 16) | (20 << 8) | 30
    var key0 = ((argb0 * 0x1E35A7BD) & 0xFFFFFFFF) >> 31
    var cache_sym = 280 + key0
    var b4 = BitWriter()
    b4.write_bit(False)
    b4.write_bit(True)
    b4.write(1, 4)
    b4.write_bit(False)
    b4.write_bit(False)
    b4.write(1, 4)
    b4.write(0, 3)
    b4.write(3, 3)
    b4.write(1, 3)
    b4.write(2, 3)
    b4.write(3, 3)
    b4.write_bit(False)
    b4.write(0b111, 3)
    b4.write(9, 7)
    b4.write(0b01, 2)
    b4.write(0b111, 3)
    b4.write(117, 7)
    b4.write(0b111, 3)
    b4.write(97, 7)
    b4.write(0b011, 3)
    var gap = cache_sym - 258
    b4.write(0b111, 3)
    b4.write(gap - 11, 7)
    b4.write(0b011, 3)
    for _ in range(cache_sym + 1, 282):
        b4.write(0, 1)
    b4.write_simple_1(10)
    b4.write_simple_1(30)
    b4.write_simple_1(255)
    b4.write_simple_1(0)
    b4.write(0, 1)
    b4.write(0b11, 2)
    b4.write(0b01, 2)
    assert_true(
        decode_rgba8(one("VP8L", 2, 2, False, b4), limits).pixels == repeat_px([10, 20, 30, 255], 4)
    )


def test_vp8x_alph_all_filters_and_metadata_odd_padding() raises:
    var limits = DecodeLimits.default()
    var vp8_payload = vp8_payload_of(vec_vp8_solid_riff())
    var alpha = List[Int](length=256, fill=0)
    for y in range(16):
        for x in range(16):
            alpha[y * 16 + x] = (x * 13 + y * 29 + 7) & 255
    for filter in range(4):
        var filtered = List[UInt8](length=256, fill=0)
        for y in range(16):
            for x in range(16):
                var pred = 0
                if filter == 1:
                    if x == 0:
                        pred = alpha[(y - 1) * 16] if y > 0 else 0
                    else:
                        pred = alpha[y * 16 + x - 1]
                elif filter == 2:
                    if y == 0:
                        pred = alpha[x - 1] if x > 0 else 0
                    else:
                        pred = alpha[(y - 1) * 16 + x]
                elif filter == 3:
                    if x == 0 and y == 0:
                        pred = 0
                    elif y == 0:
                        pred = alpha[x - 1]
                    elif x == 0:
                        pred = alpha[(y - 1) * 16]
                    else:
                        pred = cl(alpha[y * 16 + x - 1] + alpha[(y - 1) * 16 + x] - alpha[(y - 1) * 16 + x - 1])
                filtered[y * 16 + x] = UInt8((alpha[y * 16 + x] - pred) & 255)
        for method in range(2):
            var alph: List[UInt8] = [UInt8(method | (filter << 2))]
            if method == 0:
                extend(alph, filtered)
            else:
                var rgba = List[UInt8]()
                for g in filtered:
                    rgba.append(0)
                    rgba.append(g)
                    rgba.append(0)
                    rgba.append(255)
                extend(alph, make_vp8l_flat_payload_from_rgba(rgba))
            var vp8x = make_vp8x((1 << 5) | (1 << 4) | (1 << 3), 16, 16)
            var icc = bs("ICC_ODD")
            var exif = u8s([0x49, 0x49, 0x2A, 0, 8, 0, 0, 0, 1])
            var webp = wrap_riff([
                Ch("VP8X", vp8x^),
                Ch("ICCP", icc.copy()),
                Ch("JUNK", bs("abc")),
                Ch("ALPH", alph^),
                Ch("VP8 ", vp8_payload.copy()),
                Ch("EXIF", exif.copy()),
            ])
            var dec = decode_rgba8(webp, limits)
            assert_true(dec.info.has_icc and dec.info.icc_profile == icc)
            assert_true(dec.info.has_exif and dec.info.exif == exif)
            for i in range(256):
                assert_equal(Int(dec.pixels[i * 4 + 3]), alpha[i])
            var buf = List[UInt8](length=256 * 4, fill=0)
            var info_into = decode_rgba8_into(webp, buf, limits)
            assert_true(not info_into.has_icc)
            assert_true(not info_into.has_exif)

    var webp = wrap_riff([
        Ch("VP8X", make_vp8x(0, 16, 16)),
        Ch("ICCP", bs("abc")),
        Ch("VP8 ", vp8_payload^),
        Ch("EXIF", bs("xyz")),
    ])
    var info = decode_info(webp, limits)
    assert_true(not info.has_icc)
    assert_true(not info.has_exif)


def vec_vp8_solid_riff() -> List[UInt8]:
    return vec_vp8_solid()


def test_anim_streaming_blend_dispose_and_alph_vp8_frame() raises:
    var limits = DecodeLimits.default()
    var vp8x = make_vp8x((1 << 4) | (1 << 1), 4, 4)
    var anim = u8s([10, 20, 30, 255, 3, 0])
    var f0v = make_vp8l_chunk(4, 4, True, encode_vp8l_solid_payload(200, 0, 0, 255))
    var f0 = make_anmf(0, 0, 4, 4, 100, True, False, [Ch("VP8L", f0v^)])
    var f1v = make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(0, 0, 200, 128))
    var f1 = make_anmf(2, 2, 2, 2, 250, False, True, [Ch("VP8L", f1v^)])
    var f2v = make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(0, 255, 0, 100))
    var f2 = make_anmf(0, 0, 2, 2, 50, True, False, [Ch("VP8L", f2v^)])
    var webp = wrap_riff([Ch("VP8X", vp8x^), Ch("ANIM", anim^), Ch("ANMF", f0^), Ch("ANMF", f1^), Ch("ANMF", f2^)])
    var info = decode_info(webp, limits)
    assert_true(info.is_animated)
    assert_equal(info.num_frames, 3)
    assert_true(not info.loop_forever and info.loop_times == 3)
    assert_true(info.background_color == u8s([30, 20, 10, 255]))

    assert_true(decode_rgba8(webp, limits).pixels == repeat_px([200, 0, 0, 255], 16))

    var raw = AnimDecoder.new(webp, limits)
    var _o_rf0 = raw.next_frame()
    var rf0 = _o_rf0.take()
    var _o_rf1 = raw.next_frame()
    var rf1 = _o_rf1.take()
    var _o_rf2 = raw.next_frame()
    var rf2 = _o_rf2.take()
    assert_true(not raw.next_frame())
    assert_equal(rf0.info.duration_ms, 100)
    assert_equal(rf0.info.blend, BLEND_NONE)
    assert_equal(rf0.info.dispose, DISPOSE_NONE)
    assert_equal(rf1.info.x, 2)
    assert_equal(rf1.info.y, 2)
    assert_equal(rf1.info.blend, BLEND_ALPHA)
    assert_equal(rf1.info.dispose, DISPOSE_BACKGROUND)
    assert_equal(len(rf2.pixels), 16)

    var comp = AnimDecoder.new(webp, limits)
    comp.set_background_color(u8s([0, 0, 0, 0]))
    var _o_cf0 = comp.next_composited(ALPHA_STRAIGHT)
    var cf0 = _o_cf0.take()
    assert_true(cf0.pixels == repeat_px([200, 0, 0, 255], 16))
    var _o_cf1 = comp.next_composited(ALPHA_STRAIGHT)
    var cf1 = _o_cf1.take()
    assert_true(px_at(cf1.pixels, 0) == [200, 0, 0, 255])
    var bpx = px_at(cf1.pixels, 2 * 4 + 2)
    assert_equal(bpx[3], 255)
    assert_true(abs(bpx[0] - 100) <= 1 and abs(bpx[2] - 100) <= 1)
    var _o_cf2 = comp.next_composited(ALPHA_PREMULTIPLIED)
    var cf2 = _o_cf2.take()
    assert_true(px_at(cf2.pixels, 2 * 4 + 2) == [0, 0, 0, 0])
    assert_true(px_at(cf2.pixels, 3) == [200, 0, 0, 255])
    assert_true(px_at(cf2.pixels, 0) == [0, premultiply_channel(255, 100), 0, 100])
    assert_true(not comp.next_composited(ALPHA_STRAIGHT))

    var vp8_payload = vp8_payload_of(vec_vp8_solid_riff())
    var alph: List[UInt8] = [0]
    for _ in range(256):
        alph.append(77)
    var anmf = make_anmf(0, 0, 16, 16, 40, True, False, [Ch("ALPH", alph^), Ch("VP8 ", vp8_payload^)])
    var webp_forever = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 16, 16)),
        Ch("ANIM", u8s([0, 0, 0, 0, 0, 0])),
        Ch("ANMF", anmf^),
    ])
    var ad = AnimDecoder.new(webp_forever, limits)
    assert_true(ad.info.loop_forever)
    var _o_fr = ad.next_frame()
    var fr = _o_fr.take()
    for i in range(256):
        assert_equal(Int(fr.pixels[i * 4 + 3]), 77)


def test_adversarial_and_limits_reject_without_panicking() raises:
    var lim = DecodeLimits.default()
    assert_equal(info_err(List[UInt8](), lim), "UnexpectedEof")
    assert_equal(info_err(bs("NOPE0000WEBP"), lim), "InvalidSignature")
    assert_equal(info_err(u8s([82, 73, 70, 70, 4, 0, 0, 0, 78, 79, 80, 69]), lim), "InvalidSignature")
    assert_equal(info_err(u8s([82, 73, 70, 70, 2, 0, 0, 0, 87, 69, 66, 80]), lim), "InvalidChunk")
    assert_equal(info_err(u8s([82, 73, 70, 70, 255, 0, 0, 0, 87, 69, 66, 80]), lim), "UnexpectedEof")
    assert_equal(info_err(wrap_riff(List[Ch]()), lim), "MissingData")
    assert_equal(info_err(wrap_riff([Ch("XXXX", bs("1234"))]), lim), "InvalidChunk")
    assert_equal(info_err(wrap_riff([Ch("VP8X", List[UInt8](length=9, fill=0))]), lim), "InvalidHeader")

    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write(0, 4)
    bw.write(1, 3)
    bw.write(1, 3)
    bw.write(1, 3)
    bw.write(0, 3)
    assert_equal(dec_err(one("VP8L", 1, 1, False, bw), lim), "InvalidHuffmanTable")

    var b2 = BitWriter()
    b2.write_bit(False)
    b2.write_bit(False)
    b2.write_bit(False)
    b2.write_bit(False)
    b2.write(0, 4)
    b2.write(2, 3)
    b2.write(2, 3)
    b2.write(0, 3)
    b2.write(0, 3)
    assert_equal(dec_err(one("VP8L", 1, 1, False, b2), lim), "InvalidHuffmanTable")

    assert_equal(info_err(wrap_riff([Ch("VP8L", u8s([0, 0, 0, 0, 0]))]), lim), "InvalidHeader")
    assert_equal(info_err(wrap_riff([Ch("VP8L", u8s([0x2F, 0, 0, 0, 0x20]))]), lim), "UnsupportedFormat")
    var b3 = BitWriter()
    b3.write_bit(True)
    b3.write(2, 2)
    b3.write_bit(True)
    b3.write(2, 2)
    assert_equal(dec_err(one("VP8L", 1, 1, False, b3), lim), "InvalidBitstream")
    var b4 = BitWriter()
    b4.write_bit(False)
    b4.write_bit(True)
    b4.write(12, 4)
    assert_equal(dec_err(one("VP8L", 1, 1, False, b4), lim), "InvalidBitstream")
    var b5 = BitWriter()
    b5.write_bit(True)
    b5.write(0, 2)
    b5.write(0, 3)
    write_subimage_single(b5, 0, 14, 0, 255)
    b5.write_bit(False)
    b5.write_bit(False)
    b5.write_bit(False)
    b5.write_simple_1(0)
    b5.write_simple_1(0)
    b5.write_simple_1(0)
    b5.write_simple_1(255)
    b5.write_simple_1(0)
    assert_equal(dec_err(one("VP8L", 2, 2, False, b5), lim), "InvalidBitstream")

    var f_bad = make_anmf(4, 0, 2, 2, 10, True, False, List[Ch]())
    var anim_oob = wrap_riff([
        Ch("VP8X", make_vp8x(1 << 1, 4, 4)),
        Ch("ANIM", List[UInt8](length=6, fill=0)),
        Ch("ANMF", f_bad^),
    ])
    assert_equal(info_err(anim_oob, lim), "InvalidAnimation")
    var f_huge = List[UInt8](length=16, fill=0)
    f_huge[0] = 255
    f_huge[1] = 255
    f_huge[2] = 255
    var anim_huge = wrap_riff([
        Ch("VP8X", make_vp8x(1 << 1, 4, 4)),
        Ch("ANIM", List[UInt8](length=6, fill=0)),
        Ch("ANMF", f_huge^),
    ])
    assert_equal(info_err(anim_huge, lim), "InvalidAnimation")

    var vp8_inter = List[UInt8](length=16, fill=0)
    vp8_inter[0] = 1
    assert_equal(info_err(wrap_riff([Ch("VP8 ", vp8_inter^)]), lim), "UnsupportedFormat")
    var vp8_bad = List[UInt8](length=16, fill=0)
    vp8_bad[0] = (2 << 5) | (1 << 4)
    vp8_bad[3] = 0x9D
    vp8_bad[4] = 0x01
    assert_equal(info_err(wrap_riff([Ch("VP8 ", vp8_bad^)]), lim), "InvalidHeader")
    var vp8_zero = List[UInt8](length=16, fill=0)
    vp8_zero[0] = (2 << 5) | (1 << 4)
    vp8_zero[3] = 0x9D
    vp8_zero[4] = 0x01
    vp8_zero[5] = 0x2A
    assert_equal(info_err(wrap_riff([Ch("VP8 ", vp8_zero^)]), lim), "InvalidDimensions")

    var bomb = wrap_riff([
        Ch("VP8L", make_vp8l_chunk(16384, 16384, True, encode_vp8l_solid_payload(0, 0, 0, 0)))
    ])
    assert_true(info_err(bomb, lim).startswith("PixelsExceeded"))
    assert_equal(
        info_err(bomb, DecodeLimits.new(100, 100, 0x7FFFFFFFFFFFFFFF, 0x7FFFFFFFFFFFFFFF)),
        "DimensionsExceeded { width: 16384, height: 16384 }",
    )
    var small = encode_vp8l_flat_rgba(4, 4, List[UInt8](length=64, fill=0))
    assert_true(dec_err(small, DecodeLimits.new(16, 16, 256, 32)).startswith("MemoryLimitExceeded"))
    var short_buf = List[UInt8](length=12, fill=0)
    try:
        _ = decode_rgba8_into(small, short_buf, lim)
        raise Error("expected error")
    except e:
        assert_equal(String(e), "InvalidBufferLength { expected: 64, actual: 12 }")
    var anim_failed = False
    try:
        _ = AnimDecoder.new(small, lim)
    except e:
        anim_failed = True
    assert_true(anim_failed)

    var b6 = BitWriter()
    b6.write_bit(False)
    b6.write_bit(False)
    b6.write_bit(True)
    b6.write(0, 3)
    write_subimage_single(b6, 0xFF, 0xFF, 0, 255)
    assert_true(
        dec_err(one("VP8L", 4, 4, False, b6), DecodeLimits.new(64, 64, 4096, 65536)).startswith(
            "MemoryLimitExceeded"
        )
    )

    assert_equal(
        info_err(
            wrap_riff([Ch("VP8X", make_vp8x(0, 100000, 100000))]), DecodeLimits.unlimited()
        ),
        "InvalidDimensions",
    )
    var small_vp8l = make_vp8l_chunk(1, 1, False, encode_vp8l_solid_payload(1, 2, 3, 255))
    assert_equal(
        info_err(wrap_riff([Ch("VP8X", make_vp8x(0, 2, 1)), Ch("VP8L", small_vp8l.copy())]), lim),
        "InvalidDimensions",
    )
    assert_equal(
        info_err(
            wrap_riff([
                Ch("VP8X", make_vp8x(1 << 4, 1, 1)),
                Ch("ALPH", u8s([0, 255])),
                Ch("VP8L", small_vp8l.copy()),
            ]),
            lim,
        ),
        "InvalidChunk",
    )
    var vp8_payload = vp8_payload_of(vec_vp8_solid_riff())
    assert_equal(
        dec_err(wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 16, 16)), Ch("ALPH", List[UInt8]()), Ch("VP8 ", vp8_payload.copy())]), lim),
        "UnexpectedEof",
    )
    assert_equal(
        dec_err(wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 16, 16)), Ch("ALPH", repeat_px([2], 257)), Ch("VP8 ", vp8_payload.copy())]), lim),
        "UnsupportedFormat",
    )
    assert_equal(
        dec_err(wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 16, 16)), Ch("ALPH", repeat_px([0], 10)), Ch("VP8 ", vp8_payload.copy())]), lim),
        "UnexpectedEof",
    )
    assert_true(
        info_err(
            wrap_riff([
                Ch("VP8X", make_vp8x(0, 1, 1)),
                Ch("JUNK", bs("aa")),
                Ch("JUNK", bs("aa")),
                Ch("VP8L", small_vp8l.copy()),
            ]),
            DecodeLimits.default().with_max_chunks(2),
        ).startswith("TooManyChunks")
    )

    var vp8l_pay = vp8_payload_of(vec_vp8l_tex())
    var cuts: List[Int] = [0, 4, 5, 10, 50, len(vp8l_pay) // 2]
    for cut in cuts:
        assert_true(dec_err(wrap_riff([Ch("VP8L", slice_of(vp8l_pay, 0, cut))]), lim) != "OK")
    var vp8t_pay = vp8_payload_of(vec_vp8_tex())
    for cut in range(len(vp8t_pay)):
        _ = dec_err(wrap_riff([Ch("VP8 ", slice_of(vp8t_pay, 0, cut))]), lim)

    var fulls: List[List[UInt8]] = [vec_vp8_tex(), vec_vp8l_tex(), vec_vp8_alpha()]
    for full in fulls:
        for cut in range(len(full)):
            assert_true(dec_err(slice_of(full, 0, cut), lim) != "OK")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
