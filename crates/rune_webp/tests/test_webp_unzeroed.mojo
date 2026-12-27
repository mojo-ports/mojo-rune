# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/tests/unzeroed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported unzeroed-buffer parity tests (4). Run: `pixi run mojo run --Werror -I webp webp/test_webp_unzeroed.mojo`."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp import decode_rgba8, decode_rgba8_into
from rune_webp.webp_anim import AnimDecoder
from rune_webp.webp_core import ALPHA_PREMULTIPLIED, ALPHA_STRAIGHT, premultiply_channel, premultiply_rgba8
from rune_webp.webp_error import DecodeLimits


def rev_n(code: Int, n: Int) -> Int:
    var r = 0
    var c = code
    for _ in range(n):
        r = (r << 1) | (c & 1)
        c >>= 1
    return r


def write_flat_stream(mut bw: BitWriter, read_meta: Bool, rgba: List[UInt8]):
    bw.write_bit(False)
    if read_meta:
        bw.write_bit(False)
    bw.write_normal_flat_256(280)
    bw.write_normal_flat_256(256)
    bw.write_normal_flat_256(256)
    bw.write_normal_flat_256(256)
    bw.write_simple_1(0)
    for i in range(len(rgba) // 4):
        bw.write_rev(Int(rgba[i * 4 + 1]), 8)
        bw.write_rev(Int(rgba[i * 4]), 8)
        bw.write_rev(Int(rgba[i * 4 + 2]), 8)
        bw.write_rev(Int(rgba[i * 4 + 3]), 8)


def encode_flat_vp8l_chunk(w: Int, h: Int, rgba: List[UInt8]) -> List[UInt8]:
    var bw = BitWriter()
    bw.write_bit(False)
    write_flat_stream(bw, True, rgba)
    return make_vp8l_chunk(w, h, True, bw.finish())


@fieldwise_init
struct CopyVal(Copyable):
    var prefix: Int
    var extra: Int
    var bits: Int


def encode_copy_value(val: Int) -> CopyVal:
    if val <= 4:
        return CopyVal(val - 1, 0, 0)
    var prefix = 4
    while True:
        var extra_bits = (prefix - 2) >> 1
        var offset = (2 + (prefix & 1)) << extra_bits
        var count = 1 << extra_bits
        if val <= offset + count:
            return CopyVal(prefix, val - offset - 1, extra_bits)
        prefix += 1


def contains(v: List[Int], x: Int) -> Bool:
    for a in v:
        if a == x:
            return True
    return False


def sort_dedup(v: List[Int]) -> List[Int]:
    var out = List[Int]()
    for x in v:
        if not contains(out, x):
            out.append(x)
    # insertion sort
    for i in range(1, len(out)):
        var key = out[i]
        var j = i - 1
        while j >= 0 and out[j] > key:
            out[j + 1] = out[j]
            j -= 1
        out[j + 1] = key
    return out^


def pad_to_pow2(v: List[Int], limit: Int) -> List[Int]:
    var syms = sort_dedup(v)
    var target = 2
    while target < len(syms):
        target *= 2
    var fill = limit - 1
    while len(syms) < target:
        if not contains(syms, fill):
            syms.append(fill)
        fill -= 1
    return sort_dedup(syms)


def index_of(v: List[Int], x: Int) -> Int:
    for i in range(len(v)):
        if v[i] == x:
            return i
    return -1


def log2i(n: Int) -> Int:
    var k = 0
    while (1 << k) < n:
        k += 1
    return k


def hash_rgba(px: List[Int], cache_bits: Int) -> Int:
    var argb = (px[3] << 24) | (px[0] << 16) | (px[1] << 8) | px[2]
    return (((argb * 0x1E35A7BD) & 0xFFFFFFFF) >> (32 - cache_bits))


comptime TOK_LIT = 0
comptime TOK_COPY = 1
comptime TOK_CACHE = 2


@fieldwise_init
struct Token(Copyable):
    var kind: Int
    var px: List[Int]
    var dist: Int
    var length: Int
    var key: Int


def lit(px: List[Int]) -> Token:
    return Token(TOK_LIT, px.copy(), 0, 0, 0)


def cpy(dist: Int, length: Int) -> Token:
    return Token(TOK_COPY, [0, 0, 0, 0], dist, length, 0)


def cache_tok(key: Int) -> Token:
    return Token(TOK_CACHE, [0, 0, 0, 0], 0, 0, key)


def write_lz77_stream(mut bw: BitWriter, read_meta: Bool, cache_bits: Int, tokens: List[Token]):
    if cache_bits > 0:
        bw.write_bit(True)
        bw.write(cache_bits, 4)
    else:
        bw.write_bit(False)
    if read_meta:
        bw.write_bit(False)
    var cache_size = (1 << cache_bits) if cache_bits > 0 else 0
    var green_syms = List[Int]()
    var dist_syms = List[Int]()
    for t in tokens:
        if t.kind == TOK_LIT:
            green_syms.append(t.px[1])
        elif t.kind == TOK_COPY:
            green_syms.append(256 + encode_copy_value(t.length).prefix)
            dist_syms.append(encode_copy_value(120 + t.dist).prefix)
        else:
            green_syms.append(280 + t.key)
    green_syms = pad_to_pow2(green_syms, 256)
    bw.write_uniform_normal(280 + cache_size, green_syms)
    bw.write_normal_flat_256(256)
    bw.write_normal_flat_256(256)
    bw.write_normal_flat_256(256)
    dist_syms = sort_dedup(dist_syms)
    var single_dist = len(dist_syms) <= 1
    if single_dist:
        bw.write_simple_1(dist_syms[0] if len(dist_syms) > 0 else 0)
    else:
        dist_syms = pad_to_pow2(dist_syms, 40)
        bw.write_uniform_normal(40, dist_syms)
    var g_bits = log2i(len(green_syms))
    var d_bits = log2i(len(dist_syms))
    for t in tokens:
        if t.kind == TOK_LIT:
            bw.write_rev(index_of(green_syms, t.px[1]), g_bits)
            bw.write_rev(t.px[0], 8)
            bw.write_rev(t.px[2], 8)
            bw.write_rev(t.px[3], 8)
        elif t.kind == TOK_COPY:
            var lc = encode_copy_value(t.length)
            bw.write_rev(index_of(green_syms, 256 + lc.prefix), g_bits)
            bw.write(lc.extra, lc.bits)
            var dc = encode_copy_value(120 + t.dist)
            if not single_dist:
                bw.write_rev(index_of(dist_syms, dc.prefix), d_bits)
            bw.write(dc.extra, dc.bits)
        else:
            bw.write_rev(index_of(green_syms, 280 + t.key), g_bits)


def build_lz77_webp(w: Int, h: Int, cache_bits: Int, tokens: List[Token]) -> List[UInt8]:
    var bw = BitWriter()
    bw.write_bit(False)
    write_lz77_stream(bw, True, cache_bits, tokens)
    return wrap_riff([Ch("VP8L", make_vp8l_chunk(w, h, True, bw.finish()))])


def flat_bytes(px: List[List[Int]]) -> List[UInt8]:
    var out = List[UInt8]()
    for p in px:
        for v in p:
            out.append(UInt8(v & 255))
    return out^


def assert_vp8l_parity(webp: List[UInt8], expected: List[UInt8], label: String) raises:
    var limits = DecodeLimits.default()
    var got = decode_rgba8(webp, limits)
    assert_true(got.pixels == expected, label + ": alloc pixels mismatch")
    var into = List[UInt8](length=len(expected), fill=0xA5)
    _ = decode_rgba8_into(webp, into, limits)
    assert_true(into == got.pixels, label + ": into vs alloc mismatch")


def test_vp8l_unzeroed_lz77_modes_and_into_parity() raises:
    var p: List[List[Int]] = [
        [10, 11, 12, 255], [40, 41, 42, 200], [70, 71, 72, 128], [100, 101, 102, 64],
        [130, 131, 132, 0], [160, 161, 162, 250], [190, 191, 192, 180], [220, 221, 222, 90],
    ]
    var lit_rgba = List[UInt8]()
    for i in range(17 * 5):
        extend(lit_rgba, u8s([i * 19, i * 37 + 3, i * 53 + 7, i * 11]))
    var lit_webp = wrap_riff([Ch("VP8L", encode_flat_vp8l_chunk(17, 5, lit_rgba))])
    assert_vp8l_parity(lit_webp, lit_rgba, "literals")

    for length in [1, 4, 17, 35]:
        var toks: List[Token] = [lit(p[1]), cpy(1, length)]
        var exp = List[List[Int]]()
        for _ in range(1 + length):
            exp.append(p[1].copy())
        assert_vp8l_parity(build_lz77_webp(1 + length, 1, 0, toks), flat_bytes(exp), "rle_dist_1")

    var ov: List[List[Int]] = [[2, 3], [2, 19], [3, 12], [3, 29], [5, 6], [5, 37]]
    for c in ov:
        var dist = c[0]
        var length = c[1]
        var toks: List[Token] = [lit(p[7])]
        var exp: List[List[Int]] = [p[7].copy()]
        for i in range(dist):
            toks.append(lit(p[i]))
            exp.append(p[i].copy())
        toks.append(cpy(dist, length))
        for i in range(length):
            exp.append(p[i % dist].copy())
        assert_vp8l_parity(build_lz77_webp(1 + dist + length, 1, 0, toks), flat_bytes(exp), "overlapping_lz77")

    var nov: List[List[Int]] = [[5, 5], [8, 4], [10, 6]]
    for c in nov:
        var dist = c[0]
        var length = c[1]
        var seed_len = dist + 2
        var toks = List[Token]()
        var exp = List[List[Int]]()
        for i in range(seed_len):
            toks.append(lit(p[i % len(p)]))
            exp.append(p[i % len(p)].copy())
        toks.append(cpy(dist, length))
        var start = seed_len - dist
        for i in range(length):
            exp.append(exp[start + i].copy())
        assert_vp8l_parity(build_lz77_webp(seed_len + length, 1, 0, toks), flat_bytes(exp), "nonoverlapping_lz77")

    var key2 = hash_rgba(p[2], 3)
    var toks: List[Token] = [lit(p[0]), lit(p[1]), lit(p[2]), cpy(3, 10), cpy(1, 5), cpy(6, 4), cache_tok(key2)]
    var exp: List[List[Int]] = [p[0].copy(), p[1].copy(), p[2].copy()]
    for _ in range(10):
        exp.append(exp[len(exp) - 3].copy())
    var last = exp[len(exp) - 1].copy()
    for _ in range(5):
        exp.append(last.copy())
    for _ in range(4):
        exp.append(exp[len(exp) - 6].copy())
    exp.append(p[2].copy())
    assert_vp8l_parity(build_lz77_webp(23, 1, 3, toks), flat_bytes(exp), "cached_lz77")


def test_vp8l_unzeroed_color_indexing_bundled_and_subimage_parity() raises:
    var bw = BitWriter()
    bw.write_bit(True)
    bw.write(2, 2)
    bw.write_bit(True)
    bw.write(3, 2)
    bw.write(1, 8)
    write_flat_stream(bw, False, u8s([10, 20, 30, 255, 90, 30, 236, 129]))
    bw.write_bit(False)
    var rows: List[List[Int]] = [[0b10110100, 0b00010110], [0b01001110, 0b00001001], [0xFF, 0x05]]
    var packed = List[UInt8]()
    for r in rows:
        for b in r:
            extend(packed, u8s([0, b, 0, 255]))
    write_flat_stream(bw, True, packed)
    var pal: List[List[Int]] = [[10, 20, 30, 255], [100, 50, 10, 128]]
    var expected = List[UInt8]()
    for r in rows:
        for x in range(13):
            var idx = (r[x >> 3] >> (x & 7)) & 1
            var px = pal[idx].copy()
            extend(expected, u8s([px[0] + px[1], px[1], px[2] + px[1], px[3]]))
    var webp = wrap_riff([Ch("VP8L", make_vp8l_chunk(13, 3, True, bw.finish()))])
    assert_vp8l_parity(webp, expected, "color_indexing_1bit_subtract_green")

    var b2 = BitWriter()
    b2.write_bit(True)
    b2.write(3, 2)
    b2.write(2, 8)
    var pal_toks: List[Token] = [lit([10, 20, 30, 255]), cpy(1, 2)]
    write_lz77_stream(b2, False, 0, pal_toks)
    b2.write_bit(False)
    var g0 = 0b11100100
    var g1 = 0b00000110
    var img_toks: List[Token] = [lit([0, g0, 0, 255]), lit([0, g1, 0, 255]), cpy(2, 2)]
    write_lz77_stream(b2, True, 0, img_toks)
    var pal3: List[List[Int]] = [[10, 20, 30, 255], [20, 40, 60, 254], [30, 60, 90, 253], [0, 0, 0, 0]]
    var exp3 = List[UInt8]()
    for _ in range(2):
        for x in range(7):
            var byte = g0 if x < 4 else g1
            exp3.extend(u8s(pal3[(byte >> ((x & 3) * 2)) & 3]))
    var webp3 = wrap_riff([Ch("VP8L", make_vp8l_chunk(7, 2, True, b2.finish()))])
    assert_vp8l_parity(webp3, exp3, "color_indexing_2bit_lz77_subimage")

    var b3 = BitWriter()
    b3.write_bit(True)
    b3.write(3, 2)
    b3.write(16, 8)
    var pal17_toks: List[Token] = [lit([5, 7, 9, 255]), cpy(1, 16)]
    write_lz77_stream(b3, False, 0, pal17_toks)
    b3.write_bit(False)
    var toks17: List[Token] = [lit([0, 0, 0, 255]), lit([0, 16, 0, 255]), lit([0, 20, 0, 255])]
    write_lz77_stream(b3, True, 0, toks17)
    var pal17: List[List[Int]] = [[5, 7, 9, 255]]
    for i in range(1, 17):
        pal17.append([
            (pal17[i - 1][0] + 5) & 255, (pal17[i - 1][1] + 7) & 255,
            (pal17[i - 1][2] + 9) & 255, (pal17[i - 1][3] + 255) & 255,
        ])
    var exp17 = flat_bytes([pal17[0].copy(), pal17[16].copy(), [0, 0, 0, 0]])
    var webp17 = wrap_riff([Ch("VP8L", make_vp8l_chunk(3, 1, True, b3.finish()))])
    assert_vp8l_parity(webp17, exp17, "color_indexing_unbundled")


def into_err3(webp: List[UInt8], mut dst: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_rgba8_into(webp, dst, lim)
    except e:
        return String(e)
    return String("OK")


def test_vp8l_memory_limit_precedence_over_eof_and_bad_backref() raises:
    var empty_8x8 = wrap_riff([Ch("VP8L", make_vp8l_chunk(8, 8, True, List[UInt8]()))])
    var lim_255 = DecodeLimits.new(16, 16, 256, 255)
    var lim_256 = DecodeLimits.new(16, 16, 256, 256)
    var mem = "MemoryLimitExceeded { needed: Some(256), max: 255 }"
    assert_equal(dec_err(empty_8x8, lim_255), mem)
    assert_equal(dec_err(empty_8x8, lim_256), "UnexpectedEof")
    var dst = List[UInt8](length=256, fill=0)
    assert_equal(into_err3(empty_8x8, dst, lim_255), mem)
    assert_equal(into_err3(empty_8x8, dst, lim_256), "UnexpectedEof")

    var bw = BitWriter()
    bw.write_bit(True)
    bw.write(0, 2)
    bw.write(0, 3)
    bw.write_bit(True)
    var pred_trunc = wrap_riff([Ch("VP8L", make_vp8l_chunk(8, 8, True, bw.finish()))])
    var lim_271 = DecodeLimits.new(16, 16, 256, 271)
    var lim_272 = DecodeLimits.new(16, 16, 256, 272)
    var mem2 = "MemoryLimitExceeded { needed: Some(272), max: 271 }"
    assert_equal(dec_err(pred_trunc, lim_271), mem2)
    assert_equal(dec_err(pred_trunc, lim_272), "UnexpectedEof")
    assert_equal(into_err3(pred_trunc, dst, lim_271), mem2)
    assert_equal(into_err3(pred_trunc, dst, lim_272), "UnexpectedEof")

    var bad_dist_zero = build_lz77_webp(2, 1, 0, [cpy(1, 1)])
    var bad_dist = build_lz77_webp(4, 1, 0, [lit([1, 2, 3, 255]), cpy(2, 1)])
    var bad_len = build_lz77_webp(3, 1, 0, [lit([1, 2, 3, 255]), cpy(1, 3)])
    var dl = DecodeLimits.default()
    var webps: List[List[UInt8]] = [bad_dist_zero^, bad_dist^, bad_len^]
    var sizes: List[Int] = [8, 16, 12]
    for i in range(3):
        assert_equal(dec_err(webps[i], dl), "InvalidBitstream")
        var buf = List[UInt8](length=sizes[i], fill=0)
        assert_equal(into_err3(webps[i], buf, dl), "InvalidBitstream")


def assert_anim_parity(webp: List[UInt8], bg_override: List[UInt8], canvas_len: Int) raises:
    var limits = DecodeLimits.default()
    for m in range(2):
        var mode = ALPHA_STRAIGHT if m == 0 else ALPHA_PREMULTIPLIED
        var dec_alloc = AnimDecoder.new(webp, limits)
        var dec_into = AnimDecoder.new(webp, limits)
        if len(bg_override) == 4:
            dec_alloc.set_background_color(bg_override)
            dec_into.set_background_color(bg_override)
        while True:
            var a = dec_alloc.next_composited(mode)
            var dst = List[UInt8](length=canvas_len, fill=0xCC)
            var dur = dec_into.read_frame_into(dst, mode)
            if a:
                var _o_frame = a.copy()
                var frame = _o_frame.take()
                assert_true(dur >= 0)
                assert_equal(frame.duration_ms, dur)
                assert_true(frame.pixels == dst)
            else:
                assert_equal(dur, -1)
                break


def test_anim_unzeroed_frame0_and_alpha_mode_parity() raises:
    var limits = DecodeLimits.default()
    var cw = 18
    var ch = 18
    var canvas_len = cw * ch * 4
    var vp8x = make_vp8x((1 << 4) | (1 << 1), cw, ch)
    var anim = u8s([120, 80, 40, 200, 0, 0])
    var none = List[UInt8]()
    var f0 = List[UInt8]()
    for i in range(324):
        var m = i % 5
        var a = 0 if m == 0 else (255 if m == 1 else (i * 29) & 255)
        extend(f0, u8s([i * 17 + 5, i * 31 + 11, i * 47 + 19, a]))
    var f0_vp8l = encode_flat_vp8l_chunk(cw, ch, f0)
    var f1_vp8l = encode_flat_vp8l_chunk(2, 2, repeat_px([200, 10, 50, 128], 4))
    var full_webp = wrap_riff([
        Ch("VP8X", vp8x.copy()),
        Ch("ANIM", anim.copy()),
        Ch("ANMF", make_anmf(0, 0, cw, ch, 40, True, True, [Ch("VP8L", f0_vp8l^)])),
        Ch("ANMF", make_anmf(4, 6, 2, 2, 60, False, False, [Ch("VP8L", f1_vp8l^)])),
    ])
    assert_anim_parity(full_webp, none, canvas_len)
    var dec = AnimDecoder.new(full_webp, limits)
    var _o_fs0 = dec.next_composited(ALPHA_STRAIGHT)
    var fs0 = _o_fs0.take()
    assert_true(fs0.pixels == f0)
    var _o_fs1 = dec.next_composited(ALPHA_STRAIGHT)
    var fs1 = _o_fs1.take()
    assert_true(slice_of(fs1.pixels, 0, 4) == u8s([40, 80, 120, 200]))

    var dec_pre = AnimDecoder.new(full_webp, limits)
    var _o_fp0 = dec_pre.next_composited(ALPHA_PREMULTIPLIED)
    var fp0 = _o_fp0.take()
    var expected_pre = f0.copy()
    premultiply_rgba8(expected_pre)
    assert_true(fp0.pixels == expected_pre)

    var sub_vp8l = encode_flat_vp8l_chunk(4, 4, repeat_px([220, 60, 40, 128], 16))
    var sub_webp = wrap_riff([
        Ch("VP8X", vp8x.copy()),
        Ch("ANIM", anim.copy()),
        Ch("ANMF", make_anmf(6, 8, 4, 4, 50, False, False, [Ch("VP8L", sub_vp8l^)])),
    ])
    assert_anim_parity(sub_webp, none, canvas_len)
    assert_anim_parity(sub_webp, u8s([0, 0, 0, 0]), canvas_len)
    var sub_dec = AnimDecoder.new(sub_webp, limits)
    var _o_sf0 = sub_dec.next_composited(ALPHA_STRAIGHT)
    var sf0 = _o_sf0.take()
    assert_true(slice_of(sf0.pixels, 0, 4) == u8s([40, 80, 120, 200]))
    assert_true(slice_of(sf0.pixels, canvas_len - 4, canvas_len) == u8s([40, 80, 120, 200]))

    var af_vp8l = encode_flat_vp8l_chunk(4, 4, repeat_px([10, 20, 30, 0], 16))
    var af_webp = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 4, 4)),
        Ch("ANIM", List[UInt8](length=6, fill=0)),
        Ch("ANMF", make_anmf(0, 0, 4, 4, 10, False, False, [Ch("VP8L", af_vp8l^)])),
    ])
    assert_anim_parity(af_webp, none, 64)
    var af_dec = AnimDecoder.new(af_webp, limits)
    var _o_aff = af_dec.next_composited(ALPHA_STRAIGHT)
    var aff = _o_aff.take()
    assert_true(aff.pixels == List[UInt8](length=64, fill=0))

    var ramp = List[UInt8]()
    for a in range(256):
        extend(ramp, u8s([a * 3, a * 7 + 1, 255 - a, a]))
    var ramp_vp8l = encode_flat_vp8l_chunk(16, 16, ramp)
    var ramp_webp = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 16, 16)),
        Ch("ANIM", List[UInt8](length=6, fill=0)),
        Ch("ANMF", make_anmf(0, 0, 16, 16, 16, True, False, [Ch("VP8L", ramp_vp8l^)])),
    ])
    assert_anim_parity(ramp_webp, none, 1024)
    var r_dec = AnimDecoder.new(ramp_webp, limits)
    var _o_r_pre = r_dec.next_composited(ALPHA_PREMULTIPLIED)
    var r_pre = _o_r_pre.take()
    for i in range(256):
        var a = Int(ramp[i * 4 + 3])
        for c in range(3):
            assert_equal(Int(r_pre.pixels[i * 4 + c]), premultiply_channel(Int(ramp[i * 4 + c]), a))
        assert_equal(Int(r_pre.pixels[i * 4 + 3]), a)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
