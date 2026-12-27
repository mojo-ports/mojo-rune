# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/tests/conformance/regressions.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported regression tests (13). Run: `pixi run mojo run --Werror -I webp webp/test_webp_regress.mojo`."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp import (
    decode_first_frame_rgba8,
    decode_info,
    decode_premul_rgba8,
    decode_premul_rgba8_into,
    decode_rgb8,
    decode_rgb8_into,
    decode_rgb8_pixels,
    decode_rgba8,
    decode_rgba8_into,
    decode_rgba8_pixels,
)
from rune_webp.webp_anim import AnimDecoder
from rune_webp.webp_core import ALPHA_PREMULTIPLIED, ALPHA_STRAIGHT, premultiply_channel
from rune_webp.webp_error import DecodeLimits
from rune_webp.webp_vectors import vec_vp8_grad_odd, vec_vp8_solid

comptime OP_RGBA = 0
comptime OP_PREMUL = 1
comptime OP_RGB = 2
comptime OP_INFO = 3
comptime OP_RGBA_PX = 4
comptime OP_RGB_PX = 5


def err_of(op: Int, bytes: List[UInt8], lim: DecodeLimits) -> String:
    try:
        if op == OP_RGBA:
            _ = decode_rgba8(bytes, lim)
        elif op == OP_PREMUL:
            _ = decode_premul_rgba8(bytes, lim)
        elif op == OP_RGB:
            _ = decode_rgb8(bytes, lim)
        elif op == OP_INFO:
            _ = decode_info(bytes, lim)
        elif op == OP_RGBA_PX:
            _ = decode_rgba8_pixels(bytes, lim)
        else:
            _ = decode_rgb8_pixels(bytes, lim)
    except e:
        return String(e)
    return String("OK")


def into_err(bytes: List[UInt8], mut dst: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_rgba8_into(bytes, dst, lim)
    except e:
        return String(e)
    return String("OK")


def rgb_into_err(bytes: List[UInt8], mut dst: List[UInt8], lim: DecodeLimits) -> String:
    try:
        _ = decode_rgb8_into(bytes, dst, lim)
    except e:
        return String(e)
    return String("OK")


def zeros(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=0)


def filled(n: Int, v: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=UInt8(v))


def vp8_payload_solid() -> List[UInt8]:
    return vp8_payload_of(vec_vp8_solid())


def test_vp8l_subtract_green_0xffffffff_wraps_without_overflow() raises:
    var bw = BitWriter()
    bw.write_bit(True)
    bw.write(2, 2)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    for _ in range(4):
        bw.write_simple_1(255)
    bw.write_simple_1(0)
    var webp = wrap_riff([Ch("VP8L", make_vp8l_chunk(1, 1, True, bw.finish()))])
    assert_true(decode_rgba8(webp, DecodeLimits.default()).pixels == u8s([254, 255, 254, 255]))


def test_container_wide_chunk_budget_counts_vp8x_and_anmf_subchunks() raises:
    var px = make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(1, 2, 3, 255))
    var still = wrap_riff([
        Ch("VP8X", make_vp8x(0, 2, 2)),
        Ch("JUNK", bs("aa")),
        Ch("JUNK", bs("bb")),
        Ch("VP8L", px.copy()),
    ])
    assert_equal(err_of(OP_INFO, still, DecodeLimits.default().with_max_chunks(3)), "TooManyChunks { max: 3 }")
    assert_equal(err_of(OP_INFO, still, DecodeLimits.default().with_max_chunks(4)), "OK")

    var frame = make_anmf(0, 0, 2, 2, 50, True, False, [Ch("JUNK", bs("aa")), Ch("JUNK", bs("bb")), Ch("VP8L", px.copy())])
    var anim = wrap_riff([
        Ch("VP8X", make_vp8x(1 << 1, 2, 2)),
        Ch("ANIM", zeros(6)),
        Ch("ANMF", frame^),
    ])
    var lim5 = DecodeLimits.default().with_max_chunks(5)
    var dec5 = AnimDecoder.new(anim, lim5)
    var got = False
    try:
        _ = dec5.next_frame()
    except e:
        got = True
        assert_equal(String(e), "TooManyChunks { max: 5 }")
    assert_true(got)
    assert_equal(err_of(OP_RGBA, anim, lim5), "TooManyChunks { max: 5 }")
    var lim6 = DecodeLimits.default().with_max_chunks(6)
    var dec6 = AnimDecoder.new(anim, lim6)
    var f = dec6.next_frame()
    assert_true(Bool(f))
    assert_equal(err_of(OP_RGBA, anim, lim6), "OK")


def test_odd_length_chunk_padding_is_strictly_validated() raises:
    var lim = DecodeLimits.default()
    var px = make_vp8l_chunk(1, 1, False, encode_vp8l_solid_payload(9, 8, 7, 255))
    if len(px) % 2 == 0:
        px.append(0)
    var missing = bs("RIFF")
    extend(missing, le32(4 + 8 + len(px)))
    extend(missing, bs("WEBP"))
    extend(missing, bs("VP8L"))
    extend(missing, le32(len(px)))
    extend(missing, px)
    assert_equal(err_of(OP_INFO, missing, lim), "UnexpectedEof")
    var nonzero = wrap_riff([Ch("VP8L", px.copy())])
    nonzero[len(nonzero) - 1] = 1
    assert_equal(err_of(OP_INFO, nonzero, lim), "InvalidChunk")
    var valid = wrap_riff([Ch("VP8L", px.copy())])
    assert_true(decode_rgba8(valid, lim).pixels == u8s([9, 8, 7, 255]))


def test_vp8x_accepts_trailing_extension_bytes() raises:
    var px = make_vp8l_chunk(1, 1, False, encode_vp8l_solid_payload(11, 22, 33, 255))
    var vp8x12 = make_vp8x(0, 1, 1)
    vp8x12.append(0xAA)
    vp8x12.append(0xBB)
    var webp = wrap_riff([Ch("VP8X", vp8x12^), Ch("VP8L", px^)])
    assert_true(decode_rgba8(webp, DecodeLimits.default()).pixels == u8s([11, 22, 33, 255]))


def test_vp8_invisible_keyframe_is_rejected() raises:
    var payload = vp8_payload_solid()
    assert_true((Int(payload[0]) & (1 << 4)) != 0)
    payload[0] = UInt8(Int(payload[0]) & ~(1 << 4))
    var webp = wrap_riff([Ch("VP8 ", payload^)])
    assert_equal(err_of(OP_INFO, webp, DecodeLimits.default()), "UnsupportedFormat")


def test_anim_read_frame_into_error_transitions_to_done_and_no_clone_first_frame() raises:
    var lim = DecodeLimits.default()
    var bad_vp8l = make_vp8l_chunk(2, 2, True, List[UInt8]())
    var good_vp8l = make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(10, 200, 30, 255))
    var f0 = make_anmf(0, 0, 2, 2, 100, True, False, [Ch("VP8L", bad_vp8l^)])
    var f1 = make_anmf(0, 0, 2, 2, 100, True, False, [Ch("VP8L", good_vp8l^)])
    var webp = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 2, 2)),
        Ch("ANIM", u8s([0, 0, 0, 255, 0, 0])),
        Ch("ANMF", f0^),
        Ch("ANMF", f1^),
    ])
    var dec = AnimDecoder.new(webp, lim)
    var short = zeros(4)
    var got = False
    try:
        _ = dec.read_frame_into(short, ALPHA_STRAIGHT)
    except e:
        got = True
        assert_equal(String(e), "InvalidBufferLength { expected: 16, actual: 4 }")
    assert_true(got)
    var dst = zeros(16)
    got = False
    try:
        _ = dec.read_frame_into(dst, ALPHA_STRAIGHT)
    except e:
        got = True
    assert_true(got)
    assert_equal(dec.read_frame_into(dst, ALPHA_STRAIGHT), -1)

    var sub = make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(200, 0, 0, 128))
    var pf0 = make_anmf(2, 0, 2, 2, 50, False, False, [Ch("VP8L", sub^)])
    var with_meta = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 5) | (1 << 4) | (1 << 3) | (1 << 1), 4, 2)),
        Ch("ICCP", bs("ICCPDATA")),
        Ch("ANIM", u8s([0, 0, 0, 255, 1, 0])),
        Ch("ANMF", pf0^),
        Ch("EXIF", bs("EXIFDATA")),
    ])
    var g = decode_rgba8(with_meta, lim)
    assert_true(g.info.has_icc and g.info.icc_profile == bs("ICCPDATA"))
    assert_true(g.info.has_exif and g.info.exif == bs("EXIFDATA"))
    assert_true(slice_of(g.pixels, 0, 4) == u8s([0, 0, 0, 255]))
    assert_true(abs(Int(g.pixels[8]) - 100) <= 1)


def test_truncated_large_headers_and_meta_groups_fail_before_large_allocations() raises:
    var d = DecodeLimits.default()
    var u = DecodeLimits.unlimited()
    var e_eof = "UnexpectedEof"

    var v8k = wrap_riff([Ch("VP8L", make_vp8l_chunk(8192, 8192, True, List[UInt8]()))])
    var v16k = wrap_riff([Ch("VP8L", make_vp8l_chunk(16384, 16384, False, u8s([0])))])
    var inf = decode_info(v8k, d)
    assert_true(inf.width == 8192 and inf.height == 8192)
    assert_equal(err_of(OP_RGBA, v8k, d), e_eof)
    assert_equal(err_of(OP_PREMUL, v8k, d), e_eof)
    assert_equal(err_of(OP_RGB, v8k, d), e_eof)
    assert_equal(err_of(OP_RGBA, v16k, u), e_eof)
    assert_equal(err_of(OP_RGB, v16k, u), e_eof)

    var tight = DecodeLimits.new(16384, 16384, 16384 * 16384, 1024)
    assert_true(err_of(OP_RGBA, v8k, tight).startswith("MemoryLimitExceeded"))
    assert_true(err_of(OP_RGB, v8k, tight).startswith("MemoryLimitExceeded"))

    var bp = BitWriter()
    bp.write_bit(True)
    bp.write(0, 2)
    bp.write(0, 3)
    var vpred = wrap_riff([Ch("VP8L", make_vp8l_chunk(16384, 16384, False, bp.finish()))])
    assert_equal(err_of(OP_RGBA, vpred, u), e_eof)

    var bm = BitWriter()
    bm.write_bit(False)
    bm.write_bit(False)
    bm.write_bit(True)
    bm.write(0, 3)
    var vmeta = wrap_riff([Ch("VP8L", make_vp8l_chunk(16384, 16384, False, bm.finish()))])
    assert_equal(err_of(OP_RGBA, vmeta, u), e_eof)

    var bg = BitWriter()
    bg.write_bit(False)
    bg.write_bit(False)
    bg.write_bit(True)
    bg.write(0, 3)
    write_subimage_single(bg, 0xFF, 0xFF, 0, 255)
    var vgroups = wrap_riff([Ch("VP8L", make_vp8l_chunk(4, 4, False, bg.finish()))])
    assert_true(err_of(OP_RGBA, vgroups, DecodeLimits.new(64, 64, 4096, 65536)).startswith("MemoryLimitExceeded"))
    assert_equal(err_of(OP_RGBA, vgroups, d), e_eof)
    assert_equal(err_of(OP_RGBA, vgroups, u), e_eof)

    for dims in [8192, 16383]:
        var chunk = zeros(12)
        chunk[0] = UInt8((2 << 5) | (1 << 4))
        chunk[3] = 0x9D
        chunk[4] = 0x01
        chunk[5] = 0x2A
        chunk[6] = UInt8(dims & 255)
        chunk[7] = UInt8(dims >> 8)
        chunk[8] = UInt8(dims & 255)
        chunk[9] = UInt8(dims >> 8)
        var vp8 = wrap_riff([Ch("VP8 ", chunk^)])
        var lim = d if dims == 8192 else u
        if dims == 8192:
            var i2 = decode_info(vp8, d)
            assert_true(i2.width == 8192 and i2.height == 8192)
        assert_equal(err_of(OP_RGBA, vp8, lim), e_eof)
        assert_equal(err_of(OP_RGB, vp8, lim), e_eof)

    var bad_full = make_vp8l_chunk(8192, 8192, True, List[UInt8]())
    var anim_full = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 8192, 8192)),
        Ch("ANIM", u8s([0, 0, 0, 255, 0, 0])),
        Ch("ANMF", make_anmf(0, 0, 8192, 8192, 40, True, False, [Ch("VP8L", bad_full^)])),
    ])
    assert_equal(err_of(OP_RGBA, anim_full, d), e_eof)
    assert_equal(err_of(OP_RGB, anim_full, d), e_eof)
    var dec_raw = AnimDecoder.new(anim_full, d)
    var got = False
    try:
        _ = dec_raw.next_frame()
    except e:
        got = True
        assert_equal(String(e), e_eof)
    assert_true(got)
    assert_true(not dec_raw.next_frame())

    var bad_tiny = make_vp8l_chunk(1, 1, True, List[UInt8]())
    var anim_tiny = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 16384, 16384)),
        Ch("ANIM", u8s([0, 0, 0, 255, 0, 0])),
        Ch("ANMF", make_anmf(0, 0, 1, 1, 40, False, False, [Ch("VP8L", bad_tiny^)])),
    ])
    assert_equal(err_of(OP_RGBA, anim_tiny, u), e_eof)
    assert_equal(err_of(OP_RGB, anim_tiny, u), e_eof)
    var dec_comp = AnimDecoder.new(anim_tiny, u)
    var s4 = zeros(4)
    got = False
    try:
        _ = dec_comp.read_frame_into(s4, ALPHA_STRAIGHT)
    except e:
        got = True
        assert_equal(String(e), "InvalidBufferLength { expected: 1073741824, actual: 4 }")
    assert_true(got)
    got = False
    try:
        _ = dec_comp.next_composited(ALPHA_PREMULTIPLIED)
    except e:
        got = True
        assert_equal(String(e), e_eof)
    assert_true(got)
    assert_true(not dec_comp.next_composited(ALPHA_STRAIGHT))

    var solid = wrap_riff([Ch("VP8L", make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(12, 34, 56, 200)))])
    assert_true(decode_rgb8(solid, d).pixels == repeat_px([12, 34, 56], 4))
    var rgb_dst = zeros(12)
    _ = decode_rgb8_into(solid, rgb_dst, d)
    assert_true(rgb_dst == repeat_px([12, 34, 56], 4))
    assert_true(err_of(OP_RGB, solid, DecodeLimits.new(16, 16, 256, 12)).startswith("MemoryLimitExceeded"))

    var rgba16 = List[UInt8]()
    var exp16 = List[UInt8]()
    for i in range(256):
        var r = (i * 17) & 255
        var g = (i * 43 + 11) & 255
        var b = (i * 97 + 200) & 255
        var a = (i * 13) & 255
        rgba16.append(UInt8(r))
        rgba16.append(UInt8(g))
        rgba16.append(UInt8(b))
        rgba16.append(UInt8(a))
        exp16.append(UInt8(r))
        exp16.append(UInt8(g))
        exp16.append(UInt8(b))
    var v16 = encode_vp8l_flat_rgba(16, 16, rgba16)
    var lim_rgb16 = DecodeLimits.new(16, 16, 256, 8 * 1024)
    var dr = decode_rgb8(v16, lim_rgb16)
    assert_true(dr.info.width == 16 and dr.info.height == 16)
    assert_true(dr.pixels == exp16)
    var d16 = zeros(768)
    _ = decode_rgb8_into(v16, d16, lim_rgb16)
    assert_true(d16 == exp16)

    var g0 = make_anmf(0, 0, 2, 2, 20, True, False, [Ch("VP8L", make_vp8l_chunk(2, 2, True, encode_vp8l_solid_payload(255, 0, 0, 255)))])
    var g1 = make_anmf(0, 0, 4, 4, 20, True, False, [Ch("VP8L", make_vp8l_chunk(4, 4, True, encode_vp8l_solid_payload(0, 0, 255, 255)))])
    var anim_grow = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 4, 4)),
        Ch("ANIM", u8s([0, 0, 0, 255, 0, 0])),
        Ch("ANMF", g0^),
        Ch("ANMF", g1^),
    ])
    var rgb_anim = decode_rgb8(anim_grow, d)
    assert_true(slice_of(rgb_anim.pixels, 0, 6) == u8s([255, 0, 0, 255, 0, 0]))
    assert_true(slice_of(rgb_anim.pixels, 6, 12) == zeros(6))
    var dec_grow = AnimDecoder.new(anim_grow, d)
    var s8 = zeros(8)
    got = False
    try:
        _ = dec_grow.read_frame_into(s8, ALPHA_STRAIGHT)
    except e:
        got = True
        assert_equal(String(e), "InvalidBufferLength { expected: 64, actual: 8 }")
    assert_true(got)
    var _o_c0 = dec_grow.next_composited(ALPHA_STRAIGHT)
    var c0 = _o_c0.take()
    assert_true(slice_of(c0.pixels, 0, 4) == u8s([255, 0, 0, 255]))
    var _o_c1 = dec_grow.next_composited(ALPHA_STRAIGHT)
    var c1 = _o_c1.take()
    assert_true(c1.pixels == repeat_px([0, 0, 255, 255], 16))
    assert_true(not dec_grow.next_composited(ALPHA_STRAIGHT))

    var dec_lim = AnimDecoder.new(anim_grow, DecodeLimits.new(4, 4, 16, 63))
    var dst_lim = zeros(64)
    got = False
    try:
        _ = dec_lim.read_frame_into(dst_lim, ALPHA_STRAIGHT)
    except e:
        got = True
        assert_equal(String(e), "MemoryLimitExceeded { needed: Some(64), max: 63 }")
    assert_true(got)
    assert_equal(dec_lim.read_frame_into(dst_lim, ALPHA_STRAIGHT), -1)
    assert_true(not dec_lim.next_composited(ALPHA_STRAIGHT))
    assert_true(not dec_lim.next_frame())


def make_vp8_2part(w: Int, h: Int, part0: List[UInt8], tok0: List[UInt8], tok1: List[UInt8]) -> List[UInt8]:
    var chunk = List[UInt8]()
    var tag = (len(part0) << 5) | (1 << 4)
    chunk.append(UInt8(tag & 255))
    chunk.append(UInt8((tag >> 8) & 255))
    chunk.append(UInt8((tag >> 16) & 255))
    extend(chunk, u8s([0x9D, 0x01, 0x2A, w & 255, w >> 8, h & 255, h >> 8]))
    extend(chunk, part0)
    var n = len(tok0)
    extend(chunk, u8s([n & 255, (n >> 8) & 255, (n >> 16) & 255]))
    extend(chunk, tok0)
    extend(chunk, tok1)
    return wrap_riff([Ch("VP8 ", chunk^)])


def test_vp8_multipartition_unused_and_all_skipped_empty_partitions_decode() raises:
    var d = DecodeLimits.default()
    var u = DecodeLimits.unlimited()
    var p0_no_skip = u8s([0, 1, 0, 0, 0, 13, 192])
    var p0_skip_ft = u8s([0, 1, 0, 0, 0, 36, 71, 174, 0])
    var p0_skip_tf = u8s([0, 1, 0, 0, 0, 36, 83, 32, 0])
    var p0_skip_tt = u8s([0, 1, 0, 0, 0, 36, 83, 174, 0])
    var eob = u8s([0, 0, 0, 0])
    var empty = List[UInt8]()
    var gray16 = repeat_px([130, 130, 130, 255], 16 * 16)
    var gray32 = repeat_px([130, 130, 130, 255], 16 * 32)

    var unused = decode_rgba8(make_vp8_2part(16, 16, p0_no_skip, eob, empty), d)
    assert_true(unused.info.width == 16 and unused.info.height == 16)
    assert_true(unused.pixels == gray16)
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16, 16, p0_no_skip, empty, eob), d), "UnexpectedEof")
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16, 32, p0_no_skip, eob, empty), d), "UnexpectedEof")
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16383, 16383, p0_no_skip, eob, empty), u), "UnexpectedEof")
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16383, 16383, p0_no_skip, empty, empty), u), "UnexpectedEof")

    var d1 = decode_rgba8(make_vp8_2part(16, 32, p0_skip_ft, eob, empty), d)
    assert_true(d1.pixels == gray32)
    var d2 = decode_rgba8(make_vp8_2part(16, 32, p0_skip_tf, empty, eob), d)
    assert_true(d2.pixels == gray32)
    var d3 = decode_rgba8(make_vp8_2part(16, 32, p0_skip_tt, empty, empty), d)
    assert_true(d3.info.width == 16 and d3.info.height == 32)
    assert_true(d3.pixels == gray32)
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16, 32, p0_skip_ft, empty, empty), d), "UnexpectedEof")
    assert_equal(err_of(OP_RGBA, make_vp8_2part(16, 32, p0_skip_tf, empty, empty), d), "UnexpectedEof")


def build_raw_tail(first_cc: String, first_pay: List[UInt8], tail: List[UInt8]) -> List[UInt8]:
    var body = bs("WEBP")
    extend(body, bs(first_cc))
    extend(body, le32(len(first_pay)))
    extend(body, first_pay)
    if len(first_pay) & 1 == 1:
        body.append(0)
    extend(body, tail)
    var out = bs("RIFF")
    extend(out, le32(len(body)))
    extend(out, body)
    return out^


def test_simple_webp_validates_trailing_chunks_budget_padding_and_duplicates() raises:
    var lim = DecodeLimits.default()
    var vp8_payload = vp8_payload_solid()
    var vp8l_payload = make_vp8l_chunk(1, 1, False, encode_vp8l_solid_payload(5, 6, 7, 255))
    var ccs: List[String] = ["VP8 ", "VP8L"]
    for k in range(2):
        var cc = ccs[k]
        var pay = vp8_payload.copy() if k == 0 else vp8l_payload.copy()
        var with_unknown = wrap_riff([Ch(cc, pay.copy()), Ch("JUNK", bs("ab")), Ch("SKIP", bs("xyz"))])
        var info = decode_info(with_unknown, lim.with_max_chunks(3))
        assert_true(not info.has_icc and not info.has_exif)
        assert_equal(err_of(OP_RGBA, with_unknown, lim.with_max_chunks(3)), "OK")
        assert_equal(err_of(OP_INFO, with_unknown, lim.with_max_chunks(2)), "TooManyChunks { max: 2 }")
        assert_equal(err_of(OP_RGBA, with_unknown, lim.with_max_chunks(2)), "TooManyChunks { max: 2 }")

        var tails: List[List[UInt8]] = [
            bs("JUNK") + u8s([1, 0, 0, 0, 0x78]),
            bs("JUNK") + u8s([1, 0, 0, 0, 0x78, 1]),
            bs("JUNK") + u8s([0, 0]),
            bs("JUNK") + u8s([4, 0, 0, 0]) + bs("ab"),
        ]
        var errs: List[String] = ["UnexpectedEof", "InvalidChunk", "UnexpectedEof", "UnexpectedEof"]
        for i in range(4):
            var raw = build_raw_tail(cc, pay, tails[i])
            assert_equal(err_of(OP_INFO, raw, lim), errs[i])
            assert_equal(err_of(OP_RGBA, raw, lim), errs[i])

        var forb: List[String] = ["VP8 ", "VP8L", "VP8X", "ALPH", "ANIM", "ANMF"]
        for f in forb:
            var dup = wrap_riff([Ch(cc, pay.copy()), Ch(f, bs("abcd"))])
            assert_equal(err_of(OP_INFO, dup, lim), "InvalidChunk")
            assert_equal(err_of(OP_RGBA, dup, lim), "InvalidChunk")
        var after_junk = wrap_riff([Ch(cc, pay.copy()), Ch("JUNK", bs("ab")), Ch("ALPH", bs("abcd"))])
        assert_equal(err_of(OP_INFO, after_junk, lim), "InvalidChunk")

    var wj = wrap_riff([Ch("VP8L", vp8l_payload.copy()), Ch("JUNK", bs("z"))])
    assert_true(decode_rgba8(wj, lim).pixels == u8s([5, 6, 7, 255]))


def test_alph_rejects_reserved_and_invalid_preprocessing_bits() raises:
    var lim = DecodeLimits.default()
    var vp8_payload = vp8_payload_solid()
    var vp8x = make_vp8x(1 << 4, 16, 16)
    for rsv in range(4):
        for prep in range(4):
            var alph = filled(257, 200)
            alph[0] = UInt8((rsv << 6) | (prep << 4))
            var webp = wrap_riff([Ch("VP8X", vp8x.copy()), Ch("ALPH", alph^), Ch("VP8 ", vp8_payload.copy())])
            if rsv != 0 or prep > 1:
                assert_equal(err_of(OP_RGBA, webp, lim), "InvalidAlpha")
            else:
                var dec = decode_rgba8(webp, lim)
                for i in range(256):
                    assert_equal(Int(dec.pixels[i * 4 + 3]), 200)
    var bads: List[List[UInt8]] = [filled(257, 0x22), filled(257, 0x42), u8s([0x40]), u8s([0x30])]
    for bad in bads:
        var webp = wrap_riff([Ch("VP8X", vp8x.copy()), Ch("ALPH", bad.copy()), Ch("VP8 ", vp8_payload.copy())])
        assert_equal(err_of(OP_RGBA, webp, lim), "InvalidAlpha")


def write_normal_2sym(mut bw: BitWriter, alphabet_size: Int, s0: Int, s1: Int):
    bw.write_bit(False)
    bw.write(0, 4)
    bw.write(0, 3)
    bw.write(0, 3)
    bw.write(1, 3)
    bw.write(1, 3)
    bw.write_bit(False)
    for sym in range(alphabet_size):
        bw.write_bit(sym == s0 or sym == s1)


def test_vp8l_direct_rgba_color_indexing_dirty_dst_and_lz77_overlap() raises:
    var lim = DecodeLimits.default()
    var cases: List[List[Int]] = [[9, 3, 2, 3], [7, 3, 3, 2], [5, 3, 5, 1], [5, 3, 17, 0]]
    for cs in cases:
        var w = cs[0]
        var h = cs[1]
        var table_size = cs[2]
        var width_bits = cs[3]
        var pal = List[List[Int]]()
        for i in range(table_size):
            var a = 0 if i == 0 else (255 if i == 1 else (i * 53 + 40) & 255)
            pal.append([(i * 37 + 11) & 255, (i * 73 + 29) & 255, (i * 19 + 140) & 255, a])
        var delta = List[UInt8]()
        for c in range(4):
            delta.append(UInt8(pal[0][c]))
        for i in range(1, table_size):
            for c in range(4):
                delta.append(UInt8((pal[i][c] - pal[i - 1][c]) & 255))
        var packed_w = (w + (1 << width_bits) - 1) >> width_bits
        var bpp = 8 >> width_bits
        var packed = List[UInt8]()
        var exp_rgba = List[UInt8]()
        var exp_rgb = List[UInt8]()
        var exp_pm = List[UInt8]()
        var modulus = table_size if width_bits == 3 else table_size + 1
        for y in range(h):
            var row = List[Int](length=packed_w, fill=0)
            for x in range(w):
                var idx = (y * w + x * 3 + 1) % modulus
                var shift = (x & ((1 << width_bits) - 1)) * bpp
                row[x >> width_bits] |= (idx << shift) & 255
                var px: List[Int] = pal[idx].copy() if idx < table_size else [0, 0, 0, 0]
                for c in range(4):
                    exp_rgba.append(UInt8(px[c]))
                for c in range(3):
                    exp_rgb.append(UInt8(px[c]))
                for c in range(3):
                    exp_pm.append(UInt8(premultiply_channel(px[c], px[3])))
                exp_pm.append(UInt8(px[3]))
            for g in row:
                extend(packed, u8s([0xFE, g, 0x01, 0x7F]))
        var bw = BitWriter()
        bw.write_bit(True)
        bw.write(3, 2)
        bw.write(table_size - 1, 8)
        write_subimage_flat(bw, delta)
        bw.write_bit(False)
        bw.write_bit(False)
        bw.write_bit(False)
        bw.write_flat_group(280)
        for i in range(len(packed) // 4):
            bw.write_rev_u8(Int(packed[i * 4 + 1]))
            bw.write_rev_u8(Int(packed[i * 4]))
            bw.write_rev_u8(Int(packed[i * 4 + 2]))
            bw.write_rev_u8(Int(packed[i * 4 + 3]))
        var webp = wrap_riff([Ch("VP8L", make_vp8l_chunk(w, h, True, bw.finish()))])
        assert_true(decode_rgba8(webp, lim).pixels == exp_rgba)
        var dirty = filled(w * h * 4, 0xAA)
        _ = decode_rgba8_into(webp, dirty, lim)
        assert_true(dirty == exp_rgba)
        var dpm = filled(w * h * 4, 0xAA)
        _ = decode_premul_rgba8_into(webp, dpm, lim)
        assert_true(dpm == exp_pm)
        assert_true(decode_rgb8(webp, lim).pixels == exp_rgb)
        var drgb = filled(w * h * 3, 0x55)
        _ = decode_rgb8_into(webp, drgb, lim)
        assert_true(drgb == exp_rgb)

    var wide_rgba = List[UInt8]()
    var wide_rgb = List[UInt8]()
    for i in range(140):
        var px: List[Int] = [(i * 11) & 255, (i * 23 + 7) & 255, (i * 41 + 99) & 255, (i * 5) & 255]
        for c in range(4):
            wide_rgba.append(UInt8(px[c]))
        for c in range(3):
            wide_rgb.append(UInt8(px[c]))
    assert_true(decode_rgb8(encode_vp8l_flat_rgba(70, 2, wide_rgba), lim).pixels == wide_rgb)

    var lz: List[List[Int]] = [
        [1, 0, 0, 1, 262, 2, 3, 12],
        [4, 1, 1, 2, 262, 2, 3, 12],
        [7, 2, 1, 3, 262, 2, 3, 12],
        [8, 3, 7, 4, 262, 2, 3, 12],
        [3, 0, 0, 5, 262, 2, 3, 12],
        [0, 0, 0, 6, 262, 2, 3, 12],
        [0, 0, 0, 6, 259, 0, 0, 4],
    ]
    for cb in range(2):
        var cache_bits = 0 if cb == 0 else 2
        var green_size = 280 + ((1 << cache_bits) if cache_bits > 0 else 0)
        for c in lz:
            var dist_sym = c[0]
            var dist_eb = c[1]
            var dist_extra = c[2]
            var dist = c[3]
            var len_sym = c[4]
            var len_eb = c[5]
            var len_extra = c[6]
            var length = c[7]
            var lit_count = 24 - length
            var expected = List[List[Int]]()
            for i in range(lit_count):
                expected.append([(i * 19 + 3) & 255, 10, (i * 29 + 5) & 255, (i * 17 + 200) & 255])
            for _ in range(length):
                expected.append(expected[len(expected) - dist].copy())
            var expected_bytes = List[UInt8]()
            for px in expected:
                for v in px:
                    expected_bytes.append(UInt8(v))
            var bw = BitWriter()
            bw.write_bit(False)
            if cache_bits > 0:
                bw.write_bit(True)
                bw.write(cache_bits, 4)
            else:
                bw.write_bit(False)
            bw.write_bit(False)
            write_normal_2sym(bw, green_size, 10, len_sym)
            bw.write_normal_flat_256(256)
            bw.write_normal_flat_256(256)
            bw.write_normal_flat_256(256)
            bw.write_simple_1(dist_sym)
            for i in range(lit_count):
                bw.write_bit(False)
                bw.write_rev_u8(expected[i][0])
                bw.write_rev_u8(expected[i][2])
                bw.write_rev_u8(expected[i][3])
            bw.write_bit(True)
            if len_eb > 0:
                bw.write(len_extra, len_eb)
            if dist_eb > 0:
                bw.write(dist_extra, dist_eb)
            var webp = wrap_riff([Ch("VP8L", make_vp8l_chunk(6, 4, True, bw.finish()))])
            assert_true(decode_rgba8(webp, lim).pixels == expected_bytes)
            var dirty = filled(96, 0x99)
            _ = decode_rgba8_into(webp, dirty, lim)
            assert_true(dirty == expected_bytes)

    var vp8_payload = vp8_payload_solid()
    var alpha_src = List[UInt8]()
    var alpha_exp = List[Int]()
    for i in range(256):
        var a = (i * 59 + 13) & 255
        extend(alpha_src, u8s([(i * 7) & 255, a, (i * 11) & 255, 255]))
        alpha_exp.append(a)
    var alph_chunk: List[UInt8] = [1]
    extend(alph_chunk, make_vp8l_flat_payload_from_rgba(alpha_src))
    var alph_webp = wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 16, 16)), Ch("ALPH", alph_chunk^), Ch("VP8 ", vp8_payload^)])
    var ad = decode_rgba8(alph_webp, lim)
    for i in range(256):
        assert_equal(Int(ad.pixels[i * 4 + 3]), alpha_exp[i])

    var bo = BitWriter()
    bo.write_bit(False)
    bo.write_bit(False)
    bo.write_bit(False)
    write_normal_2sym(bo, 280, 10, 259)
    bo.write_simple_1(0)
    bo.write_simple_1(0)
    bo.write_simple_1(255)
    bo.write_simple_1(1)
    bo.write_bit(True)
    var oob = wrap_riff([Ch("VP8L", make_vp8l_chunk(2, 2, False, bo.finish()))])
    assert_equal(err_of(OP_RGBA, oob, lim), "InvalidBitstream")


def filter_alpha_plane(alpha: List[Int], w: Int, h: Int, filter: Int) -> List[UInt8]:
    var out = List[UInt8](length=w * h, fill=0)
    for y in range(h):
        for x in range(w):
            var pred = 0
            if filter == 1:
                if x > 0:
                    pred = alpha[y * w + x - 1]
                elif y > 0:
                    pred = alpha[(y - 1) * w]
            elif filter == 2:
                if y > 0:
                    pred = alpha[(y - 1) * w + x]
                elif x > 0:
                    pred = alpha[x - 1]
            elif filter == 3:
                if x == 0 and y == 0:
                    pred = 0
                elif y == 0:
                    pred = alpha[x - 1]
                elif x == 0:
                    pred = alpha[(y - 1) * w]
                else:
                    var l = alpha[y * w + x - 1]
                    var t = alpha[(y - 1) * w + x]
                    var tl = alpha[(y - 1) * w + x - 1]
                    pred = l + t - tl
                    if pred < 0:
                        pred = 0
                    if pred > 255:
                        pred = 255
            out[y * w + x] = UInt8((alpha[y * w + x] - pred) & 255)
    return out^


def make_vp8_gray_1mb(w: Int, h: Int) -> List[UInt8]:
    var part0 = u8s([0, 1, 0, 0, 0, 13, 192])
    var eob = u8s([0, 0, 0, 0])
    var chunk = List[UInt8]()
    var tag = (len(part0) << 5) | (1 << 4)
    extend(chunk, u8s([tag & 255, (tag >> 8) & 255, (tag >> 16) & 255, 0x9D, 0x01, 0x2A, w & 255, w >> 8, h & 255, h >> 8]))
    extend(chunk, part0)
    extend(chunk, u8s([4, 0, 0]))
    extend(chunk, eob)
    return chunk^


def build_alph_chunk(alpha: List[Int], w: Int, h: Int, method: Int, filter: Int) -> List[UInt8]:
    var filtered = filter_alpha_plane(alpha, w, h, filter)
    var alph: List[UInt8] = [UInt8(method | (filter << 2))]
    if method == 0:
        extend(alph, filtered)
    else:
        var noise = List[UInt8]()
        for g in filtered:
            extend(noise, u8s([0xA5, Int(g), 0x3C, 0x77]))
        extend(alph, make_vp8l_flat_payload_from_rgba(noise))
    return alph^


def test_inplace_alph_parity_odd_dims_filters_and_errors() raises:
    var lim = DecodeLimits.default()
    var grad = vec_vp8_grad_odd()
    var vp8_1 = make_vp8_gray_1mb(1, 1)
    var vp8_13 = make_vp8_gray_1mb(13, 11)
    var vp8s: List[List[UInt8]] = [vp8_1.copy(), vp8_13.copy(), vp8_payload_of(grad)]
    var dims: List[List[Int]] = [[1, 1], [13, 11], [17, 13]]
    for k in range(3):
        var w = dims[k][0]
        var h = dims[k][1]
        var vp8 = vp8s[k].copy()
        var rgb = decode_rgb8(wrap_riff([Ch("VP8 ", vp8.copy())]), lim).pixels.copy()
        var alpha = List[Int]()
        for i in range(w * h):
            alpha.append((((i % w) * 37 + (i // w) * 53 + (i % w) * (i // w) * 7 + 19)) & 255)
        var expected = List[UInt8]()
        var expected_pm = List[UInt8]()
        for i in range(w * h):
            for c in range(3):
                expected.append(rgb[i * 3 + c])
                expected_pm.append(UInt8(premultiply_channel(Int(rgb[i * 3 + c]), alpha[i])))
            expected.append(UInt8(alpha[i]))
            expected_pm.append(UInt8(alpha[i]))
        for filter in range(4):
            for method in range(2):
                var alph = build_alph_chunk(alpha, w, h, method, filter)
                var webp = wrap_riff([Ch("VP8X", make_vp8x(1 << 4, w, h)), Ch("ALPH", alph^), Ch("VP8 ", vp8.copy())])
                assert_true(decode_rgba8(webp, lim).pixels == expected)
                assert_true(decode_rgba8_pixels(webp, lim) == expected)
                var dirty = filled(len(expected), 0x5A)
                _ = decode_rgba8_into(webp, dirty, lim)
                assert_true(dirty == expected)
                assert_true(decode_premul_rgba8(webp, lim).pixels == expected_pm)
                var dpm = filled(len(expected_pm), 0xC3)
                _ = decode_premul_rgba8_into(webp, dpm, lim)
                assert_true(dpm == expected_pm)

    var mismatch = wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 16, 16)), Ch("ALPH", zeros(257)), Ch("VP8 ", vp8_13.copy())])
    assert_equal(err_of(OP_RGBA_PX, mismatch, lim), "InvalidDimensions")
    var bad_alph: List[List[UInt8]] = [List[UInt8](), u8s([0]), u8s([0x40, 1]), u8s([2, 1]), u8s([1])]
    var bad_err: List[String] = ["UnexpectedEof", "UnexpectedEof", "InvalidAlpha", "UnsupportedFormat", "UnexpectedEof"]
    for i in range(5):
        var webp = wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 1, 1)), Ch("ALPH", bad_alph[i].copy()), Ch("VP8 ", vp8_1.copy())])
        var sentinel = filled(4, 0xEE)
        assert_equal(err_of(OP_RGBA_PX, webp, lim), bad_err[i])
        assert_equal(into_err(webp, sentinel, lim), bad_err[i])
        assert_true(sentinel == filled(4, 0xEE))
    var trunc_vp8 = u8s([(2 << 5) | (1 << 4), 0, 0, 0x9D, 0x01, 0x2A, 1, 0, 1, 0, 0, 0])
    var both_bad = wrap_riff([Ch("VP8X", make_vp8x(1 << 4, 1, 1)), Ch("ALPH", u8s([0x40, 1])), Ch("VP8 ", trunc_vp8^)])
    var untouched = filled(4, 0xAB)
    assert_equal(err_of(OP_RGBA_PX, both_bad, lim), "UnexpectedEof")
    assert_equal(into_err(both_bad, untouched, lim), "UnexpectedEof")
    assert_true(untouched == filled(4, 0xAB))


def check_anim_first(webp: List[UInt8], cw: Int, ch: Int) raises:
    var lim = DecodeLimits.default()
    var anim_bg = u8s([10, 20, 40, 255])
    var bgs: List[List[UInt8]] = [u8s([0, 0, 0, 0]), anim_bg.copy()]
    for bi in range(2):
        var bg = bgs[bi].copy()
        var rdec = AnimDecoder.new(webp, lim)
        rdec.set_background_color(bg)
        var exp = zeros(cw * ch * 4)
        assert_equal(rdec.read_frame_into(exp, ALPHA_STRAIGHT), 50)
        assert_true(decode_first_frame_rgba8(webp, bg, lim) == exp)
        if bi == 1:
            assert_true(decode_rgba8_pixels(webp, lim) == exp)
            var dirty = filled(len(exp), 0x77)
            _ = decode_rgba8_into(webp, dirty, lim)
            assert_true(dirty == exp)
            var exp_rgb = List[UInt8]()
            for i in range(cw * ch):
                for c in range(3):
                    exp_rgb.append(exp[i * 4 + c])
            assert_true(decode_rgb8_pixels(webp, lim) == exp_rgb)
            assert_true(decode_rgb8(webp, lim).pixels == exp_rgb)


def test_opaque_vp8l_and_first_frame_still_helpers_match_decoders() raises:
    var lim = DecodeLimits.default()
    var rgba = List[UInt8]()
    var rgb = List[UInt8]()
    for i in range(35):
        var p: List[Int] = [(i * 29) & 255, (i * 47 + 3) & 255, (i * 71 + 9) & 255]
        for v in p:
            rgba.append(UInt8(v))
            rgb.append(UInt8(v))
        rgba.append(255)
    var chunk = make_vp8l_chunk(7, 5, False, make_vp8l_flat_payload_from_rgba(rgba))
    var simple = wrap_riff([Ch("VP8L", chunk.copy())])
    var extended = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 5) | (1 << 3), 7, 5)),
        Ch("ICCP", bs("ICC_ODD")),
        Ch("VP8L", chunk.copy()),
        Ch("EXIF", bs("EXIF")),
    ])
    var both: List[List[UInt8]] = [simple.copy(), extended.copy()]
    for b in both:
        assert_true(decode_rgba8_pixels(b, lim) == rgba)
        assert_true(decode_rgb8_pixels(b, lim) == rgb)
        assert_true(decode_first_frame_rgba8(b, u8s([0, 0, 0, 0]), lim) == rgba)

    var anim_hdr = u8s([40, 20, 10, 255, 0, 0])
    var geoms: List[List[Int]] = [[4, 4, 0, 0, 4, 4], [4, 4, 2, 2, 2, 2], [4, 4, 0, 0, 2, 2], [8, 3, 2, 0, 6, 2]]
    for gm in geoms:
        var cw = gm[0]
        var ch = gm[1]
        var fx = gm[2]
        var fy = gm[3]
        var fw = gm[4]
        var fh = gm[5]
        var fpx = List[UInt8]()
        for i in range(fw * fh):
            var m = i % 4
            var a = 0 if m == 0 else (255 if m == 1 else (i * 53 + 17) & 255)
            extend(fpx, u8s([(99 + i) & 255, 88, 77, a]))
        var vp8l = make_vp8l_chunk(fw, fh, True, make_vp8l_flat_payload_from_rgba(fpx))
        for bn in range(2):
            var anmf = make_anmf(fx, fy, fw, fh, 50, bn == 1, False, [Ch("VP8L", vp8l.copy())])
            var webp = wrap_riff([
                Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), cw, ch)),
                Ch("ANIM", anim_hdr.copy()),
                Ch("ANMF", anmf^),
            ])
            check_anim_first(webp, cw, ch)

    var vp8_13 = make_vp8_gray_1mb(13, 11)
    var alpha_13 = List[Int]()
    for i in range(13 * 11):
        alpha_13.append((i * 41 + 5) & 255)
    var alph_13 = build_alph_chunk(alpha_13, 13, 11, 1, 3)
    var anmf_vp8 = make_anmf(2, 2, 13, 11, 50, False, False, [Ch("ALPH", alph_13^), Ch("VP8 ", vp8_13^)])
    var webp_vp8 = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 16, 16)),
        Ch("ANIM", anim_hdr.copy()),
        Ch("ANMF", anmf_vp8^),
    ])
    check_anim_first(webp_vp8, 16, 16)

    var bad = make_vp8l_chunk(1, 1, True, List[UInt8]())
    var bomb = wrap_riff([
        Ch("VP8X", make_vp8x((1 << 4) | (1 << 1), 16384, 16384)),
        Ch("ANIM", anim_hdr.copy()),
        Ch("ANMF", make_anmf(0, 0, 1, 1, 10, False, False, [Ch("VP8L", bad^)])),
    ])
    var got = False
    try:
        _ = decode_first_frame_rgba8(bomb, u8s([0, 0, 0, 0]), DecodeLimits.unlimited())
    except e:
        got = True
        assert_equal(String(e), "UnexpectedEof")
    assert_true(got)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
