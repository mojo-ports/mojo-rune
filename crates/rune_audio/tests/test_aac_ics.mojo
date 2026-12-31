# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/ics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Step 153.3: AAC individual channel stream tests for `rune_audio.aac.ics`.

Upstream `src/aac/ics.rs` has no inline tests; its behaviour is exercised by `tests/aac.rs` (step 153.27).
This file pins the ICS helpers directly:
- ICS info parsing: long and short window layouts, window grouping, reserved and predictor bits.
- TNS absent path, escape-code reading, fill element skipping and PNS noise energy normalisation.
- A zero-section ICS frame decodes to all-zero coefficients.

`MsbWriter` is a local copy of the helper in `tests/test_aac.mojo` (test files do not import each other).
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.codebooks import build_codebooks, subband_info
from rune_audio.aac.imdct import FRAME_SAMPLES
from rune_audio.aac.ics import IcsFrame, IcsInfo, Lcg, Tns, ics_frame_decode, decode_noise, read_escape, skip_fill_element, tns_read


struct MsbWriter(Copyable):
    var buf: List[UInt8]
    var cur: Int
    var used: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.cur = 0
        self.used = 0

    def write(mut self, val: Int, bits: Int):
        for k in range(bits):
            var shift = bits - 1 - k
            if ((val >> shift) & 1) != 0:
                self.cur |= 1 << (7 - self.used)
            self.used += 1
            if self.used == 8:
                self.buf.append(UInt8(self.cur))
                self.cur = 0
                self.used = 0

    def write_all(mut self, fields: List[Tuple[Int, Int]]):
        for f in fields:
            self.write(f[0], f[1])

    def finish(mut self) -> List[UInt8]:
        if self.used != 0:
            self.buf.append(UInt8(self.cur))
            self.cur = 0
            self.used = 0
        return self.buf.copy()


def test_lcg_is_deterministic_and_i32_range() raises:
    var a = Lcg()
    var b = Lcg()
    for _ in range(64):
        var va = a.next_i32()
        assert_equal(va, b.next_i32())
        assert_true(va >= -2147483648 and va <= 2147483647)


def test_ics_info_long_window() raises:
    # reserved(1)=0, window_sequence(2)=ONLY_LONG, shape(1)=KBD, max_sfb(6)=10, predictor(1)=0.
    var w = MsbWriter()
    w.write_all([(0, 1), (0, 2), (1, 1), (10, 6), (0, 1)])
    var br = AacBitReader(w.finish())
    var sb = subband_info(44100)
    var info = IcsInfo()
    info.decode(br, sb)
    assert_true(info.long_win)
    assert_equal(info.num_windows, 1)
    assert_equal(info.window_groups, 1)
    assert_equal(info.max_sfb, 10)
    assert_equal(info.window_shape, 1)
    var bounds = info.group_bounds(0)
    assert_equal(bounds[0], 0)
    assert_equal(bounds[1], 1)


def test_ics_info_short_window_grouping() raises:
    # EIGHT_SHORT: reserved=0, sequence=2, shape=0, max_sfb(4)=4, then 7 grouping bits 1,0,1,0,1,1,1.
    # A 0 bit at i=1 and i=3 starts new groups at windows 2 and 4, giving groups [0,2), [2,4), [4,8).
    var w = MsbWriter()
    w.write_all([(0, 1), (2, 2), (0, 1), (4, 4)])
    w.write_all([(1, 1), (0, 1), (1, 1), (0, 1), (1, 1), (1, 1), (1, 1)])
    var br = AacBitReader(w.finish())
    var sb = subband_info(44100)
    var info = IcsInfo()
    info.decode(br, sb)
    assert_false(info.long_win)
    assert_equal(info.num_windows, 8)
    assert_equal(info.max_sfb, 4)
    assert_equal(info.window_groups, 3)
    var g0 = info.group_bounds(0)
    var g1 = info.group_bounds(1)
    var g2 = info.group_bounds(2)
    assert_equal(g0[0], 0)
    assert_equal(g0[1], 2)
    assert_equal(g1[0], 2)
    assert_equal(g1[1], 4)
    assert_equal(g2[0], 4)
    assert_equal(g2[1], 8)


def test_ics_info_rejects_reserved_bit() raises:
    var w = MsbWriter()
    w.write_all([(1, 1), (0, 2), (0, 1), (10, 6), (0, 1)])
    var br = AacBitReader(w.finish())
    var info = IcsInfo()
    with assert_raises(contains="InvalidData"):
        info.decode(br, subband_info(44100))


def test_ics_info_rejects_predictor() raises:
    var w = MsbWriter()
    w.write_all([(0, 1), (0, 2), (0, 1), (10, 6), (1, 1)])
    var br = AacBitReader(w.finish())
    var info = IcsInfo()
    with assert_raises(contains="UnsupportedFormat"):
        info.decode(br, subband_info(44100))


def test_tns_absent_returns_false() raises:
    var w = MsbWriter()
    w.write(0, 1)
    var br = AacBitReader(w.finish())
    var info = IcsInfo()
    var tns = Tns()
    assert_false(tns_read(br, info, tns))
    assert_equal(br.bits_left(), 7)


def test_read_escape_value() raises:
    # Prefix "10" gives n=1, so 5 payload bits follow: "00001" -> (1 << 5) | 1 = 33.
    var w = MsbWriter()
    w.write_all([(1, 1), (0, 1), (1, 5)])
    var br = AacBitReader(w.finish())
    assert_equal(read_escape(br), 33)


def test_skip_fill_element_consumes_payload() raises:
    # count(4)=2, ext_type(4)=0, then count*8-4 = 12 payload bits: 20 bits consumed in total.
    var w = MsbWriter()
    w.write_all([(2, 4), (0, 4), (0, 12)])
    var data = w.finish()
    var total = len(data) * 8
    var br = AacBitReader(data^)
    skip_fill_element(br)
    assert_equal(br.bits_left(), total - 20)


def test_skip_fill_element_rejects_reserved_extension() raises:
    # count(4)=1, ext_type(4)=0xD (data stream extension is unsupported here).
    var w = MsbWriter()
    w.write_all([(1, 4), (0xD, 4)])
    var br = AacBitReader(w.finish())
    with assert_raises(contains="UnsupportedFormat"):
        skip_fill_element(br)


def test_decode_noise_matches_requested_energy() raises:
    var lcg = Lcg()
    var dst = List[Float32]()
    for _ in range(16):
        dst.append(0.0)
    decode_noise(lcg, Float32(1.0), dst, 0, 16)
    var energy = Float64(0.0)
    for i in range(16):
        energy += Float64(dst[i]) * Float64(dst[i])
    assert_true(energy > 0.999 and energy < 1.001)


def test_zero_section_frame_decodes_to_silence() raises:
    # global_gain(8)=160, then ICS info with max_sfb=0 (no sections, no scalefactors),
    # pulse=0, tns=0, gain_control=0. All coefficients must be cleared.
    var w = MsbWriter()
    w.write_all([(160, 8), (0, 14)])
    var br = AacBitReader(w.finish())
    var cb = build_codebooks()
    var lcg = Lcg()
    var coeffs = List[Float32]()
    for _ in range(FRAME_SAMPLES):
        coeffs.append(1.0)
    var frame = IcsFrame()
    ics_frame_decode(frame, br, cb, lcg, subband_info(44100), False, coeffs)
    assert_equal(frame.info.max_sfb, 0)
    assert_false(frame.has_tns)
    for i in range(FRAME_SAMPLES):
        assert_equal(coeffs[i], 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
