# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/tests/conformance.rs, tests/regressions.rs, src/inflate_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests ported from upstream (streaming/adapter tests are not ported).

Run from the repo root: `pixi run mojo run --Werror -I deflate deflate/test_deflate.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true
from std.pathlib import Path
from rune_deflate.checksum import Adler32, Crc32, adler32, crc32, crc32_combine
from rune_deflate.container import (
    GzipLimits,
    compress_gzip,
    compress_zlib,
    decompress_gzip,
    decompress_gzip_limit,
    decompress_gzip_stream_with_limits,
    decompress_gzip_with_limits,
    decompress_zlib,
    decompress_zlib_limit,
)
from rune_deflate.deflate import compress_raw
from rune_deflate.inflate import (
    InflateLimits,
    InflateScratch,
    decompress_raw,
    decompress_raw_limit,
    inflate_raw_stream,
    inflate_raw_stream_with_limits,
)


struct BitPacker(Copyable):
    var out: List[UInt8]
    var buf: UInt64
    var len: Int

    def __init__(out self):
        self.out = List[UInt8]()
        self.buf = 0
        self.len = 0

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


def prng_bytes(length: Int, seed_in: UInt64) -> List[UInt8]:
    var seed = seed_in
    var out = List[UInt8](capacity=length)
    for _ in range(length):
        seed = seed + UInt64(0x9E3779B97F4A7C15)
        var z = seed
        z = (z ^ (z >> 30)) * UInt64(0xBF58476D1CE4E5B9)
        z = (z ^ (z >> 27)) * UInt64(0x94D049BB133111EB)
        out.append(UInt8((z ^ (z >> 31)) & 0xFF))
    return out^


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


def raw_err(src: List[UInt8]) -> String:
    try:
        _ = decompress_raw(src)
    except e:
        return String(e)
    return "OK"


def zlib_err(src: List[UInt8]) -> String:
    try:
        _ = decompress_zlib(src)
    except e:
        return String(e)
    return "OK"


def gzip_err(src: List[UInt8]) -> String:
    try:
        _ = decompress_gzip(src)
    except e:
        return String(e)
    return "OK"


def scalar_adler32(bytes: List[UInt8]) -> UInt32:
    var a = UInt32(1)
    var b = UInt32(0)
    for i in range(len(bytes)):
        a = (a + UInt32(bytes[i])) % 65521
        b = (b + a) % 65521
    return (b << 16) | a


def slice_of(src: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(src[i])
    return out^


def build_fixed_zero_bomb(zero_bytes: Int) -> List[UInt8]:
    var p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b00110000, 8)
    var remaining = zero_bytes - 1
    while remaining >= 258:
        p.push_msb(0b11000101, 8)
        p.push(0, 5)
        remaining -= 258
    while remaining >= 3:
        var chunk = min(remaining, 10)
        var sym = 257 + (chunk - 3)
        p.push_msb(sym - 256, 7)
        p.push(0, 5)
        remaining -= chunk
    for _ in range(remaining):
        p.push_msb(0b00110000, 8)
    p.push_msb(0, 7)
    return p.finish()


def test_known_answer_checksums_and_incremental() raises:
    assert_equal(crc32(List[UInt8]()), 0)
    assert_equal(crc32(bytes_of("123456789")), 0xCBF43926)
    assert_equal(crc32(bytes_of("Hello, world!")), 0xEBE6C6E6)
    assert_equal(adler32(List[UInt8]()), 1)
    assert_equal(adler32(bytes_of("123456789")), 0x091E01DE)
    assert_equal(adler32(bytes_of("Hello, world!")), 0x205E048A)
    assert_equal(adler32(bytes_of("Wikipedia")), 0x11E60398)

    var data = prng_bytes(20000, 0x1234)
    var full_crc = crc32(data)
    var full_adler = adler32(data)
    var steps: List[Int] = [1, 3, 7, 8, 9, 15, 16, 17, 1024, 5552, 5553]
    for si in range(len(steps)):
        var step = steps[si]
        var ch = Crc32()
        var ah = Adler32()
        var i = 0
        while i < len(data):
            var e = min(i + step, len(data))
            ch.update(data, i, e)
            ah.update(data, i, e)
            i = e
        assert_equal(ch.checksum(), full_crc)
        assert_equal(ah.checksum(), full_adler)

    var split = 7331
    var c1 = crc32(data, 0, split)
    var c2 = crc32(data, split)
    var resumed = Crc32.from_checksum(c1)
    resumed.update(data, split)
    assert_equal(resumed.finalize(), full_crc)
    assert_equal(crc32_combine(c1, c2, UInt64(len(data) - split)), full_crc)
    assert_equal(crc32_combine(c1, 0, 0), c1)
    var combined = Crc32.from_checksum(c1)
    combined.combine(c2, UInt64(len(data) - split))
    assert_equal(combined.finalize(), full_crc)

    var a1 = adler32(data, 0, split)
    var a_resumed = Adler32.from_checksum(a1)
    a_resumed.update(data, split)
    assert_equal(a_resumed.finalize(), full_adler)

    var ff = List[UInt8](length=5552 * 3 + 19, fill=0xFF)
    assert_equal(adler32(ff), scalar_adler32(ff))


def test_adler32_nmax_boundaries_and_overflow_stress() raises:
    for length in range(65):
        var data = prng_bytes(length, UInt64(0x1234 + length))
        assert_equal(adler32(data), scalar_adler32(data))
    var lens: List[Int] = [5551, 5552, 5553, 11103, 11104, 11105]
    for i in range(len(lens)):
        var data = prng_bytes(lens[i], UInt64(0x5678 + lens[i]))
        assert_equal(adler32(data), scalar_adler32(data))
    var ff_nmax = List[UInt8](length=5552, fill=0xFF)
    var ff_triple = List[UInt8](length=5552 * 3, fill=0xFF)
    assert_equal(adler32(ff_nmax), 0xF18F9B8C)
    assert_equal(adler32(ff_triple), 0x29A0D2B1)
    var worst = Adler32.from_checksum(0xFFF0FFF0)
    worst.update(ff_nmax)
    assert_equal(worst.finalize(), 0xC62E9B8A)
    var data = prng_bytes(12000, 0x9ABCDEF0)
    var expected = scalar_adler32(data)
    var steps: List[Int] = [1, 3, 7, 15, 16, 17, 31, 64, 5551, 5552, 5553]
    for si in range(len(steps)):
        var h = Adler32()
        var i = 0
        while i < len(data):
            var e = min(i + steps[si], len(data))
            h.update(data, i, e)
            h.update(data, e, e)
            i = e
        assert_equal(h.checksum(), expected)


def test_known_answer_rfc_vectors() raises:
    var empty_raw: List[UInt8] = [0x03, 0x00]
    var empty_zlib: List[UInt8] = [0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
    var empty_gzip: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0x0A, 0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    assert_equal(len(decompress_raw(empty_raw)), 0)
    assert_equal(len(decompress_zlib(empty_zlib)), 0)
    assert_equal(len(decompress_gzip(empty_gzip)), 0)
    assert_true(same(compress_zlib(List[UInt8](), 6), empty_zlib))
    var gz9: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0x02, 0x03, 0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    assert_true(same(compress_gzip(List[UInt8](), 9), gz9))

    var hello = bytes_of("Hello, world!")
    var hello_raw: List[UInt8] = [0xF3, 0x48, 0xCD, 0xC9, 0xC9, 0xD7, 0x51, 0x28, 0xCF, 0x2F, 0xCA, 0x49, 0x51, 0x04, 0x00]
    var hello_zlib: List[UInt8] = [0x78, 0x9C, 0xF3, 0x48, 0xCD, 0xC9, 0xC9, 0xD7, 0x51, 0x28, 0xCF, 0x2F, 0xCA, 0x49, 0x51, 0x04, 0x00, 0x20, 0x5E, 0x04, 0x8A]
    var hello_gzip: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0x0A, 0xF3, 0x48, 0xCD, 0xC9, 0xC9, 0xD7, 0x51, 0x28, 0xCF, 0x2F, 0xCA, 0x49, 0x51, 0x04, 0x00, 0xE6, 0xC6, 0xE6, 0xEB, 0x0D, 0, 0, 0]
    assert_true(same(decompress_raw(hello_raw), hello))
    assert_true(same(decompress_zlib(hello_zlib), hello))
    assert_true(same(decompress_gzip(hello_gzip), hello))
    var digits_zlib: List[UInt8] = [0x78, 0x9C, 0x33, 0x34, 0x32, 0x36, 0x31, 0x35, 0x33, 0xB7, 0xB0, 0x04, 0x00, 0x09, 0x1E, 0x01, 0xDE]
    assert_true(same(decompress_zlib(digits_zlib), bytes_of("123456789")))


def cycle_bytes(pat: String, n: Int) -> List[UInt8]:
    var p = bytes_of(pat)
    var out = List[UInt8](capacity=n)
    for i in range(n):
        out.append(p[i % len(p)])
    return out^


def test_round_trip_all_levels_and_patterns() raises:
    var dist32768 = prng_bytes(32768, 0xDEAD)
    for i in range(4096):
        dist32768.append(dist32768[i])
    var skewed = List[UInt8]()
    for sym in range(256):
        var count = 1
        if sym >= 200:
            count = 1 << min((sym - 200) // 4, 10)
        for _ in range(count):
            skewed.append(UInt8(sym))
    var names: List[String] = ["empty", "one", "two", "three_same", "ascii", "rle_dist1", "rle_dist2", "rle_dist3", "dist_32768", "incompressible", "skewed"]
    var cases = List[List[UInt8]]()
    cases.append(List[UInt8]())
    cases.append([UInt8(42)])
    cases.append([UInt8(1), UInt8(2)])
    cases.append([UInt8(7), UInt8(7), UInt8(7)])
    cases.append(cycle_bytes("The quick brown fox jumps over the lazy dog.\n", 9000))
    cases.append(List[UInt8](length=65537, fill=0x55))
    cases.append(cycle_bytes("AB", 12345))
    cases.append(cycle_bytes("XYZ", 12346))
    cases.append(dist32768^)
    cases.append(prng_bytes(10000, 0xCAFE))
    cases.append(skewed^)
    for level in range(10):
        for ci in range(len(cases)):
            ref input = cases[ci]
            var packed = compress_raw(input, level)
            assert_true(same(decompress_raw(packed), input))
            if names[ci] == "incompressible":
                assert_true(len(packed) <= len(input) + 6)
            if names[ci] == "rle_dist1" and level >= 1:
                assert_true(len(packed) < 1000)
            assert_true(same(decompress_zlib(compress_zlib(input, level)), input))
            assert_true(same(decompress_gzip(compress_gzip(input, level)), input))
    var multi_block = prng_bytes(270000, 0xBEEF)
    var mixed = List[UInt8]()
    for i in range(7):
        mixed.extend(prng_bytes(20000, UInt64(i + 1)))
        mixed.extend(List[UInt8](length=20000, fill=UInt8((i * 37) & 0xFF)))
    for level in [0, 1, 6, 9]:
        assert_true(same(decompress_zlib(compress_zlib(multi_block, level)), multi_block))
        assert_true(same(decompress_zlib(compress_zlib(mixed, level)), mixed))
    var hh = bytes_of("hello hello hello")
    assert_true(same(compress_raw(hh, 255), compress_raw(hh, 9)))


def test_decompresses_real_repo_assets() raises:
    var base = Path("upstream/src/crates/rune-text-fonts/assets/")
    var p = base / "Inter-Regular.ttf.deflate"
    if not p.exists():
        return
    var packed = List[UInt8](p.read_bytes())
    var out = List[UInt8]()
    var consumed = inflate_raw_stream(packed, 0, out, 1048576)
    assert_equal(consumed, len(packed))
    assert_equal(len(out), 411640)
    assert_equal(out[1], 1)
    assert_equal(crc32(out), 0x8C2B41A6)
    var repacked = compress_raw(out, 6)
    assert_true(len(repacked) < 230000)
    assert_true(same(decompress_raw(repacked), out))


def u16le(v: Int) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]


def u32le(v: UInt32) -> List[UInt8]:
    return [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]


def test_gzip_optional_headers_and_concatenated_members() raises:
    var payload1 = bytes_of("first member payload repeated repeated repeated")
    var payload2 = List[UInt8]()
    var payload3 = bytes_of("third member payload!")
    var m1: List[UInt8] = [0x1F, 0x8B, 0x08, 0x02 | 0x04 | 0x08 | 0x10, 1, 2, 3, 4, 0, 3]
    var extra = bytes_of("rune-extra")
    m1.extend(u16le(len(extra)))
    m1.extend(extra^)
    m1.extend(bytes_of("hello.txt\0"))
    m1.extend(bytes_of("a header comment\0"))
    var hcrc_pos = len(m1)
    var hcrc = Int(crc32(m1) & 0xFFFF)
    m1.extend(u16le(hcrc))
    m1.extend(compress_raw(payload1, 6))
    m1.extend(u32le(crc32(payload1)))
    m1.extend(u32le(UInt32(len(payload1))))

    var bad_hcrc = m1.copy()
    bad_hcrc[hcrc_pos] ^= 1
    assert_equal(gzip_err(bad_hcrc), "InvalidHeader")

    var concat = m1.copy()
    concat.extend(compress_gzip(payload2, 1))
    concat.extend(compress_gzip(payload3, 9))
    var expected = payload1.copy()
    expected.extend(payload3.copy())
    assert_true(same(decompress_gzip(concat), expected))

    var with_tail = concat.copy()
    with_tail.extend(bytes_of("TAIL"))
    assert_equal(gzip_err(with_tail), "TrailingData")
    var out = List[UInt8]()
    var scratch = InflateScratch()
    var consumed = decompress_gzip_stream_with_limits(with_tail, 0, out, GzipLimits.new(1024), scratch)
    assert_equal(consumed, len(concat))
    assert_true(same(out, expected))

    var limited = False
    try:
        _ = decompress_gzip_limit(concat, len(payload1) + 1)
    except e:
        limited = String(e) == "OutputLimitExceeded"
    assert_true(limited)


def test_rejects_bombs_truncations_and_corrupt_streams() raises:
    var bomb = build_fixed_zero_bomb(100000)
    assert_equal(len(decompress_raw(bomb)), 100000)
    var limited = False
    try:
        _ = decompress_raw_limit(bomb, 1024)
    except e:
        limited = String(e) == "OutputLimitExceeded"
    assert_true(limited)

    var stored = compress_raw(List[UInt8](length=2000, fill=1), 0)
    limited = False
    try:
        _ = decompress_raw_limit(stored, 1000)
    except e:
        limited = String(e) == "OutputLimitExceeded"
    assert_true(limited)

    var out = List[UInt8](capacity=4096)
    limited = False
    try:
        _ = inflate_raw_stream(bomb, 0, out, 512)
    except e:
        limited = String(e) == "OutputLimitExceeded"
    assert_true(limited)

    var sample = bytes_of("truncate every single prefix of this compressed stream!")
    var raw = compress_raw(sample, 6)
    for cut in range(len(raw)):
        assert_true(raw_err(slice_of(raw, 0, cut)) != "OK")
    var zl = compress_zlib(sample, 6)
    for cut in range(len(zl)):
        assert_true(zlib_err(slice_of(zl, 0, cut)) != "OK")
    var gz = compress_gzip(sample, 6)
    for cut in range(len(gz)):
        assert_true(gzip_err(slice_of(gz, 0, cut)) != "OK")

    assert_equal(raw_err([UInt8(0b00000111)]), "InvalidBlockType")
    assert_equal(raw_err([UInt8(0x01), 0x02, 0x00, 0x00, 0x00, 0x61, 0x62]), "InvalidStoredLength")

    var p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b11000110, 8)
    assert_equal(raw_err(p.finish()), "InvalidSymbol")

    p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b00110000, 8)
    p.push_msb(0b0000001, 7)
    p.push_msb(30, 5)
    assert_equal(raw_err(p.finish()), "InvalidSymbol")

    p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b0000001, 7)
    p.push_msb(0, 5)
    assert_equal(raw_err(p.finish()), "InvalidDistance")

    p = BitPacker()
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b0000001, 7)
    p.push_msb(0, 5)
    p.push_msb(0, 7)
    var backref = p.finish()
    var prefix = bytes_of("secret")
    var bad = False
    try:
        _ = inflate_raw_stream(backref, 0, prefix, 1024)
    except e:
        bad = String(e) == "InvalidDistance"
    assert_true(bad)

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(30, 5)
    p.push(0, 5)
    p.push(0, 4)
    assert_equal(raw_err(p.finish()), "InvalidDynamicHeader")

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(0, 5)
    p.push(0, 5)
    p.push(0, 4)
    p.push(1, 3)
    p.push(1, 3)
    p.push(1, 3)
    p.push(0, 3)
    assert_equal(raw_err(p.finish()), "InvalidHuffmanTree")

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(0, 5)
    p.push(0, 5)
    p.push(0, 4)
    p.push(1, 3)
    p.push(0, 3)
    p.push(0, 3)
    p.push(0, 3)
    assert_equal(raw_err(p.finish()), "InvalidHuffmanTree")

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(0, 5)
    p.push(0, 5)
    p.push(0, 4)
    p.push(1, 3)
    p.push(0, 3)
    p.push(1, 3)
    p.push(0, 3)
    p.push(0, 1)
    assert_equal(raw_err(p.finish()), "InvalidDynamicHeader")

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(0, 5)
    p.push(0, 5)
    p.push(0, 4)
    p.push(0, 3)
    p.push(0, 3)
    p.push(1, 3)
    p.push(1, 3)
    p.push(1, 1)
    p.push(127, 7)
    p.push(1, 1)
    p.push(109, 7)
    assert_equal(raw_err(p.finish()), "InvalidHuffmanTree")

    p = BitPacker()
    p.push(1, 1)
    p.push(2, 2)
    p.push(0, 5)
    p.push(0, 5)
    p.push(0, 4)
    p.push(0, 3)
    p.push(0, 3)
    p.push(1, 3)
    p.push(1, 3)
    p.push(1, 1)
    p.push(127, 7)
    p.push(1, 1)
    p.push(127, 7)
    assert_equal(raw_err(p.finish()), "InvalidDynamicHeader")

    p = BitPacker()
    for _ in range(70):
        p.push(0b010, 10)
    p.push(0b011, 10)
    assert_equal(raw_err(p.finish()), "TooManyBlocks")

    assert_equal(zlib_err([UInt8(0x78), 0x9D, 0x03, 0x00, 0, 0, 0, 1]), "InvalidHeader")
    assert_equal(zlib_err([UInt8(0x88), 0x06, 0x03, 0x00, 0, 0, 0, 1]), "InvalidHeader")
    assert_equal(zlib_err([UInt8(0x78), 0xBB, 0, 0, 0, 1]), "UnsupportedPresetDict")
    assert_equal(zlib_err([UInt8(0x78), 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x02]), "ChecksumMismatch")
    assert_equal(zlib_err([UInt8(0x78), 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01, 0x99]), "TrailingData")
    limited = False
    try:
        _ = decompress_zlib_limit(compress_zlib(bytes_of("hello world"), 6), 5)
    except e:
        limited = String(e) == "OutputLimitExceeded"
    assert_true(limited)

    assert_equal(gzip_err(List[UInt8]()), "UnexpectedEof")
    var bad_gz = compress_gzip(bytes_of("abc"), 6)
    bad_gz[3] = 0x20
    assert_equal(gzip_err(bad_gz), "InvalidHeader")
    var bad_crc = compress_gzip(bytes_of("abc"), 6)
    bad_crc[len(bad_crc) - 8] ^= 0xFF
    assert_equal(gzip_err(bad_crc), "ChecksumMismatch")
    var bad_isize = compress_gzip(bytes_of("abc"), 6)
    bad_isize[len(bad_isize) - 4] ^= 1
    assert_equal(gzip_err(bad_isize), "LengthMismatch")
    var empty_m = compress_gzip(List[UInt8](), 6)
    var flood = List[UInt8]()
    for _ in range(70):
        flood.extend(empty_m.copy())
    assert_equal(gzip_err(flood), "TooManyBlocks")

    var buf = List[UInt8]()
    bad = False
    try:
        _ = inflate_raw_stream([UInt8(0x03), 0x00], 3, buf, 16)
    except e:
        bad = String(e) == "UnexpectedEof"
    assert_true(bad)


def test_single_symbol_dynamic_trees_and_empty_dist() raises:
    var order: List[Int] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1]
    for variant in range(2):
        var p = BitPacker()
        p.push(1, 1)
        p.push(2, 2)
        p.push(0, 5)
        p.push(0, 5)
        p.push(14, 4)
        for i in range(18):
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
        p.push_msb(0b10, 2)
        p.push(variant, 1)
        if variant == 0:
            assert_equal(len(decompress_raw(p.finish())), 0)
        else:
            assert_equal(raw_err(p.finish()), "InvalidHuffmanTree")

    var inc = BitPacker()
    inc.push(1, 1)
    inc.push(2, 2)
    inc.push(0, 5)
    inc.push(0, 5)
    inc.push(13, 4)
    for i in range(17):
        var sym = order[i]
        var l = 0
        if sym == 18:
            l = 1
        elif sym == 0 or sym == 2:
            l = 2
        inc.push(l, 3)
    inc.push_msb(0b11, 2)
    inc.push_msb(0, 1)
    inc.push(127, 7)
    inc.push_msb(0, 1)
    inc.push(106, 7)
    inc.push_msb(0b11, 2)
    inc.push_msb(0b10, 2)
    assert_equal(raw_err(inc.finish()), "InvalidHuffmanTree")

    var fib = List[UInt8]()
    var a = 1
    var b = 1
    for sym in range(20):
        for _ in range(a):
            fib.append(UInt8(sym))
        var nxt = a + b
        a = b
        b = nxt
    var seed = UInt64(0x517CC1B727220A95)
    var i = len(fib) - 1
    while i >= 1:
        seed = seed + UInt64(0x9E3779B97F4A7C15)
        var j = Int(seed % UInt64(i + 1))
        var t = fib[i]
        fib[i] = fib[j]
        fib[j] = t
        i -= 1
    var packed = compress_raw(fib, 6)
    assert_true(same(decompress_raw(packed), fib))


def test_empty_block_and_member_limits() raises:
    var synced = List[UInt8]()
    var expected = List[UInt8]()
    for i in range(80):
        synced.extend([UInt8(0x00), 0x01, 0x00, 0xFE, 0xFF, UInt8(i)])
        synced.extend([UInt8(0x00), 0x00, 0x00, 0xFF, 0xFF])
        expected.append(UInt8(i))
    synced.extend([UInt8(0x01), 0x00, 0x00, 0xFF, 0xFF])
    assert_true(same(decompress_raw(synced), expected))

    var out = List[UInt8]()
    var scratch = InflateScratch()
    var capped = InflateLimits.new(len(expected))
    capped.max_total_empty_blocks = 64
    var bad = False
    try:
        _ = inflate_raw_stream_with_limits(synced, 0, out, capped, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)

    var count = 4200
    var many = List[UInt8]()
    var many_expected = List[UInt8]()
    for i in range(count):
        var bfinal = 1 if i + 1 == count else 0
        many.extend([UInt8(bfinal), 0x01, 0x00, 0xFE, 0xFF, UInt8(i & 0xFF)])
        many_expected.append(UInt8(i & 0xFF))
    assert_true(same(decompress_raw(many), many_expected))
    out = List[UInt8]()
    var strict = InflateLimits.new(len(many_expected))
    strict.max_blocks = 4096
    bad = False
    try:
        _ = inflate_raw_stream_with_limits(many, 0, out, strict, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)

    var empty_run = List[UInt8]()
    for _ in range(70):
        empty_run.extend([UInt8(0x00), 0x00, 0x00, 0xFF, 0xFF])
    empty_run.extend([UInt8(0x01), 0x00, 0x00, 0xFF, 0xFF])
    assert_equal(raw_err(empty_run), "TooManyBlocks")
    out = List[UInt8]()
    var permissive = InflateLimits.new(64)
    permissive.max_consecutive_empty_blocks = -1
    assert_equal(inflate_raw_stream_with_limits(empty_run, 0, out, permissive, scratch), len(empty_run))
    assert_equal(len(out), 0)

    # gzip members
    var empty_m = compress_gzip(List[UInt8](), 1)
    var one_m = compress_gzip(bytes_of("x"), 1)
    var interleaved = List[UInt8]()
    for _ in range(70):
        interleaved.extend(one_m.copy())
        interleaved.extend(empty_m.copy())
    assert_equal(len(decompress_gzip(interleaved)), 70)
    var many_m = List[UInt8]()
    for _ in range(4097):
        many_m.extend(one_m.copy())
    assert_equal(len(decompress_gzip(many_m)), 4097)
    var gl = GzipLimits.new(4097)
    gl.max_members = 4096
    out = List[UInt8]()
    bad = False
    try:
        _ = decompress_gzip_with_limits(many_m, out, gl, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)
    var flood = List[UInt8]()
    for _ in range(70):
        flood.extend(empty_m.copy())
    assert_equal(gzip_err(flood), "TooManyBlocks")
    out = List[UInt8]()
    var gp = GzipLimits.new(64)
    gp.max_consecutive_empty_members = -1
    assert_equal(decompress_gzip_with_limits(flood, out, gp, scratch), len(flood))


def test_gzip_limits_cumulative_and_per_member() raises:
    var empty_member = compress_gzip(List[UInt8](), 0)
    var one_member = compress_gzip(bytes_of("x"), 0)
    var ok64 = List[UInt8]()
    for _ in range(64):
        ok64.extend(empty_member.copy())
        ok64.extend(one_member.copy())
    var bad65 = ok64.copy()
    bad65.extend(empty_member.copy())
    bad65.extend(one_member.copy())
    var scratch = InflateScratch()
    var lim = GzipLimits.new(1024)
    lim.max_total_empty_members = 64
    var out = List[UInt8]()
    _ = decompress_gzip_stream_with_limits(ok64, 0, out, lim, scratch)
    assert_equal(len(out), 64)
    out = List[UInt8]()
    var bad = False
    try:
        _ = decompress_gzip_stream_with_limits(bad65, 0, out, lim, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)
    out = List[UInt8]()
    _ = decompress_gzip_stream_with_limits(bad65, 0, out, GzipLimits.new(1024), scratch)
    assert_equal(len(out), 65)

    var raw = List[UInt8]()
    var payload = List[UInt8]()
    for i in range(65):
        raw.extend([UInt8(0x00), 0x01, 0x00, 0xFE, 0xFF, UInt8(i)])
        payload.append(UInt8(i))
        raw.extend([UInt8(0x00), 0x00, 0x00, 0xFF, 0xFF])
    raw.extend([UInt8(0x01), 0x01, 0x00, 0xFE, 0xFF, 0x7F])
    payload.append(0x7F)
    var gz: List[UInt8] = [0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 0xFF]
    gz.extend(raw^)
    gz.extend(u32le(crc32(payload)))
    gz.extend(u32le(UInt32(len(payload))))

    var ml = InflateLimits.new(1024)
    ml.max_total_empty_blocks = 64
    var l1 = GzipLimits.new(1024)
    l1.has_member_inflate_limits = True
    l1.member_inflate_limits = ml
    out = List[UInt8]()
    bad = False
    try:
        _ = decompress_gzip_stream_with_limits(gz, 0, out, l1, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)
    var mb = InflateLimits.new(1024)
    mb.max_blocks = 100
    var l2 = GzipLimits.new(1024)
    l2.has_member_inflate_limits = True
    l2.member_inflate_limits = mb
    out = List[UInt8]()
    bad = False
    try:
        _ = decompress_gzip_stream_with_limits(gz, 0, out, l2, scratch)
    except e:
        bad = String(e) == "TooManyBlocks"
    assert_true(bad)

    # per-member limits with prefix
    var m1 = compress_gzip(bytes_of("abcd"), 6)
    var m2 = compress_gzip(bytes_of("efgh"), 6)
    var m3 = compress_gzip(bytes_of("ijkl"), 6)
    var two = m1.copy()
    two.extend(m2.copy())
    var limits = GzipLimits.new(10)
    limits.has_member_inflate_limits = True
    limits.member_inflate_limits = InflateLimits.new(4)
    out = bytes_of("!!")
    assert_equal(decompress_gzip_with_limits(two, out, limits, scratch), len(two))
    assert_true(same(out, bytes_of("!!abcdefgh")))

    out = List[UInt8]()
    bad = False
    try:
        _ = decompress_gzip_with_limits(compress_gzip(bytes_of("abcde"), 6), out, limits, scratch)
    except e:
        bad = String(e) == "OutputLimitExceeded"
    assert_true(bad)

    out = bytes_of("pre")
    bad = False
    try:
        _ = decompress_gzip_with_limits(two, out, limits, scratch)
    except e:
        bad = String(e) == "OutputLimitExceeded"
    assert_true(bad)
    assert_true(len(out) <= 10)

    var three = two.copy()
    three.extend(m3^)
    out = List[UInt8]()
    bad = False
    try:
        _ = decompress_gzip_with_limits(three, out, limits, scratch)
    except e:
        bad = String(e) == "OutputLimitExceeded"
    assert_true(bad)
    assert_true(len(out) <= 10)

    out = List[UInt8](length=11, fill=0)
    bad = False
    try:
        _ = decompress_gzip_with_limits(compress_gzip(List[UInt8](), 0), out, limits, scratch)
    except e:
        bad = String(e) == "OutputLimitExceeded"
    assert_true(bad)


def wrap_zlib_cinfo(cinfo: Int, raw: List[UInt8], payload: List[UInt8]) -> List[UInt8]:
    var cmf = (cinfo << 4) | 8
    var rem = (cmf << 8) % 31
    var flg = 0 if rem == 0 else 31 - rem
    var out: List[UInt8] = [UInt8(cmf), UInt8(flg)]
    out.extend(raw.copy())
    var a = adler32(payload)
    out.extend([UInt8(a >> 24), UInt8((a >> 16) & 0xFF), UInt8((a >> 8) & 0xFF), UInt8(a & 0xFF)])
    return out^


def build_raw_with_dist(dist: Int, mut payload: List[UInt8]) -> List[UInt8]:
    payload = List[UInt8]()
    for i in range(257):
        payload.append(UInt8((i * 13) & 0xFF))
    var p = BitPacker()
    p.push(0, 1)
    p.push(0, 2)
    var n = len(payload)
    p.push_bytes(u16le(n))
    p.push_bytes(u16le(~n & 0xFFFF))
    p.push_bytes(payload)
    p.push(1, 1)
    p.push(1, 2)
    p.push_msb(0b0000001, 7)
    if dist == 256:
        p.push_msb(15, 5)
        p.push(63, 6)
    else:
        p.push_msb(16, 5)
        p.push(0, 7)
    p.push_msb(0, 7)
    var start = len(payload) - dist
    for i in range(3):
        payload.append(payload[start + i])
    return p.finish()


def test_zlib_enforces_cinfo_window_size() raises:
    var pay_256 = List[UInt8]()
    var pay_257 = List[UInt8]()
    var raw_256 = build_raw_with_dist(256, pay_256)
    var raw_257 = build_raw_with_dist(257, pay_257)
    assert_true(same(decompress_zlib(wrap_zlib_cinfo(0, raw_256, pay_256)), pay_256))
    assert_equal(zlib_err(wrap_zlib_cinfo(0, raw_257, pay_257)), "InvalidDistance")
    assert_true(same(decompress_zlib(wrap_zlib_cinfo(1, raw_257, pay_257)), pay_257))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
