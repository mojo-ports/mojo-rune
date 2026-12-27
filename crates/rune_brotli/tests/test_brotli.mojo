# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/tests/rfc7932.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 Brotli conformance and adversarial decompression tests (all 21 upstream tests).

Run from the repo root: `pixi run mojo run --Werror -I brotli brotli/test_brotli.mojo`.
Deviations: the `Read` adapter tests use `ReadSource` (see brotli_reader.mojo) instead of generic
readers; the vector bytes live in `brotli_vectors.mojo`; the `out.capacity()` checks use List capacity.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_brotli.brotli_decode import decompress, decompress_into, decompress_limit
from rune_brotli.brotli_error import INT_MAX, error_kind
from rune_brotli.brotli_reader import Decompressor, ReadSource, io_kind
from rune_brotli.brotli_vectors import (
    hello_world,
    repetitive_lz77,
    static_dict_text,
    utf8_context_text,
    multi_block_lit_types,
    npostfix_ndirect_text,
    wbits_10,
    wbits_17,
    wbits_24,
    simple_4_syms,
    dict_time_upper,
    metadata_then_empty,
    brotli_2mib_bomb,
    bad_transform,
    bad_duplicate_simple_huffman,
    bad_exuberant_nibble,
    zero_len_dict_single_block,
    single_sym_q_1,
    single_sym_q_17,
    single_sym_q_100,
    deep_huff_15bit_1,
    deep_huff_15bit_2,
    deep_huff_15bit_16,
    deep_huff_15bit_17,
    uniform_2sym_17,
    uniform_odd_65,
    uniform_to_signed_switch,
    same_type_switch_p1_p2,
    nonuniform_lsb6_msb6_switch,
    cmd_block_switch,
    multi_metablock_p1_p2,
    deep_context_15bit_15,
    deep_context_15bit_16,
    deep_context_15bit_17,
    deep_context_15bit_18,
    zero_bit_mixed_ctx,
    huge_mlen_truncated,
)


def bs(s: String) -> List[UInt8]:
    var r = List[UInt8]()
    for c in s.as_bytes():
        r.append(c)
    return r^


def repeat(s: String, n: Int) -> List[UInt8]:
    var r = List[UInt8]()
    for _ in range(n):
        for c in s.as_bytes():
            r.append(c)
    return r^


def cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var r = a.copy()
    for x in b:
        r.append(x)
    return r^


def sl(a: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var r = List[UInt8]()
    for i in range(start, end):
        r.append(a[i])
    return r^


def bytes_eq(got: List[UInt8], want: List[UInt8]) -> Bool:
    if len(got) != len(want):
        return False
    for i in range(len(got)):
        if got[i] != want[i]:
            return False
    return True


def check(got: List[UInt8], want: List[UInt8], msg: String = "") raises:
    assert_true(bytes_eq(got, want), "bytes differ " + msg + " got_len=" + String(len(got)) + " want_len=" + String(len(want)))


def result(input: List[UInt8]) -> String:
    """`Ok` -> "OK", `Err(e)` -> the error string."""
    try:
        _ = decompress(input)
        return String("OK")
    except e:
        return String(e)


def into_result(input: List[UInt8], mut out: List[UInt8], limit: Int) -> String:
    """`Ok(consumed)` -> "OK <consumed>", `Err(e)` -> the error string."""
    try:
        var c = decompress_into(input, out, limit)
        return "OK " + String(c)
    except e:
        return String(e)


def limit_result(input: List[UInt8], limit: Int) -> String:
    try:
        var v = decompress_limit(input, limit)
        return "OK " + String(len(v))
    except e:
        return String(e)


def encode_uncompressed(data: List[UInt8]) raises -> List[UInt8]:
    """Encodes `data` (<= 65_536 bytes) as a valid uncompressed meta-block stream."""
    assert_true(len(data) <= 65_536)
    var out = List[UInt8]()
    var bit_buf = 0
    var bit_cnt = 0
    # WBITS = 16
    bit_cnt += 1
    if len(data) != 0:
        # ISLAST = 0, MNIBBLES = 4 (2 bits of 0), MLEN-1 in 16 bits, ISUNCOMPRESSED = 1
        bit_cnt += 1
        bit_cnt += 2
        bit_buf |= (len(data) - 1) << bit_cnt
        bit_cnt += 16
        bit_buf |= 1 << bit_cnt
        bit_cnt += 1
        while bit_cnt >= 8:
            out.append(UInt8(bit_buf & 0xFF))
            bit_buf >>= 8
            bit_cnt -= 8
        if bit_cnt > 0:
            out.append(UInt8(bit_buf & 0xFF))
            bit_buf = 0
            bit_cnt = 0
        for x in data:
            out.append(x)
    # ISLAST = 1, ISLASTEMPTY = 1
    bit_buf |= 3 << bit_cnt
    bit_cnt += 2
    while bit_cnt >= 8:
        out.append(UInt8(bit_buf & 0xFF))
        bit_buf >>= 8
        bit_cnt -= 8
    if bit_cnt > 0:
        out.append(UInt8(bit_buf & 0xFF))
    return out^


def test_empty_streams() raises:
    check(decompress([0x06]), List[UInt8]())
    check(decompress([0x3B]), List[UInt8]())
    check(decompress(metadata_then_empty()), List[UInt8]())


def test_hello_world_and_simple_huffman() raises:
    check(decompress(hello_world()), bs("Hello, world!"))
    check(decompress(simple_4_syms()), bs("ABACABADABAC"))


def test_uncompressed_metablock() raises:
    var payload = List[UInt8]()
    for i in range(1024):
        payload.append(UInt8((i * 31 + 17) & 0xFF))
    var encoded = encode_uncompressed(payload)
    check(decompress(encoded), payload)
    check(decompress(encode_uncompressed(List[UInt8]())), List[UInt8]())


def test_repetitive_lz77_and_window_sizes() raises:
    check(decompress(repetitive_lz77()), repeat("abracadabra! ", 40))
    check(decompress(wbits_10()), repeat("Window size ten test payload! ", 20))
    check(decompress(wbits_17()), repeat("Window size seventeen test payload! ", 20))
    check(decompress(wbits_24()), repeat("Window size twenty-four test payload! ", 20))


def test_static_dictionary_transforms_and_contexts() raises:
    check(decompress(dict_time_upper()), bs("Time "))
    check(
        decompress(static_dict_text()),
        bs("The documentation of the system is available. This information is from the open-source reference."),
    )
    check(
        decompress(utf8_context_text()),
        bs(
            "The documentation of the system is available. This information is from the open reference: café,"
            " résumé, naïve, 日本語, and more of the same text."
        ),
    )
    var want = repeat("Alpha Beta Gamma ", 30)
    want = cat(want, repeat("0123456789", 40))
    want = cat(want, repeat("the quick brown fox jumps over the lazy dog. ", 25))
    check(decompress(npostfix_ndirect_text()), want)


def parse_first_nbltypes_l(stream: List[UInt8]) raises -> Int:
    """Parses NBLTYPESL from the first compressed meta-block header of a Brotli stream."""
    var st = _Bits(stream)
    if st.read(1) != 0 and st.read(3) == 0:
        _ = st.read(3)
    var is_last = st.read(1) != 0
    if is_last:
        assert_equal(st.read(1), 0, "expected non-empty last meta-block")
    var mnibbles = st.read(2) + 4
    assert_true(mnibbles <= 6)
    _ = st.read(mnibbles * 4)
    if not is_last:
        assert_equal(st.read(1), 0, "expected compressed meta-block")
    if st.read(1) == 0:
        return 1
    var nbits = st.read(3)
    if nbits == 0:
        return 2
    return 1 + (1 << nbits) + st.read(nbits)


struct _Bits:
    var data: List[UInt8]
    var acc: Int
    var length: Int
    var pos: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.copy()
        self.acc = 0
        self.length = 0
        self.pos = 0

    def read(mut self, n: Int) -> Int:
        while self.length < n:
            self.acc |= Int(self.data[self.pos]) << self.length
            self.pos += 1
            self.length += 8
        var val = self.acc & ((1 << n) - 1)
        self.acc >>= n
        self.length -= n
        return val


def test_multi_block_type_literal_switching() raises:
    assert_equal(parse_first_nbltypes_l(multi_block_lit_types()), 3)
    var expected = List[UInt8]()
    var state: UInt32 = 1
    var alphabets: List[String] = ["abcd", "0123", "WXYZ"]
    for a in alphabets:
        var ab = a.as_bytes()
        for _ in range(320):
            state = state * 1_103_515_245 + 12_345
            var idx = Int((state >> 16) & 0x7FFF) % len(ab)
            expected.append(ab[idx])
    check(decompress(multi_block_lit_types()), expected)


def test_decompress_into_preserves_prefix_and_reports_consumed() raises:
    var out = bs("prefix:")
    var consumed = decompress_into(hello_world(), out, 64)
    assert_equal(consumed, len(hello_world()))
    check(out, bs("prefix:Hello, world!"))


def test_rejects_truncation_and_empty_input() raises:
    assert_equal(result(List[UInt8]()), "UnexpectedEof")
    var streams: List[List[UInt8]] = [hello_world(), static_dict_text(), dict_time_upper(), metadata_then_empty()]
    for s in streams:
        for cut in range(len(s)):
            assert_equal(result(sl(s, 0, cut)), "UnexpectedEof", "truncating at byte " + String(cut))


def test_rejects_bad_window_bits_padding_and_headers() raises:
    assert_equal(result([0x11]), "InvalidWindowBits")
    assert_equal(result([0x91, 0x00, 0x00]), "InvalidWindowBits")
    # Non-zero padding bit after ISLASTEMPTY (0x06 | 0x08 = 0x0E).
    assert_equal(result([0x0E]), "InvalidPadding")
    # Non-zero padding bit before metadata payload.
    var bad_meta = metadata_then_empty()
    bad_meta[1] |= 0x80
    assert_equal(result(bad_meta), "InvalidPadding")
    assert_equal(result(bad_exuberant_nibble()), "InvalidHeader")
    assert_equal(result(bad_duplicate_simple_huffman()), "InvalidHuffmanTree")
    assert_equal(result(bad_transform()), "InvalidTransform")


def test_rejects_bomb_exceeding_limit() raises:
    assert_equal(limit_result(brotli_2mib_bomb(), 64 * 1024), "OutputLimitExceeded needed=2097152")
    assert_equal(limit_result(brotli_2mib_bomb(), 2 * 1024 * 1024), "OK 2097152")


def drain(mut dec: Decompressor, chunk: Int) raises -> List[UInt8]:
    var out = List[UInt8]()
    var buf = List[UInt8](length=chunk, fill=0)
    while True:
        var n = dec.read(buf, chunk)
        if n == 0:
            break
        for i in range(n):
            out.append(buf[i])
    return out^


def read_kind(mut dec: Decompressor, mut buf: List[UInt8], n: Int) -> String:
    """Kind of the io error raised by `dec.read`, or "Ok"."""
    try:
        _ = dec.read(buf, n)
        return String("Ok")
    except e:
        return io_kind(e)


def test_decompressor_read_adapter_handles_small_chunks_and_limits() raises:
    var dec = Decompressor.new(ReadSource.slice(hello_world()), 4)
    check(drain(dec, 3), bs("Hello, world!"))

    var limited = Decompressor.with_limit(ReadSource.slice(brotli_2mib_bomb()), 4_096, 1_024)
    var sink = List[UInt8](length=16, fill=0)
    assert_equal(read_kind(limited, sink, 16), "InvalidData")
    # Retrying after a fatal decode error keeps returning an error rather than EOF.
    assert_equal(read_kind(limited, sink, 16), "InvalidData")


def test_decompressor_handles_interrupted_would_block_and_input_limits() raises:
    var hw = hello_world()
    var out = List[UInt8](length=32, fill=0)
    # Exact compressed-length cap exercises WouldBlock/Interrupted both mid-stream and on EOF probe.
    var dec = Decompressor.with_limits(ReadSource.flaky(hw), 64, 64, len(hw))
    assert_equal(read_kind(dec, out, 32), "WouldBlock")
    assert_equal(read_kind(dec, out, 32), "WouldBlock")
    var n = dec.read(out, 32)
    check(sl(out, 0, n), bs("Hello, world!"))
    assert_equal(dec.read(out, 32), 0)

    # Compressed input one byte over the limit fails cleanly and stays failed on retry.
    var too_big = Decompressor.with_limits(ReadSource.slice(hw), 4, 64, len(hw) - 1)
    assert_equal(read_kind(too_big, out, 32), "InvalidData")
    assert_equal(read_kind(too_big, out, 32), "InvalidData")

    # Unbounded input source stops at the compressed cap instead of looping forever.
    var endless = Decompressor.with_limit(ReadSource.repeat(0), 4_096, 1_024)
    assert_equal(read_kind(endless, out, 32), "InvalidData")


def test_rejects_trailing_bytes_while_decompress_into_reports_prefix_len() raises:
    var streams: List[List[UInt8]] = [[0x06], hello_world(), metadata_then_empty()]
    var expecteds: List[List[UInt8]] = [List[UInt8](), bs("Hello, world!"), List[UInt8]()]
    var suffixes: List[List[UInt8]] = [[0x00], [0xDE, 0xAD]]
    for k in range(len(streams)):
        for suffix in suffixes:
            var input = cat(streams[k], suffix)
            assert_equal(result(input), "InvalidPadding")
            assert_equal(limit_result(input, 64), "InvalidPadding")
            var out = bs("pre:")
            assert_equal(into_result(input, out, 64), "OK " + String(len(streams[k])))
            check(out, cat(bs("pre:"), expecteds[k]))


def test_zero_length_static_dict_transform_advances_without_block_count_underflow() raises:
    var s = zero_len_dict_single_block()
    assert_equal(parse_first_nbltypes_l(s), 1)
    check(decompress(s), bs("Z"))
    var out = List[UInt8]()
    assert_equal(into_result(s, out, 8), "OK " + String(len(s)))
    check(out, bs("Z"))


def test_decompressor_rejects_trailing_bytes_and_overreporting_reader() raises:
    var trailing = hello_world()
    trailing.append(0x00)
    var dec = Decompressor.new(ReadSource.slice(trailing), 4)
    var out = List[UInt8](length=32, fill=0)
    assert_equal(read_kind(dec, out, 32), "InvalidData")
    assert_equal(read_kind(dec, out, 32), "InvalidData")

    var cases: List[List[Int]] = [[4, 16, 5], [8, 4, 100_000], [4, 0, 2]]
    for c in cases:
        var d = Decompressor.with_limits(ReadSource.overreporting(c[2]), c[0], 64, c[1])
        assert_equal(read_kind(d, out, 32), "InvalidData")
        assert_equal(d.reader.calls, 1)
        # InvalidData over-read errors latch without re-invoking the inner reader.
        assert_equal(read_kind(d, out, 32), "InvalidData")
        assert_equal(d.reader.calls, 1)


def test_uniform_literals_single_symbol_deep_pairs_and_odd_tails() raises:
    check(decompress(single_sym_q_1()), bs("Q"))
    check(decompress(single_sym_q_17()), repeat("Q", 17))
    check(decompress(single_sym_q_100()), repeat("Q", 100))
    assert_equal(limit_result(single_sym_q_100(), 99), "OutputLimitExceeded needed=100")

    check(decompress(deep_huff_15bit_1()), bs("O"))
    check(decompress(deep_huff_15bit_2()), bs("OO"))
    check(decompress(deep_huff_15bit_16()), bs("OOPPAIHOONPAIHBC"))
    check(decompress(deep_huff_15bit_17()), bs("OOPPAIHOONPAIHBCO"))
    check(decompress(uniform_2sym_17()), bs("10110011100010101"))
    check(decompress(uniform_odd_65()), bs("adcbdcbacbadbadcadcbdcbacbadbadcadcbdcbacbadbadcadcbdcbacbadbadca"))


def test_literal_and_command_block_switches_preserve_p1_p2_and_prefix_isolation() raises:
    var want_switch: List[UInt8] = [
        0x01, 0x5A, 0x01, 0x01, 0x10, 0x01, 0x01, 0x10, 0x01, 0x58, 0x59, 0x58, 0x58, 0x58, 0x58, 0x58, 0x58,
        0x10, 0x01, 0x58, 0x58, 0x58, 0x58, 0x10, 0x01,
    ]
    var us = uniform_to_signed_switch()
    assert_equal(parse_first_nbltypes_l(us), 3)
    check(decompress(us), want_switch)

    # Non-zero pre-existing prefix must not leak into p2 after a 1-byte uniform run.
    var prefixed: List[UInt8] = [0xFF, 0xFE, 0x7F]
    assert_equal(into_result(us, prefixed, 64), "OK " + String(len(us)))
    check(prefixed, cat([0xFF, 0xFE, 0x7F], want_switch))

    check(decompress(same_type_switch_p1_p2()), [0x10, 0x01, 0x58])
    check(decompress(nonuniform_lsb6_msb6_switch()), bs("APAPPPPAP"))
    check(decompress(cmd_block_switch()), bs("ABCDABCDEFGHIJIJIJIJ"))
    check(decompress(multi_metablock_p1_p2()), [0x10, 0x01, 0x58, 0x59])

    # Prefix 0x01 would select context 1 ('P') if leaked into the first LSB6 literal.
    var nu_out: List[UInt8] = [0x01, 0x01]
    var nu = nonuniform_lsb6_msb6_switch()
    assert_equal(into_result(nu, nu_out, 32), "OK " + String(len(nu)))
    check(nu_out, cat([0x01, 0x01], bs("APAPPPPAP")))


def test_uniform_and_switch_streams_reject_every_byte_truncation() raises:
    var streams: List[List[UInt8]] = [
        single_sym_q_1(),
        single_sym_q_17(),
        single_sym_q_100(),
        deep_huff_15bit_1(),
        deep_huff_15bit_2(),
        deep_huff_15bit_16(),
        deep_huff_15bit_17(),
        uniform_2sym_17(),
        uniform_odd_65(),
        uniform_to_signed_switch(),
        same_type_switch_p1_p2(),
        nonuniform_lsb6_msb6_switch(),
        cmd_block_switch(),
        multi_metablock_p1_p2(),
    ]
    for s in streams:
        for cut in range(len(s)):
            assert_equal(
                result(sl(s, 0, cut)),
                "UnexpectedEof",
                "truncating stream of len " + String(len(s)) + " at byte " + String(cut),
            )


struct TestBitWriter:
    var out: List[UInt8]
    var acc: Int
    var cnt: Int

    def __init__(out self):
        self.out = List[UInt8]()
        self.acc = 0
        self.cnt = 0

    def put(mut self, val: Int, n: Int):
        self.acc |= val << self.cnt
        self.cnt += n
        while self.cnt >= 8:
            self.out.append(UInt8(self.acc & 0xFF))
            self.acc >>= 8
            self.cnt -= 8

    def put_simple_tree(mut self, alphabet_bits: Int, syms: List[Int]):
        self.put(1, 2)  # HSKIP = 1 (simple prefix code)
        self.put(len(syms) - 1, 2)
        for s in syms:
            self.put(s, alphabet_bits)
        if len(syms) == 4:
            self.put(0, 1)  # balanced 2-bit tree-select shape

    def finish(mut self) -> List[UInt8]:
        if self.cnt > 0:
            self.out.append(UInt8(self.acc & 0xFF))
        return self.out.copy()


def cmd_for_insert_only(length: Int, mut extra_bits: Int, mut extra_val: Int) raises -> Int:
    # (base, extra, idx)
    var bands: List[List[Int]] = [
        [1, 0, 1], [2, 0, 2], [3, 0, 3], [4, 0, 4], [5, 0, 5], [6, 1, 6], [8, 1, 7], [10, 2, 8],
        [14, 2, 9], [18, 3, 10], [26, 3, 11], [34, 4, 12],
    ]
    for band in bands:
        var base = band[0]
        var extra = band[1]
        var idx = band[2]
        if length >= base and length < base + (1 << extra):
            var cmd: Int
            if idx < 8:
                cmd = idx << 3
            else:
                cmd = (4 << 6) | ((idx - 8) << 3)
            extra_bits = extra
            extra_val = length - base
            return cmd
    raise Error("unsupported literal-only insert length " + String(length))


def encode_two_tree_context(
    mode: Int, mask: UInt64, trees: List[List[Int]], raw_codes: List[Int], length: Int
) raises -> List[UInt8]:
    """Single-meta-block compressed stream using two balanced 4-symbol literal trees selected by
    `mask` under literal context `mode` (0..=3) for `length` in 1..=37. `raw_codes` holds the 2-bit
    codes (one per literal)."""
    var bw = TestBitWriter()
    bw.put(0, 1)  # WBITS = 16
    bw.put(1, 1)  # ISLAST = 1
    bw.put(0, 1)  # ISLASTEMPTY = 0
    bw.put(0, 2)  # MNIBBLES = 4
    bw.put(length - 1, 16)
    bw.put(0, 3)  # NBLTYPESL = NBLTYPESI = NBLTYPESD = 1
    bw.put(0, 6)  # NPOSTFIX = NDIRECT = 0
    bw.put(mode, 2)
    bw.put(1, 1)  # NTREESL = 2 (VarLenUint8 = 1)
    bw.put(0, 3)
    bw.put(0, 1)  # RLEMAX = 0
    bw.put_simple_tree(1, [0, 1])
    for ctx in range(64):
        bw.put(Int((mask >> UInt64(ctx)) & 1), 1)
    bw.put(0, 1)  # IMTF = 0
    bw.put(0, 1)  # NTREESD = 1
    for tree in trees:
        bw.put_simple_tree(8, tree)
    var extra_bits = 0
    var extra_val = 0
    var cmd = cmd_for_insert_only(length, extra_bits, extra_val)
    bw.put_simple_tree(10, [cmd])
    bw.put_simple_tree(6, [0])
    if extra_bits > 0:
        bw.put(extra_val, extra_bits)
    for i in range(length):
        bw.put(raw_codes[i], 2)
    return bw.finish()


def test_context_mapped_literal_runs_all_modes_lengths_1_to_37_and_prefix_isolation() raises:
    var trees: List[List[Int]] = [[1, 32, 48, 97], [33, 65, 129, 240]]
    var mask: UInt64 = 0x9669_A55A_3CC3_5AA5
    # RAW_CODES: u128 0x015a_b8b2_1697_87c6_b202, two bits per literal, low bits first.
    # RAW_CODES: u128 0x015a_b8b2_1697_87c6_b202, two bits per literal, low bits first.
    var digits: List[Int] = [0x01, 0x5A, 0xB8, 0xB2, 0x16, 0x97, 0x87, 0xC6, 0xB2, 0x02]  # big-endian bytes
    var raw_codes = List[Int]()
    for i in range(64):
        var byte_idx = (2 * i) // 8
        var bit = (2 * i) % 8
        var v = 0
        if byte_idx < len(digits):
            v = (digits[len(digits) - 1 - byte_idx] >> bit) & 3
        raw_codes.append(v)
    var cases: List[List[Int]] = [
        [0, 65, 1, 1, 1, 32, 1, 97, 65, 32, 48, 33, 240, 240, 129, 1, 32, 97, 129, 48, 65, 32, 48,
         129, 1, 32, 1, 97, 65, 1, 32, 97, 65, 32, 32, 48, 129, 48],
        [1, 65, 33, 1, 33, 32, 1, 240, 65, 65, 129, 1, 240, 240, 129, 1, 65, 240, 129, 48, 65, 65,
         129, 48, 33, 32, 1, 240, 65, 33, 32, 97, 32, 32, 32, 48, 129, 48],
        [2, 65, 33, 33, 1, 32, 1, 240, 65, 32, 48, 1, 240, 240, 129, 1, 65, 240, 129, 48, 32, 32,
         48, 48, 1, 65, 33, 240, 32, 1, 65, 240, 65, 32, 32, 48, 48, 48],
        [3, 65, 1, 33, 33, 32, 1, 97, 32, 32, 48, 1, 97, 97, 129, 33, 32, 97, 129, 129, 65, 65,
         129, 129, 33, 32, 1, 97, 32, 1, 32, 240, 32, 65, 65, 129, 129, 129],
    ]
    for cs in cases:
        var mode = cs[0]
        for length in range(1, 38):
            var stream = encode_two_tree_context(mode, mask, trees, raw_codes, length)
            var expected = List[UInt8]()
            for i in range(length):
                expected.append(UInt8(cs[1 + i]))
            check(decompress(stream), expected, "mode " + String(mode) + " len " + String(length))
            # Prefix 0x20, 0x20 flips byte-0 tree selection in all four modes if leaked.
            var out: List[UInt8] = [0x20, 0x20]
            assert_equal(into_result(stream, out, 64), "OK " + String(len(stream)))
            check(out, cat([0x20, 0x20], expected), "prefixed mode " + String(mode) + " len " + String(length))

    var zb = zero_bit_mixed_ctx()
    check(decompress(zb), bs("ABACBACCBACCBACCBACC"))
    var mixed: List[UInt8] = [0x01]
    assert_equal(into_result(zb, mixed, 64), "OK " + String(len(zb)))
    check(mixed, cat([0x01], bs("ABACBACCBACCBACCBACC")))
    for cut in range(len(zb)):
        assert_equal(result(sl(zb, 0, cut)), "UnexpectedEof")


def test_deep_15bit_context_literals_refill_and_mid_triple_eof() raises:
    var expected: List[UInt8] = [14, 31, 30, 15, 14, 31, 30, 15, 14, 23, 24, 13, 14, 31, 30, 15, 14, 31]
    var streams: List[List[UInt8]] = [
        deep_context_15bit_15(), deep_context_15bit_16(), deep_context_15bit_17(), deep_context_15bit_18()
    ]
    var lens: List[Int] = [15, 16, 17, 18]
    for k in range(4):
        var stream = streams[k].copy()
        var length = lens[k]
        check(decompress(stream), sl(expected, 0, length))
        # 0x01, 0x01 maps to SIGNED context 9 (tree 1) instead of context 0 (tree 0) if leaked.
        var prefixed: List[UInt8] = [0x01, 0x01]
        assert_equal(into_result(stream, prefixed, 64), "OK " + String(len(stream)))
        check(sl(prefixed, 0, 2), [0x01, 0x01])
        check(sl(prefixed, 2, len(prefixed)), sl(expected, 0, length))

    var partial_at_cut_53: List[Int] = [
        1, 1, 2, 2, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 10, 11, 11, 12, 12, 13, 14, 14, 15, 15, 16, 16, 17, 17,
    ]
    var s18 = deep_context_15bit_18()
    for cut in range(len(s18)):
        var out: List[UInt8] = [0x01, 0x01]
        assert_equal(into_result(sl(s18, 0, cut), out, 64), "UnexpectedEof", "cut " + String(cut))
        var want_emitted = 0 if cut < 53 else partial_at_cut_53[cut - 53]
        check(sl(out, 0, 2), [0x01, 0x01])
        check(sl(out, 2, len(out)), sl(expected, 0, want_emitted), "partial output mismatch at cut " + String(cut))


def test_huge_mlen_tiny_input_rejects_limit_and_bounds_prereservation() raises:
    assert_equal(limit_result(huge_mlen_truncated(), 64 * 1024), "OutputLimitExceeded needed=16777216")

    var out = List[UInt8]()
    assert_equal(into_result(huge_mlen_truncated(), out, INT_MAX), "UnexpectedEof")
    assert_equal(len(out), 0)
    assert_true(out.capacity() <= 8_192, "unexpected capacity " + String(out.capacity()))

    var prefixed = List[UInt8](length=65_536, fill=0xAA)
    var cap_before = prefixed.capacity()
    assert_equal(into_result(huge_mlen_truncated(), prefixed, INT_MAX), "UnexpectedEof")
    assert_equal(len(prefixed), 65_536)
    # Deviation: List growth is geometric (a resize doubles capacity), so the bound is 2x + 8 KiB.
    assert_true(prefixed.capacity() <= 2 * cap_before + 8_192, "unexpected prefixed capacity " + String(prefixed.capacity()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
