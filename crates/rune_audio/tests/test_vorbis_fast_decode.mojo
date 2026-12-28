# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/fast_decode_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis fast-decode tests (part 153.24): the four tests of `vorbis/fast_decode_tests.rs`.

Deviations from upstream:
- No `ByteBudget`: the port does not model memory accounting. The budget-only assertions
  (`ByteBudget` limits, `needed`/`used` counters) and the full-decoder budget sweep
  (`VorbisDecoder::from_headers_with_limit`) are not ported; every decode and table-kind assertion
  is kept.
- The Floor 1 `i128` reference uses `Int` (64-bit). The inputs that overflow 64-bit intermediates
  (`i64::MIN`/`i64::MAX` endpoints and `usize::MAX` widths) are not ported.
- `render_line` (assign) is checked as `render_line_mul` applied to 1.0, which yields the same bits.
- Float comparisons are bit-exact (`bitcast` to UInt32).
"""

from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_audio.vorbis.bits import BitReader, float32_unpack, ilog, lookup1_values
from rune_audio.vorbis.codebook import (
    MAX_CODEBOOK_ENTRIES,
    MAX_CODEBOOK_MULTIPLICANDS,
    decode_vq_add,
    huffman_decode,
    huffman_from_lengths,
    parse_codebook,
)
from rune_audio.vorbis.floor import floor1_synthesize_and_mul, parse_floor1, render_line_mul
from rune_audio.vorbis.shared_types_153_22 import (
    MAX_FLOOR1_VALUES,
    VQ_DENSE,
    VQ_EXPLICIT,
    VQ_IMPLICIT,
    Codebook,
    HuffTree,
)
from rune_audio.vorbis.tables import floor1_fromdb_inverse


struct XorShift64(Copyable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next_u64(mut self) -> UInt64:
        var x = self.state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.state = x
        return x


struct LsbWriter(Copyable):
    var buf: List[UInt8]
    var cur: Int
    var used: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.cur = 0
        self.used = 0

    def write(mut self, val: Int, bits: Int):
        for shift in range(bits):
            if ((val >> shift) & 1) != 0:
                self.cur |= 1 << self.used
            self.used += 1
            if self.used == 8:
                self.buf.append(UInt8(self.cur))
                self.cur = 0
                self.used = 0

    def finish(mut self) -> List[UInt8]:
        if self.used > 0:
            self.buf.append(UInt8(self.cur))
        return self.buf.copy()


def pack_vorbis_f32(neg: Bool, mant: Int, exp: Int) -> Int:
    var sign = 1 if neg else 0
    return (sign << 31) | ((exp & 0x3FF) << 21) | (mant & 0x1FFFFF)


def bits32(x: Float32) -> Int:
    return Int(bitcast[DType.uint32](x))


def assert_bits_eq(got: List[Float32], exp: List[Float32]) raises:
    assert_equal(len(got), len(exp))
    for i in range(len(got)):
        assert_equal(bits32(got[i]), bits32(exp[i]))


def write_vq_tail(
    mut bw: LsbWriter,
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
):
    bw.write(lookup_type, 4)
    bw.write(min_raw, 32)
    bw.write(delta_raw, 32)
    bw.write(value_bits - 1, 4)
    bw.write(1 if sequence_p else 0, 1)
    for m in mults:
        bw.write(m, value_bits)


def encode_uniform_vq_codebook(
    dims: Int,
    entries_exp: Int,
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
) -> List[UInt8]:
    var entries = 1 << entries_exp
    var bw = LsbWriter()
    bw.write(0x564342, 24)
    bw.write(dims, 16)
    bw.write(entries, 24)
    bw.write(1, 1)  # ordered
    bw.write(max(entries_exp, 1) - 1, 5)
    bw.write(entries, ilog(entries))
    write_vq_tail(bw, lookup_type, min_raw, delta_raw, value_bits, sequence_p, mults)
    return bw.finish()


def encode_sparse_four_vq_codebook(
    dims: Int,
    entries: Int,
    active: List[Int],
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write(0x564342, 24)
    bw.write(dims, 16)
    bw.write(entries, 24)
    bw.write(0, 1)  # unordered
    bw.write(1, 1)  # sparse
    for idx in range(entries):
        if idx in active:
            bw.write(1, 1)
            bw.write(1, 5)  # length 2
        else:
            bw.write(0, 1)
    write_vq_tail(bw, lookup_type, min_raw, delta_raw, value_bits, sequence_p, mults)
    return bw.finish()


def parse_book(var bytes: List[UInt8]) raises -> Codebook:
    var br = BitReader(bytes^, 0)
    var rem_e = MAX_CODEBOOK_ENTRIES
    var rem_m = MAX_CODEBOOK_MULTIPLICANDS
    return parse_codebook(br, rem_e, rem_m)


def scalar_vq_add_ref(
    lookup_type: Int,
    dims: Int,
    minimum: Float32,
    delta: Float32,
    sequence_p: Bool,
    mults: List[Int],
    entry: Int,
    mut dst: List[Float32],
    count: Int,
    stride: Int,
) raises:
    """Scalar reference for one VQ vector, added into `dst` at `k * stride`."""
    var n = min(count, dims)
    var last = Float32(0.0)
    var idx = entry
    var lv = len(mults)
    for k in range(n):
        var raw: Int
        if lookup_type == 1:
            raw = mults[idx % lv]
            idx //= lv
        else:
            raw = mults[entry * dims + k]
        var val = Float32(raw) * delta + minimum + last
        if sequence_p:
            last = val
        var pos = k * stride
        if pos < len(dst):
            dst[pos] += val


def test_dense_vq_matches_scalar_reference_bit_for_bit() raises:
    var rng = XorShift64(UInt64(0x9E3779B97F4A7C15))
    var min_raws: List[Int] = [pack_vorbis_f32(True, 13, 785), pack_vorbis_f32(False, 0, 0), pack_vorbis_f32(True, 123457, 780)]
    var delta_raws: List[Int] = [pack_vorbis_f32(False, 7, 784), pack_vorbis_f32(True, 0, 0), pack_vorbis_f32(True, 19301, 777)]
    var payload = LsbWriter()
    for e in range(16):
        var shift = 3
        while shift >= 0:
            payload.write((e >> shift) & 1, 1)
            shift -= 1
    var pkt = payload.finish()
    for lookup_type in [1, 2]:
        var lv = lookup1_values(16, 4) if lookup_type == 1 else 64
        for pi in range(len(min_raws)):
            var min_raw = min_raws[pi]
            var delta_raw = delta_raws[pi]
            var min_f = float32_unpack(min_raw)
            var delta_f = float32_unpack(delta_raw)
            for sequence_p in [False, True]:
                var mults = List[Int]()
                for _ in range(lv):
                    mults.append(Int(rng.next_u64() & 0x3FF))
                var book = parse_book(
                    encode_uniform_vq_codebook(4, 4, lookup_type, min_raw, delta_raw, 10, sequence_p, mults)
                )
                assert_equal(book.vq_kind, VQ_DENSE)
                for stride in range(4):
                    for count in [0, 1, 2, 3, 4]:
                        for dst_len in [0, 2, 16]:
                            var br = BitReader(pkt.copy(), 0)
                            for e in range(16):
                                var seed = Float32(0.125) if e % 2 == 0 else Float32(-0.375)
                                var got = List[Float32]()
                                var exp = List[Float32]()
                                for _ in range(dst_len):
                                    got.append(seed)
                                    exp.append(seed)
                                assert_true(decode_vq_add(book, br, got, 0, dst_len, count, stride))
                                scalar_vq_add_ref(
                                    lookup_type, 4, min_f, delta_f, sequence_p, mults, e, exp, count, stride
                                )
                                assert_bits_eq(got, exp)
                            var empty = List[Float32]()
                            assert_false(decode_vq_add(book, br, empty, 0, 0, 1, 1))


def test_vq_cap_and_decode_kinds_match_scalar_reference() raises:
    var rng = XorShift64(UInt64(0xD1B54A32D192ED03))
    var min_raw = pack_vorbis_f32(True, 17, 783)
    var delta_raw = pack_vorbis_f32(False, 29, 781)
    var min_f = float32_unpack(min_raw)
    var delta_f = float32_unpack(delta_raw)

    # Exact cap: 4096 * 4 = 16_384 floats -> Dense (1).
    var mults_cap = List[Int]()
    for i in range(8):
        mults_cap.append(i * 37 + 5)
    var book_cap = parse_book(encode_uniform_vq_codebook(4, 12, 1, min_raw, delta_raw, 12, True, mults_cap))
    assert_equal(book_cap.vq_kind, VQ_DENSE)

    # One float over cap: 3277 * 5 = 16_385 floats -> Implicit (2) / Explicit (3).
    # Canonical 2-bit codewords 00, 01, 10, 11 packed LSB-first -> 0b11_01_10_00.
    var active: List[Int] = [0, 13, 1024, 3276]
    var mults_over: List[Int] = [11, 42, 7, 199, 3]
    var exp_mults = List[Int]()
    for i in range(16385):
        exp_mults.append(i & 1)
    var pkt: List[UInt8] = [UInt8(0xD8)]
    for case_i in range(2):
        var lt = 1 if case_i == 0 else 2
        var vb = 8 if case_i == 0 else 1
        var kind = VQ_IMPLICIT if case_i == 0 else VQ_EXPLICIT
        var mults = mults_over.copy() if case_i == 0 else exp_mults.copy()
        for sequence_p in [False, True]:
            var over = parse_book(
                encode_sparse_four_vq_codebook(5, 3277, active, lt, min_raw, delta_raw, vb, sequence_p, mults)
            )
            assert_equal(over.vq_kind, kind)
            for stride in [1, 2]:
                var br = BitReader(pkt.copy(), 0)
                for entry in active:
                    var got = List[Float32]()
                    var exp = List[Float32]()
                    for _ in range(12):
                        got.append(0.25)
                        exp.append(0.25)
                    assert_true(decode_vq_add(over, br, got, 0, 12, 5, stride))
                    scalar_vq_add_ref(lt, 5, min_f, delta_f, sequence_p, mults, entry, exp, 5, stride)
                    assert_bits_eq(got, exp)

    # 1-D Implicit and Explicit (256 * 1 floats) stream into a 1-element destination.
    var mults_256 = List[Int]()
    for _ in range(256):
        mults_256.append(Int(rng.next_u64() & 0xFF))
    var probe: List[UInt8] = [UInt8(0xA5), UInt8(0x3C), UInt8(0x00), UInt8(0xFF)]
    for lt in [1, 2]:
        for sequence_p in [False, True]:
            var book = parse_book(
                encode_uniform_vq_codebook(1, 8, lt, min_raw, delta_raw, 8, sequence_p, mults_256)
            )
            assert_equal(book.vq_kind, VQ_DENSE)
            var br = BitReader(probe.copy(), 0)
            for byte in probe:
                var entry = 0
                for s in range(8):
                    entry |= ((Int(byte) >> s) & 1) << (7 - s)
                var got: List[Float32] = [0.5]
                var exp: List[Float32] = [0.5]
                assert_true(decode_vq_add(book, br, got, 0, 1, 1, 1))
                scalar_vq_add_ref(lt, 1, min_f, delta_f, sequence_p, mults_256, entry, exp, 1, 1)
                assert_bits_eq(got, exp)


def test_huffman_10bit_lut_and_tail_walk_match_trie_up_to_32_bits() raises:
    var rng = XorShift64(UInt64(0x2545F4914F6CDD1D))
    var deep_lengths = List[Int]()
    for i in range(32):
        deep_lengths.append(i + 1)
    deep_lengths.append(32)
    var deep = huffman_from_lengths(deep_lengths)
    var u10 = List[Int]()
    for _ in range(1024):
        u10.append(10)
    var uniform10 = huffman_from_lengths(u10)
    var single = huffman_from_lengths([0, 0, 1, 0])
    var mixed = huffman_from_lengths([1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 12, 2])

    # Direct peek_u10 across byte offsets, then the sub-10-bit tail.
    var buf = List[UInt8]()
    for _ in range(40):
        buf.append(UInt8(rng.next_u64() & 0xFF))
    var br = BitReader(buf.copy(), 1)
    var bit_pos = 8
    var total_bits = len(buf) * 8
    while total_bits - bit_pos >= 10:
        var exp = 0
        for s in range(10):
            var p = bit_pos + s
            exp |= ((Int(buf[p >> 3]) >> (p & 7)) & 1) << s
        assert_equal(br.peek_u10(), exp)
        br.consume(3)
        bit_pos += 3
    assert_equal(br.peek_u10(), -1)
    var rem = total_bits - bit_pos
    var tail_exp = 0
    for s in range(rem):
        var p = bit_pos + s
        tail_exp |= ((Int(buf[p >> 3]) >> (p & 7)) & 1) << s
    assert_equal(br.read_bits(rem), tail_exp)

    # Fast decode vs bit-by-bit walk across lengths 0..=48 (including 32-bit runs).
    var trees = List[HuffTree]()
    trees.append(deep^)
    trees.append(uniform10^)
    trees.append(single^)
    trees.append(mixed^)
    for t in range(len(trees)):
        for n in range(49):
            var data = List[UInt8]()
            for _ in range(n):
                if n % 3 == 0:
                    data.append(UInt8(0xFF))
                else:
                    data.append(UInt8(rng.next_u64() & 0xFF))
            var r_fast = BitReader(data.copy(), 0)
            var r_ref = BitReader(data.copy(), 0)
            while True:
                var got = huffman_decode(trees[t], r_fast)
                var exp = walk_ref(trees[t].nodes, r_ref)
                assert_equal(got, exp)
                if got < 0:
                    break
            assert_equal(r_fast.read_bit_or_eof(), -1)


def walk_ref(nodes: List[Int], mut reader: BitReader) -> Int:
    """Reference walk over the flattened trie: the next symbol, or -1 at end of data."""
    var cursor = 0
    while True:
        var bit = reader.read_bit_or_eof()
        if bit < 0:
            return -1
        var nxt = nodes[2 * cursor + bit]
        if nxt < 0:
            return -nxt - 1
        cursor = nxt


def trunc_div(a: Int, b: Int) -> Int:
    """Rust `/` on signed integers (truncates toward zero)."""
    var q = (a if a >= 0 else -a) // (b if b >= 0 else -b)
    if (a < 0) != (b < 0):
        return -q
    return q


def clamp255(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def ref_render_mul(mut out: List[Float32], x0: Int, y0: Int, x1: Int, y1: Int, tbl: List[Float32]):
    """Reference Floor 1 line: multiplies `out[x0 : x1]` by the inverse-dB table along the line."""
    if x1 <= x0:
        return
    var dy = y1 - y0
    var adx = x1 - x0
    var base = trunc_div(dy, adx)
    var sy = base - 1 if dy < 0 else base + 1
    var ady = (dy if dy >= 0 else -dy) - (base if base >= 0 else -base) * adx
    var y = y0
    var err = 0
    var limit = min(x1, len(out))
    if x0 < limit:
        out[x0] = out[x0] * tbl[clamp255(y)]
    for i in range(x0 + 1, limit):
        err += ady
        if err >= adx:
            err -= adx
            y += sy
        else:
            y += base
        out[i] = out[i] * tbl[clamp255(y)]


def test_floor1_render_line_and_synthesize_match_reference() raises:
    var tbl = floor1_fromdb_inverse()
    var cases: List[Tuple[Int, Int, Int, Int]] = [
        (0, 128, 16, 128),
        (2, -50, 12, -50),
        (0, 400, 8, 400),
        (16, 100, 16, 100),
        (10, 100, 4, 200),
        (20, 100, 25, 200),
        (0, -2147483648, 1, 2147483647),
        (0, 2147483647, 2, -2147483648),
        (2, -2147483648, 2147483650, 2147483647),
        (0, 2147483648, 7, 10),
        (0, 10, 7, -2147483649),
    ]
    for c in cases:
        for n in [0, 1, 8, 16]:
            var got = List[Float32]()
            var exp = List[Float32]()
            for _ in range(n):
                got.append(-0.75)
                exp.append(-0.75)
            render_line_mul(got, 0, n, c[0], c[1], c[2], c[3], tbl)
            ref_render_mul(exp, c[0], c[1], c[2], c[3], tbl)
            assert_bits_eq(got, exp)

    var rng = XorShift64(UInt64(0xA0761D6478BD642F))
    for _ in range(400):
        var n = Int(rng.next_u64() % 64)
        var x0 = Int(rng.next_u64() % 80)
        var x1 = Int(rng.next_u64() % 80)
        var y0 = Int(bitcast[DType.int64](rng.next_u64())) >> 54
        var y1 = y0 if rng.next_u64() % 4 == 0 else Int(bitcast[DType.int64](rng.next_u64())) >> 54
        var got = List[Float32]()
        var exp = List[Float32]()
        for _ in range(n):
            got.append(1.0)
            exp.append(1.0)
        render_line_mul(got, 0, n, x0, y0, x1, y1, tbl)
        ref_render_mul(exp, x0, y0, x1, y1, tbl)
        assert_bits_eq(got, exp)

    # Floor1::synthesize_and_mul over flat segments, slopes and the trailing shelf.
    for mult_bits in range(4):
        var bw = LsbWriter()
        bw.write(1, 5)  # 1 partition
        bw.write(0, 4)  # class 0
        bw.write(1, 3)  # dims = 2
        bw.write(0, 2)  # subclasses = 0
        bw.write(0, 8)  # no subclass book
        bw.write(mult_bits, 2)
        bw.write(5, 4)  # rangebits = 5 => x1 = 32
        bw.write(8, 5)  # x2 = 8
        bw.write(20, 5)  # x3 = 20
        var fl_bytes = bw.finish()
        var fbr = BitReader(fl_bytes^, 0)
        var floor = parse_floor1(fbr, 1)
        var y = List[Int]()
        for _ in range(MAX_FLOOR1_VALUES):
            y.append(0)
        y[0] = 20
        y[1] = 20
        y[2] = 0  # unstepped flat shelf; promoted when y[3] marks its low neighbor
        y[3] = 3  # delta = -2 below predicted 20
        var spec = List[Float32]()
        for _ in range(48):
            spec.append(2.0)
        floor1_synthesize_and_mul(floor, y, spec, 0, 48)
        var mult = mult_bits + 1
        var exp = List[Float32]()
        for _ in range(48):
            exp.append(2.0)
        ref_render_mul(exp, 0, 20 * mult, 8, 20 * mult, tbl)
        ref_render_mul(exp, 8, 20 * mult, 20, 18 * mult, tbl)
        ref_render_mul(exp, 20, 18 * mult, 32, 20 * mult, tbl)
        ref_render_mul(exp, 32, 20 * mult, 48, 20 * mult, tbl)
        assert_bits_eq(spec, exp)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
