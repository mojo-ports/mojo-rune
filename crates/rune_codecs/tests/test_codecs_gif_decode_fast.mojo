# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/gif/decode_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_gif_decode_fast.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_gif_decode import DisposalMethod, GifDecoder, decode_first_frame_rgba8
from rune_codecs.codecs_gif_lzw import LZW_STATE_BYTES
from rune_codecs.tests.codecs_test_gif_util import (
    LsbWriter,
    expand_rgba,
    interlace_indices,
    lzw_encode_gif,
    palette_256,
    prng33,
    push_frame_pattern,
    push_gce,
    push_header,
)
from rune_codecs.tests.codecs_test_util import assert_bytes_equal, slice_list

def no_lct() -> Optional[List[UInt8]]:
    return None


def enc(indices: List[UInt8], mcs: Int, defer: Bool = False, delayed: Int = -1, eoi: Bool = True) -> List[UInt8]:
    return lzw_encode_gif(indices, mcs, True, defer, delayed, eoi)


def first_pixels(g: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var r = decode_first_frame_rgba8(g, limits)
    return r[1].pixels.copy()


def first_err(g: List[UInt8], limits: DecodeLimits) -> String:
    try:
        _ = decode_first_frame_rgba8(g, limits)
        return "ok"
    except e:
        return String(e)


def bytes_of(*v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for x in v:
        out.append(UInt8(x))
    return out^


def test_lzw_state_size_and_decode_limits() raises:
    var lzw_size = LZW_STATE_BYTES
    assert_equal(lzw_size, 28 * 1024)
    assert_true(lzw_size <= 32 * 1024)

    var pal = bytes_of(10, 20, 30, 40, 50, 60)
    var g = List[UInt8]()
    push_header(g, 1, 1, pal)
    push_frame_pattern(g, 1, 1, False, no_lct(), 2, enc(bytes_of(1), 2), [255])
    g.append(0x3B)

    assert_equal(
        first_err(g, DecodeLimits(16, 16, 256, lzw_size - 1)),
        "MemoryLimitExceeded { needed: Some(28672), max: 28671 }",
    )
    assert_bytes_equal(first_pixels(g, DecodeLimits(16, 16, 256, lzw_size)), bytes_of(40, 50, 60, 255))

    var w = 100
    var h = 100
    var rgba_len = w * h * 4
    var pixels = List[UInt8](length=w * h, fill=0)
    var big = List[UInt8]()
    push_header(big, w, h, pal)
    push_frame_pattern(big, w, h, False, no_lct(), 2, enc(pixels, 2), [255])
    big.append(0x3B)
    assert_equal(
        first_err(big, DecodeLimits(256, 256, 65536, rgba_len - 1)),
        "MemoryLimitExceeded { needed: Some(" + String(rgba_len) + "), max: " + String(rgba_len - 1) + " }",
    )
    assert_equal(first_err(big, DecodeLimits(256, 256, 65536, rgba_len)), "ok")


def test_bit_reader_sub_block_boundaries_and_all_min_code_sizes() raises:
    var pal = palette_256()
    var limits = DecodeLimits.default()
    var w = 37
    var h = 29
    var raw = prng33(0x517CC1B7, w * h)
    var patterns: List[List[Int]] = [
        [1], [7], [8], [9], [15], [16], [17], [255], [1, 8, 7, 9, 2, 16, 6, 10, 255]
    ]
    for mcs in range(2, 9):
        var mask = (1 << mcs) - 1
        var indices = List[UInt8]()
        for i in range(len(raw)):
            indices.append(UInt8(Int(raw[i]) & mask))
        var expected = expand_rgba(indices, pal, -1)
        var e = enc(indices, mcs)
        for pi in range(len(patterns)):
            var g = List[UInt8]()
            push_header(g, w, h, pal)
            push_frame_pattern(g, w, h, False, no_lct(), mcs, e, patterns[pi])
            g.append(0x3B)
            var dec = GifDecoder(g.copy(), limits)
            var fro = dec.next_frame()
            var fr = fro.take()
            assert_bytes_equal(fr.pixels, expected, "mcs=" + String(mcs) + " pattern=" + String(pi))
            assert_true(not dec.next_frame())

    var expected8 = expand_rgba(raw, pal, -1)
    var enc8 = enc(raw, 8)
    for step in range(38 + 6):
        var chunk = step + 1 if step < 33 else 250 + (step - 33)
        var g = List[UInt8]()
        push_header(g, w, h, pal)
        push_frame_pattern(g, w, h, False, no_lct(), 8, enc8, [chunk])
        g.append(0x3B)
        assert_bytes_equal(first_pixels(g, limits), expected8, "chunk=" + String(chunk))


def test_kwkwk_chains_and_deferred_clear_at_4096() raises:
    var pal = palette_256()
    var limits = DecodeLimits.default()

    var bw1 = LsbWriter()
    var c1: List[Int] = [4, 0, 6, 7, 8, 5]
    var b1: List[Int] = [3, 3, 3, 3, 4, 4]
    for i in range(6):
        bw1.write(c1[i], b1[i])
    var g1 = List[UInt8]()
    push_header(g1, 10, 1, pal)
    push_frame_pattern(g1, 10, 1, False, no_lct(), 2, bw1.finish(), [1, 8])
    g1.append(0x3B)
    assert_bytes_equal(first_pixels(g1, limits), expand_rgba(List[UInt8](length=10, fill=0), pal, -1))

    var bw2 = LsbWriter()
    var c2: List[Int] = [4, 1, 2, 6, 8, 9, 5]
    var b2: List[Int] = [3, 3, 3, 3, 4, 4, 4]
    for i in range(7):
        bw2.write(c2[i], b2[i])
    var g2 = List[UInt8]()
    push_header(g2, 11, 1, pal)
    push_frame_pattern(g2, 11, 1, False, no_lct(), 2, bw2.finish(), [7, 8, 9])
    g2.append(0x3B)
    assert_bytes_equal(first_pixels(g2, limits), expand_rgba(bytes_of(1, 2, 1, 2, 1, 2, 1, 1, 2, 1, 1), pal, -1))

    var clear = 256
    var eoi = 257
    var bw3 = LsbWriter()
    var cs = 9
    var next_code = 258
    var expected_idx = List[UInt8]()
    bw3.write(clear, cs)
    bw3.write(0, cs)
    expected_idx.append(0)
    for i in range(4094 - 258):
        var sym = (i * 17 + 3) & 0xFF
        bw3.write(sym, cs)
        expected_idx.append(UInt8(sym))
        next_code += 1
        if next_code == (1 << cs) and cs < 12:
            cs += 1
    bw3.write(258, cs)
    expected_idx.extend([UInt8(0), 3])
    next_code += 1
    assert_equal(next_code, 4095)
    assert_equal(cs, 12)
    bw3.write(4095, cs)
    expected_idx.extend([UInt8(0), 3, 0])
    bw3.write(4095, cs)
    expected_idx.extend([UInt8(0), 3, 0])
    bw3.write(clear, cs)
    cs = 9
    bw3.write(42, cs)
    expected_idx.append(42)
    bw3.write(eoi, cs)

    var len3 = len(expected_idx)
    var g3 = List[UInt8]()
    push_header(g3, len3, 1, pal)
    push_frame_pattern(g3, len3, 1, False, no_lct(), 8, bw3.finish(), [7, 8, 9])
    g3.append(0x3B)
    assert_bytes_equal(first_pixels(g3, limits), expand_rgba(expected_idx, pal, -1))

    var w = 150
    var h = 120
    var raw = prng33(0xD1CEF00D, w * h)
    for i in range(800, 1300):
        raw[i] = 5
    var mcss: List[Int] = [2, 3, 5, 8]
    var pats: List[List[Int]] = [[7], [8], [9], [255]]
    for mi in range(4):
        var mcs = mcss[mi]
        var mask = (1 << mcs) - 1
        var idx = List[UInt8]()
        for i in range(len(raw)):
            idx.append(UInt8(Int(raw[i]) & mask))
        var expected = expand_rgba(idx, pal, -1)
        for di in range(2):
            var e = enc(idx, mcs, True, -1 if di == 0 else 500)
            for pi in range(4):
                var g = List[UInt8]()
                push_header(g, w, h, pal)
                push_frame_pattern(g, w, h, False, no_lct(), mcs, e, pats[pi])
                g.append(0x3B)
                assert_bytes_equal(first_pixels(g, limits), expected, "mcs=" + String(mcs) + " di=" + String(di))


def test_omitted_eoi_truncation_trailing_data_and_boundary_errors() raises:
    var pal = palette_256()
    var limits = DecodeLimits.default()

    var idx = prng33(0xA11CE001, 64)
    var expected = expand_rgba(idx, pal, -1)
    var pats: List[List[Int]] = [[7], [8], [9], [16], [255]]
    for ii in range(2):
        var interlaced = ii == 1
        var src = interlace_indices(8, 8, idx) if interlaced else idx.copy()
        var e = enc(src, 8, False, -1, False)
        for pi in range(5):
            var g = List[UInt8]()
            push_header(g, 8, 8, pal)
            push_frame_pattern(g, 8, 8, interlaced, no_lct(), 8, e, pats[pi])
            g.append(0x3B)
            assert_bytes_equal(first_pixels(g, limits), expected, "no-eoi")

    var enc_ok = enc(idx, 8)
    var no_term = List[UInt8]()
    push_header(no_term, 8, 8, pal)
    push_frame_pattern(no_term, 8, 8, False, no_lct(), 8, enc_ok, [16])
    _ = no_term.pop()
    assert_equal(first_err(no_term, limits), "UnexpectedEof")

    for ii in range(2):
        for ei in range(2):
            var short = enc(slice_list(idx, 0, 63), 8, False, -1, ei == 0)
            var g = List[UInt8]()
            push_header(g, 8, 8, pal)
            push_frame_pattern(g, 8, 8, ii == 1, no_lct(), 8, short, [8])
            g.append(0x3B)
            assert_equal(first_err(g, limits), "UnexpectedEof")

    for ii in range(2):
        var over = idx.copy()
        over.append(9)
        var g = List[UInt8]()
        push_header(g, 8, 8, pal)
        push_frame_pattern(g, 8, 8, ii == 1, no_lct(), 8, enc(over, 8), [8])
        g.append(0x3B)
        assert_equal(first_err(g, limits), "TrailingData")

    var bw_over = LsbWriter()
    var co: List[Int] = [4, 1, 2, 6, 3, 8, 5]
    var bo: List[Int] = [3, 3, 3, 3, 4, 4, 4]
    for i in range(7):
        bw_over.write(co[i], bo[i])
    var g_multi = List[UInt8]()
    push_header(g_multi, 7, 1, pal)
    push_frame_pattern(g_multi, 7, 1, False, no_lct(), 2, bw_over.finish(), [16])
    g_multi.append(0x3B)
    assert_equal(first_err(g_multi, limits), "TrailingData")

    var g_kw = List[UInt8]()
    push_header(g_kw, 2, 1, pal)
    push_frame_pattern(g_kw, 2, 1, False, no_lct(), 2, enc(bytes_of(0, 0, 0), 2), [8])
    g_kw.append(0x3B)
    assert_equal(first_err(g_kw, limits), "TrailingData")

    var bw_bad = LsbWriter()
    bw_bad.write(4, 3)
    bw_bad.write(7, 3)
    var bad_bytes = bw_bad.finish()
    bad_bytes.resize(12, 0)
    var g_bad = List[UInt8]()
    push_header(g_bad, 4, 4, pal)
    g_bad.extend(bytes_of(0x2C, 0, 0, 0, 0, 4, 0, 4, 0, 0, 2))
    g_bad.append(UInt8(len(bad_bytes)))
    g_bad.extend(bad_bytes.copy())
    g_bad.extend(bytes_of(20, 1, 2))
    assert_equal(first_err(g_bad, limits), "InvalidLzwCode")

    var bw_mid = LsbWriter()
    var cm: List[Int] = [4, 1, 4, 6]
    for i in range(4):
        bw_mid.write(cm[i], 3)
    var g_mid = List[UInt8]()
    push_header(g_mid, 2, 2, pal)
    push_frame_pattern(g_mid, 2, 2, False, no_lct(), 2, bw_mid.finish(), [8])
    g_mid.append(0x3B)
    assert_equal(first_err(g_mid, limits), "InvalidLzwCode")


def test_interlaced_four_pass_and_transparency() raises:
    var pal = palette_256()
    var limits = DecodeLimits.default()
    var ws: List[Int] = [1, 2, 7, 13]
    var hs: List[Int] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 17]
    for wi in range(4):
        for hi in range(11):
            var w = ws[wi]
            var h = hs[hi]
            var linear = prng33(UInt64(w * 31 + h), w * h)
            var inter = interlace_indices(w, h, linear)
            var e = enc(inter, 8)
            var g = List[UInt8]()
            push_header(g, w, h, pal)
            push_gce(g, 2, 4, 13)
            push_frame_pattern(g, w, h, True, no_lct(), 8, e, [7, 8, 9])
            g.append(0x3B)
            var out = List[UInt8](length=w * h * 4, fill=0xAA)
            var dec = GifDecoder(g.copy(), limits)
            var o_info = dec.next_frame_into(out)
            var info = o_info.take()
            assert_true(info.interlaced)
            assert_equal(info.transparent, 13)
            assert_true(info.dispose == DisposalMethod.Background)
            assert_bytes_equal(out, expand_rgba(linear, pal, 13), "interlace " + String(w) + "x" + String(h))

    var small_pal = bytes_of(11, 22, 33, 44, 55, 66)
    var g = List[UInt8]()
    push_header(g, 4, 1, small_pal)
    push_gce(g, 0, 0, 3)
    push_frame_pattern(g, 4, 1, False, no_lct(), 2, enc(bytes_of(0, 1, 2, 3), 2), [16])
    g.append(0x3B)
    assert_bytes_equal(
        first_pixels(g, limits),
        bytes_of(11, 22, 33, 255, 44, 55, 66, 255, 0, 0, 0, 255, 0, 0, 0, 0),
    )


def masked(raw: List[UInt8], mask: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(len(raw)):
        out.append(UInt8(Int(raw[i]) & mask))
    return out^


def test_multiframe_output_buffer_reuse_and_mixed_interlacing() raises:
    var gct = palette_256()
    var lct = bytes_of(9, 8, 7, 6, 5, 4, 3, 2, 1, 100, 150, 200)
    var limits = DecodeLimits.default()

    var f0_idx = prng33(10, 16 * 16)
    var f1_idx = masked(prng33(20, 3 * 5), 3)
    var f2_lin = masked(prng33(30, 9 * 11), 31)
    var f2_idx = interlace_indices(9, 11, f2_lin)
    var f3_idx = masked(prng33(40, 16 * 16), 15)
    var f4_idx = prng33(50, 20 * 16)

    var gif = List[UInt8]()
    push_header(gif, 20, 16, gct)

    var f0_enc = enc(f0_idx, 8)
    f0_enc.extend(bytes_of(0xDE, 0xAD, 0xBE, 0xEF))
    push_frame_pattern(gif, 16, 16, False, no_lct(), 8, f0_enc, [9])

    push_gce(gif, 2, 5, 1)
    push_frame_pattern(gif, 3, 5, False, Optional[List[UInt8]](lct.copy()), 2, enc(f1_idx, 2), [8])
    push_gce(gif, 3, 7, 3)
    push_frame_pattern(gif, 9, 11, True, no_lct(), 5, enc(f2_idx, 5), [7, 9])
    push_gce(gif, 1, 9, 0)
    push_frame_pattern(gif, 16, 16, False, no_lct(), 4, enc(f3_idx, 4), [16])
    push_frame_pattern(gif, 20, 16, False, no_lct(), 8, enc(f4_idx, 8), [255])
    gif.append(0x3B)

    var dec = GifDecoder(gif^, limits)
    var out = List[UInt8]()

    var o_fi0 = dec.next_frame_into(out)
    var fi0 = o_fi0.take()
    assert_equal(fi0.width, 16)
    assert_equal(fi0.height, 16)
    assert_true(not fi0.interlaced)
    assert_bytes_equal(out, expand_rgba(f0_idx, gct, -1))
    var cap0 = out.capacity()
    assert_true(cap0 >= 16 * 16 * 4)

    var o_fi1 = dec.next_frame_into(out)
    var fi1 = o_fi1.take()
    assert_true(fi1.dispose == DisposalMethod.Background)
    assert_equal(out.capacity(), cap0)
    assert_bytes_equal(out, expand_rgba(f1_idx, lct, 1))

    var o_fi2 = dec.next_frame_into(out)
    var fi2 = o_fi2.take()
    assert_true(fi2.interlaced)
    assert_true(fi2.dispose == DisposalMethod.Previous)
    assert_equal(out.capacity(), cap0)
    assert_bytes_equal(out, expand_rgba(f2_lin, gct, 3))

    var o_fi3 = dec.next_frame_into(out)
    var fi3 = o_fi3.take()
    assert_true(not fi3.interlaced)
    assert_true(fi3.dispose == DisposalMethod.Keep)
    assert_equal(out.capacity(), cap0)
    assert_bytes_equal(out, expand_rgba(f3_idx, gct, 0))

    var o_fi4 = dec.next_frame_into(out)
    var fi4 = o_fi4.take()
    assert_equal(fi4.width, 20)
    assert_equal(fi4.height, 16)
    assert_true(out.capacity() >= 20 * 16 * 4)
    assert_bytes_equal(out, expand_rgba(f4_idx, gct, -1))

    var final_snap = out.copy()
    assert_true(not dec.next_frame_into(out))
    assert_bytes_equal(out, final_snap)


def test_prefilled_buffer_and_error_latching_preserve_contract() raises:
    var pal = bytes_of(1, 2, 3, 4, 5, 6)
    var limits = DecodeLimits.default()

    var g = List[UInt8]()
    push_header(g, 2, 2, pal)
    push_frame_pattern(g, 2, 2, False, no_lct(), 2, enc(bytes_of(0, 1, 1, 0), 2), [8])
    push_frame_pattern(g, 2, 2, False, no_lct(), 8, enc(bytes_of(0, 1, 0), 8, False, -1, False), [8])
    g.append(0x3B)

    var dec = GifDecoder(g^, limits)
    var out = List[UInt8](length=64, fill=0xFF)
    var cap = out.capacity()
    var o_fi0 = dec.next_frame_into(out)
    var fi0 = o_fi0.take()
    assert_equal(fi0.width, 2)
    assert_equal(fi0.height, 2)
    assert_equal(out.capacity(), cap)
    assert_bytes_equal(out, bytes_of(1, 2, 3, 255, 4, 5, 6, 255, 4, 5, 6, 255, 1, 2, 3, 255))

    var msg = String()
    try:
        _ = dec.next_frame_into(out)
    except e:
        msg = String(e)
    assert_equal(msg, "UnexpectedEof")
    assert_true(len(out) <= 16)
    assert_equal(out.capacity(), cap)
    var after_err = out.copy()
    var msg2 = String()
    try:
        _ = dec.next_frame_into(out)
    except e:
        msg2 = String(e)
    assert_equal(msg2, "UnexpectedEof")
    assert_bytes_equal(out, after_err)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
