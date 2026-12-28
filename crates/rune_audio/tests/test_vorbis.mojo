# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/vorbis.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis I decoder tests: bit reader, float32 unpack, Huffman trees, Floor 1 table, MDCT and
window math, header validation, synthetic packet decoding and the real sine fixture.

Deviations from upstream `tests/vorbis.rs`:
- Errors are raised as `Error("<variant text>")`; `assert_raises(contains=...)` checks the variant.
- `read_bit_or_eof` returns -1 at end of data (Rust `None`); `decode_or_eof` is `huffman_decode`.
- Output buffers are `List[Float32]` appended by `decode_packet`.
"""

from std.math import cos, sin, sqrt
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.ogg.mod import OggPacketReader, slice_bytes
from rune_audio.vorbis.bits import BitReader, float32_unpack, ilog, lookup1_values
from rune_audio.vorbis.codebook import MAX_CODEBOOK_ENTRIES, MAX_CODEBOOK_MULTIPLICANDS, huffman_decode, huffman_from_lengths
from rune_audio.vorbis.floor import floor1_synthesize_and_mul, parse_floor1, render_line, render_point
from rune_audio.vorbis.shared_types_153_22 import (
    MAX_FLOOR1_VALUES,
    Floor1,
    build_window_slope,
    imdct_new,
    imdct_transform,
    sin_cos_f64,
)
from rune_audio.vorbis.mod import (
    VORBIS_MAX_CHANNELS,
    VORBIS_MAX_CODEBOOKS,
    vorbis_from_headers,
    vorbis_from_headers_with_limit,
)
from rune_audio.vorbis.tables import floor1_fromdb_inverse

comptime PI_F64: Float64 = 3.141592653589793
comptime TAU_F64: Float64 = 6.283185307179586
comptime SINE_VORBIS_PATH: String = "upstream/src/crates/rune/tests/fixtures/sine-vorbis.ogg"


struct LsbWriter(Movable):
    var buf: List[UInt8]
    var cur: Int
    var used: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.cur = 0
        self.used = 0

    def write(mut self, val: Int, bits: Int):
        for i in range(bits):
            if ((val >> i) & 1) != 0:
                self.cur |= 1 << self.used
            self.used += 1
            if self.used == 8:
                self.buf.append(UInt8(self.cur))
                self.cur = 0
                self.used = 0

    def write_bytes(mut self, bytes: List[UInt8]):
        for b in bytes:
            self.write(Int(b), 8)

    def write_all(mut self, fields: List[Tuple[Int, Int]]):
        for f in fields:
            self.write(f[0], f[1])

    def finish(mut self) -> List[UInt8]:
        if self.used > 0:
            self.buf.append(UInt8(self.cur))
            self.cur = 0
            self.used = 0
        return self.buf.copy()


def ascii_bytes(s: StaticString) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def byte_list(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def pack_vorbis_f32(mant: Int, exp: Int) -> Int:
    return ((exp & 0x03FF) << 21) | (mant & 0x001F_FFFF)


def push_le(mut out: List[UInt8], value: Int, nbytes: Int):
    for i in range(nbytes):
        out.append(UInt8((value >> (8 * i)) & 0xFF))


def set_le(mut out: List[UInt8], off: Int, value: Int, nbytes: Int):
    for i in range(nbytes):
        out[off + i] = UInt8((value >> (8 * i)) & 0xFF)


def make_ident(channels: Int, sample_rate: Int, bs0_exp: Int, bs1_exp: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(1)
    out.extend(ascii_bytes("vorbis"))
    push_le(out, 0, 4)
    out.append(UInt8(channels))
    push_le(out, sample_rate, 4)
    push_le(out, 0, 4)
    push_le(out, 0, 4)
    push_le(out, 0, 4)
    out.append(UInt8((bs0_exp & 0x0F) | (bs1_exp << 4)))
    out.append(1)
    return out^


def make_comment(vendor: List[UInt8], comments: List[List[UInt8]]) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(3)
    out.extend(ascii_bytes("vorbis"))
    push_le(out, len(vendor), 4)
    out.extend(vendor.copy())
    push_le(out, len(comments), 4)
    for c in comments:
        push_le(out, len(c), 4)
        out.extend(c.copy())
    out.append(1)
    return out^


def make_setup(
    res_type: Int,
    single_class: Bool,
    lookup_type: Int,
    ordered_vq: Bool,
    sequence_p: Bool,
    coupled_stereo: Bool,
    mode_count: Int,
) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write(5, 8)
    bw.write_bytes(ascii_bytes("vorbis"))
    bw.write(1, 8)  # 2 codebooks

    # Codebook 0: scalar classbook (dims=1, 1 or 2 entries of length 1).
    bw.write(0x564342, 24)
    bw.write(1, 16)
    bw.write(1 if single_class else 2, 24)
    bw.write(0, 1)  # unordered
    bw.write(0, 1)  # dense
    bw.write(0, 5)  # len = 1
    if not single_class:
        bw.write(0, 5)  # len = 1
    bw.write(0, 4)  # lookup_type = 0

    # Codebook 1: 4-entry, 2-D VQ codebook (all lengths = 2).
    bw.write(0x564342, 24)
    bw.write(2, 16)
    bw.write(4, 24)
    if ordered_vq:
        bw.write(1, 1)  # ordered
        bw.write(1, 5)  # start length = 2
        bw.write(4, 3)  # 4 entries of length 2 (ilog(4) = 3)
    else:
        bw.write(0, 1)  # unordered
        bw.write(0, 1)  # dense
        for _ in range(4):
            bw.write(1, 5)  # len = 2
    bw.write(lookup_type, 4)
    bw.write(pack_vorbis_f32(1 if sequence_p else 0, 788), 32)
    bw.write(pack_vorbis_f32(1, 788), 32)
    bw.write(0, 4)  # value_bits = 1
    bw.write(1 if sequence_p else 0, 1)
    if lookup_type == 1:
        bw.write(0, 1)
        bw.write(1, 1)
    else:
        for v in [0, 0, 1, 0, 0, 1, 1, 1]:
            bw.write(v, 1)

    var end = 2 if (sequence_p or coupled_stereo) else 4
    bw.write_all([
        (0, 6),
        (0, 16),  # 1 time-domain placeholder
        (0, 6),
        (1, 16),
        (0, 5),
        (0, 2),
        (5, 4),  # 1 Floor 1, 0 partitions, mult=1, x1=32
        (0, 6),
        (res_type, 16),
        (0, 24),
        (end, 24),
        (end - 1, 24),
        (0, 6),
        (0, 8),
        (1, 3),
        (0, 1),
        (1, 8),
        (0, 6),
        (0, 16),
        (0, 1),  # 1 mapping, type 0, 1 submap
    ])
    if coupled_stereo:
        bw.write_all([(1, 1), (0, 8), (0, 1), (1, 1)])  # 1 coupling step: mag=0, ang=1
    else:
        bw.write(0, 1)
    bw.write_all([(0, 2), (0, 8), (0, 8), (0, 8), (mode_count - 1, 6)])
    for _ in range(mode_count):
        bw.write_all([(0, 1), (0, 16), (0, 16), (0, 8)])
    bw.write(1, 1)
    return bw.finish()


def flat_pkt(stereo_silent_ch1: Bool, syms: List[Int]) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write_all([(0, 1), (1, 1), (255, 8), (255, 8)])
    if stereo_silent_ch1:
        bw.write(0, 1)
    bw.write(0, 1)  # classbook sym 0
    for s in syms:
        bw.write((s >> 1) & 1, 1)
        bw.write(s & 1, 1)
    return bw.finish()


def near(actual: Float64, expected: Float64, tol: Float64) -> Bool:
    var d = actual - expected
    if d < 0.0:
        d = -d
    return d <= tol


def with_byte(base: List[UInt8], idx: Int, val: UInt8) -> List[UInt8]:
    var v = base.copy()
    v[idx] = val
    return v^


def expect_header_error(
    ident: List[UInt8], comment: List[UInt8], setup: List[UInt8], expected: String
) raises:
    with assert_raises(contains=expected):
        _ = vorbis_from_headers(ident.copy(), comment.copy(), setup.copy())


def test_bit_reader_lsb_and_eof() raises:
    var data = byte_list([0b1101_0101, 0b0011_1010])
    var br = BitReader(data.copy(), 0)
    assert_equal(br.read_bits(0), 0)
    assert_equal(br.read_bits(3), 0b101)
    assert_false(br.read_bit())
    assert_equal(br.read_bits(8), 0b1010_1101)
    assert_equal(br.read_bits(4), 0b0011)
    assert_equal(br.read_bit_or_eof(), -1)
    with assert_raises(contains="UnexpectedEof"):
        _ = br.read_bit()
    with assert_raises(contains="InvalidPacket"):
        _ = br.read_bits(33)

    assert_equal(ilog(-5), 0)
    assert_equal(ilog(0), 0)
    assert_equal(ilog(1), 1)
    assert_equal(ilog(2), 2)
    assert_equal(ilog(3), 2)
    assert_equal(ilog(4), 3)
    assert_equal(ilog(7), 3)
    assert_equal(ilog(8), 4)


def test_float32_unpack_and_lookup1_values() raises:
    assert_true(near(Float64(float32_unpack(0)), 0.0, 0.0))
    assert_true(near(Float64(float32_unpack(0x8000_0000)), 0.0, 0.0))
    assert_true(near(Float64(float32_unpack(pack_vorbis_f32(1, 788))), 1.0, 0.0))
    assert_true(near(Float64(float32_unpack(0x8000_0000 | pack_vorbis_f32(1, 788))), -1.0, 0.0))
    assert_true(near(Float64(float32_unpack(pack_vorbis_f32(3, 786))), 0.75, 0.0))
    assert_true(near(Float64(float32_unpack(pack_vorbis_f32(5, 790))), 20.0, 0.0))
    assert_true(near(Float64(float32_unpack(pack_vorbis_f32(0x001F_FFFF, 788))), 2_097_151.0, 0.0))
    assert_true(near(Float64(float32_unpack(pack_vorbis_f32(1, 768))), 1.0 / 1_048_576.0, 0.0))

    assert_equal(lookup1_values(0, 2), 0)
    assert_equal(lookup1_values(10, 0), 0)
    assert_equal(lookup1_values(10, 1), 10)
    assert_equal(lookup1_values(16, 2), 4)
    assert_equal(lookup1_values(15, 2), 3)
    assert_equal(lookup1_values(27, 3), 3)
    assert_equal(lookup1_values(26, 3), 2)
    assert_equal(lookup1_values(65_536, 4), 16)
    assert_equal(lookup1_values(65_535, 4), 15)


def test_huffman_tree_valid_and_invalid() raises:
    var empty = huffman_from_lengths([0, 0])
    var eb = BitReader(List[UInt8](), 0)
    with assert_raises(contains="InvalidPacket"):
        _ = huffman_decode(empty, eb)

    # Single-entry tree consumes 1 bit and yields its sole symbol for either 0 or 1.
    var single = huffman_from_lengths([0, 1, 0])
    var br = BitReader(byte_list([0b0000_0110]), 0)
    assert_equal(huffman_decode(single, br), 1)
    assert_equal(huffman_decode(single, br), 1)
    assert_equal(br.read_bits(6), 0b00_0001)
    var eof_br = BitReader(List[UInt8](), 0)
    assert_equal(huffman_decode(single, eof_br), -1)

    # Symbol-order assignment for [0, 2, 1, 2]: sym1=00, sym2=1, sym3=01.
    # Bits LSB-first: "00101110" = 0x74 -> [1, 2, 3, 2, 2], trailing '0' hits EOF.
    var tree = huffman_from_lengths([0, 2, 1, 2])
    var tbr = BitReader(byte_list([0x74]), 0)
    var syms = List[Int]()
    while True:
        var s = huffman_decode(tree, tbr)
        if s < 0:
            break
        syms.append(s)
    assert_equal(len(syms), 5)
    assert_equal(syms[0], 1)
    assert_equal(syms[1], 2)
    assert_equal(syms[2], 3)
    assert_equal(syms[3], 2)
    assert_equal(syms[4], 2)

    var bad_sets = List[List[Int]]()
    bad_sets.append([2])
    bad_sets.append([1, 1, 1])
    bad_sets.append([2, 2, 2])
    bad_sets.append([1, 2, 2, 3])
    bad_sets.append([33])
    for bad in bad_sets:
        with assert_raises(contains="InvalidCodebook"):
            _ = huffman_from_lengths(bad.copy())


def test_floor1_table_and_render_point() raises:
    var tbl = floor1_fromdb_inverse()
    assert_true(near(Float64(tbl[0]), 1.064_986_3e-7, 1e-13))
    assert_true(near(Float64(tbl[255]), 1.0, 0.0))
    for i in range(1, 256):
        assert_true(tbl[i] > tbl[i - 1])
    assert_equal(render_point(0, 10, 10, 30, 5), 20)
    assert_equal(render_point(0, 30, 10, 10, 5), 20)
    assert_equal(render_point(4, 12, 4, 99, 4), 12)
    # DEFERRED render_line part of floor1_table_and_render_line: part 153.24 (vorbis/floor) exposes only render_line_mul.


def test_window_symmetry_and_trig_accuracy() raises:
    for i in range(-200, 201):
        var x = Float64(i) * (PI_F64 / 20.0)
        var sc = sin_cos_f64(x)
        assert_true(near(sc[0], sin(x), 1e-12))
        assert_true(near(sc[1], cos(x), 1e-12))
    for n in [32, 128, 1024]:
        var win = build_window_slope(n)
        assert_equal(len(win), n)
        for i in range(n):
            assert_true(win[i] > 0.0 and win[i] <= 1.0)
            if i > 0:
                assert_true(win[i] >= win[i - 1])
            var pb = Float64(win[i]) * Float64(win[i]) + Float64(win[n - 1 - i]) * Float64(win[n - 1 - i])
            assert_true(near(pb, 1.0, 1e-6))


def naive_imdct_value(spec: List[Float32], n: Int, i: Int) -> Float64:
    var n2 = n // 2
    var s: Float64 = 0.0
    for k in range(n2):
        var angle = (PI_F64 / Float64(2 * n)) * Float64(2 * i + 1 + n2) * Float64(2 * k + 1)
        s += Float64(spec[k]) * cos(angle)
    return s


def fwd_frame(sig: List[Float64], win: List[Float32], n: Int, offset: Int) -> List[Float32]:
    var n2 = n // 2
    var frame = List[Float64]()
    for _ in range(n):
        frame.append(0.0)
    for i in range(n2):
        frame[i] = sig[offset + i] * Float64(win[i])
        frame[n - 1 - i] = sig[offset + n - 1 - i] * Float64(win[i])
    var out = List[Float32]()
    for k in range(n2):
        var s: Float64 = 0.0
        for i in range(n):
            var a = (PI_F64 / Float64(2 * n)) * Float64(2 * i + 1 + n2) * Float64(2 * k + 1)
            s += frame[i] * cos(a)
        out.append(Float32(s * 4.0 / Float64(n)))
    return out^


def test_imdct_matches_naive_and_round_trips() raises:
    with assert_raises(contains="InvalidHeader"):
        _ = imdct_new(32)
    with assert_raises(contains="InvalidHeader"):
        _ = imdct_new(96)
    with assert_raises(contains="InvalidHeader"):
        _ = imdct_new(16_384)

    for n in [64, 128, 256]:
        var n2 = n // 2
        var plan = imdct_new(n)
        for is_impulse in [True, False]:
            var spec = List[Float32]()
            for _ in range(n2):
                spec.append(0.0)
            if is_impulse:
                spec[3] = 1.0
            else:
                for k in range(n2):
                    spec[k] = Float32(sin(Float64(k) * 1.1 + 0.3))
            var got = List[Float32]()
            for _ in range(n):
                got.append(0.0)
            imdct_transform(plan, spec, 0, got, 0)
            for i in range(n):
                var sum = naive_imdct_value(spec, n, i)
                assert_true(near(Float64(got[i]), sum, 1e-4))

    # Two-frame TDAC round-trip on a sine wave using forward MDCT -> IMDCT -> overlap-add.
    var n = 64
    var n2 = n // 2
    var win = build_window_slope(n2)
    var sig = List[Float64]()
    for i in range(128):
        sig.append(sin(TAU_F64 * 5.0 * Float64(i) / 128.0))
    var plan = imdct_new(n)
    var y0 = List[Float32]()
    var y1 = List[Float32]()
    for _ in range(n):
        y0.append(0.0)
        y1.append(0.0)
    var f0 = fwd_frame(sig, win, n, 0)
    var f1 = fwd_frame(sig, win, n, n2)
    imdct_transform(plan, f0, 0, y0, 0)
    imdct_transform(plan, f1, 0, y1, 0)
    for i in range(n2):
        var rec = Float64(y0[n2 + i]) * Float64(win[n2 - 1 - i]) + Float64(y1[i]) * Float64(win[i])
        assert_true(near(rec, sig[n2 + i], 1e-5))


def test_header_validation_and_limits() raises:
    assert_equal(VORBIS_MAX_CHANNELS, 8)
    assert_equal(VORBIS_MAX_CODEBOOKS, 256)
    assert_equal(MAX_CODEBOOK_ENTRIES, 65_536)
    assert_equal(MAX_CODEBOOK_MULTIPLICANDS, 262_144)
    # DEFERRED Display check of every VorbisError variant: part 153.23 (errors are plain strings).

    var id = make_ident(1, 8_000, 6, 6)
    var cm = make_comment(ascii_bytes("test"), [ascii_bytes("TITLE=tone")])
    var su = make_setup(0, False, 1, False, False, False, 1)
    var ec = make_comment(List[UInt8](), List[List[UInt8]]())

    expect_header_error(slice_bytes(id, 0, 29), cm, su, "InvalidHeader")
    expect_header_error(with_byte(id, 0, 2), cm, su, "InvalidSignature")
    expect_header_error(with_byte(id, 7, 1), cm, su, "Unsupported")
    expect_header_error(make_ident(0, 8_000, 6, 6), cm, su, "InvalidHeader")
    expect_header_error(make_ident(VORBIS_MAX_CHANNELS + 1, 8_000, 6, 6), cm, su, "LimitExceeded")
    expect_header_error(make_ident(1, 0, 6, 6), cm, su, "InvalidHeader")
    expect_header_error(make_ident(1, 8_000, 8, 6), cm, su, "InvalidHeader")
    expect_header_error(with_byte(id, 29, 0), cm, su, "InvalidHeader")

    expect_header_error(id, slice_bytes(cm, 0, 5), su, "UnexpectedEof")
    expect_header_error(id, with_byte(cm, 0, 9), su, "InvalidSignature")
    var bad_c = cm.copy()
    set_le(bad_c, 7, 999, 4)
    expect_header_error(id, bad_c, su, "UnexpectedEof")
    var bad_cnt = ec.copy()
    set_le(bad_cnt, 11, 0xFFFF_FFFF, 4)
    expect_header_error(id, bad_cnt, su, "UnexpectedEof")
    expect_header_error(id, with_byte(ec, len(ec) - 1, 0), su, "InvalidHeader")

    expect_header_error(id, cm, slice_bytes(su, 0, 4), "UnexpectedEof")
    expect_header_error(id, cm, with_byte(su, 0, 6), "InvalidSignature")
    expect_header_error(id, cm, with_byte(su, 8, su[8] ^ UInt8(0xFF)), "InvalidCodebook")
    var bad_res = make_setup(3, False, 1, False, False, False, 1)
    expect_header_error(id, cm, bad_res, "Unsupported")

    # Codebook entries = MAX_CODEBOOK_ENTRIES + 1 and unsupported Floor 0.
    var over_entries = byte_list([
        0x05, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73, 0x00, 0x42, 0x43, 0x56, 0x01, 0x00, 0x01, 0x00, 0x01,
    ])
    expect_header_error(id, cm, over_entries, "LimitExceeded")
    var floor0 = byte_list([
        0x05, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73, 0x00, 0x42, 0x43, 0x56, 0x01, 0x00, 0x01, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ])
    expect_header_error(id, cm, floor0, "Unsupported")

    # Residue classbook too small (2^2 = 4 > 2) and overflowing (64^64).
    var bad_cls = byte_list([
        0x05, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73, 0x00, 0x42, 0x43, 0x56, 0x02, 0x00, 0x02, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x28, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x80, 0x00, 0x00, 0x60, 0x00, 0x00, 0x20, 0x00, 0x00,
    ])
    expect_header_error(id, cm, bad_cls, "InvalidHeader")
    bad_cls[11] = 0x40
    bad_cls[36] = 0xE0
    bad_cls[37] = 0x07
    expect_header_error(id, cm, bad_cls, "InvalidHeader")


def test_decode_synthetic_streams_and_error_atomicity() raises:
    var ident = make_ident(1, 8_000, 6, 6)
    var comment = make_comment(ascii_bytes("test"), List[List[UInt8]]())

    # 1. Minimal silence stream (floor nonzero = 0).
    var setup = make_setup(0, False, 1, False, False, False, 1)
    var dec = vorbis_from_headers(ident.copy(), comment.copy(), setup.copy())
    var silence_pkt = byte_list([0])
    var out = List[Float32]()
    assert_equal(dec.decode_packet(silence_pkt, out), 0)
    assert_equal(dec.decode_packet(silence_pkt, out), 32)
    for s in out:
        assert_true(s == 0.0)

    # Invalid packets leave output and overlap-add state unchanged.
    with assert_raises(contains="InvalidPacket"):
        _ = dec.decode_packet(List[UInt8](), out)
    with assert_raises(contains="InvalidPacket"):
        _ = dec.decode_packet(byte_list([1]), out)
    assert_equal(len(out), 32)
    assert_equal(dec.decode_packet(silence_pkt, out), 32)
    dec.reset()
    assert_equal(dec.decode_packet(silence_pkt, out), 0)

    # Mode index >= mode_count (3 modes -> 2 bits, mode index 3 is invalid).
    var setup_3m = make_setup(0, False, 1, False, False, False, 3)
    var dec_3m = vorbis_from_headers(ident.copy(), comment.copy(), setup_3m.copy())
    with assert_raises(contains="InvalidPacket"):
        _ = dec_3m.decode_packet(byte_list([0b0000_0110]), out)

    # 2. Residue 0/1 with lookup type 1 and 2, verified against libvorbis reference values.
    var pkt = flat_pkt(False, [0, 1])
    var cases = [
        (0, False, 1, 0.652_456_2, -0.623_514_1),
        (1, False, 1, 0.787_764_0, -0.764_057_4),
        (0, True, 1, 0.652_456_2, -0.623_514_1),
        (0, False, 2, 0.652_456_2, -0.623_514_1),
    ]
    for c in cases:
        var su = make_setup(c[0], c[1], c[2], False, False, False, 1)
        var d = vorbis_from_headers(ident.copy(), comment.copy(), su.copy())
        var pcm = List[Float32]()
        assert_equal(d.decode_packet(pkt, pcm), 0)
        assert_equal(d.decode_packet(pkt, pcm), 32)
        assert_true(near(Float64(pcm[0]), c[3], 1e-4))
        assert_true(near(Float64(pcm[16]), c[4], 1e-4))

    # 3. Ordered codebook + sequence_p = true + 1-entry classbook.
    var su_seq = make_setup(1, True, 1, True, True, False, 1)
    var seq_pkt = flat_pkt(False, [1])
    var d_seq = vorbis_from_headers(ident.copy(), comment.copy(), su_seq.copy())
    var pcm_seq = List[Float32]()
    assert_equal(d_seq.decode_packet(seq_pkt, pcm_seq), 0)
    assert_equal(d_seq.decode_packet(seq_pkt, pcm_seq), 32)
    assert_true(near(Float64(pcm_seq[0]), 0.510_179_7, 1e-4))
    assert_true(near(Float64(pcm_seq[16]), -3.264_827_5, 1e-4))

    # 4. Stereo coupled (Residue 2) with ch1 floor unused: ch1 must stay silent (Vorbis I 4.3.6).
    var ident_st = make_ident(2, 8_000, 6, 6)
    var su_st = make_setup(2, True, 1, False, False, True, 1)
    var c_pkt = flat_pkt(True, [1])
    var d_st = vorbis_from_headers(ident_st.copy(), comment.copy(), su_st.copy())
    var pcm_st = List[Float32]()
    assert_equal(d_st.decode_packet(c_pkt, pcm_st), 0)
    assert_equal(d_st.decode_packet(c_pkt, pcm_st), 32)
    assert_equal(len(pcm_st), 64)
    var loud_even = False
    var odd_silent = True
    for i in range(len(pcm_st)):
        if i % 2 == 0 and abs(pcm_st[i]) > 0.5:
            loud_even = True
        if i % 2 == 1 and pcm_st[i] != 0.0:
            odd_silent = False
    assert_true(loud_even)
    assert_true(odd_silent)


def test_decode_real_sine_vorbis_fixture() raises:
    var file = Path(SINE_VORBIS_PATH).read_bytes()
    var ogg = OggPacketReader(file^, DecodeLimits.default())
    var packets = List[List[UInt8]]()
    while True:
        var pkt = ogg.next_packet()
        if not pkt:
            break
        packets.append(pkt.value().data.copy())
    assert_equal(len(packets), 15)

    var dec = vorbis_from_headers(packets[0].copy(), packets[1].copy(), packets[2].copy())
    assert_equal(dec.sample_rate_hz(), 22_050)
    assert_equal(dec.channel_count(), 2)
    assert_equal(dec.blocksize_0, 2048)
    assert_equal(dec.blocksize_1, 2048)

    var pcm = List[Float32]()
    var total_frames = 0
    for idx in range(3, len(packets)):
        var frames = dec.decode_packet(packets[idx].copy(), pcm)
        if idx == 3:
            assert_equal(frames, 0)
        else:
            assert_equal(frames, 1024)
        total_frames += frames
    assert_equal(total_frames, 11_264)
    assert_equal(len(pcm), 22_528)
    var sum_sq: Float64 = 0.0
    for s in pcm:
        assert_true(s - s == 0.0)  # finite
        sum_sq += Float64(s) * Float64(s)
    var rms = sqrt(sum_sq / Float64(len(pcm)))
    assert_true(near(rms, 0.061_794, 1e-3))
    assert_true(near(Float64(pcm[0]), 0.005_879_239, 1e-4))
    assert_true(near(Float64(pcm[1]), 0.005_879_239, 1e-4))
    assert_true(near(Float64(pcm[2000]), -0.025_797_436, 1e-4))
    assert_true(near(Float64(pcm[10_000]), -0.088_527_486, 1e-4))


def same_spec(a: List[Float32], b: List[Float32]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def floor1_synth3(floor: Floor1, y0: Int, y1: Int, y2: Int) -> List[Float32]:
    var y = List[Int]()
    for _ in range(MAX_FLOOR1_VALUES):
        y.append(0)
    y[0] = y0
    y[1] = y1
    y[2] = y2
    var spec = List[Float32]()
    for _ in range(16):
        spec.append(1.0)
    floor1_synthesize_and_mul(floor, y, spec, 0, 16)
    return spec^


def test_floor1_clamping_wide_arithmetic_and_decoder_byte_budget() raises:
    comptime I64_MIN: Int = -9_223_372_036_854_775_807 - 1
    comptime I64_MAX: Int = 9_223_372_036_854_775_807
    comptime I32_MIN: Int = -2_147_483_648
    comptime I32_MAX: Int = 2_147_483_647

    var max_diag = render_point(I64_MIN, I64_MIN, I64_MAX, I64_MAX, I64_MAX)
    var min_diag = render_point(I64_MIN, I64_MAX, I64_MAX, I64_MIN, I64_MAX)
    assert_equal(max_diag, I64_MAX)
    assert_equal(min_diag, I64_MIN)
    assert_equal(render_point(I64_MIN, I64_MAX, I64_MAX, I64_MIN, 0), -1)
    assert_equal(render_point(I64_MIN, 0, I64_MIN + 1, I64_MAX, I64_MAX), I64_MAX)
    assert_equal(render_point(I64_MIN, 0, I64_MIN + 1, I64_MIN, I64_MAX), I64_MIN)

    var tbl = floor1_fromdb_inverse()
    var line = List[Float32]()
    for _ in range(4):
        line.append(0.0)
    render_line(0, I32_MIN, I64_MAX, I32_MAX, line)
    for v in line:
        assert_equal(v, tbl[0])
    render_line(0, I32_MAX, 2, I32_MIN, line)
    assert_equal(line[0], tbl[255])
    assert_equal(line[1], tbl[0])

    var bw = LsbWriter()
    bw.write_all([(1, 5), (0, 4), (0, 3), (0, 2), (1, 8), (0, 2), (4, 4), (8, 4)])
    var fl_bytes = bw.finish()
    var fl_reader = BitReader(fl_bytes.copy(), 0)
    var floor = parse_floor1(fl_reader, 1)
    assert_true(same_spec(floor1_synth3(floor, 999, 0, 0), floor1_synth3(floor, 255, 0, 0)))
    assert_true(same_spec(floor1_synth3(floor, 0, 0, 1000), floor1_synth3(floor, 0, 0, 255)))
    assert_true(same_spec(floor1_synth3(floor, 255, 255, 1000), floor1_synth3(floor, 255, 255, 255)))

    var ident = make_ident(1, 8_000, 6, 6)
    var comment = make_comment(List[UInt8](), List[List[UInt8]]())
    var setup = make_setup(0, True, 1, False, False, False, 1)
    var unbounded = vorbis_from_headers(ident.copy(), comment.copy(), setup.copy())
    var sb = unbounded.scratch_bytes()
    assert_true(sb > 1_000)
    with assert_raises(contains="MemoryLimitExceeded"):
        _ = vorbis_from_headers_with_limit(ident.copy(), comment.copy(), setup.copy(), sb - 1)
    var bounded = vorbis_from_headers_with_limit(ident.copy(), comment.copy(), setup.copy(), sb)
    var pkt = flat_pkt(False, [0, 1])
    var pcm = List[Float32]()
    with assert_raises(contains="LimitExceeded"):
        _ = bounded.decode_packet(pkt.copy(), pcm)
    bounded.set_max_bytes(sb + 1)
    assert_equal(bounded.decode_packet(pkt.copy(), pcm), 0)
    assert_true(bounded.scratch_bytes() >= sb + 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
