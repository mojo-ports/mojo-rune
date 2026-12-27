# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/huffman_fast_tests.rs and stream_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported VP8L Huffman/stream unit tests (6 + 4). Run: `pixi run mojo run --Werror -I webp webp/test_webp_vp8l_unit.mojo`.
Deviations: Mojo has a single pixel sink (`List[UInt32]`), so the Vec-vs-slice sink comparison reduces to one sink;
`copy_overlapping`/`copy_cached` are tested through `write_backref`; `*_into` parity goes through the public
`decode_rgba8_into` on a RIFF wrapper."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp import decode_rgba8_into
from rune_webp.webp_error import ByteBudget, DecodeLimits
from rune_webp.webp_vp8l import (
    FAST_TAIL_BYTES,
    NUM_LENGTH_CODES,
    NUM_LITERAL_CODES,
    StreamHeader,
    decode_image_stream,
    decode_payload_pixels,
    distance_map,
    hash_rgba,
    mask_and_sync,
    meta_group,
    pixels_to_rgba8,
    plane_code_to_distance,
    read_copy_value,
    refill_if_needed,
    decode_fast,
    write_backref,
)
from rune_webp.webp_vp8l_bit import BitReader
from rune_webp.webp_vp8l_huffman import HuffmanGroup, HuffmanTree


def px(r: Int, g: Int, b: Int, a: Int) -> UInt32:
    return UInt32(r & 255) | (UInt32(g & 255) << 8) | (UInt32(b & 255) << 16) | (UInt32(a & 255) << 24)


def rev_bits(v: Int, n: Int) -> Int:
    var r = 0
    var c = v
    for _ in range(n):
        r = (r << 1) | (c & 1)
        c >>= 1
    return r


def normal(mut bw: BitWriter, lengths: List[Int]):
    """Normal prefix-code header with a flat 4-bit code for lengths 0..16."""
    bw.write(30, 5)
    var order: List[Int] = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    for slot in order:
        bw.write(4 if slot < 16 else 0, 3)
    bw.write(0, 1)
    for ln in lengths:
        bw.write(rev_bits(ln, 4), 4)


def simple(mut bw: BitWriter, s0: Int, s1: Int = -1):
    bw.write(1 | ((1 if s1 >= 0 else 0) << 1) | ((1 if s0 > 1 else 0) << 2), 3)
    bw.write(s0, 8 if s0 > 1 else 1)
    if s1 >= 0:
        bw.write(s1, 8)


def skewed_lengths(alphabet_size: Int, max_bits: Int) -> List[Int]:
    var lengths = List[Int](length=alphabet_size, fill=0)
    for l in range(1, max_bits + 1):
        lengths[l - 1] = l
    lengths[max_bits] = max_bits
    return lengths^


def skewed_lens(size: Int, syms: List[Int]) -> List[Int]:
    var lens = List[Int](length=size, fill=0)
    var last = len(syms) - 1
    for i in range(len(syms)):
        lens[syms[i]] = last if i == last else i + 1
    return lens^


def uniform_lens(size: Int, syms: List[Int], bit_len: Int) -> List[Int]:
    var lens = List[Int](length=size, fill=0)
    for s in syms:
        lens[s] = bit_len
    return lens^


def canonical_codes(lengths: List[Int]) -> List[Int]:
    """Flattened (reversed_lsb_code, bit_len) pairs, two entries per symbol."""
    var count = List[Int](length=16, fill=0)
    var max_bits = 0
    for l in lengths:
        if l != 0:
            count[l] += 1
            if l > max_bits:
                max_bits = l
    var next_code = List[Int](length=16, fill=0)
    var code = 0
    for bits in range(1, max_bits + 1):
        code = (code + count[bits - 1]) << 1
        next_code[bits] = code
    var out = List[Int](length=2 * len(lengths), fill=0)
    for sym in range(len(lengths)):
        var l = lengths[sym]
        if l == 0:
            continue
        out[2 * sym] = rev_bits(next_code[l], l)
        out[2 * sym + 1] = l
        next_code[l] += 1
    return out^


def sym(mut bw: BitWriter, c: List[Int], s: Int):
    assert c[2 * s + 1] > 0
    bw.write(c[2 * s], c[2 * s + 1])


def lit(mut bw: BitWriter, gc: List[Int], cc: List[Int], r: Int, g: Int, b: Int, a: Int):
    sym(bw, gc, g)
    sym(bw, cc, r)
    sym(bw, cc, b)
    sym(bw, cc, a)


def read_group_bytes(raw: List[UInt8], green_size: Int) raises -> HuffmanGroup:
    var br = BitReader(raw.copy())
    var budget = ByteBudget.new(1024 * 1024)
    return HuffmanGroup.read(br, green_size, budget)


def read_group(g: List[Int], r: List[Int], b: List[Int], a: List[Int], d: List[Int]) raises -> HuffmanGroup:
    var bw = BitWriter()
    normal(bw, g)
    normal(bw, r)
    normal(bw, b)
    normal(bw, a)
    normal(bw, d)
    return read_group_bytes(bw.finish(), len(g))


def padded(raw: List[UInt8], extra: Int, fill: Int) -> List[UInt8]:
    var out = raw.copy()
    for _ in range(extra):
        out.append(UInt8(fill))
    return out^


def prefix_of(raw: List[UInt8], n: Int) -> List[UInt8]:
    return slice_of(raw, 0, n)


def decode_payload(payload: List[UInt8], w: Int, h: Int) raises -> List[UInt8]:
    return pixels_to_rgba8(decode_payload_pixels(payload, w, h, DecodeLimits.default()))


def decode_both(payload: List[UInt8], w: Int, h: Int) raises -> List[UInt8]:
    var alloc_out = decode_payload(payload, w, h)
    var webp = wrap_riff([Ch("VP8L", make_vp8l_chunk(w, h, True, payload.copy()))])
    var into_out = List[UInt8](length=len(alloc_out), fill=0x5A)
    _ = decode_rgba8_into(webp, into_out, DecodeLimits.default())
    assert_true(alloc_out == into_out)
    return alloc_out^


def payload_err(payload: List[UInt8], w: Int, h: Int) -> String:
    try:
        _ = decode_payload(payload, w, h)
    except e:
        return String(e)
    return String("OK")


def rgba_repeat(p: List[Int], n: Int) -> List[UInt8]:
    return repeat_px(p, n)


# ---------------------------------------------------------------- huffman_fast_tests


def test_flat_group_single_and_two_preserve_unsorted_order_and_layout() raises:
    var bw = BitWriter()
    bw.write_simple_1(42)
    bw.write_simple_2(200, 10)
    bw.write_simple_2(1, 0)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    var raw = bw.finish()
    var group = read_group_bytes(raw, 280)
    assert_equal(len(group.entries), 7)
    assert_equal(group.literal_max_bits, 2)
    assert_true(group.green.mask == 0 and group.green.max_bits == 0)
    assert_true(group.red.mask == 1 and group.red.max_bits == 1)
    assert_true(group.blue.mask == 1 and group.blue.max_bits == 1)

    var empty = BitReader(List[UInt8]())
    assert_equal(group.decode(group.green, empty), 42)
    var got = False
    try:
        _ = group.decode(group.red, empty)
    except e:
        got = True
        assert_equal(String(e), "UnexpectedEof")
    assert_true(got)

    var data = BitReader(u8s([0b10]))
    assert_equal(group.decode(group.red, data), 200)
    assert_equal(group.decode(group.red, data), 10)
    var data2 = BitReader(u8s([0b01]))
    assert_equal(group.decode(group.blue, data2), 0)
    assert_equal(group.decode(group.blue, data2), 1)

    var br_tight = BitReader(raw.copy())
    var tight = ByteBudget.new(27)
    got = False
    try:
        _ = HuffmanGroup.read(br_tight, 280, tight)
    except e:
        got = True
        assert_true(String(e).startswith("MemoryLimitExceeded"))
    assert_true(got)
    var br_exact = BitReader(raw.copy())
    var exact = ByteBudget.new(28)
    _ = HuffmanGroup.read(br_exact, 280, exact)


def test_canonical_subtables_one_to_fifteen_bits_and_truncation_errors() raises:
    for max_b in range(1, 16):
        var lens = skewed_lengths(256, max_b)
        var codes = canonical_codes(lens)
        var bw = BitWriter()
        bw.write_simple_1(0)
        normal(bw, lens)
        bw.write_simple_1(0)
        bw.write_simple_1(0)
        bw.write_simple_1(0)
        var group = read_group_bytes(bw.finish(), 280)
        assert_equal(group.red.max_bits, max_b)
        var expected_sub = (1 << (max_b - 8)) if max_b > 8 else 0
        assert_equal(len(group.entries), 4 + 256 + expected_sub)

        var sym_bw = BitWriter()
        for s in range(max_b + 1):
            sym_bw.write(codes[2 * s], codes[2 * s + 1])
        var br = BitReader(sym_bw.finish())
        for s in range(max_b + 1):
            assert_equal(group.decode(group.red, br), s)

        for s in range(max_b + 1):
            var rc = codes[2 * s]
            var bl = codes[2 * s + 1]
            for avail in range(bl):
                var tbr = BitReader(List[UInt8]())
                tbr.pos = 0
                tbr.buf = UInt64(rc) & ((UInt64(1) << UInt64(avail)) - 1)
                tbr.bits = avail
                var got = False
                try:
                    _ = group.decode(group.red, tbr)
                except e:
                    got = True
                    assert_equal(String(e), "UnexpectedEof")
                assert_true(got)
            var buf = UInt64(rc) | (UInt64(0x5555) << UInt64(bl))
            var bits = bl + 16
            var got_sym = decode_fast(group.entries, group.red, buf, bits)
            assert_equal(got_sym, s)
            assert_equal(bits, 16)

    var bad_empty = List[Int](length=256, fill=0)
    var bad_single = List[Int](length=256, fill=0)
    bad_single[3] = 2
    var bad_incomplete = List[Int](length=256, fill=0)
    bad_incomplete[0] = 2
    bad_incomplete[1] = 2
    var bad_over = List[Int](length=256, fill=0)
    bad_over[0] = 1
    bad_over[1] = 1
    bad_over[2] = 1
    var cases: List[List[Int]] = [bad_empty^, bad_single^, bad_incomplete^, bad_over^]
    for c in cases:
        var bw = BitWriter()
        normal(bw, c)
        var br = BitReader(bw.finish())
        var budget = ByteBudget.new(65536)
        var got = False
        try:
            _ = HuffmanGroup.read(br, 256, budget)
        except e:
            got = True
            assert_equal(String(e), "InvalidHuffmanTable")
        assert_true(got)


def test_literal_max_bits_zero_fifty_six_and_sixty_match_expected() raises:
    var bw0 = BitWriter()
    bw0.write_bit(False)
    bw0.write_bit(False)
    bw0.write_bit(False)
    bw0.write_simple_1(11)
    bw0.write_simple_1(22)
    bw0.write_simple_1(33)
    bw0.write_simple_1(44)
    bw0.write_simple_1(0)
    var solid = bw0.finish()
    var expected0 = rgba_repeat([22, 11, 33, 44], 32)
    assert_true(decode_both(solid, 8, 4) == expected0)
    assert_true(decode_both(padded(solid, 16, 0xA5), 8, 4) == expected0)

    for max_b in [14, 15]:
        var g_lens = skewed_lengths(280, max_b)
        var c_lens = skewed_lengths(256, max_b)
        var g_codes = canonical_codes(g_lens)
        var c_codes = canonical_codes(c_lens)
        var bw = BitWriter()
        bw.write_bit(False)
        bw.write_bit(False)
        bw.write_bit(False)
        normal(bw, g_lens)
        normal(bw, c_lens)
        normal(bw, c_lens)
        normal(bw, c_lens)
        bw.write_simple_1(0)
        var expected = List[UInt8]()
        var sym_count = max_b + 1
        for i in range(36):
            var g = max_b if i % 2 == 0 else (i * 3) % sym_count
            var r = max_b - 1 if i % 2 == 0 else (i * 5 + 1) % sym_count
            var b = max_b if i % 2 == 0 else (i * 7 + 2) % sym_count
            var a = max_b - 1 if i % 2 == 0 else (i * 11 + 3) % sym_count
            sym(bw, g_codes, g)
            sym(bw, c_codes, r)
            sym(bw, c_codes, b)
            sym(bw, c_codes, a)
            extend(expected, u8s([r, g, b, a]))
        var payload = bw.finish()
        assert_true(decode_both(payload, 9, 4) == expected)
        assert_equal(payload_err(prefix_of(payload, len(payload) - 1), 9, 4), "UnexpectedEof")


def stream_bits(data: List[UInt8], offset: Int, count: Int) -> UInt64:
    var acc: UInt64 = 0
    for k in range(count):
        var bo = offset + k
        acc |= UInt64((Int(data[bo >> 3]) >> (bo & 7)) & 1) << UInt64(k)
    return acc


def test_refill_mask_and_bits_64_entry_invariants() raises:
    var data = List[UInt8](length=32, fill=0)
    for i in range(32):
        data[i] = UInt8((i * 131 + 17) & 255)
    for init_bits in range(65):
        var start_pos = 8
        var stream_off = start_pos * 8 - init_bits
        var bp = start_pos
        var buf = stream_bits(data, stream_off, init_bits)
        var bits = init_bits
        refill_if_needed(data, bp, buf, bits)
        assert_true(bits >= 56 and bits <= 64)
        assert_equal(bp * 8 - bits, stream_off)
        if bits < 64:
            assert_equal(buf & ((UInt64(1) << UInt64(bits)) - 1), stream_bits(data, stream_off, bits))
        else:
            assert_equal(buf, stream_bits(data, stream_off, 64))
        buf >>= 45
        bits -= 45
        refill_if_needed(data, bp, buf, bits)
        assert_true(bits >= 56 and bits <= 63)
        var br = BitReader(data.copy())
        mask_and_sync(br, bp, buf, bits)
        assert_equal(br.buf >> UInt64(br.bits), 0)
        assert_equal(br.read_bits(20), Int(stream_bits(data, stream_off + 45, 20)))
        assert_equal(br.remaining_bits(), len(data) * 8 - (stream_off + 65))

    var gbw = BitWriter()
    gbw.write_simple_1(2)
    gbw.write_simple_1(1)
    gbw.write_simple_1(3)
    gbw.write_simple_1(4)
    gbw.write_simple_1(0)
    var group = read_group_bytes(gbw.finish(), 280)
    var br = BitReader(data.copy())
    br.fill()
    assert_equal(br.available(), 64)
    var header = StreamHeader()
    header.groups.append(group^)
    var out = List[UInt32](length=4, fill=0)
    decode_image_stream(br, 4, 4, header, out, DecodeLimits.default())
    for i in range(4):
        assert_equal(out[i], px(1, 2, 3, 4))
    assert_equal(br.available(), 64)


def test_single_group_fast_path_backref_and_color_cache() raises:
    var px0 = px(10, 20, 30, 255)
    var key0 = hash_rgba(px0, 2)
    var cache_sym0 = 280 + key0
    var g_lens = List[Int](length=284, fill=0)
    g_lens[20] = 2
    g_lens[50] = 2
    g_lens[259] = 2
    g_lens[cache_sym0] = 2
    var g_codes = canonical_codes(g_lens)

    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(True)
    bw.write(2, 4)
    bw.write_bit(False)
    normal(bw, g_lens)
    bw.write_simple_2(10, 40)
    bw.write_simple_2(30, 60)
    bw.write_simple_2(255, 200)
    bw.write_simple_1(1)
    sym(bw, g_codes, 20)
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(False)
    sym(bw, g_codes, 50)
    bw.write_bit(True)
    bw.write_bit(True)
    bw.write_bit(True)
    sym(bw, g_codes, cache_sym0)
    sym(bw, g_codes, 259)
    sym(bw, g_codes, 259)
    sym(bw, g_codes, 50)
    bw.write_bit(True)
    bw.write_bit(True)
    bw.write_bit(True)
    var payload = padded(bw.finish(), 16, 0)
    var expected = List[UInt8]()
    extend(expected, u8s([10, 20, 30, 255]))
    extend(expected, u8s([40, 50, 60, 200]))
    for _ in range(9):
        extend(expected, u8s([10, 20, 30, 255]))
    extend(expected, u8s([40, 50, 60, 200]))
    assert_true(decode_both(payload, 12, 1) == expected)

    var g2 = List[Int](length=280, fill=0)
    g2[10] = 1
    g2[20] = 2
    g2[259] = 2
    var g2_codes = canonical_codes(g2)
    var bw2 = BitWriter()
    bw2.write_bit(False)
    bw2.write_bit(False)
    bw2.write_bit(False)
    normal(bw2, g2)
    bw2.write_simple_1(1)
    bw2.write_simple_1(2)
    bw2.write_simple_1(255)
    bw2.write_simple_1(4)
    sym(bw2, g2_codes, 10)
    sym(bw2, g2_codes, 20)
    sym(bw2, g2_codes, 259)
    bw2.write_bit(True)
    var ov = padded(bw2.finish(), 16, 0)
    assert_true(decode_both(ov, 6, 1) == rgba_repeat([1, 10, 2, 255, 1, 20, 2, 255], 3))

    var bw_oob = BitWriter()
    bw_oob.write_bit(False)
    bw_oob.write_bit(False)
    bw_oob.write_bit(False)
    normal(bw_oob, g2)
    bw_oob.write_simple_1(1)
    bw_oob.write_simple_1(2)
    bw_oob.write_simple_1(255)
    bw_oob.write_simple_1(1)
    sym(bw_oob, g2_codes, 259)
    assert_equal(payload_err(padded(bw_oob.finish(), 16, 0), 4, 1), "InvalidBitstream")


def test_meta_huffman_tiles_and_slice_copy_overlapping() raises:
    var bw = BitWriter()
    bw.write_bit(False)
    bw.write_bit(False)
    bw.write_bit(True)
    bw.write(0, 3)
    bw.write_bit(False)
    bw.write_simple_2(0, 1)
    bw.write_simple_1(0)
    bw.write_simple_1(0)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    bw.write_bit(False)
    bw.write_bit(True)
    bw.write_simple_1(10)
    bw.write_simple_1(200)
    bw.write_simple_1(20)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    bw.write_simple_2(99, 11)
    bw.write_simple_1(5)
    bw.write_simple_1(6)
    bw.write_simple_1(255)
    bw.write_simple_1(0)
    bw.write(0b1010, 4)
    var payload = padded(bw.finish(), 16, 0)
    var expected = List[UInt8]()
    for _ in range(4):
        extend(expected, u8s([200, 10, 20, 255]))
    for g in [99, 11, 99, 11]:
        extend(expected, u8s([5, g, 6, 255]))
    assert_true(decode_both(payload, 8, 1) == expected)

    # write_backref against a bytewise oracle, with and without color cache (per-pixel insertion incl. collisions).
    var dmap = distance_map()
    for cb in range(0, 8, 7):
        var csize = (1 << cb) if cb > 0 else 0
        for dist in range(1, 33):
            for length in range(1, 101):
                var pos = dist + 4
                var total = pos + length + 1
                var ref_buf = List[UInt32](length=total, fill=0)
                for i in range(pos):
                    ref_buf[i] = px(i * 19, i * 37, i * 73, i * 97)
                ref_buf[total - 1] = px(0xAA, 0xBB, 0xCC, 0xDD)
                var got = ref_buf.copy()
                var ref_cache = List[UInt32](length=csize, fill=0)
                var got_cache = List[UInt32](length=csize, fill=0)
                for i in range(length):
                    ref_buf[pos + i] = ref_buf[pos - dist + i]
                    if cb > 0:
                        ref_cache[hash_rgba(ref_buf[pos + i], cb)] = ref_buf[pos + i]
                write_backref(dmap, 1000, total, pos, length, dist + 120, got, got_cache, cb)
                assert_true(got == ref_buf)
                assert_true(got_cache == ref_cache)


# ---------------------------------------------------------------- stream_fast_tests


def mk_hdr(cb: Int, hb: Int, mw: Int, meta: List[UInt32], gs: List[HuffmanGroup]) -> StreamHeader:
    var h = StreamHeader()
    h.cache_bits = cb
    h.cache_size = (1 << cb) if cb > 0 else 0
    h.huffman_bits = hb
    h.meta_w = mw
    h.meta_img = meta.copy()
    h.groups = gs.copy()
    return h^


def tile_hdr(cb: Int, hb: Int, gi: Int, gs: List[HuffmanGroup]) -> StreamHeader:
    var meta = List[UInt32]()
    if hb > 0:
        meta.append(px(0, gi, 0, 255))
    return mk_hdr(cb, hb, 1 if hb > 0 else 0, meta, gs)


def decode_ref(mut br: BitReader, w: Int, n: Int, h: StreamHeader, mut out: List[UInt32]) raises:
    var cache = List[UInt32](length=h.cache_size, fill=0)
    var dmap = distance_map()
    var pos = 0
    while pos < n:
        var gi = 0
        if h.huffman_bits != 0:
            var tx = (pos % w) >> h.huffman_bits
            var ty = (pos // w) >> h.huffman_bits
            gi = meta_group(h.meta_img[ty * h.meta_w + tx])
        if gi >= len(h.groups):
            raise Error("InvalidBitstream")
        var g = h.groups[gi].copy()
        var code = g.decode(g.green, br)
        if code < NUM_LITERAL_CODES:
            var r = g.decode(g.red, br)
            var b = g.decode(g.blue, br)
            var a = g.decode(g.alpha, br)
            var p = px(r, code, b, a)
            out[pos] = p
            if h.cache_bits > 0:
                cache[hash_rgba(p, h.cache_bits)] = p
            pos += 1
        elif code < NUM_LITERAL_CODES + NUM_LENGTH_CODES:
            var length = read_copy_value(code - NUM_LITERAL_CODES, br)
            var dist_sym = g.decode(g.dist, br)
            var dist = plane_code_to_distance(dmap, w, read_copy_value(dist_sym, br))
            if dist == 0 or dist > pos or length > n - pos:
                raise Error("InvalidBitstream")
            var src = pos - dist
            for _ in range(length):
                var p = out[src]
                out[pos] = p
                if h.cache_bits > 0:
                    cache[hash_rgba(p, h.cache_bits)] = p
                src += 1
                pos += 1
        else:
            var key = code - NUM_LITERAL_CODES - NUM_LENGTH_CODES
            if key >= len(cache):
                raise Error("InvalidBitstream")
            out[pos] = cache[key]
            pos += 1


def run_dec(data: List[UInt8], w: Int, n: Int, h: StreamHeader, mut out: List[UInt32]) -> String:
    var br = BitReader(data.copy())
    try:
        decode_image_stream(br, w, n, h, out, DecodeLimits.default())
    except e:
        return String(e)
    return String("OK")


def assert_eq_ref(data: List[UInt8], w: Int, n: Int, h: StreamHeader, label: String = "") raises:
    var br_r = BitReader(data.copy())
    var exp = List[UInt32](length=n, fill=0)
    var exp_err = String("OK")
    try:
        decode_ref(br_r, w, n, h, exp)
    except e:
        exp_err = String(e)
    var got = List[UInt32](length=n, fill=0)
    var br_v = BitReader(data.copy())
    var got_err = String("OK")
    try:
        decode_image_stream(br_v, w, n, h, got, DecodeLimits.default())
    except e:
        got_err = String(e)
    assert_equal(got_err, exp_err, label)
    assert_equal(br_v.remaining_bits(), br_r.remaining_bits(), label + " remaining_bits")
    if exp_err == "OK":
        assert_true(got == exp, label + " pixels")


def encode_copy(val: Int) -> List[Int]:
    if val <= 4:
        return [val - 1, 0, 0]
    var v = val - 1
    var eb = 0
    while (v >> (eb + 1)) != 0:
        eb += 1
    eb -= 1
    return [2 * eb + 2 + ((v >> eb) & 1), v & ((1 << eb) - 1), eb]


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> Int:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return Int(x & 0x7FFFFFFFFFFFFFFF)


def pick_sym(v: List[Int], mut rng: Rng) -> Int:
    return v[rng.next() % len(v)]


def imin(a: Int, b: Int) -> Int:
    return a if a < b else b


def test_multi_group_tiles_match_reference_across_bits_and_caches() raises:
    var vals = List[Int]()
    for v in range(1, 4097):
        vals.append(v)
    for v in range(1048500, 1048577):
        vals.append(v)
    for val in vals:
        var ec = encode_copy(val)
        var bw = BitWriter()
        bw.write(ec[1], ec[2])
        var br = BitReader(bw.finish())
        assert_equal(read_copy_value(ec[0], br), val)

    var dsyms = List[Int]()
    for i in range(32):
        dsyms.append(i)
    var d_lens = uniform_lens(40, dsyms, 5)
    var d_codes = canonical_codes(d_lens)
    var dmap = distance_map()
    var rng = Rng(0x9E3779B97F4A7C15)
    var cfgs: List[List[Int]] = [[0, 13, 7], [2, 11, 7], [3, 19, 11], [5, 37, 34], [9, 515, 2]]
    for cfg in cfgs:
        var hb = cfg[0]
        var wu = cfg[1]
        var hu = cfg[2]
        var mw = 0
        var mh = 0
        var ng = 1
        if hb != 0:
            mw = (wu + (1 << hb) - 1) >> hb
            mh = (hu + (1 << hb) - 1) >> hb
            ng = 2 if hb == 9 else 4
        for cb in [0, 1, 7, 11]:
            var csize = (1 << cb) if cb > 0 else 0
            var groups = List[HuffmanGroup]()
            var p_gc = List[List[Int]]()
            var p_cc = List[List[Int]]()
            var p_lits = List[List[Int]]()
            var p_chs = List[List[Int]]()
            var p_cs = List[List[Int]]()
            for gi in range(ng):
                var cs = List[Int]()
                if cb == 1:
                    cs = [280, 281]
                elif cb > 1:
                    cs = [280, 281, 280 + csize // 2, 280 + csize - 1]
                var lits = List[Int]()
                for k in range(8 - len(cs)):
                    lits.append((gi * 17 + k * 29) & 0xFF)
                var gs = lits.copy()
                for s in range(256, 280):
                    gs.append(s)
                for s in cs:
                    gs.append(s)
                var gl = uniform_lens(280 + csize, gs, 5)
                var chs = List[Int]()
                for k in range(4):
                    chs.append((gi * 31 + k * 53) & 0xFF)
                var cl = uniform_lens(256, chs, 2)
                groups.append(read_group(gl, cl, cl, cl, d_lens))
                p_gc.append(canonical_codes(gl))
                p_cc.append(canonical_codes(cl))
                p_lits.append(lits^)
                p_chs.append(chs^)
                p_cs.append(cs^)
            var meta = List[UInt32]()
            for i in range(mw * mh):
                var gi = (rng.next() ^ i) % ng
                meta.append(px(gi >> 8, gi, 0, 255))
            var npx = wu * hu
            var bw = BitWriter()
            var pos = 0
            while pos < npx:
                var gi = 0
                if hb != 0:
                    gi = meta_group(meta[((pos // wu) >> hb) * mw + ((pos % wu) >> hb)])
                var pick = rng.next() % 10
                if pos > 0 and pick < 5:
                    var length = 1 + rng.next() % imin(imin(npx - pos, wu * 2 + 17), 4096)
                    var cand: Int
                    if pick == 0:
                        cand = 2
                    elif pick == 1:
                        cand = 1
                    elif pick == 2:
                        cand = pos + 120
                    elif pick == 3:
                        cand = 1 + rng.next() % imin(pos, 7) + 120
                    else:
                        cand = 1 + rng.next() % pos + 120
                    var plane = cand if plane_code_to_distance(dmap, wu, cand) <= pos else 2
                    var lc = encode_copy(length)
                    var dc = encode_copy(plane)
                    sym(bw, p_gc[gi], 256 + lc[0])
                    bw.write(lc[1], lc[2])
                    sym(bw, d_codes, dc[0])
                    bw.write(dc[1], dc[2])
                    pos += length
                elif cb > 0 and pick == 5:
                    sym(bw, p_gc[gi], pick_sym(p_cs[gi], rng))
                    pos += 1
                else:
                    var r = pick_sym(p_chs[gi], rng)
                    var g = pick_sym(p_lits[gi], rng)
                    var b = pick_sym(p_chs[gi], rng)
                    var a = pick_sym(p_chs[gi], rng)
                    lit(bw, p_gc[gi], p_cc[gi], r, g, b, a)
                    pos += 1
            var raw = bw.finish()
            var hdr = mk_hdr(cb, hb, mw, meta, groups)
            var label = String("hb=") + String(hb) + " cb=" + String(cb)
            assert_eq_ref(raw, wu, npx, hdr, label)
            assert_eq_ref(padded(raw, 20, 0xA5), wu, npx, hdr, label + " padded")
            if cb == 1 and (hb == 0 or hb == 2):
                for drop in range(imin(24, len(raw)) + 1):
                    assert_eq_ref(prefix_of(raw, len(raw) - drop), wu, npx, hdr, label + " drop")


def test_max_bit_budget_and_tail_truncations_match_reference() raises:
    var gs: List[Int] = [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 256, 259, 262, 270, 200, 279]
    var cs: List[Int] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 150, 250]
    var ds: List[Int] = [0, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 4, 1, 39]
    var gl = skewed_lens(280, gs)
    var cl = skewed_lens(256, cs)
    var dl = skewed_lens(40, ds)
    var gc = canonical_codes(gl)
    var cc = canonical_codes(cl)
    var dc = canonical_codes(dl)
    var grp = read_group(gl, cl, cl, cl, dl)
    assert_equal(grp.literal_max_bits, 60)
    assert_equal(grp.green.max_bits, 15)
    assert_equal(grp.dist.max_bits, 15)
    var bw = BitWriter()
    for i in range(24):
        if i > 0 and i % 5 == 0:
            sym(bw, gc, 259)
            sym(bw, dc, 1)
        else:
            lit(bw, gc, cc, 250, 200, 150, 250)
    var raw = bw.finish()
    var one_g: List[HuffmanGroup] = [grp.copy()]
    var hs = tile_hdr(0, 0, 0, one_g)
    var meta: List[UInt32] = [px(0, 0, 0, 255), px(0, 1, 0, 255), px(0, 1, 0, 255), px(0, 0, 0, 255)]
    var two_g: List[HuffmanGroup] = [grp.copy(), grp.copy()]
    var hm = mk_hdr(0, 2, 2, meta, two_g)
    for drop in range(imin(24, len(raw)) + 1):
        assert_eq_ref(prefix_of(raw, len(raw) - drop), 6, 36, hs)
        assert_eq_ref(prefix_of(raw, len(raw) - drop), 6, 36, hm)
    var pads: List[Int] = [0, FAST_TAIL_BYTES - 1, FAST_TAIL_BYTES, FAST_TAIL_BYTES + 1, 24]
    for pad in pads:
        var p = padded(raw, pad, 0xFF)
        assert_eq_ref(p, 6, 36, hs)
        assert_eq_ref(p, 6, 36, hm)
    for prefix in [0, 1, 7]:
        var b58 = BitWriter()
        for _ in range(prefix):
            lit(b58, gc, cc, 1, 10, 1, 1)
        sym(b58, gc, 279)
        b58.write(0x2A5, 10)
        sym(b58, dc, 39)
        b58.write(0x15A5A, 18)
        var full = padded(b58.finish(), FAST_TAIL_BYTES + 8, 0x33)
        for n in range(FAST_TAIL_BYTES + 9):
            assert_eq_ref(prefix_of(full, n), 8, 64, hs)
            assert_eq_ref(prefix_of(full, n), 8, 64, hm)

    var target = 246 * 4096 + 2
    var bv = BitWriter()
    lit(bv, gc, cc, 250, 200, 150, 250)
    lit(bv, gc, cc, 1, 10, 1, 1)
    for _ in range(246):
        sym(bv, gc, 279)
        bv.write(1023, 10)
        sym(bv, dc, 1)
    sym(bv, gc, 279)
    bv.write(0, 10)
    sym(bv, dc, 39)
    bv.write(0x36079, 18)
    var vout = List[UInt32](length=target + 3073, fill=0)
    assert_equal(run_dec(padded(bv.finish(), 20, 0), 2048, target + 3073, hs, vout), "OK")
    assert_equal(vout[target], px(250, 200, 150, 250))
    assert_equal(vout[target + 1], px(1, 10, 1, 1))


def test_backref_errors_invalid_group_and_end_to_end_payload() raises:
    var gl = skewed_lens(280, [10, 256, 257])
    var cl = skewed_lens(256, [1, 2])
    var dl = skewed_lens(40, [1, 4])
    var gc = canonical_codes(gl)
    var cc = canonical_codes(cl)
    var dc = canonical_codes(dl)
    var grp = read_group(gl, cl, cl, cl, dl)
    var cases = List[List[UInt8]]()
    for k in range(3):
        var bw = BitWriter()
        lit(bw, gc, cc, 1, 10, 1, 2)
        if k == 0:
            sym(bw, gc, 256)
            sym(bw, dc, 1)
        elif k == 1:
            sym(bw, gc, 256)
            sym(bw, dc, 4)
            bw.write(1, 1)
        else:
            sym(bw, gc, 257)
            sym(bw, dc, 1)
        cases.append(bw.finish())
    var one_g: List[HuffmanGroup] = [grp.copy()]
    for hb in [0, 2]:
        var hdr = tile_hdr(0, hb, 0, one_g)
        for pad in [0, 20]:
            for src in cases:
                assert_eq_ref(padded(src, pad, 0), 4, 2, hdr)
    var over = read_group(uniform_lens(281, [280], 1), cl, cl, cl, dl)
    var over_g: List[HuffmanGroup] = [over^]
    var bads: List[StreamHeader] = [
        tile_hdr(0, 2, 1, one_g),
        tile_hdr(0, 0, 0, List[HuffmanGroup]()),
        tile_hdr(0, 0, 0, over_g),
    ]
    for pad in [0, 20]:
        var buf = List[UInt8](length=4 + pad, fill=0)
        for h in bads:
            var o = List[UInt32](length=1, fill=0)
            assert_equal(run_dec(buf, 4, 1, h, o), "InvalidBitstream")
    var o0 = List[UInt32]()
    assert_equal(run_dec(List[UInt8](length=20, fill=0), 4, 0, tile_hdr(0, 2, 0, one_g), o0), "OK")

    var ep = BitWriter()
    ep.write((1 << 1) | (2 << 2) | (1 << 6), 11)
    simple(ep, 0, 1)
    for s in [0, 0, 255, 0]:
        simple(ep, s)
    ep.write(0b10, 2)
    var g0l = skewed_lens(284, [10, 259])
    var g0c = canonical_codes(g0l)
    normal(ep, g0l)
    for s in [2, 20, 255, 1, 99, 8, 9, 255, 1]:
        simple(ep, s)
    for s in [10, 10, 259]:
        sym(ep, g0c, s)
    var eb = padded(ep.finish(), 20, 0)
    var exp = rgba_repeat([2, 10, 20, 255], 6)
    extend(exp, rgba_repeat([8, 99, 9, 255], 2))
    assert_true(decode_both(eb, 8, 1) == exp)


def test_copy_cached_bulk_and_cache_hit_no_reinsert() raises:
    var dmap = distance_map()
    for cb in [1, 2, 7]:
        var csize = 1 << cb
        for dist in range(1, 17):
            for length in range(0, 37):
                var pos = dist + 3
                var total = pos + length + 1
                var rpx = List[UInt32](length=total, fill=0)
                for i in range(pos):
                    rpx[i] = px(i * 19, i * 37, i * 73, i * 97)
                rpx[total - 1] = px(0x5A, 0xA5, 0x3C, 0xC3)
                var vpx = rpx.copy()
                var rc = List[UInt32](length=csize, fill=0)
                var vc = List[UInt32](length=csize, fill=0)
                for i in range(length):
                    rpx[pos + i] = rpx[pos - dist + i]
                    rc[hash_rgba(rpx[pos + i], cb)] = rpx[pos + i]
                write_backref(dmap, 1000, total, pos, length, dist + 120, vpx, vc, cb)
                assert_true(vpx == rpx)
                assert_true(vc == rc)

    assert_equal(hash_rgba(px(2, 10, 20, 255), 2), 0)
    var gl = skewed_lens(284, [10, 280, 281])
    var grp = read_group(
        gl, uniform_lens(256, [2], 1), uniform_lens(256, [20], 1), uniform_lens(256, [255], 1), uniform_lens(40, [1], 1)
    )
    var gc = canonical_codes(gl)
    var bw = BitWriter()
    for s in [10, 281, 280]:
        sym(bw, gc, s)
    var raw = padded(bw.finish(), 20, 0)
    var one_g: List[HuffmanGroup] = [grp^]
    for hb in [0, 2]:
        var hdr = tile_hdr(2, hb, 0, one_g)
        assert_eq_ref(raw, 4, 3, hdr)
        var o = List[UInt32](length=3, fill=0)
        assert_equal(run_dec(raw, 4, 3, hdr, o), "OK")
        assert_true(o == [px(2, 10, 20, 255), 0, px(2, 10, 20, 255)])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
