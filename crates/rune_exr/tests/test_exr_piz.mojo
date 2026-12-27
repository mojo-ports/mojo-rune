# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/piz_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for PIZ reverse-LUT bitmap scanning, HufBitReader, and huf_decode boundaries."""

from std.testing import assert_equal, assert_true, assert_raises, TestSuite
from rune_exr.exr_error import ISIZE_MAX
from rune_exr.exr_piz import (
    HUF_DECBITS,
    HUF_DECSIZE,
    HufBitReader,
    LongCode,
    SPECIAL_BIT,
    huf_build_dec_table,
    huf_canonical_code_table,
    huf_decode,
    reverse_lut_from_bitmap_window,
    wav2_decode,
)


def lcg(mut state: UInt64) -> UInt64:
    state = state * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407
    return state


def ref_reverse_lut(bitmap: List[UInt8]) -> List[UInt16]:
    var out = List[UInt16]()
    for i in range(1 << 16):
        if i == 0 or (Int(bitmap[i >> 3]) & (1 << (i & 7))) != 0:
            out.append(UInt16(i))
    return out^


def full_reverse_lut(bitmap: List[UInt8], mut lut: List[UInt16]) -> Int:
    return reverse_lut_from_bitmap_window(0, bitmap, 0, len(bitmap), lut)


def assert_lut_matches(bitmap: List[UInt8]) raises:
    var lut = List[UInt16](length=1 << 16, fill=0xBEEF)
    var max_val = full_reverse_lut(bitmap, lut)
    var expected = ref_reverse_lut(bitmap)
    assert_equal(max_val + 1, len(expected))
    for i in range(len(expected)):
        assert_equal(lut[i], expected[i], "lut index " + String(i))


def zeros(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=0)


def test_reverse_lut_from_bitmap_edge_and_random_patterns() raises:
    assert_lut_matches(zeros(8192))

    var only_zero = zeros(8192)
    only_zero[0] = 1
    assert_lut_matches(only_zero)

    assert_lut_matches(List[UInt8](length=8192, fill=0xFF))

    var alt = zeros(8192)
    for i in range(8192):
        alt[i] = 0xAA if i % 2 == 0 else 0x55
    assert_lut_matches(alt)

    var singles: List[Int] = [0, 1, 7, 8, 63, 64, 127, 128, 32_767, 32_768, 65_534, 65_535]
    for bit in singles:
        var bm = zeros(8192)
        bm[bit >> 3] |= UInt8(1 << (bit & 7))
        assert_lut_matches(bm)

    var seed = UInt64(0x1234_5678_9ABC_DEF0)
    var masks: List[UInt8] = [0x01, 0x0F, 0x33, 0xFF]
    for mask in masks:
        var bm = zeros(8192)
        for i in range(8192):
            bm[i] = UInt8(lcg(seed) >> 56) & mask
        assert_lut_matches(bm)


def assert_reader_invariant(reader: HufBitReader) raises:
    var lc = reader.bit_count()
    assert_true(lc <= 63, "lc exceeded 63: " + String(lc))
    var low_mask = ~UInt64(0) if lc == 0 else (UInt64(1) << UInt64(64 - lc)) - 1
    assert_equal(reader.bits_buf() & low_mask, UInt64(0), "dirty low bits at lc=" + String(lc))


def test_huf_bit_reader_boundaries_and_padding_bits() raises:
    var empty = List[UInt8]()
    var reader0 = HufBitReader(0, 0, 0)
    reader0.refill(empty)
    assert_reader_invariant(reader0)
    assert_equal(reader0.bit_count(), 0)
    assert_equal(reader0.byte_offset(), 0)

    var seed = UInt64(0xDEAD_BEEF_CAFE_BABE)
    var sizes: List[Int] = [1, 7, 8, 9, 14, 15, 55, 56, 57, 63, 64, 65, 127, 128, 129, 255]
    for n_bits in sizes:
        var n_bytes = (n_bits + 7) // 8
        var data = zeros(n_bytes)
        for i in range(n_bytes):
            data[i] = UInt8(lcg(seed) >> 56)
        # Pollute ignored low padding bits on the final partial byte.
        var rem = n_bits & 7
        if rem != 0:
            data[n_bytes - 1] |= UInt8((1 << (8 - rem)) - 1)

        var reader = HufBitReader(0, n_bytes, n_bits)
        var cursor = 0
        while cursor < n_bits:
            reader.refill(data)
            assert_reader_invariant(reader)
            var avail = reader.bit_count()
            var remaining = n_bits - cursor
            var need = remaining if remaining < 56 else 56
            assert_true(avail >= need, "n_bits=" + String(n_bits) + " cursor=" + String(cursor))
            var step = 1 + Int((lcg(seed) >> 48) % 56)
            if step > avail:
                step = avail
            var got = reader.bits_buf() >> UInt64(64 - step)
            var want = UInt64(0)
            for k in range(step):
                var idx = cursor + k
                var bit = (Int(data[idx >> 3]) >> (7 - (idx & 7))) & 1
                want = (want << 1) | UInt64(bit)
            assert_equal(got, want, "mismatch at n_bits=" + String(n_bits) + " cursor=" + String(cursor))
            reader.consume(step)
            assert_reader_invariant(reader)
            cursor += step
        assert_equal(reader.bit_count(), 0)
        assert_equal(reader.byte_offset(), n_bytes)


def push_code(mut bits: List[UInt8], code: UInt64, n: Int):
    for k in range(n - 1, -1, -1):
        bits.append(UInt8((code >> UInt64(k)) & 1))


def pack_bits(bits: List[UInt8], pad_noise: UInt8) -> Tuple[List[UInt8], Int]:
    var n_bits = len(bits)
    var n_bytes = (n_bits + 7) // 8
    var out = zeros(n_bytes)
    for i in range(n_bits):
        if bits[i] != 0:
            out[i >> 3] |= UInt8(1 << (7 - (i & 7)))
    var rem = n_bits & 7
    if rem != 0 and n_bytes > 0:
        out[n_bytes - 1] |= pad_noise & UInt8((1 << (8 - rem)) - 1)
    return (out^, n_bits)


def emit_canonical(mut bits: List[UInt8], hcode: List[UInt64], sym: Int):
    var entry = hcode[sym]
    push_code(bits, entry >> 6, Int(entry & 63))


def build_table_from_lengths(lengths: List[UInt64]) raises -> Tuple[List[UInt64], List[UInt64], List[LongCode]]:
    var hcode = lengths.copy()
    var i_m = len(lengths) - 1
    huf_canonical_code_table(hcode, 0, i_m)
    var hdec = List[UInt64](length=HUF_DECSIZE, fill=0)
    var long_counts = List[Int](length=HUF_DECSIZE, fill=0)
    var long_syms = List[LongCode]()
    huf_build_dec_table(hcode, 0, i_m, hdec, long_counts, long_syms, 0, ISIZE_MAX)
    return (hcode^, hdec^, long_syms^)


def build_max_len_58_table() raises -> Tuple[List[UInt64], List[UInt64], List[LongCode]]:
    # 59 symbols with lengths [1, 2, ..., 57, 58, 58] satisfy Kraft sum = 1; symbol 58 is RLC.
    var lengths = List[UInt64]()
    for sym in range(58):
        lengths.append(UInt64(sym + 1))
    lengths.append(58)
    return build_table_from_lengths(lengths)


def huf(
    data: List[UInt8], n_bits: Int, rlc: Int, hdec: List[UInt64], ls: List[LongCode], mut out: List[UInt16]
) raises:
    huf_decode(data, 0, len(data), n_bits, rlc, hdec, ls, out, len(out))


def test_huf_decode_max_len_58_across_alignments_and_errors() raises:
    var t = build_max_len_58_table()
    var hcode = t[0].copy()
    var hdec = t[1].copy()
    var long_syms = t[2].copy()

    for pad in range(65):
        var bits = List[UInt8]()
        for _ in range(pad):
            emit_canonical(bits, hcode, 0)
        emit_canonical(bits, hcode, 57)  # 58-bit literal
        emit_canonical(bits, hcode, 58)  # 58-bit RLC
        push_code(bits, 0, 8)  # zero-length repeat
        emit_canonical(bits, hcode, 56)  # 57-bit literal
        emit_canonical(bits, hcode, 55)  # 56-bit literal
        emit_canonical(bits, hcode, 58)  # 58-bit RLC at EOF
        push_code(bits, 2, 8)

        var packed = pack_bits(bits, 0xFF)
        var data = packed[0].copy()
        var n_bits = packed[1]
        var out = List[UInt16](length=pad + 5, fill=0)
        huf(data, n_bits, 58, hdec, long_syms, out)
        for i in range(pad):
            assert_equal(out[i], 0)
        var tail: List[UInt16] = [57, 56, 55, 55, 55]
        for i in range(5):
            assert_equal(out[pad + i], tail[i])

        if (n_bits & 7) != 0:
            var extra = List[UInt16](length=pad + 5, fill=0)
            with assert_raises(contains="TrailingData"):
                huf(data, n_bits + 1, 58, hdec, long_syms, extra)

    # Truncated 58-bit long code returns InvalidData (matching the reference decoder).
    var long_only = List[UInt8]()
    emit_canonical(long_only, hcode, 57)
    var trunc_bits = List[UInt8]()
    for i in range(57):
        trunc_bits.append(long_only[i])
    var tp = pack_bits(trunc_bits, 0xFF)
    var one = List[UInt16](length=1, fill=0)
    with assert_raises(contains="InvalidData"):
        huf(tp[0], tp[1], 58, hdec, long_syms, one)

    # RLC before any literal, and RLC missing its 8-bit count, both return InvalidData.
    var rlc_first = List[UInt8]()
    emit_canonical(rlc_first, hcode, 58)
    push_code(rlc_first, 1, 8)
    var rf = pack_bits(rlc_first, 0)
    var one2 = List[UInt16](length=1, fill=0)
    with assert_raises(contains="InvalidData"):
        huf(rf[0], rf[1], 58, hdec, long_syms, one2)
    var rlc_short = List[UInt8]()
    emit_canonical(rlc_short, hcode, 0)
    emit_canonical(rlc_short, hcode, 58)
    push_code(rlc_short, 0, 7)
    var rs = pack_bits(rlc_short, 0)
    var two = List[UInt16](length=2, fill=0)
    with assert_raises(contains="InvalidData"):
        huf(rs[0], rs[1], 58, hdec, long_syms, two)

    # Truncated short code returns UnexpectedEof; empty decode table slot returns InvalidData.
    var inc_hdec = List[UInt64](length=HUF_DECSIZE, fill=0)
    for i in range(1 << (HUF_DECBITS - 2)):
        inc_hdec[i] = UInt64(2) << 32  # symbol 0, code 00, len 2
    var no_ls = List[LongCode]()
    var one3 = List[UInt16](length=1, fill=0)
    var d1: List[UInt8] = [0x00]
    with assert_raises(contains="UnexpectedEof"):
        huf_decode(d1, 0, 1, 1, 3, inc_hdec, no_ls, one3, 1)
    var d2: List[UInt8] = [0xFF]
    with assert_raises(contains="InvalidData"):
        huf_decode(d2, 0, 1, 2, 3, inc_hdec, no_ls, one3, 1)
    var d0 = List[UInt8]()
    with assert_raises(contains="UnexpectedEof"):
        huf_decode(d0, 0, 0, 0, 3, inc_hdec, no_ls, one3, 1)
    var empty_out = List[UInt16]()
    huf_decode(d0, 0, 0, 0, 3, inc_hdec, no_ls, empty_out, 0)
    with assert_raises(contains="TrailingData"):
        huf_decode(d1, 0, 1, 0, 3, inc_hdec, no_ls, empty_out, 0)
    with assert_raises(contains="UnexpectedEof"):
        huf_decode(d0, 0, 0, 1, 3, inc_hdec, no_ls, empty_out, 0)


def test_huf_decode_fast_loop_transitions_rlc_long_and_14bit() raises:
    # 4-symbol 2-bit table: symbols 0..=2 are literals, symbol 3 is RLC (SPECIAL_BIT set).
    var t4 = build_table_from_lengths([2, 2, 2, 2])
    var hc4 = t4[0].copy()
    var hd4 = t4[1].copy()
    var ls4 = t4[2].copy()
    var q = 1 << (HUF_DECBITS - 2)
    assert_equal(hd4[0] & SPECIAL_BIT, UInt64(0))
    assert_true(hd4[3 * q] & SPECIAL_BIT != 0)
    for prefix_len in range(1, 8):
        var bits = List[UInt8]()
        var want = List[UInt16]()
        for i in range(prefix_len):
            var s = i % 3
            emit_canonical(bits, hc4, s)
            want.append(UInt16(s))
        emit_canonical(bits, hc4, 3)
        push_code(bits, 5, 8)
        var prev = want[len(want) - 1]
        for _ in range(5):
            want.append(prev)
        for i in range(36):
            var s = (i + 1) % 3
            emit_canonical(bits, hc4, s)
            want.append(UInt16(s))
        var packed = pack_bits(bits, 0xFF)
        var out = List[UInt16](length=len(want), fill=0xBEEF)
        huf(packed[0], packed[1], 3, hd4, ls4, out)
        for i in range(len(want)):
            assert_equal(out[i], want[i], "rlc transition at prefix_len=" + String(prefix_len))

    # Transition from the 4-symbol fast loop into >14-bit LONG_BIT codes at each quad lane.
    var t58 = build_max_len_58_table()
    var hc58 = t58[0].copy()
    var hd58 = t58[1].copy()
    var ls58 = t58[2].copy()
    var long_syms: List[Int] = [14, 28, 57]
    for lane in range(4):
        for long_sym in long_syms:
            var bits = List[UInt8]()
            var want = List[UInt16]()
            for i in range(4 + lane):
                var s = i % 3
                emit_canonical(bits, hc58, s)
                want.append(UInt16(s))
            emit_canonical(bits, hc58, long_sym)
            want.append(UInt16(long_sym))
            for i in range(24):
                var s = (i + 1) % 4
                emit_canonical(bits, hc58, s)
                want.append(UInt16(s))
            var packed = pack_bits(bits, 0xFF)
            var out = List[UInt16](length=len(want), fill=0xBEEF)
            huf(packed[0], packed[1], 58, hd58, ls58, out)
            for i in range(len(want)):
                assert_equal(out[i], want[i], "long_sym=" + String(long_sym) + " lane=" + String(lane))

    # Kraft-sum-1 table with four 14-bit codes (three literals 12..=14 and RLC 15) plus 1..=7-bit tails.
    var lengths14: List[UInt64] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 14, 14, 14]
    var t14 = build_table_from_lengths(lengths14)
    var hc14 = t14[0].copy()
    var hd14 = t14[1].copy()
    var ls14 = t14[2].copy()
    for tail_sym in range(7):
        var bits = List[UInt8]()
        var want = List[UInt16]()
        for i in range(16):
            var s = 12 + (i % 3)
            emit_canonical(bits, hc14, s)
            want.append(UInt16(s))
        emit_canonical(bits, hc14, tail_sym)
        want.append(UInt16(tail_sym))
        var packed = pack_bits(bits, 0xFF)
        assert_equal(packed[1] & 7, tail_sym + 1)
        var out = List[UInt16](length=len(want), fill=0)
        huf(packed[0], packed[1], 15, hd14, ls14, out)
        for i in range(len(want)):
            assert_equal(out[i], want[i], "tail_sym=" + String(tail_sym))
        var out2 = List[UInt16](length=len(want), fill=0)
        with assert_raises(contains="TrailingData"):
            huf(packed[0], packed[1] + 1, 15, hd14, ls14, out2)


def test_huf_decode_synthetic_hdec_corrupt_mid_quad_and_table_collisions() raises:
    var q = 1 << (HUF_DECBITS - 2)
    var syn = List[UInt64](length=HUF_DECSIZE, fill=0)
    for j in range(q):
        syn[j] = (UInt64(2) << 32) | 10
    for j in range(q, 2 * q):
        syn[j] = (UInt64(2) << 32) | 20
    for j in range(2 * q, 3 * q):
        syn[j] = (UInt64(2) << 32) | 3  # RLC = 3 without SPECIAL_BIT
    var no_ls = List[LongCode]()

    for prefix_len in range(8):
        if prefix_len > 0:
            var bits = List[UInt8]()
            var want = List[UInt16]()
            for i in range(prefix_len):
                push_code(bits, UInt64(i & 1), 2)
                want.append(UInt16(10 if (i & 1) == 0 else 20))
            push_code(bits, 2, 2)  # synthetic RLC
            push_code(bits, 3, 8)
            var prev = want[len(want) - 1]
            for _ in range(3):
                want.append(prev)
            for _ in range(32):
                push_code(bits, 0, 2)
                want.append(10)
            var packed = pack_bits(bits, 0xFF)
            var out = List[UInt16](length=len(want), fill=0)
            huf(packed[0], packed[1], 3, syn, no_ls, out)
            for i in range(len(want)):
                assert_equal(out[i], want[i], "synthetic rlc prefix " + String(prefix_len))

        # Corrupt 0 slot mid-quad preserves exact partial output before the failing lane.
        var bad_bits = List[UInt8]()
        var prefix = List[UInt16]()
        for i in range(prefix_len):
            push_code(bad_bits, UInt64(i & 1), 2)
            prefix.append(UInt16(10 if (i & 1) == 0 else 20))
        push_code(bad_bits, 3, 2)
        for _ in range(40):
            push_code(bad_bits, 0, 2)
        var bp = pack_bits(bad_bits, 0)
        var partial = List[UInt16](length=16, fill=0xBEEF)
        with assert_raises(contains="InvalidData"):
            huf(bp[0], bp[1], 3, syn, no_ls, partial)
        for i in range(prefix_len):
            assert_equal(partial[i], prefix[i], "corrupt prefix_len=" + String(prefix_len))
        for i in range(prefix_len, 16):
            assert_equal(partial[i], 0xBEEF)

    # Synthetic symbol exceeding u16::MAX without SPECIAL_BIT returns InvalidData mid-quad.
    for j in range(3 * q, HUF_DECSIZE):
        syn[j] = (UInt64(2) << 32) | UInt64(65536)
    var bits = List[UInt8]()
    for _ in range(5):
        push_code(bits, 0, 2)
    push_code(bits, 3, 2)
    for _ in range(40):
        push_code(bits, 0, 2)
    var bp = pack_bits(bits, 0)
    var out = List[UInt16](length=16, fill=0xBEEF)
    with assert_raises(contains="InvalidData"):
        huf(bp[0], bp[1], 3, syn, no_ls, out)
    for i in range(5):
        assert_equal(out[i], 10)
    for i in range(5, 16):
        assert_equal(out[i], 0xBEEF)

    # Shorter code spanning an occupied slot at start + 1 (short or long) must fail.
    var hdec = List[UInt64](length=HUF_DECSIZE, fill=0)
    var lc = List[Int](length=HUF_DECSIZE, fill=0)
    var ls = List[LongCode]()
    var short_collide: List[UInt64] = [14 | (1 << 6), 13]
    with assert_raises(contains="InvalidData"):
        huf_build_dec_table(short_collide, 0, 1, hdec, lc, ls, 0, ISIZE_MAX)
    var long_collide: List[UInt64] = [15 | (3 << 6), 13]
    with assert_raises(contains="InvalidData"):
        huf_build_dec_table(long_collide, 0, 1, hdec, lc, ls, 0, ISIZE_MAX)


def test_huf_decode_short_buffers_and_small_outputs() raises:
    var t = build_table_from_lengths([1, 2, 2])
    var hc = t[0].copy()
    var hd = t[1].copy()
    var ls = t[2].copy()
    # full_bytes < 8 and >= 8 with 1..=7-bit remainders and short output lengths 1..=48.
    for count in range(1, 49):
        var bits = List[UInt8]()
        var want = List[UInt16]()
        for i in range(count):
            var s = 1 if (i % 3) != 0 else 0
            emit_canonical(bits, hc, s)
            want.append(UInt16(s))
        var packed = pack_bits(bits, 0xFF)
        var out = List[UInt16](length=count, fill=0)
        huf(packed[0], packed[1], 2, hd, ls, out)
        for i in range(count):
            assert_equal(out[i], want[i], "short decode count=" + String(count))
    var long_data = List[UInt8](length=10, fill=0xFF)
    for out_len in range(1, 4):
        var out = List[UInt16](length=out_len, fill=0)
        with assert_raises(contains="TrailingData"):
            huf_decode(long_data, 0, 10, 80, 2, hd, ls, out, out_len)


def test_reverse_lut_from_bitmap_window_matches_full_scan() raises:
    # check(min_nz, slice): the bitmap is zero outside `slice` at byte offset `min_nz`.
    def check(min_nz: Int, slice: List[UInt8]) raises:
        var full = zeros(8192)
        for i in range(len(slice)):
            full[min_nz + i] = slice[i]
        var expected = ref_reverse_lut(full)
        var lut = List[UInt16](length=1 << 16, fill=0xBEEF)
        var max_val = reverse_lut_from_bitmap_window(min_nz, slice, 0, len(slice), lut)
        assert_equal(max_val + 1, len(expected), "min_nz=" + String(min_nz) + " len=" + String(len(slice)))
        for i in range(len(expected)):
            assert_equal(lut[i], expected[i])
        if len(expected) < len(lut):
            assert_equal(lut[len(expected)], 0xBEEF)

    check(0, List[UInt8]())
    check(0, [0x00])
    check(0, [0x01])
    check(0, [0x03])
    check(0, [0x00, 0x80])
    check(0, List[UInt8](length=7, fill=0xFF))
    check(0, List[UInt8](length=8, fill=0xFF))
    check(0, List[UInt8](length=9, fill=0xFE))
    check(5, List[UInt8]())
    check(1, [0x01])
    check(7, [0x81, 0x42, 0x24])
    check(8183, List[UInt8](length=9, fill=0xFF))
    check(8184, List[UInt8](length=8, fill=0xFF))
    check(8191, [0x80])
    check(4095, List[UInt8](length=17, fill=0x00))

    var seed = UInt64(0x9E37_79B9_7F4A_7C15)
    for _ in range(64):
        var a = Int(lcg(seed) >> 51)  # 0..8192
        var b = Int(lcg(seed) >> 51)
        var min_nz = a if a <= b else b
        var max_nz = b if a <= b else a
        var n = max_nz - min_nz + 1
        if n > 33:
            n = 33
        var slice = zeros(n)
        for i in range(n):
            slice[i] = UInt8(lcg(seed) >> 56)
        check(min_nz, slice)


def test_wav2_decode_ox1_matches_ox2_even_and_odd() raises:
    var seed = UInt64(0xCAFE_F00D_1234_5678)
    var dims: List[Int] = [1, 2, 3, 4, 5, 7, 8, 9, 16, 17, 33]
    var maxes: List[Int] = [16_383, 16_384]
    for nx in dims:
        for ny in dims:
            var src = List[UInt16]()
            for _ in range(nx * ny):
                src.append(UInt16(lcg(seed) >> 48))
            for max_val in maxes:
                var plain = src.copy()
                wav2_decode(plain, 0, nx, 1, ny, nx, max_val)

                var inter = List[UInt16](length=nx * ny * 2, fill=0xA55A)
                for i in range(nx * ny):
                    inter[i * 2] = src[i]
                wav2_decode(inter, 0, nx, 2, ny, nx * 2, max_val)
                for i in range(nx * ny):
                    assert_equal(plain[i], inter[i * 2], "nx=" + String(nx) + " ny=" + String(ny) + " i=" + String(i))
                    assert_equal(inter[i * 2 + 1], 0xA55A)

                var padded = List[UInt16](length=nx * ny + 10, fill=0x5AA5)
                for i in range(nx * ny):
                    padded[5 + i] = src[i]
                wav2_decode(padded, 5, nx, 1, ny, nx, max_val)
                for i in range(nx * ny):
                    assert_equal(padded[5 + i], plain[i])
                for i in range(5):
                    assert_equal(padded[i], 0x5AA5)
                for i in range(5 + nx * ny, len(padded)):
                    assert_equal(padded[i], 0x5AA5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
