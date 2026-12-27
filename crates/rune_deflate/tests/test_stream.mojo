# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/inflate_stream_tests.rs, tests/regressions.rs, tests/conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming tests: ZlibInflater, ZlibDeflater, Decoder, Encoder.

Run from the repo root: `pixi run mojo run --Werror -I deflate deflate/test_stream.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true
from rune_deflate.checksum import adler32, crc32
from rune_deflate.container import (
    ZlibDeflater,
    compress_gzip,
    compress_zlib,
    decompress_gzip,
    decompress_zlib,
)
from rune_deflate.deflate import Deflater, compress_raw
from rune_deflate.huffman import build_enc_codes
from rune_deflate.inflate import decompress_raw, InflateScratch, InflateLimits, inflate_raw_stream_with_limits
from rune_deflate.inflate_stream import (
    S_BLOCK_HEADER,
    S_HUFF_SYM,
    ZlibInflater,
)
from rune_deflate.stream_io import (
    Decoder,
    Encoder,
    Reader,
    Writer,
    error_kind,
    FORMAT_RAW,
    FORMAT_ZLIB,
    FORMAT_GZIP,
)
from rune_deflate.tables import (
    CodeTables,
    END_OF_BLOCK,
    MAX_BITS,
    MAX_CL_BITS,
    MAX_CL_SYMS,
    MAX_DIST_SYMS,
    MAX_LITLEN_SYMS,
    INT_MAX,
    code_len_order,
    dist_base,
    dist_extra,
)

comptime FAST_IN_MARGIN: Int = 16
comptime FAST_OUT_MARGIN: Int = 258


struct BitPacker(Copyable):
    var out: List[UInt8]
    var buf: UInt64
    var len: Int
    var d: Deflater
    var tabs: CodeTables

    def __init__(out self):
        self.out = List[UInt8]()
        self.buf = 0
        self.len = 0
        self.d = Deflater()
        self.tabs = CodeTables()

    def push(mut self, val: Int, n: Int):
        self.buf |= UInt64(val) << UInt64(self.len)
        self.len += n
        while self.len >= 8:
            self.out.append(UInt8(self.buf & 0xFF))
            self.buf >>= 8
            self.len -= 8

    def push_msb(mut self, val: Int, n: Int):
        var r = 0
        var v = val
        for _ in range(n):
            r = (r << 1) | (v & 1)
            v >>= 1
        self.push(r, n)

    def push_fixed_lit(mut self, byte: Int):
        self.push(Int(self.d.fixed_ll_codes[byte]), Int(self.d.fixed_ll_lens[byte]))

    def push_fixed_match(mut self, length: Int, dist: Int):
        var lc = self.tabs.length_to_code(length)
        self.push(Int(self.d.fixed_ll_codes[lc.sym]), Int(self.d.fixed_ll_lens[lc.sym]))
        if lc.extra > 0:
            self.push(lc.value, lc.extra)
        var dc = self.tabs.dist_to_code(dist)
        self.push(Int(self.d.fixed_d_codes[dc.sym]), 5)
        if dc.extra > 0:
            self.push(dc.value, dc.extra)

    def push_fixed_eob(mut self):
        self.push_msb(0, 7)

    def align_byte(mut self):
        if self.len > 0:
            self.out.append(UInt8(self.buf & 0xFF))
            self.buf = 0
            self.len = 0

    def push_bytes(mut self, b: List[UInt8]):
        self.align_byte()
        for i in range(len(b)):
            self.out.append(b[i])

    def finish(mut self) -> List[UInt8]:
        self.align_byte()
        return self.out.copy()


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def slice_of(src: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(src[i])
    return out^


def repeat_bytes(s: String, n: Int) -> List[UInt8]:
    var b = bytes_of(s)
    var out = List[UInt8]()
    for _ in range(n):
        out.extend(b.copy())
    return out^


def u16le(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]


def u32le(v: UInt32) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]


def push_ref_match(mut out: List[UInt8], dist: Int, length: Int):
    for _ in range(length):
        out.append(out[len(out) - dist])


def padded(raw: List[UInt8], tail_len: Int) -> List[UInt8]:
    var out = raw.copy()
    for _ in range(tail_len):
        out.append(0xA5)
    return out^


def wrap_zlib(raw: List[UInt8], plain: List[UInt8], cinfo: Int) -> List[UInt8]:
    var cmf = (cinfo << 4) | 8
    var flg = (31 - ((cmf << 8) % 31)) % 31
    var out: List[UInt8] = [UInt8(cmf), UInt8(flg)]
    out.extend(raw.copy())
    var a = adler32(plain)
    out.extend([UInt8(a >> 24), UInt8((a >> 16) & 0xFF), UInt8((a >> 8) & 0xFF), UInt8(a & 0xFF)])
    return out^


@fieldwise_init
struct Chunked(Copyable):
    var out: List[UInt8]
    var tail: Int


def run_chunked(
    data: List[UInt8], in_chunk: Int, out_chunk: Int, limit: Int, raw: Bool
) raises -> Chunked:
    var inf = ZlibInflater(limit)
    if raw:
        inf.st = S_BLOCK_HEADER
        inf.raw_mode = True
    var out = List[UInt8]()
    var buf = List[UInt8](length=out_chunk, fill=0)
    var pos = 0
    while not inf.is_done():
        var in_end = min(pos + in_chunk, len(data)) if pos < len(data) else pos
        var p = inf.decompress(data, pos, in_end, buf, 0, out_chunk)
        pos += p.consumed
        for i in range(p.written):
            out.append(buf[i])
        if not p.done and p.consumed == 0 and p.written == 0:
            raise Error("STALLED")
    assert_equal(inf.total_out, len(out))
    return Chunked(out^, (len(data) - pos) + inf.buffered_input())


def chunked_err(data: List[UInt8], raw: Bool) -> String:
    try:
        _ = run_chunked(data, 65536, 4096, INT_MAX, raw)
    except e:
        return String(e)
    return "OK"


def single_symbol_eob_header(include_sym_257: Bool) -> BitPacker:
    var p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(1 if include_sym_257 else 0, 5)
    p.push(0, 5)
    p.push(MAX_CL_SYMS - 4, 4)
    var order = code_len_order()
    for i in range(len(order)):
        var sym = order[i]
        var l = 0
        if sym == 18:
            l = 1
        elif sym == 0 or sym == 1:
            l = 2
        p.push(l, 3)
    p.push_msb(0, 1)
    p.push(127, 7)
    p.push_msb(0, 1)
    p.push(107, 7)
    p.push_msb(0b11, 2)
    if include_sym_257:
        p.push_msb(0b11, 2)
    p.push_msb(0b10, 2)
    return p^


def test_window_wrap_straddle_and_overlapping_matches() raises:
    var bp = BitPacker()
    var expected = List[UInt8]()
    bp.push(1, 1)
    bp.push(1, 2)
    for i in range(300):
        var b = (i * 37 + 11) & 0xFF
        bp.push_fixed_lit(b)
        expected.append(UInt8(b))
    for _ in range(125):
        bp.push_fixed_match(258, 257)
        push_ref_match(expected, 257, 258)
    var dists: List[Int] = [1, 2, 3, 4, 5, 7, 255, 256, 257, 258, 32768]
    var lens: List[Int] = [258, 3, 17]
    for di in range(len(dists)):
        for li in range(len(lens)):
            bp.push_fixed_match(lens[li], dists[di])
            push_ref_match(expected, dists[di], lens[li])
    bp.push_fixed_eob()
    var z = wrap_zlib(bp.finish(), expected, 7)
    assert_true(same(decompress_zlib(z), expected))
    var in_chunks: List[Int] = [FAST_IN_MARGIN, 17, 1024, 65536]
    var out_chunks: List[Int] = [FAST_OUT_MARGIN, 259, 260, 300, 4096, 32767, 32768, 32769, 65536]
    for ii in range(len(in_chunks)):
        for oi in range(len(out_chunks)):
            var r = run_chunked(z, in_chunks[ii], out_chunks[oi], INT_MAX, False)
            assert_true(same(r.out, expected))
            assert_equal(r.tail, 0)

    var bp8 = BitPacker()
    var exp8 = List[UInt8]()
    bp8.push(1, 1)
    bp8.push(1, 2)
    for b in range(256):
        bp8.push_fixed_lit(b)
        exp8.append(UInt8(b))
    var d8: List[Int] = [256, 1, 2, 3, 4, 5, 255]
    for i in range(len(d8)):
        bp8.push_fixed_match(258, d8[i])
        push_ref_match(exp8, d8[i], 258)
    bp8.push_fixed_eob()
    var z8 = wrap_zlib(bp8.finish(), exp8, 0)
    var oc8: List[Int] = [256, 257, 258, 259, 1024]
    for i in range(len(oc8)):
        var r = run_chunked(z8, 65536, oc8[i], INT_MAX, False)
        assert_true(same(r.out, exp8))
        assert_equal(r.tail, 0)


def test_input_16_and_output_258_boundary_chunks() raises:
    var payload = List[UInt8]()
    for i in range(42000):
        var m = i % 200
        var b: Int
        if m <= 39:
            b = (i // 200) & 0xFF
        elif m <= 99:
            b = Int(bytes_of("ABCDE")[i % 5])
        else:
            b = ((i * 1103515245 + 12345) & 0xFFFFFFFF) >> 16 & 0xFF
        payload.append(UInt8(b))
    var ins: List[Int] = [1, FAST_IN_MARGIN - 1, FAST_IN_MARGIN, FAST_IN_MARGIN + 1, FAST_IN_MARGIN, 1024, 65536]
    var outs: List[Int] = [1, FAST_OUT_MARGIN - 1, FAST_OUT_MARGIN, FAST_OUT_MARGIN + 1, 1024, FAST_OUT_MARGIN, 65536]
    for level in [0, 1, 6, 9]:
        var z = compress_zlib(payload, level)
        for i in range(len(ins)):
            var r = run_chunked(z, ins[i], outs[i], len(payload), False)
            assert_true(same(r.out, payload))
            assert_equal(r.tail, 0)

    var bp = BitPacker()
    bp.push(1, 1)
    bp.push(1, 2)
    bp.push_fixed_lit(65)
    bp.push_fixed_match(258, 1)
    bp.push_fixed_lit(66)
    bp.push_fixed_eob()
    var expected = List[UInt8](length=259, fill=65)
    expected.append(66)
    var z = wrap_zlib(bp.finish(), expected, 7)
    var r = run_chunked(padded(z, 32), 65536, FAST_OUT_MARGIN, INT_MAX, False)
    assert_true(same(r.out, expected))
    assert_equal(r.tail, 32)


def test_max_output_bytes_exact_limit_and_overflow() raises:
    var bp = BitPacker()
    bp.push(1, 1)
    bp.push(1, 2)
    for b in range(256):
        bp.push_fixed_lit(b)
    bp.push_fixed_match(258, 4)
    bp.push_fixed_eob()
    var expected = List[UInt8]()
    for b in range(256):
        expected.append(UInt8(b))
    push_ref_match(expected, 4, 258)
    var exact = len(expected)
    var z = wrap_zlib(bp.finish(), expected, 7)
    var r = run_chunked(z, 65536, 4096, exact, False)
    assert_true(same(r.out, expected))
    assert_equal(r.tail, 0)
    var limits: List[Int] = [0, 255, 256, 257, 258, exact - 1]
    for li in range(len(limits)):
        var inf = ZlibInflater(limits[li])
        var buf = List[UInt8](length=4096, fill=0)
        var first = String()
        try:
            _ = inf.decompress(z, 0, len(z), buf, 0, 4096)
        except e:
            first = String(e)
        assert_equal(first, "OutputLimitExceeded")
        var again = String()
        try:
            _ = inf.decompress(z, 0, 0, buf, 0, 4096)
        except e:
            again = String(e)
        assert_equal(again, first)


def test_subtable_redirect_incomplete_tree_and_invalid_tokens() raises:
    var llens = List[UInt8](length=258, fill=0)
    llens[65] = 1
    llens[66] = 2
    llens[END_OF_BLOCK] = 3
    llens[257] = 3
    var lcodes = List[UInt16](length=258, fill=0)
    build_enc_codes(llens, 258, MAX_BITS, lcodes)
    var dlens = List[UInt8](length=12, fill=0)
    for i in range(11):
        dlens[i] = UInt8(i + 1)
    dlens[11] = 11
    var dcodes = List[UInt16](length=12, fill=0)
    build_enc_codes(dlens, 12, MAX_BITS, dcodes)
    var cl_lens = List[UInt8](length=MAX_CL_SYMS, fill=0)
    for i in range(16):
        cl_lens[i] = 4
    var cl_codes = List[UInt16](length=MAX_CL_SYMS, fill=0)
    build_enc_codes(cl_lens, MAX_CL_SYMS, MAX_CL_BITS, cl_codes)
    var db = dist_base()
    var de = dist_extra()

    var bp = BitPacker()
    var expected = List[UInt8]()
    bp.push(1, 1)
    bp.push(2, 2)
    bp.push(1, 5)
    bp.push(11, 5)
    bp.push(MAX_CL_SYMS - 4, 4)
    var order = code_len_order()
    for i in range(len(order)):
        bp.push(Int(cl_lens[order[i]]), 3)
    for i in range(len(llens)):
        bp.push(Int(cl_codes[Int(llens[i])]), 4)
    for i in range(len(dlens)):
        bp.push(Int(cl_codes[Int(dlens[i])]), 4)
    for i in range(400):
        var ch = 66 if i % 3 == 0 else 65
        bp.push(Int(lcodes[ch]), Int(llens[ch]))
        expected.append(UInt8(ch))
    bp.push(Int(lcodes[257]), 3)
    bp.push(Int(dcodes[11]), Int(dlens[11]))
    bp.push(5, de[11])
    push_ref_match(expected, db[11] + 5, 3)
    bp.push(Int(lcodes[65]), 1)
    expected.append(65)
    bp.push(Int(lcodes[257]), 3)
    bp.push(Int(dcodes[10]), Int(dlens[10]))
    bp.push(3, de[10])
    push_ref_match(expected, db[10] + 3, 3)
    bp.push(Int(lcodes[END_OF_BLOCK]), 3)

    var r = run_chunked(padded(bp.finish(), 32), 65536, 4096, INT_MAX, True)
    assert_true(same(r.out, expected))
    assert_equal(r.tail, 32)

    var ok = single_symbol_eob_header(False)
    ok.push(0, 1)
    var r2 = run_chunked(padded(ok.finish(), 32), 65536, 4096, INT_MAX, True)
    assert_equal(len(r2.out), 0)
    assert_equal(r2.tail, 32)

    var bad = single_symbol_eob_header(False)
    bad.push(1, 1)
    assert_equal(chunked_err(padded(bad.finish(), 32), True), "InvalidHuffmanTree")

    var empty_dist = single_symbol_eob_header(True)
    empty_dist.push(1, 1)
    empty_dist.push(0, 1)
    assert_equal(chunked_err(padded(empty_dist.finish(), 32), True), "InvalidHuffmanTree")

    var sym286 = BitPacker()
    sym286.push(1, 1)
    sym286.push(1, 2)
    sym286.push_msb(0xC6, 8)
    assert_equal(chunked_err(padded(sym286.finish(), 32), True), "InvalidSymbol")

    var dsym30 = BitPacker()
    dsym30.push(1, 1)
    dsym30.push(1, 2)
    dsym30.push_fixed_lit(65)
    dsym30.push_msb(1, 7)
    dsym30.push_msb(30, 5)
    assert_equal(chunked_err(padded(dsym30.finish(), 32), True), "InvalidSymbol")

    var dist_oob = BitPacker()
    dist_oob.push(1, 1)
    dist_oob.push(1, 2)
    dist_oob.push_fixed_lit(65)
    dist_oob.push_fixed_match(3, 5)
    assert_equal(chunked_err(padded(dist_oob.finish(), 32), True), "InvalidDistance")


def test_bit_len_64_entry_and_empty_block_tracking() raises:
    var bp = BitPacker()
    for _ in range(400):
        bp.push_fixed_lit(88)
    bp.push_fixed_eob()
    var stream = padded(bp.finish(), 32)
    var inf = ZlibInflater()
    inf.init_window(32768)
    inf.st = S_HUFF_SYM
    inf.fixed = True
    inf.bfinal = True
    inf.raw_mode = True
    var w = UInt64(0)
    for i in range(8):
        w |= UInt64(stream[i]) << UInt64(8 * i)
    inf.bits.buf = w
    inf.bits.len = 64
    var out = List[UInt8](length=1024, fill=0)
    var p = inf.decompress(stream, 8, len(stream), out, 0, 1024)
    assert_true(p.done)
    assert_equal(p.written, 400)
    for i in range(400):
        assert_equal(out[i], 88)

    var too_many = BitPacker()
    for i in range(65):
        too_many.push(1 if i == 64 else 0, 1)
        too_many.push(1, 2)
        too_many.push_fixed_eob()
    assert_equal(chunked_err(padded(too_many.finish(), 32), True), "TooManyBlocks")

    var reset = BitPacker()
    for _ in range(64):
        reset.push(0, 1)
        reset.push(1, 2)
        reset.push_fixed_eob()
    reset.push(0, 1)
    reset.push(1, 2)
    reset.push_fixed_lit(65)
    reset.push_fixed_eob()
    for i in range(64):
        reset.push(1 if i == 63 else 0, 1)
        reset.push(1, 2)
        reset.push_fixed_eob()
    var r = run_chunked(padded(reset.finish(), 32), 65536, 4096, INT_MAX, True)
    assert_true(same(r.out, bytes_of("A")))


def test_raw_member_reset_isolates_history() raises:
    var m1 = BitPacker()
    m1.push(1, 1)
    m1.push(1, 2)
    for b in bytes_of("ABCDEFGH"):
        m1.push_fixed_lit(Int(b))
    m1.push_fixed_match(258, 8)
    m1.push_fixed_eob()
    var m2 = BitPacker()
    m2.push(1, 1)
    m2.push(1, 2)
    m2.push_fixed_lit(90)
    m2.push_fixed_match(5, 4)
    m2.push_fixed_eob()
    var inf = ZlibInflater.new_raw_with_limit(INT_MAX)
    var out = List[UInt8](length=1024, fill=0)
    var d1 = padded(m1.finish(), 32)
    var p = inf.decompress(d1, 0, len(d1), out, 0, 1024)
    assert_true(p.done)
    assert_equal(p.written, 266)
    inf.reset_raw_member()
    var d2 = padded(m2.finish(), 32)
    var err = String()
    try:
        _ = inf.decompress(d2, 0, len(d2), out, 0, 1024)
    except e:
        err = String(e)
    assert_equal(err, "InvalidDistance")


def test_zlib_inflater_one_byte_at_a_time_and_limits() raises:
    var payload = List[UInt8]()
    for i in range(80000):
        if i % 17 < 10:
            payload.append(UInt8((i // 17) & 0xFF))
        else:
            payload.append(UInt8(((i * 31) & 0xFFFFFFFF) >> 3 & 0xFF))
    for level in [0, 1, 6, 9]:
        var compressed = compress_zlib(payload, level)
        var inf = ZlibInflater(len(payload))
        var out = List[UInt8]()
        var idx = 0
        var byte = List[UInt8](length=1, fill=0)
        while not inf.is_done():
            var end = idx + 1 if idx < len(compressed) else idx
            var p = inf.decompress(compressed, idx, end, byte, 0, 1)
            idx += p.consumed
            if p.written > 0:
                out.append(byte[0])
            if not p.done and p.consumed == 0 and p.written == 0:
                raise Error("stalled")
        assert_true(same(out, payload))
        assert_equal(idx, len(compressed))
        assert_equal(inf.buffered_input(), 0)
        assert_equal(inf.total_out, len(payload))

    var bad = compress_zlib(bytes_of("hello streaming zlib world!"), 6)
    bad[len(bad) - 1] ^= 0xFF
    var inf2 = ZlibInflater()
    var out2 = List[UInt8](length=64, fill=0)
    var e1 = String()
    try:
        _ = inf2.decompress(bad, 0, len(bad), out2, 0, 64)
    except e:
        e1 = String(e)
    assert_equal(e1, "ChecksumMismatch")

    var z = compress_zlib(List[UInt8](length=4096, fill=65), 6)
    var inf3 = ZlibInflater(100)
    var buf = List[UInt8](length=256, fill=0)
    e1 = String()
    try:
        _ = inf3.decompress(z, 0, len(z), buf, 0, 256)
    except e:
        e1 = String(e)
    assert_equal(e1, "OutputLimitExceeded")

    var with_tail = compress_zlib(bytes_of("abc"), 6)
    with_tail.append(0x42)
    var inf4 = ZlibInflater()
    var b3 = List[UInt8](length=3, fill=0)
    var p = inf4.decompress(with_tail, 0, len(with_tail), b3, 0, 3)
    assert_equal(p.written, 3)
    assert_true(p.done)
    assert_equal((len(with_tail) - p.consumed) + inf4.buffered_input(), 1)


def test_zlib_inflater_latches_terminal_error() raises:
    var valid = compress_zlib(bytes_of("hello"), 6)
    var inf = ZlibInflater()
    var out = List[UInt8](length=16, fill=0)
    var bad_hdr: List[UInt8] = [0x00, 0x00]
    var e1 = String()
    try:
        _ = inf.decompress(bad_hdr, 0, 2, out, 0, 16)
    except e:
        e1 = String(e)
    assert_equal(e1, "InvalidHeader")
    assert_true(not inf.is_done())
    e1 = String()
    try:
        _ = inf.decompress(valid, 0, len(valid), out, 0, 16)
    except e:
        e1 = String(e)
    assert_equal(e1, "InvalidHeader")
    e1 = String()
    try:
        _ = inf.decompress(valid, 0, 0, out, 0, 0)
    except e:
        e1 = String(e)
    assert_equal(e1, "InvalidHeader")

    var bad_crc = compress_zlib(bytes_of("latch checksum"), 6)
    bad_crc[len(bad_crc) - 1] ^= 1
    var inf2 = ZlibInflater()
    var out2 = List[UInt8](length=32, fill=0)
    e1 = String()
    try:
        _ = inf2.decompress(bad_crc, 0, len(bad_crc), out2, 0, 32)
    except e:
        e1 = String(e)
    assert_equal(e1, "ChecksumMismatch")
    assert_true(not inf2.is_done())
    e1 = String()
    try:
        _ = inf2.decompress(bad_crc, 0, 0, out2, 0, 32)
    except e:
        e1 = String(e)
    assert_equal(e1, "ChecksumMismatch")

    var big = compress_zlib(List[UInt8](length=256, fill=90), 6)
    var inf3 = ZlibInflater(8)
    e1 = String()
    try:
        _ = inf3.decompress(big, 0, len(big), out2, 0, 32)
    except e:
        e1 = String(e)
    assert_equal(e1, "OutputLimitExceeded")
    var e2 = String()
    try:
        _ = inf3.decompress(big, 0, 0, out2, 0, 32)
    except e:
        e2 = String(e)
    assert_equal(e2, e1)


def run_stream_mode(z: List[UInt8], fast: Bool, in_chunk: Int, out_chunk: Int, mut out: List[UInt8]) -> String:
    var inf = ZlibInflater()
    inf.fast_enabled = fast
    var buf = List[UInt8](length=out_chunk, fill=0)
    var pos = 0
    var steps = 0
    try:
        while not inf.is_done():
            var end = min(pos + in_chunk, len(z)) if pos < len(z) else pos
            var p = inf.decompress(z, pos, end, buf, 0, out_chunk)
            pos += p.consumed
            for i in range(p.written):
                out.append(buf[i])
            steps += 1
            if not p.done and p.consumed == 0 and p.written == 0:
                return "STALL"
    except e:
        return String(e) + ":" + String(inf.total_out)
    return "OK"


def test_fast_path_matches_general_loop() raises:
    """Stream and one-shot fast paths give the same output/errors as the general loop, incl. corrupt input."""
    var data = List[UInt8]()
    var seed = UInt64(99)
    for i in range(60000):
        seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        if i % 3000 < 1500:
            data.append(UInt8((i // 7) & 0x1F))
        else:
            data.append(UInt8(seed >> 56))
    var cases = 0
    for level in [1, 6, 9]:
        var z0 = compress_zlib(data, level)
        for variant in range(60):
            var z = z0.copy()
            if variant > 0:
                seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
                var at = Int(seed >> 33) % len(z)
                z[at] ^= UInt8(1 << (variant % 8))
                if variant % 5 == 0:
                    z.shrink(at)
            for ci in range(3):
                var in_chunk = 4096 if ci == 0 else (65536 if ci == 1 else 300)
                var out_chunk = 5000 if ci != 2 else 70000
                var oa = List[UInt8]()
                var ob = List[UInt8]()
                var ra = run_stream_mode(z, True, in_chunk, out_chunk, oa)
                var rb = run_stream_mode(z, False, in_chunk, out_chunk, ob)
                assert_equal(ra, rb)
                assert_true(same(oa, ob))
                cases += 1
            # one-shot (raw payload after the 2-byte zlib header)
            var raw = slice_of(z, 2, len(z))
            var sa = InflateScratch()
            var sb = InflateScratch()
            sb.fast_enabled = False
            var xa = List[UInt8]()
            var xb = List[UInt8]()
            var ea = String("OK")
            var eb = String("OK")
            try:
                _ = inflate_raw_stream_with_limits(raw, 0, xa, InflateLimits.new(INT_MAX), sa)
            except e:
                ea = String(e)
            try:
                _ = inflate_raw_stream_with_limits(raw, 0, xb, InflateLimits.new(INT_MAX), sb)
            except e:
                eb = String(e)
            assert_equal(ea, eb)
            if ea == "OK":
                assert_true(same(xa, xb))
            cases += 1
    assert_true(cases > 500)


# ----- ZlibDeflater -----


def stream_compress(data: List[UInt8], level: Int, chunks: List[Int]) -> List[UInt8]:
    var out: List[UInt8] = [0xAA, 0x55]
    var d = ZlibDeflater(level)
    var pos = 0
    var ci = 0
    while pos < len(data):
        var step = max(chunks[ci % len(chunks)], 1)
        var end = min(pos + step, len(data))
        d.write(data, pos, end, out)
        pos = end
        ci += 1
    d.finish(out)
    return slice_of(out, 2, len(out))


def test_zlib_deflater_matches_one_shot() raises:
    for level in [0, 1, 6, 9, 255]:
        var expected = compress_zlib(List[UInt8](), level)
        assert_true(same(stream_compress(List[UInt8](), level, [1]), expected))
        var out = List[UInt8]()
        var d = ZlibDeflater(level)
        d.write(List[UInt8](), 0, 0, out)
        d.finish(out)
        assert_true(same(out, expected))

    var stored_src = List[UInt8](length=140000, fill=0)
    var seed = UInt64(0x123456789ABCDEF0)
    for i in range(len(stored_src)):
        seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        stored_src[i] = UInt8(seed >> 56)
    var lens: List[Int] = [1, 65534, 65535, 65536, 131069, 131070, 131071, 140000]
    for li in range(len(lens)):
        var slice = slice_of(stored_src, 0, lens[li])
        var expected = compress_zlib(slice, 0)
        var cases = List[List[Int]]()
        cases.append([13])
        cases.append([1, 10240])
        cases.append([65535])
        cases.append([65536])
        cases.append([100000])
        cases.append([lens[li]])
        for ci in range(len(cases)):
            assert_true(same(stream_compress(slice, 0, cases[ci]), expected))

    var mixed = List[UInt8](length=600000, fill=0)
    for i in range(len(mixed)):
        seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        mixed[i] = UInt8(seed >> 56)
    for i in range(40000):
        mixed[i] = 0x7E
    for i in range(40000, 120000):
        mixed[i] = UInt8((i * 7 + (i >> 5)) & 0x0F)
    for i in range(16000):
        mixed[245000 + i] = mixed[120000 + i]
    for i in range(16000):
        mixed[245000 + 32768 + i] = mixed[245000 + i]
    for i in range(300000, 360000):
        mixed[i] = 0
    for i in range(40000):
        mixed[500000 + i] = mixed[40000 + i]

    for level in [1, 2, 3, 6]:
        var expected = compress_zlib(mixed, level)
        var cases = List[List[Int]]()
        cases.append([1, 10240])
        cases.append([261, 262, 263])
        cases.append([65535])
        cases.append([300000])
        for ci in range(len(cases)):
            assert_true(same(stream_compress(mixed, level, cases[ci]), expected))

    var blens: List[Int] = [261881, 261882, 262143, 262144, 262145, 310000]
    for bi in range(len(blens)):
        var slice = slice_of(mixed, 0, blens[bi])
        var expected = compress_zlib(slice, 3)
        var got = stream_compress(slice, 3, [1, 10240])
        assert_true(same(got, expected))
        assert_true(same(decompress_zlib(got), slice))
    var tail = slice_of(mixed, 0, 300000)
    var expected9 = compress_zlib(tail, 9)
    assert_true(same(stream_compress(tail, 9, [1, 10240]), expected9))
    assert_true(same(stream_compress(tail, 255, [262144]), expected9))


# ----- Readers / writers -----


struct MemReader(Reader):
    var data: List[UInt8]
    var pos: Int
    var max_take: Int

    def __init__(out self, var data: List[UInt8], max_take: Int = INT_MAX):
        self.data = data^
        self.pos = 0
        self.max_take = max_take

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        var n = min(min(len(buf), len(self.data) - self.pos), self.max_take)
        for i in range(n):
            buf[i] = self.data[self.pos + i]
        self.pos += n
        return n


struct FlakyReader(Reader):
    var data: List[UInt8]
    var pos: Int
    var step: Int
    var yields: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.step = 0
        self.yields = 0

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        self.step += 1
        if self.step == 1 or self.step == 3 or (self.pos == len(self.data) and self.yields < 3):
            self.yields += 1
            raise Error("IO:WouldBlock")
        if self.step == 4:
            raise Error("IO:Interrupted")
        if self.pos >= len(self.data):
            return 0
        var take = min(min(len(buf), 7), len(self.data) - self.pos)
        for i in range(take):
            buf[i] = self.data[self.pos + i]
        self.pos += take
        return take


struct PrefixThenRepeat(Reader):
    """`Cursor(prefix).chain(CountedRepeat)`; asserts the repeat reader is read at most `max_reads` times."""

    var prefix: List[UInt8]
    var pos: Int
    var byte: UInt8
    var reads: Int
    var max_reads: Int

    def __init__(out self, var prefix: List[UInt8], byte: UInt8, max_reads: Int):
        self.prefix = prefix^
        self.pos = 0
        self.byte = byte
        self.reads = 0
        self.max_reads = max_reads

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        if self.pos < len(self.prefix):
            var n = min(len(buf), len(self.prefix) - self.pos)
            for i in range(n):
                buf[i] = self.prefix[self.pos + i]
            self.pos += n
            return n
        if self.reads >= self.max_reads:
            raise Error("TEST: decoder read past bound")
        self.reads += 1
        for i in range(len(buf)):
            buf[i] = self.byte
        return len(buf)


struct OnceThenBlock(Reader):
    var data: List[UInt8]
    var taken: Bool

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.taken = False

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        if not self.taken:
            self.taken = True
            for i in range(len(self.data)):
                buf[i] = self.data[i]
            return len(self.data)
        raise Error("IO:WouldBlock")


struct OverReader(Reader):
    def __init__(out self):
        pass

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        return len(buf) + 1


struct FailOnce(Reader):
    var reads: Int
    var over_read: Bool

    def __init__(out self, over_read: Bool):
        self.reads = 0
        self.over_read = over_read

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        self.reads += 1
        if self.reads != 1:
            raise Error("TEST: decoder polled reader after fatal I/O error")
        if self.over_read:
            return len(buf) + 1
        raise Error("IO:BrokenPipe")


struct TransientThenFail(Reader):
    var n: Int

    def __init__(out self):
        self.n = 0

    def read(mut self, mut buf: List[UInt8]) raises -> Int:
        self.n += 1
        if self.n == 1:
            raise Error("IO:Interrupted")
        if self.n == 2:
            raise Error("IO:WouldBlock")
        if self.n == 3:
            raise Error("IO:ConnectionReset")
        raise Error("TEST: polled after fatal")


struct SharedBuf(Writer):
    var bytes: List[UInt8]
    var flushes: Int

    def __init__(out self):
        self.bytes = List[UInt8]()
        self.flushes = 0

    def write(mut self, buf: List[UInt8], pos: Int) raises -> Int:
        for i in range(pos, len(buf)):
            self.bytes.append(buf[i])
        return len(buf) - pos

    def flush(mut self) raises:
        self.flushes += 1


def kind_of_read[R: Reader](mut dec: Decoder[R], mut out: List[UInt8]) -> String:
    try:
        _ = dec.read(out)
    except e:
        return error_kind(String(e))
    return "OK"


def msg_of_read[R: Reader](mut dec: Decoder[R], mut out: List[UInt8]) -> String:
    try:
        _ = dec.read(out)
    except e:
        return String(e)
    return "OK"


def test_adapters_round_trip() raises:
    var msg = repeat_bytes("streaming adapter round-trip across raw, zlib, and gzip!", 200)
    for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
        var enc = Encoder[SharedBuf](SharedBuf(), fmt, 6)
        var pos = 0
        while pos < len(msg):
            var e = min(pos + 137, len(msg))
            enc.write(msg, pos, e)
            pos = e
        enc.finish()
        var wire = enc.writer.bytes.copy()
        var dec = Decoder[MemReader](MemReader(wire.copy()), fmt, len(msg))
        var out = List[UInt8]()
        var buf = List[UInt8](length=73, fill=0)
        while True:
            var n = dec.read(buf)
            if n == 0:
                break
            for i in range(n):
                out.append(buf[i])
        assert_true(same(out, msg))
        var capped = Decoder[MemReader](MemReader(wire^), fmt, len(msg) - 1)
        var discard = List[UInt8]()
        var failed = False
        try:
            capped.read_to_end(discard)
        except:
            failed = True
        assert_true(failed)
    assert_equal(error_kind("UnexpectedEof"), "UnexpectedEof")
    assert_equal(error_kind("TooManyBlocks"), "InvalidData")


def test_encoder_flush_emits_sync_flush_before_finish() raises:
    for level in [0, 1, 6, 9]:
        for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
            var enc = Encoder[SharedBuf](SharedBuf(), fmt, level)
            var first = bytes_of("first flushed chunk! ")
            enc.write(first, 0, len(first))
            assert_equal(len(enc.writer.bytes), 0)
            enc.flush()
            var after_first = enc.writer.bytes.copy()
            assert_true(len(after_first) > 0)
            var n = len(after_first)
            assert_true(
                after_first[n - 4] == 0 and after_first[n - 3] == 0 and after_first[n - 2] == 0xFF and after_first[n - 1] == 0xFF
            )
            assert_equal(enc.writer.flushes, 1)
            enc.flush()
            assert_equal(len(enc.writer.bytes), len(after_first))
            var expected = first.copy()
            for i in range(70):
                var piece = List[UInt8](length=12, fill=UInt8(65 + (i % 26)))
                enc.write(piece, 0, 12)
                enc.flush()
                expected.extend(piece^)
            enc.finish()
            var wire = enc.writer.bytes.copy()
            assert_true(len(wire) > len(after_first))
            var decoded: List[UInt8]
            if fmt == FORMAT_RAW:
                decoded = decompress_raw(wire)
            elif fmt == FORMAT_ZLIB:
                decoded = decompress_zlib(wire)
            else:
                decoded = decompress_gzip(wire)
            assert_true(same(decoded, expected))


def test_decoder_recovers_from_would_block_and_interrupted() raises:
    var payload = repeat_bytes("transient io recovery across wouldblock and eintr!", 20)
    for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
        var wire: List[UInt8]
        if fmt == FORMAT_RAW:
            wire = compress_raw(payload, 6)
        elif fmt == FORMAT_ZLIB:
            wire = compress_zlib(payload, 6)
        else:
            wire = compress_gzip(payload, 6)
        var dec = Decoder[FlakyReader](FlakyReader(wire^), fmt, len(payload))
        var out = List[UInt8]()
        var scratch = List[UInt8](length=31, fill=0)
        var would_blocks = 0
        while True:
            try:
                var n = dec.read(scratch)
                if n == 0:
                    break
                for i in range(n):
                    out.append(scratch[i])
            except e:
                assert_equal(error_kind(String(e)), "WouldBlock")
                would_blocks += 1
                assert_true(would_blocks < 16)
        assert_true(would_blocks >= 2)
        assert_true(same(out, payload))


def test_decoder_bounds_endless_input_rejects_tail_and_latches() raises:
    for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
        var dec = Decoder[PrefixThenRepeat](PrefixThenRepeat(List[UInt8](), 0xFF, 1), fmt, 64)
        var out = List[UInt8](length=32, fill=0)
        var first = msg_of_read(dec, out)
        assert_equal(error_kind(first), "InvalidData")
        assert_equal(msg_of_read(dec, out), first)

    var payload = bytes_of("no trailing bytes")
    for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
        var wire: List[UInt8]
        if fmt == FORMAT_RAW:
            wire = compress_raw(payload, 6)
        elif fmt == FORMAT_ZLIB:
            wire = compress_zlib(payload, 6)
        else:
            wire = compress_gzip(payload, 6)
        wire.append(0x99)
        var dec = Decoder[MemReader](MemReader(wire^), fmt, len(payload))
        var out = List[UInt8](length=64, fill=0)
        assert_equal(msg_of_read(dec, out), "TrailingData")
        assert_equal(msg_of_read(dec, out), "TrailingData")

    var m1: List[UInt8] = [0x1F, 0x8B, 0x08, 0x1E, 0, 0, 0, 0, 0, 0x03]
    m1.extend(u16le(2))
    m1.extend(bytes_of("AB"))
    m1.extend(bytes_of("file.txt\0"))
    m1.extend(bytes_of("note\0"))
    m1.extend(u16le(Int(crc32(m1) & 0xFFFF)))
    m1.extend(compress_raw(bytes_of("first-"), 6))
    m1.extend(u32le(crc32(bytes_of("first-"))))
    m1.extend(u32le(6))
    m1.extend(compress_gzip(bytes_of("second"), 6))
    var dec = Decoder[MemReader](MemReader(m1^), FORMAT_GZIP, 12)
    var out = List[UInt8]()
    dec.read_to_end(out)
    assert_true(same(out, bytes_of("first-second")))

    var fname_hdr: List[UInt8] = [0x1F, 0x8B, 0x08, 0x08, 0, 0, 0, 0, 0, 0x03]
    var dec2 = Decoder[PrefixThenRepeat](PrefixThenRepeat(fname_hdr^, 97, 160), FORMAT_GZIP)
    var o16 = List[UInt8](length=16, fill=0)
    assert_equal(msg_of_read(dec2, o16), "InvalidHeader")

    var empty_m = compress_gzip(List[UInt8](), 0)
    var flood = List[UInt8]()
    for _ in range(65):
        flood.extend(empty_m.copy())
    var dec3 = Decoder[MemReader](MemReader(flood^), FORMAT_GZIP)
    assert_equal(msg_of_read(dec3, o16), "TooManyBlocks")

    var p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b0000001, 7)
    p.push_msb(0, 5)
    p.push_msb(0, 7)
    var cross = compress_gzip(bytes_of("abc"), 6)
    cross.extend([UInt8(0x1F), 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0x03])
    cross.extend(p.finish())
    cross.extend(List[UInt8](length=8, fill=0))
    var dec4 = Decoder[MemReader](MemReader(cross^), FORMAT_GZIP)
    var o32 = List[UInt8](length=32, fill=0)
    assert_equal(msg_of_read(dec4, o32), "InvalidDistance")

    var dec5 = Decoder[OnceThenBlock](OnceThenBlock(compress_raw(bytes_of("streamed"), 6)), FORMAT_RAW)
    assert_equal(dec5.read(o32), 8)
    assert_true(same(slice_of(o32, 0, 8), bytes_of("streamed")))
    assert_equal(kind_of_read(dec5, o32), "WouldBlock")

    var dec6 = Decoder[OverReader](OverReader(), FORMAT_RAW)
    assert_equal(kind_of_read(dec6, o16), "InvalidData")


def test_decoder_latches_io_errors_and_caps_combined_gzip_header() raises:
    for fmt in [FORMAT_RAW, FORMAT_ZLIB, FORMAT_GZIP]:
        for oi in range(2):
            var expected = "BrokenPipe" if oi == 0 else "InvalidData"
            var dec = Decoder[FailOnce](FailOnce(oi == 1), fmt)
            var out = List[UInt8](length=16, fill=0)
            assert_equal(kind_of_read(dec, out), expected)
            assert_equal(kind_of_read(dec, out), expected)
            var empty = List[UInt8]()
            assert_equal(kind_of_read(dec, empty), expected)

    var dec = Decoder[TransientThenFail](TransientThenFail(), FORMAT_GZIP)
    var o16 = List[UInt8](length=16, fill=0)
    assert_equal(kind_of_read(dec, o16), "WouldBlock")
    assert_equal(kind_of_read(dec, o16), "ConnectionReset")
    assert_equal(kind_of_read(dec, o16), "ConnectionReset")

    var KIB = 1024
    var MIB = 1024 * 1024
    var combined: List[UInt8] = [0x1F, 0x8B, 0x08, 0x18, 0, 0, 0, 0, 0, 0x03]
    combined.extend(List[UInt8](length=600 * KIB, fill=97))
    combined.append(0)
    combined.extend(List[UInt8](length=600 * KIB, fill=98))
    combined.append(0)
    combined.extend(compress_raw(bytes_of("no"), 0))
    combined.extend(u32le(crc32(bytes_of("no"))))
    combined.extend(u32le(2))
    var dc = Decoder[MemReader](MemReader(combined^), FORMAT_GZIP)
    assert_equal(msg_of_read(dc, o16), "InvalidHeader")
    assert_equal(msg_of_read(dc, o16), "InvalidHeader")

    var out = List[UInt8]()
    var d1 = Decoder[MemReader](MemReader(make_member(MIB - 25, 10, True, bytes_of("ok"))), FORMAT_GZIP)
    d1.read_to_end(out)
    assert_true(same(out, bytes_of("ok")))
    var d2 = Decoder[MemReader](MemReader(make_member(MIB - 24, 10, True, bytes_of("no"))), FORMAT_GZIP)
    assert_equal(msg_of_read(d2, o16), "InvalidHeader")

    var two = make_member(600 * KIB, 0, False, bytes_of("hi"))
    two.extend(make_member(600 * KIB, 0, False, bytes_of("!")))
    out = List[UInt8]()
    var d3 = Decoder[MemReader](MemReader(two^), FORMAT_GZIP)
    d3.read_to_end(out)
    assert_true(same(out, bytes_of("hi!")))


def make_member(fname_len: Int, fextra_len: Int, with_hcrc: Bool, body: List[UInt8]) -> List[UInt8]:
    var flg = 0x08
    if fextra_len > 0:
        flg |= 0x04
    if with_hcrc:
        flg |= 0x02
    var m: List[UInt8] = [0x1F, 0x8B, 0x08, UInt8(flg), 0, 0, 0, 0, 0, 0x03]
    if fextra_len > 0:
        m.extend(u16le(fextra_len))
        m.extend(List[UInt8](length=fextra_len, fill=120))
    m.extend(List[UInt8](length=fname_len, fill=97))
    m.append(0)
    if with_hcrc:
        m.extend(u16le(Int(crc32(m) & 0xFFFF)))
    m.extend(compress_raw(body, 0))
    m.extend(u32le(crc32(body)))
    m.extend(u32le(UInt32(len(body))))
    return m^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
