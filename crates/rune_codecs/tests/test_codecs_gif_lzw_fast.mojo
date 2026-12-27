# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/gif/lzw_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I deflate codecs/test_codecs_gif_lzw_fast.mojo.

The Mojo decoder has no `PixelBatch` or `push_slice`; the direct sink contracts are exercised through
`FrameSink.push_one` and `_push_code`, and the decode-level behaviour through `lzw_decode_into`.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_codecs.codecs_gif_lzw import (
    FrameSink,
    LZW_STATE_BYTES,
    LzwState,
    MAX_CODES,
    NO_PREFIX,
    _push_code,
    lzw_decode_into,
    rptr16,
)
from rune_codecs.codecs_png_filter import rptr
from rune_codecs.tests.codecs_test_gif_util import (
    LsbWriter,
    encode_raw_codes,
    interlace_indices,
    lzw_encode_gif,
    prng33,
    wrap_sub_blocks,
)
from rune_codecs.tests.codecs_test_util import assert_bytes_equal, slice_list


def lut_256(transparent: Int) -> List[UInt8]:
    var lut = List[UInt8](length=1024, fill=0)
    for i in range(256):
        lut[i * 4] = UInt8(i)
        lut[i * 4 + 1] = UInt8((i * 3 + 17) & 255)
        lut[i * 4 + 2] = UInt8(i ^ 0xA5)
        lut[i * 4 + 3] = 255
    if transparent >= 0:
        for k in range(4):
            lut[transparent * 4 + k] = 0
    return lut^


def indices_to_rgba(indices: List[UInt8], lut: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(indices) * 4)
    for i in range(len(indices)):
        var idx = Int(indices[i])
        for k in range(4):
            out.append(lut[idx * 4 + k])
    return out^


def enc(indices: List[UInt8], mcs: Int, init_clear: Bool = True, defer: Bool = False, delayed: Int = -1, eoi: Bool = True) -> List[UInt8]:
    return lzw_encode_gif(indices, mcs, init_clear, defer, delayed, eoi)


def bytes_of(*v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for x in v:
        out.append(UInt8(x))
    return out^


def ints_of(*v: Int) -> List[Int]:
    var out = List[Int]()
    for x in v:
        out.append(x)
    return out^


struct Res(Movable):
    var err: String
    var end: Int
    var rem: Int
    var out: List[UInt8]

    def __init__(out self):
        self.err = String()
        self.end = 0
        self.rem = 0
        self.out = List[UInt8]()


def decode_with(
    mut state: LzwState,
    stream: List[UInt8],
    start_pos: Int,
    mcs: Int,
    width: Int,
    height: Int,
    interlaced: Bool,
    lut: List[UInt8],
    fill: UInt8,
) -> Res:
    var r = Res()
    r.out = List[UInt8](length=width * height * 4, fill=fill)
    var sink = FrameSink(interlaced, width, height)
    try:
        r.end = lzw_decode_into(state, stream, start_pos, mcs, sink, r.out, lut)
    except e:
        r.err = String(e)
    r.rem = sink.remaining
    return r^


def decode_linear_with(mut state: LzwState, stream: List[UInt8], start_pos: Int, mcs: Int, pixel_count: Int, lut: List[UInt8]) -> Res:
    return decode_with(state, stream, start_pos, mcs, pixel_count, 1, False, lut, 0)


def decode_interlaced_with(mut state: LzwState, stream: List[UInt8], start_pos: Int, mcs: Int, w: Int, h: Int, lut: List[UInt8]) -> Res:
    return decode_with(state, stream, start_pos, mcs, w, h, True, lut, 0)


def expect_ok(r: Res, stream_len: Int, expected: List[UInt8], msg: String) raises:
    assert_equal(r.err, "", msg)
    assert_equal(r.end, stream_len, msg)
    assert_bytes_equal(r.out, expected, msg)


def scatter_interlaced_partial(width: Int, height: Int, indices: List[UInt8], lut: List[UInt8], fill: UInt8) -> List[UInt8]:
    var out = List[UInt8](length=width * height * 4, fill=fill)
    var pos = 0
    var starts = [0, 4, 2, 1]
    var steps = [8, 8, 4, 2]
    for k in range(4):
        var y = starts[k]
        while y < height and pos < len(indices):
            var take = min(width, len(indices) - pos)
            for x in range(take):
                var d = (y * width + x) * 4
                var idx = Int(indices[pos + x])
                for c in range(4):
                    out[d + c] = lut[idx * 4 + c]
            pos += take
            y += steps[k]
    return out^


def masked(raw: List[UInt8], mask: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(len(raw)):
        out.append(UInt8(Int(raw[i]) & mask))
    return out^


def stream_of(raw: List[UInt8], tail: List[UInt8]) -> List[UInt8]:
    var s = List[UInt8]()
    s.append(UInt8(len(raw)))
    s.extend(raw.copy())
    s.extend(tail.copy())
    return s^


def test_constants_and_lzw_state_size_lock() raises:
    assert_equal(LZW_STATE_BYTES, 28 * 1024)
    assert_equal(MAX_CODES, 4096)
    # prefix u16 + suffix u8 + first u8 + length u16 + stack u8 per code, plus slack
    assert_true(MAX_CODES * (2 + 1 + 1 + 2 + 1) <= LZW_STATE_BYTES)


def test_all_min_code_sizes_and_width_transitions() raises:
    var lut = lut_256(2)
    var raw = prng33(0x51A79001, 6000)
    var state = LzwState()
    for mcs in range(2, 9):
        var idx = masked(raw, (1 << mcs) - 1)
        var expected = indices_to_rgba(idx, lut)
        var stream = wrap_sub_blocks(enc(idx, mcs), ints_of(7, 8, 9, 255))
        expect_ok(decode_linear_with(state, stream, 0, mcs, len(idx), lut), len(stream), expected, "linear mcs=" + String(mcs))

        var w = 75
        var h = 80
        var inter = interlace_indices(w, h, idx)
        var stream_i = wrap_sub_blocks(enc(inter, mcs), ints_of(13, 64, 255))
        expect_ok(decode_interlaced_with(state, stream_i, 0, mcs, w, h, lut), len(stream_i), expected, "interlaced mcs=" + String(mcs))

    var bad: List[Int] = [0, 1, 9, 12, 255]
    for i in range(5):
        var r = decode_linear_with(state, bytes_of(0), 0, bad[i], 1, lut)
        assert_equal(r.err, "InvalidLzwCode", "bad_mcs=" + String(bad[i]))


def test_batch_boundary_lengths_and_sub_block_patterns() raises:
    var lut = lut_256(-1)
    var state = LzwState()
    var lengths: List[Int] = [0, 1, 2, 63, 64, 65, 127, 128, 129, 255, 256, 257, 319, 320, 321, 511, 512, 513]
    var pats: List[Int] = [1, 7, 8, 9, 15, 255]
    for li in range(len(lengths)):
        var n = lengths[li]
        var idx = prng33(UInt64(0xBADC0FFE + n), n)
        var expected = indices_to_rgba(idx, lut)
        var e = enc(idx, 8)
        for pi in range(6):
            var stream = wrap_sub_blocks(e, ints_of(pats[pi]))
            expect_ok(decode_linear_with(state, stream, 0, 8, n, lut), len(stream), expected, "linear len=" + String(n))
        if n >= 1:
            var inter = interlace_indices(1, n, idx)
            var stream_i = wrap_sub_blocks(enc(inter, 8), ints_of(9, 31))
            expect_ok(decode_interlaced_with(state, stream_i, 0, 8, 1, n, lut), len(stream_i), expected, "interlaced 1x" + String(n))


def set_chain(mut state: LzwState):
    state.prefix[0] = NO_PREFIX
    state.suffix[0] = 0
    state.first[0] = 0
    state.length[0] = 1
    for i in range(1, MAX_CODES):
        state.prefix[i] = UInt16(i - 1)
        state.suffix[i] = UInt8((i * 37) & 255)
        state.first[i] = 0
        state.length[i] = UInt16(i + 1)


def push_code_direct(
    mut state: LzwState, code: Int, mut sink: FrameSink, mut out: List[UInt8], lut: List[UInt8]
) -> String:
    try:
        _push_code(code, sink, rptr(out), rptr(lut), rptr16(state.prefix), rptr(state.suffix), rptr16(state.length), rptr(state.stack))
    except e:
        return String(e)
    return String()


def test_long_strings_past_batch_cap_and_4096_chain() raises:
    var lut = lut_256(-1)
    var state = LzwState()

    var run = List[UInt8](length=34000, fill=2)
    var stream = wrap_sub_blocks(enc(run, 2), ints_of(255))
    expect_ok(decode_linear_with(state, stream, 0, 2, len(run), lut), len(stream), indices_to_rgba(run, lut), "run")

    set_chain(state)
    var expected_idx = bytes_of(9, 10, 11)
    for i in range(MAX_CODES):
        expected_idx.append(UInt8((i * 37) & 255))
    var total = len(expected_idx)
    var direct_out = List[UInt8](length=total * 4, fill=0)
    var sink = FrameSink(False, total, 1)
    for b in range(3):
        sink.push_one(rptr(direct_out), rptr(lut), 9 + b)
    assert_equal(push_code_direct(state, MAX_CODES - 1, sink, direct_out, lut), "")
    assert_equal(sink.remaining, 0)
    assert_bytes_equal(direct_out, indices_to_rgba(expected_idx, lut))

    var short_total = MAX_CODES - 1
    var short_out = List[UInt8](length=short_total * 4, fill=0)
    var short_sink = FrameSink(False, short_total, 1)
    assert_equal(push_code_direct(state, MAX_CODES - 1, short_sink, short_out, lut), "TrailingData")


def test_kwkwk_across_batch_boundaries() raises:
    var lut = lut_256(-1)
    var state = LzwState()
    var plens: List[Int] = [63, 64, 65, 254, 255, 256, 257]
    for pl in range(len(plens)):
        var prefix_len = plens[pl]
        var codes = ints_of(256)
        var expected_idx = List[UInt8]()
        for i in range(prefix_len):
            var b = i & 0xFF
            codes.append(b)
            expected_idx.append(UInt8(b))
        var last = (prefix_len - 1) & 0xFF
        codes.append(258 + prefix_len - 1)
        codes.append(257)
        expected_idx.append(UInt8(last))
        expected_idx.append(UInt8(last))
        var stream = wrap_sub_blocks(encode_raw_codes(8, codes), ints_of(17, 255))
        expect_ok(decode_linear_with(state, stream, 0, 8, len(expected_idx), lut), len(stream), indices_to_rgba(expected_idx, lut), "single kwkwk " + String(prefix_len))

        var mcodes = ints_of(256)
        var mexp = List[UInt8]()
        for i in range(prefix_len - 2):
            var b = i & 0xFF
            mcodes.append(b)
            mexp.append(UInt8(b))
        mcodes.append(10)
        mcodes.append(11)
        mexp.extend(bytes_of(10, 11))
        var pair_code = 258 + prefix_len - 2
        mcodes.append(pair_code)
        mcodes.append(pair_code + 2)
        mcodes.append(257)
        mexp.extend(bytes_of(10, 11, 10, 11, 10))
        var mstream = wrap_sub_blocks(encode_raw_codes(8, mcodes), ints_of(11, 255))
        expect_ok(decode_linear_with(state, mstream, 0, 8, len(mexp), lut), len(mstream), indices_to_rgba(mexp, lut), "multi kwkwk " + String(prefix_len))


def test_clear_code_and_deferred_clear_table_full() raises:
    var lut = lut_256(-1)
    var raw = prng33(0xC1EA4096, 18000)
    var state = LzwState()
    var mcss: List[Int] = [2, 4, 8]
    for mi in range(3):
        var mcs = mcss[mi]
        var idx = masked(raw, (1 << mcs) - 1)
        var expected = indices_to_rgba(idx, lut)
        for variant in range(4):
            var init_clear = variant != 3
            var defer = variant != 0
            var delay = 500 if variant == 2 else -1
            var stream = wrap_sub_blocks(enc(idx, mcs, init_clear, defer, delay), ints_of(255))
            expect_ok(decode_linear_with(state, stream, 0, mcs, len(idx), lut), len(stream), expected, "mcs=" + String(mcs) + " v=" + String(variant))

    var stream = wrap_sub_blocks(encode_raw_codes(8, ints_of(256, 256, 1, 2, 256, 256, 3, 4, 257)), ints_of(8))
    expect_ok(decode_linear_with(state, stream, 0, 8, 4, lut), len(stream), indices_to_rgba(bytes_of(1, 2, 3, 4), lut), "consecutive clears")


def test_early_eoi_omitted_eoi_truncation_and_start_offset() raises:
    var lut = lut_256(-1)
    var state = LzwState()
    var lens: List[Int] = [1, 64, 255, 256, 257, 300]
    for li in range(6):
        var n = lens[li]
        var idx = prng33(UInt64(0xE0100000 + n), n)
        var expected = indices_to_rgba(idx, lut)
        var stream_no_eoi = wrap_sub_blocks(enc(idx, 8, True, False, -1, False), ints_of(8, 255))
        expect_ok(decode_linear_with(state, stream_no_eoi, 0, 8, n, lut), len(stream_no_eoi), expected, "no-eoi")
        for ei in range(2):
            var short = enc(slice_list(idx, 0, n - 1), 8, True, False, -1, ei == 0)
            var s = wrap_sub_blocks(short, ints_of(8))
            assert_equal(decode_linear_with(state, s, 0, 8, n, lut).err, "UnexpectedEof", "short len=" + String(n))

    var idx = prng33(0x7777, 130)
    var e = enc(idx, 8)
    var stream = bytes_of(0xDE, 0xAD, 0xBE, 0xEF)
    var body = wrap_sub_blocks(e, ints_of(16))
    _ = body.pop()
    body.extend(bytes_of(3, 0xAA, 0xBB, 0xCC, 0x00))
    stream.extend(body^)
    expect_ok(decode_linear_with(state, stream, 4, 8, len(idx), lut), len(stream), indices_to_rgba(idx, lut), "start offset")

    var no_term = wrap_sub_blocks(e, ints_of(16))
    _ = no_term.pop()
    assert_equal(decode_linear_with(state, no_term, 0, 8, len(idx), lut).err, "UnexpectedEof")
    assert_equal(decode_linear_with(state, bytes_of(10, 1, 2, 3), 0, 2, 4, lut).err, "UnexpectedEof")


def test_overflow_and_error_precedence() raises:
    var lut = lut_256(-1)
    var state = LzwState()
    var lens: List[Int] = [1, 64, 255, 256, 257]
    for li in range(5):
        var n = lens[li]
        var over = prng33(UInt64(0x0F0F + n), n)
        over.append(5)
        var stream = wrap_sub_blocks(enc(over, 8), ints_of(255))
        assert_equal(decode_linear_with(state, stream, 0, 8, n, lut).err, "TrailingData", "linear overflow " + String(n))
        assert_equal(decode_interlaced_with(state, stream, 0, 8, 1, n, lut).err, "TrailingData", "interlaced overflow " + String(n))

    var bw = LsbWriter()
    bw.write(8, 4)
    bw.write(0, 4)
    bw.write(1, 4)
    bw.write(12, 4)
    var stream = stream_of(bw.finish(), bytes_of(20, 1, 2))
    assert_equal(decode_linear_with(state, stream, 0, 3, 1, lut).err, "TrailingData")
    assert_equal(decode_linear_with(state, stream, 0, 3, 4, lut).err, "InvalidLzwCode")

    var bw_kw = LsbWriter()
    for c in range(4):
        var codes: List[Int] = [4, 0, 4, 6]
        bw_kw.write(codes[c], 3)
    var kw_stream = wrap_sub_blocks(bw_kw.finish(), ints_of(8))
    assert_equal(decode_linear_with(state, kw_stream, 0, 2, 4, lut).err, "InvalidLzwCode")

    var kw256 = ints_of(256)
    for i in range(255):
        kw256.append(i)
    kw256.append(258 + 254)
    kw256.append(257)
    var kw256_stream = wrap_sub_blocks(encode_raw_codes(8, kw256), ints_of(255))
    assert_equal(decode_linear_with(state, kw256_stream, 0, 8, 256, lut).err, "TrailingData")

    var bw_bad = LsbWriter()
    bw_bad.write(4, 3)
    bw_bad.write(7, 3)
    var bad_bytes = bw_bad.finish()
    bad_bytes.resize(12, 0)
    var bad_stream = stream_of(bad_bytes, bytes_of(20, 1, 2))
    assert_equal(decode_linear_with(state, bad_stream, 0, 2, 16, lut).err, "InvalidLzwCode")

    var ok_idx = prng33(0x0A11C0DE, 300)
    var ok_stream = wrap_sub_blocks(enc(ok_idx, 8), ints_of(255))
    expect_ok(decode_linear_with(state, ok_stream, 0, 8, len(ok_idx), lut), len(ok_stream), indices_to_rgba(ok_idx, lut), "reuse after error")


def test_interlaced_geometry_and_direct_sink_contracts() raises:
    var lut = lut_256(7)
    var state = LzwState()
    var ws: List[Int] = [1, 2, 3, 7, 16, 63, 64, 65]
    var hs: List[Int] = [1, 2, 3, 4, 5, 8, 9, 17]
    for wi in range(8):
        for hi in range(8):
            var w = ws[wi]
            var h = hs[hi]
            var linear = prng33(UInt64(w * 100 + h), w * h)
            var inter = interlace_indices(w, h, linear)
            var stream = wrap_sub_blocks(enc(inter, 8), ints_of(255))
            expect_ok(decode_interlaced_with(state, stream, 0, 8, w, h, lut), len(stream), indices_to_rgba(linear, lut), "interlaced " + String(w) + "x" + String(h))

    var total = 1258
    var src = prng33(0xD14EC700, total)
    var out = List[UInt8](length=total * 4, fill=0)
    var sink = FrameSink(False, total, 1)
    var off = 0
    var sizes: List[Int] = [0, 1, 63, 64, 65, 128, 191, 256, 300, 190]
    for si in range(len(sizes)):
        for j in range(sizes[si]):
            sink.push_one(rptr(out), rptr(lut), Int(src[off + j]))
        off += sizes[si]
        assert_equal(sink.remaining, total - off)
    assert_equal(off, total)
    assert_bytes_equal(out, indices_to_rgba(src, lut))

    var ibuf = List[UInt8](length=7 * 9 * 4, fill=0xEE)
    var isink = FrameSink(True, 7, 9)
    for j in range(60):
        isink.push_one(rptr(ibuf), rptr(lut), Int(src[j]))
    assert_equal(isink.remaining, 3)
    for j in range(3):
        isink.push_one(rptr(ibuf), rptr(lut), Int(src[60 + j]))
    assert_equal(isink.remaining, 0)
    assert_bytes_equal(ibuf, scatter_interlaced_partial(7, 9, slice_list(src, 0, 63), lut, 0xEE))


def check_err_lin(r: Res, err: String, rem: Int, written: List[UInt8], lut: List[UInt8], msg: String) raises:
    assert_equal(r.err, err, msg)
    assert_equal(r.rem, rem, msg)
    var n = len(written) * 4
    assert_bytes_equal(slice_list(r.out, 0, n), indices_to_rgba(written, lut), msg)


def check_err_int(r: Res, err: String, rem: Int, w: Int, h: Int, written: List[UInt8], lut: List[UInt8], msg: String) raises:
    assert_equal(r.err, err, msg)
    assert_equal(r.rem, rem, msg)
    assert_bytes_equal(r.out, scatter_interlaced_partial(w, h, written, lut, 0xEE), msg)


def test_partial_output_bytes_on_error_linear_and_interlaced() raises:
    var lut = lut_256(7)
    var state = LzwState()

    var bw = LsbWriter()
    var cs1: List[Int] = [8, 0, 1, 12]
    for i in range(4):
        bw.write(cs1[i], 4)
    var over_stream = stream_of(bw.finish(), bytes_of(20, 1, 2))
    check_err_lin(decode_with(state, over_stream, 0, 3, 1, 1, False, lut, 0xEE), "TrailingData", 0, bytes_of(0), lut, "1a")
    check_err_int(decode_with(state, over_stream, 0, 3, 1, 1, True, lut, 0xEE), "TrailingData", 0, 1, 1, bytes_of(0), lut, "1b")
    check_err_lin(decode_with(state, over_stream, 0, 3, 4, 1, False, lut, 0xEE), "InvalidLzwCode", 2, bytes_of(0, 1), lut, "1c")
    check_err_int(decode_with(state, over_stream, 0, 3, 2, 2, True, lut, 0xEE), "InvalidLzwCode", 2, 2, 2, bytes_of(0, 1), lut, "1d")

    var early = wrap_sub_blocks(enc(bytes_of(3, 7, 9), 8), ints_of(8))
    check_err_lin(decode_with(state, early, 0, 8, 5, 1, False, lut, 0xEE), "UnexpectedEof", 2, bytes_of(3, 7, 9), lut, "2a")
    check_err_int(decode_with(state, early, 0, 8, 2, 3, True, lut, 0xEE), "UnexpectedEof", 3, 2, 3, bytes_of(3, 7, 9), lut, "2b")
    var px300 = prng33(0xEA417300, 300)
    var early300 = wrap_sub_blocks(enc(px300, 8), ints_of(255))
    check_err_lin(decode_with(state, early300, 0, 8, 310, 1, False, lut, 0xEE), "UnexpectedEof", 10, px300, lut, "2c")

    var bw_clr = LsbWriter()
    var cs3: List[Int] = [4, 2, 4, 6]
    for i in range(4):
        bw_clr.write(cs3[i], 3)
    var clr_stream = wrap_sub_blocks(bw_clr.finish(), ints_of(8))
    check_err_lin(decode_with(state, clr_stream, 0, 2, 4, 1, False, lut, 0xEE), "InvalidLzwCode", 3, bytes_of(2), lut, "3a")
    check_err_int(decode_with(state, clr_stream, 0, 2, 2, 2, True, lut, 0xEE), "InvalidLzwCode", 3, 2, 2, bytes_of(2), lut, "3b")

    var bw_tr = LsbWriter()
    var cs4: List[Int] = [8, 1, 2, 3]
    for i in range(4):
        bw_tr.write(cs4[i], 4)
    var tr_stream = stream_of(bw_tr.finish(), bytes_of(10, 0xAA))
    check_err_lin(decode_with(state, tr_stream, 0, 3, 10, 1, False, lut, 0xEE), "UnexpectedEof", 7, bytes_of(1, 2, 3), lut, "4a")
    check_err_int(decode_with(state, tr_stream, 0, 3, 2, 5, True, lut, 0xEE), "UnexpectedEof", 7, 2, 5, bytes_of(1, 2, 3), lut, "4b")

    var px10 = prng33(0x00107E40, 10)
    var no_term = wrap_sub_blocks(enc(px10, 8), ints_of(16))
    _ = no_term.pop()
    check_err_lin(decode_with(state, no_term, 0, 8, 10, 1, False, lut, 0xEE), "UnexpectedEof", 0, px10, lut, "5a")
    check_err_int(decode_with(state, no_term, 0, 8, 2, 5, True, lut, 0xEE), "UnexpectedEof", 0, 2, 5, px10, lut, "5b")

    var kw256 = ints_of(256)
    var kw_exp = List[UInt8]()
    for i in range(255):
        kw256.append(i)
        kw_exp.append(UInt8(i))
    kw256.append(258 + 254)
    kw256.append(257)
    kw_exp.append(254)
    var kw_stream = wrap_sub_blocks(encode_raw_codes(8, kw256), ints_of(255))
    var kr = decode_with(state, kw_stream, 0, 8, 256, 1, False, lut, 0xEE)
    check_err_lin(kr, "TrailingData", 0, kw_exp, lut, "6a")
    assert_equal(len(kr.out), 256 * 4)
    check_err_int(decode_with(state, kw_stream, 0, 8, 16, 16, True, lut, 0xEE), "TrailingData", 0, 16, 16, kw_exp, lut, "6b")

    var bw_str = LsbWriter()
    var sc: List[Int] = [4, 1, 2, 6, 3, 8, 5]
    var sb: List[Int] = [3, 3, 3, 3, 4, 4, 4]
    for i in range(7):
        bw_str.write(sc[i], sb[i])
    var str_stream = wrap_sub_blocks(bw_str.finish(), ints_of(16))
    check_err_lin(decode_with(state, str_stream, 0, 2, 7, 1, False, lut, 0xEE), "TrailingData", 2, bytes_of(1, 2, 1, 2, 3), lut, "7a")
    check_err_int(decode_with(state, str_stream, 0, 2, 1, 7, True, lut, 0xEE), "TrailingData", 0, 1, 7, bytes_of(1, 2, 1, 2, 3, 1, 2), lut, "7b")

    set_chain(state)
    var chain_exp = bytes_of(9, 10, 11, 0)
    for i in range(1, MAX_CODES):
        chain_exp.append(UInt8((i * 37) & 255))
    var frame_px = 3 + (MAX_CODES - 1)
    var lin_long = List[UInt8](length=frame_px * 4, fill=0xEE)
    var lin_sink = FrameSink(False, frame_px, 1)
    for b in range(3):
        lin_sink.push_one(rptr(lin_long), rptr(lut), 9 + b)
    assert_equal(push_code_direct(state, MAX_CODES - 1, lin_sink, lin_long, lut), "TrailingData")
    assert_equal(lin_sink.remaining, MAX_CODES - 1)
    assert_bytes_equal(slice_list(lin_long, 0, 12), indices_to_rgba(bytes_of(9, 10, 11), lut))

    var int_long = List[UInt8](length=frame_px * 4, fill=0xEE)
    var int_sink = FrameSink(True, 2, 2049)
    for b in range(3):
        int_sink.push_one(rptr(int_long), rptr(lut), 9 + b)
    assert_equal(push_code_direct(state, MAX_CODES - 1, int_sink, int_long, lut), "TrailingData")
    assert_equal(int_sink.remaining, 0)
    assert_bytes_equal(int_long, scatter_interlaced_partial(2, 2049, slice_list(chain_exp, 0, frame_px), lut, 0xEE))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
