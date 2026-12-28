# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/aac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAC-LC decoder unit tests: ASC and ADTS parsing, FFmpeg-verified raw blocks, error atomicity,
PNS and 5.1 layout, Huffman codebooks, IMDCT/DSP math and scratch sizing.

Deviations from upstream `tests/aac.rs`:
- Rust `AacError` variants are raised as `Error("<variant>")`; `assert_raises(contains=...)` checks them.
  The Rust `Display`-text check (`assert_core_error`) is not ported: a Mojo `Error` carries only the
  variant text, which the raises checks already pin.
- `AudioSpecificConfig::parse` is `parse_asc`, `AacDecoder::new_adts()` is `new_adts_decoder()`,
  `AacDecoder::from_asc` and `scratch_bytes` are the free/static functions of `rune_audio.aac.mod`.
- `Codebooks::decode_symbol` is the free function `decode_symbol(cb, tree, br)`.
- `AdtsFrameIter` is `AdtsFrameIter.next_frame(frame)`, and `AdtsHeader` equality is compared field
  by field because the Mojo struct has no `PartialEq`.
- The silence fixture is read from `upstream/src/crates/rune/tests/fixtures/silence.m4a` relative to
  the repository root.
"""

from std.math import isinf
from std.memory import bitcast
from std.pathlib import Path
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_audio.aac.adts import ADTS_HEADER_CRC_LEN, ADTS_HEADER_LEN, AdtsFrame, AdtsFrameIter, AdtsHeader, find_adts_sync
from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.codebooks import NUM_CODEBOOKS, build_codebooks, decode_symbol, packed_table, sample_rates_table
from rune_audio.aac.imdct import Imdct, build_kbd_half, build_sine_half, cbrt_f64, exp2_quarter_f32, pow43_f32, sin_cos_f64, sqrt_f64
from rune_audio.aac.mod import (
    AacDecoder,
    AudioSpecificConfig,
    MAX_CHANNELS,
    SAMPLES_PER_FRAME,
    new_adts_decoder,
    parse_asc,
    scratch_bytes,
)

comptime PI_F64: Float64 = 3.141592653589793
comptime TAU_F64: Float64 = 6.283185307179586
comptime SILENCE_M4A_PATH: String = "upstream/src/crates/rune/tests/fixtures/silence.m4a"


struct MsbWriter(Copyable):
    """MSB-first bit writer (the test helper `MsbWriter`)."""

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


def bits_to_bytes(fields: List[Tuple[Int, Int]]) -> List[UInt8]:
    var w = MsbWriter()
    w.write_all(fields)
    return w.finish()


def write_zero_ics(mut w: MsbWriter):
    # global_gain(8), res(1), ONLY_LONG(2), Sine(1), max_sfb=0(6), pred/pulse/tns/gain=0(4).
    w.write_all([(160, 8), (0, 14)])


def make_silence_sce() -> List[UInt8]:
    var w = MsbWriter()
    w.write_all([(0, 3), (0, 4)])
    write_zero_ics(w)
    w.write(7, 3)
    return w.finish()


def wrap_adts(payload: List[UInt8], sr_idx: Int, ch_cfg: Int, mpeg2: Bool, crc: Bool) -> List[UInt8]:
    var hlen = ADTS_HEADER_CRC_LEN if crc else ADTS_HEADER_LEN
    var flen = hlen + len(payload)
    var out = List[UInt8]()
    var mp2 = 1 if mpeg2 else 0
    var no_crc = 0 if crc else 1
    out.append(0xFF)
    out.append(UInt8(0xF0 | (mp2 << 3) | no_crc))
    out.append(UInt8((1 << 6) | ((sr_idx & 0x0F) << 2) | ((ch_cfg >> 2) & 0x01)))
    out.append(UInt8(((ch_cfg & 0x03) << 6) | ((flen >> 11) & 0x03)))
    out.append(UInt8((flen >> 3) & 0xFF))
    out.append(UInt8(((flen & 0x07) << 5) | 0x1F))
    out.append(0xFC)
    if crc:
        out.append(0x12)
        out.append(0x34)
    for b in payload:
        out.append(b)
    return out^


def close(actual: Float32, expected: Float64, tol: Float64, label: String) raises:
    var diff = Float64(actual) - expected
    if diff < 0.0:
        diff = -diff
    assert_true(
        actual == actual and diff <= tol,
        label + ": actual=" + String(actual) + " expected=" + String(expected),
    )


def close64(actual: Float64, expected: Float64, tol: Float64, label: String) raises:
    var diff = actual - expected
    if diff < 0.0:
        diff = -diff
    assert_true(
        diff <= tol,
        label + ": actual=" + String(actual) + " expected=" + String(expected),
    )


def assert_same_samples(a: List[Float32], b: List[Float32]) raises:
    assert_equal(len(a), len(b))
    for i in range(len(a)):
        assert_true(a[i] == b[i], "sample " + String(i) + " differs")


def assert_adts_error(data: List[UInt8], want: String) raises:
    with assert_raises(contains=want):
        _ = AdtsHeader.parse(data)


def assert_asc_error(asc: List[UInt8], want: String) raises:
    with assert_raises(contains=want):
        _ = parse_asc(asc)


def read_be_u32(bytes: List[UInt8], off: Int) -> Int:
    return (
        (Int(bytes[off]) << 24)
        | (Int(bytes[off + 1]) << 16)
        | (Int(bytes[off + 2]) << 8)
        | Int(bytes[off + 3])
    )


def same_header(a: AdtsHeader, b: AdtsHeader) -> Bool:
    return (
        a.mpeg2 == b.mpeg2
        and a.has_crc == b.has_crc
        and a.object_type == b.object_type
        and a.sample_rate == b.sample_rate
        and a.channel_config == b.channel_config
        and a.frame_len == b.frame_len
        and a.header_len == b.header_len
        and a.buffer_fullness == b.buffer_fullness
        and a.raw_data_blocks == b.raw_data_blocks
    )


def build_elems(elems: List[Tuple[Int, Int]]) -> List[UInt8]:
    var bw = MsbWriter()
    for e in elems:
        var id = e[0]
        var tag = e[1]
        bw.write_all([(id, 3), (tag, 4)])
        if id == 1:
            bw.write(0, 1)
            write_zero_ics(bw)
        write_zero_ics(bw)
    bw.write(7, 3)
    return bw.finish()


def make_pulse(sections: List[Tuple[Int, Int]], start_sfb: Int, offsets: List[Int]) -> List[UInt8]:
    var max_sfb = 0
    for s in sections:
        max_sfb += s[1]
    var w = MsbWriter()
    w.write_all([(0, 3), (0, 4), (160, 8), (0, 1), (0, 2), (0, 1), (max_sfb, 6), (0, 1)])
    for s in sections:
        w.write_all([(s[0], 4), (s[1], 5)])
    var noise_pcm = True
    for s in sections:
        if s[0] == 0:
            continue
        for _ in range(s[1]):
            if s[0] == 13 and noise_pcm:
                noise_pcm = False
                w.write(256, 9)
            else:
                w.write(0, 1)
    w.write_all([(1, 1), (len(offsets) - 1, 2), (start_sfb, 6)])
    for off in offsets:
        w.write_all([(off, 5), (1, 4)])
    w.write_all([(0, 1), (0, 1), (7, 3)])
    return w.finish()


def test_asc_parses_standard_explicit_and_sbr_absent_extension() raises:
    assert_equal(MAX_CHANNELS, 6)
    assert_equal(SAMPLES_PER_FRAME, 1024)

    var cfg = parse_asc([0x13, 0x88, 0x56, 0xE5, 0x00])
    assert_equal(cfg.object_type, 2)
    assert_equal(cfg.sample_rate, 22050)
    assert_equal(cfg.channels, 1)
    assert_equal(cfg.frame_length, 1024)
    assert_false(cfg.sbr_present)

    var rates = sample_rates_table()
    for idx in range(len(rates)):
        var parsed = parse_asc(bits_to_bytes([(2, 5), (idx, 4), (2, 4), (0, 3)]))
        assert_equal(parsed.sample_rate, rates[idx])
        assert_equal(parsed.channels, 2)

    var exp_bytes = bits_to_bytes([(2, 5), (0x0F, 4), (24576, 24), (1, 4), (0, 3)])
    assert_equal(parse_asc(exp_bytes).sample_rate, 24576)

    for ch in range(1, MAX_CHANNELS + 1):
        var f = bits_to_bytes([(2, 5), (3, 4), (ch, 4), (0, 1), (1, 1), (0x1234, 14), (1, 1), (0, 17)])
        var parsed = parse_asc(f)
        assert_equal(parsed.sample_rate, 48000)
        assert_equal(parsed.channels, ch)


def test_asc_rejects_sbr_ps_960_pce_and_malformed() raises:
    assert_equal(parse_asc([0x13, 0x88, 0xA9, 0x00]).sample_rate, 22050)

    assert_asc_error([], "UnexpectedEof")
    assert_asc_error([0x12], "UnexpectedEof")
    assert_asc_error([0x13, 0x88, 0x56, 0xE5], "UnexpectedEof")
    assert_asc_error([0x13, 0x88, 0x56, 0xE5, 0x80], "UnsupportedFormat")
    assert_asc_error([0x13, 0x88, 0xA9, 0x10], "UnsupportedFormat")
    assert_asc_error([0x01, 0x88], "InvalidHeader")
    assert_asc_error([0x09, 0x88], "UnsupportedFormat")
    assert_asc_error([0x29, 0x88], "UnsupportedFormat")
    assert_asc_error([0x12, 0x00], "UnsupportedFormat")
    assert_asc_error([0x12, 0x38], "UnsupportedFormat")
    assert_asc_error([0x12, 0x40], "InvalidHeader")
    assert_asc_error([0x12, 0x0C], "UnsupportedFormat")
    assert_asc_error([0x12, 0x09, 0x80], "UnsupportedFormat")

    assert_asc_error(bits_to_bytes([(0x1388, 16), (0x2B7, 11), (29, 5), (0, 8)]), "UnsupportedFormat")
    assert_asc_error(
        bits_to_bytes([(0x1388, 16), (0x2B7, 11), (5, 5), (0, 1), (0x548, 11), (1, 1)]),
        "UnsupportedFormat",
    )
    assert_asc_error(bits_to_bytes([(31, 5), (7, 6)]), "UnsupportedFormat")
    assert_asc_error(bits_to_bytes([(2, 5), (13, 4), (1, 4), (0, 3)]), "InvalidHeader")
    assert_asc_error(bits_to_bytes([(2, 5), (15, 4), (0, 24), (1, 4), (0, 3)]), "InvalidHeader")


def test_adts_parsing_resync_and_error_cases() raises:
    var payload = make_silence_sce()
    var f_mp4 = wrap_adts(payload, 4, 1, False, False)
    var f_mp2 = wrap_adts(payload, 3, 2, True, True)

    var h1 = AdtsHeader.parse(f_mp4)
    assert_false(h1.mpeg2)
    assert_false(h1.has_crc)
    assert_equal(h1.object_type, 2)
    assert_equal(h1.sample_rate, 44100)
    assert_equal(h1.channel_config, 1)
    assert_equal(h1.channels(), 1)
    assert_equal(h1.header_len, ADTS_HEADER_LEN)
    assert_equal(h1.payload_len(), len(payload))
    assert_equal(h1.buffer_fullness, 0x7FF)
    assert_equal(h1.raw_data_blocks, 1)
    assert_equal(h1.frame_len, ADTS_HEADER_LEN + len(payload))

    var h2 = AdtsHeader.parse(f_mp2)
    assert_true(h2.mpeg2 and h2.has_crc)
    assert_equal(h2.sample_rate, 48000)
    assert_equal(h2.channels(), 2)
    assert_equal(h2.header_len, ADTS_HEADER_CRC_LEN)
    assert_equal(h2.payload_len(), len(payload))

    var stream = List[UInt8]()
    for b in [0x00, 0x11, 0xFF, 0x00, 0x42]:
        stream.append(UInt8(b))
    var off1 = len(stream)
    for b in f_mp4:
        stream.append(b)
    var off2 = len(stream)
    for b in f_mp2:
        stream.append(b)
    for i in range(len(f_mp4) - 1):
        stream.append(f_mp4[i])

    assert_equal(find_adts_sync(stream), off1)
    var it = AdtsFrameIter(stream.copy())
    var frames = List[AdtsFrame]()
    var frame = AdtsFrame(0, h1.copy(), List[UInt8]())
    while it.next_frame(frame):
        frames.append(frame.copy())
    assert_equal(len(frames), 2)
    assert_equal(frames[0].offset, off1)
    assert_true(same_header(frames[0].header, h1))
    assert_equal(len(frames[0].payload), len(payload))
    assert_equal(frames[1].offset, off2)
    assert_true(same_header(frames[1].header, h2))
    assert_equal(len(frames[1].payload), len(payload))
    for i in range(len(payload)):
        assert_equal(frames[0].payload[i], payload[i])
        assert_equal(frames[1].payload[i], payload[i])

    assert_adts_error([0xFF, 0xF1, 0x50], "UnexpectedEof")
    assert_adts_error([0xFF, 0xF0, 0x50, 0x40, 0x01, 0xBF, 0xFC], "UnexpectedEof")
    assert_adts_error([0xFF, 0xF0, 0x50, 0x40, 0x03, 0xFF, 0xFD, 0x00, 0x00], "UnexpectedEof")
    assert_adts_error([0x00, 0xF1, 0x50, 0x40, 0x01, 0x00, 0xFC], "InvalidSync")
    assert_adts_error([0xFF, 0xF3, 0x50, 0x40, 0x01, 0x00, 0xFC], "InvalidHeader")
    assert_adts_error([0xFF, 0xF1, 0x7C, 0x40, 0x01, 0x00, 0xFC], "InvalidHeader")
    assert_adts_error([0xFF, 0xF1, 0x50, 0x40, 0x00, 0xC0, 0xFC], "InvalidHeader")

    assert_equal(find_adts_sync([0x00, 0xF1, 0x50, 0x40, 0x01, 0x00, 0xFC]), -1)
    assert_equal(find_adts_sync([0xFF, 0xF0, 0x50, 0x40, 0x01, 0xBF, 0xFC]), -1)

    var pce_adts = wrap_adts(payload, 4, 0, False, False)
    var ch8_adts = wrap_adts(payload, 4, 7, False, False)
    assert_equal(AdtsHeader.parse(pce_adts).channels(), -1)
    assert_equal(AdtsHeader.parse(ch8_adts).channels(), 8)


def test_decodes_silence_m4a_fixture_all_23_frames() raises:
    var file = Path(SILENCE_M4A_PATH).read_bytes()
    assert_equal(String(bytes_slice_str(file, 489, 4)), "esds")
    assert_equal(String(bytes_slice_str(file, 603, 4)), "stsz")
    assert_equal(String(bytes_slice_str(file, 715, 4)), "stco")
    var asc = List[UInt8]()
    for i in range(528, 533):
        asc.append(file[i])
    assert_equal(asc[0], 0x13)
    assert_equal(asc[1], 0x88)
    assert_equal(asc[2], 0x56)
    assert_equal(asc[3], 0xE5)
    assert_equal(asc[4], 0x00)

    var count = read_be_u32(file, 615)
    assert_equal(count, 23)
    var offset = read_be_u32(file, 727)

    var dec = AacDecoder.from_asc(asc)
    assert_equal(dec.sample_rate(), 22050)
    assert_equal(dec.channels(), 1)
    var out = List[Float32]()
    for i in range(count):
        var size = read_be_u32(file, 619 + i * 4)
        var pkt = List[UInt8]()
        for j in range(offset, offset + size):
            pkt.append(file[j])
        offset += size
        assert_equal(dec.decode_frame(pkt, out), SAMPLES_PER_FRAME)
    assert_equal(offset, len(file))
    assert_equal(len(out), 23 * SAMPLES_PER_FRAME)
    for s in out:
        assert_true(s == 0.0)


def bytes_slice_str(data: List[UInt8], off: Int, n: Int) -> String:
    var s = String()
    for i in range(off, off + n):
        s += chr(Int(data[i]))
    return s


def test_matches_ffmpeg_parity_on_pulse_tns_cpe_esc_and_windows() raises:
    var pulse_raw: List[UInt8] = [0x81, 0x02, 0xAA, 0xBB, 0x01, 0x90, 0x01, 0x04, 0x20, 0x14, 0x00, 0x06, 0x43, 0x80]
    var tns_raw: List[UInt8] = [0x01, 0x90, 0x02, 0x04, 0x20, 0x32, 0xF1, 0x16, 0xBA, 0x9C]
    var is_raw: List[UInt8] = [0x21, 0x00, 0x56, 0x40, 0x84, 0x21, 0x91, 0xE1, 0x0E]
    var cpe_raw: List[UInt8] = [0x21, 0x10, 0x8F, 0x90, 0x22, 0x04, 0x21, 0x90, 0x21, 0xF0, 0x82, 0x3C]
    var esc_raw: List[UInt8] = [0x01, 0x40, 0x00, 0xAC, 0x21, 0xC2, 0xC5, 0x0E]
    var win_start: List[UInt8] = [0x01, 0x68, 0x60, 0x84, 0x21, 0x0E]
    var win_short: List[UInt8] = [0x01, 0x68, 0x83, 0xFC, 0x48, 0x40, 0x07]
    var win_stop: List[UInt8] = [0x01, 0x68, 0xC0, 0x07]
    var asc_mono: List[UInt8] = [0x12, 0x08]
    var asc_stereo: List[UInt8] = [0x12, 0x10]

    var dec_p = AacDecoder.from_asc(asc_mono)
    var out_p = List[Float32]()
    assert_equal(dec_p.decode_frame(pulse_raw, out_p), 1024)
    close(out_p[0], 0.00344103, 1e-5, "pulse[0]")
    close(out_p[1], 0.0103072, 1e-5, "pulse[1]")
    close(out_p[2], 0.01715215, 1e-5, "pulse[2]")
    close(out_p[512], -0.00344631, 1e-5, "pulse[512]")

    var pulse_crc = wrap_adts(pulse_raw, 4, 1, False, True)
    var dec_adts = new_adts_decoder()
    assert_equal(dec_adts.sample_rate(), 0)
    assert_equal(dec_adts.channels(), 0)
    dec_adts.reset()
    var out_adts = List[Float32]()
    assert_equal(dec_adts.decode_frame(pulse_crc, out_adts), 1024)
    assert_equal(dec_adts.sample_rate(), 44100)
    assert_equal(dec_adts.channels(), 1)
    assert_same_samples(out_adts, out_p)

    var dec_t = AacDecoder.from_asc(asc_mono)
    var out_t = List[Float32]()
    assert_equal(dec_t.decode_frame(tns_raw, out_t), 1024)
    close(out_t[0], 0.00047886, 1e-5, "tns[0]")
    close(out_t[1], 0.0014479, 1e-5, "tns[1]")
    close(out_t[512], 0.00526503, 1e-5, "tns[512]")

    var dec_is = AacDecoder.from_asc(asc_stereo)
    var out_is = List[Float32]()
    assert_equal(dec_is.decode_frame(is_raw, out_is), 1024)
    close(out_is[0], 0.00054193, 1e-5, "is[0]")
    close(out_is[512], 0.14644603, 1e-5, "is[512]")
    var k = 0
    while k + 1 < len(out_is):
        close(out_is[k] + out_is[k + 1], 0.0, 1e-6, "is opp")
        k += 2

    var dec_c = AacDecoder.from_asc(asc_stereo)
    var out_c = List[Float32]()
    assert_equal(dec_c.decode_frame(cpe_raw, out_c), 1024)
    assert_equal(len(out_c), 2048)
    close(out_c[0], 0.00053859, 1e-5, "cpe[0]")
    close(out_c[1], 0.00054527, 1e-5, "cpe[1]")
    close(out_c[1024], -0.0048848, 1e-5, "cpe[1024]")
    close(out_c[1025], 0.00379928, 1e-5, "cpe[1025]")

    var dec_e = AacDecoder.from_asc(asc_mono)
    var out_e = List[Float32]()
    assert_equal(dec_e.decode_frame(esc_raw, out_e), 1024)
    close(out_e[0], -0.00006525, 1e-5, "esc[0]")
    close(out_e[3], -0.00045463, 1e-5, "esc[3]")

    var dec_w = AacDecoder.from_asc(asc_mono)
    var out_w = List[Float32]()
    assert_equal(dec_w.decode_frame(win_start, out_w), 1024)
    assert_equal(dec_w.decode_frame(win_short, out_w), 1024)
    assert_equal(dec_w.decode_frame(win_stop, out_w), 1024)
    close(out_w[512], -0.00001696, 1e-5, "win[512]")
    close(out_w[1524], -0.01137347, 1e-5, "win[1524]")
    close(out_w[2148], 0.0, 1e-7, "win[2148]")


def test_multi_rdb_adts_atomicity_and_reset() raises:
    var pulse_raw: List[UInt8] = [0x81, 0x02, 0xAA, 0xBB, 0x01, 0x90, 0x01, 0x04, 0x20, 0x14, 0x00, 0x06, 0x43, 0x80]
    var cpe_raw: List[UInt8] = [0x21, 0x10, 0x8F, 0x90, 0x22, 0x04, 0x21, 0x90, 0x21, 0xF0, 0x82, 0x3C]
    var asc_mono: List[UInt8] = [0x12, 0x08]
    var silence = make_silence_sce()

    var two_rdb = List[UInt8]()
    for b in pulse_raw:
        two_rdb.append(b)
    for b in silence:
        two_rdb.append(b)
    var adts2 = wrap_adts(two_rdb, 4, 1, False, False)
    adts2[6] = adts2[6] | 0x01  # raw_data_blocks = 2

    var dec2 = new_adts_decoder()
    var out2 = List[Float32]()
    assert_equal(dec2.decode_frame(adts2, out2), 2048)

    var ref_dec = AacDecoder.from_asc(asc_mono)
    var ref_out = List[Float32]()
    assert_equal(ref_dec.decode_frame(pulse_raw, ref_out), 1024)
    assert_equal(ref_dec.decode_frame(silence, ref_out), 1024)
    assert_same_samples(out2, ref_out)
    var any_nonzero = False
    for i in range(1024, len(ref_out)):
        if ref_out[i] != 0.0:
            any_nonzero = True
    assert_true(any_nonzero)

    var primed = AacDecoder.from_asc(asc_mono)
    var scratch = List[Float32]()
    assert_equal(primed.decode_frame(pulse_raw, scratch), 1024)
    var sentinel: List[Float32] = [0.25, -0.5]
    var guarded = sentinel.copy()

    var empty = List[UInt8]()
    with assert_raises(contains="UnexpectedEof"):
        _ = primed.decode_frame(empty, guarded)
    with assert_raises(contains="UnsupportedFormat"):
        _ = primed.decode_frame([0x40], guarded)
    with assert_raises(contains="UnsupportedFormat"):
        _ = primed.decode_frame([0xA0], guarded)
    with assert_raises(contains="InvalidData"):
        _ = primed.decode_frame(cpe_raw, guarded)
    assert_same_samples(guarded, sentinel)

    var tail = List[Float32]()
    assert_equal(primed.decode_frame(silence, tail), 1024)
    for i in range(len(tail)):
        assert_true(tail[i] == ref_out[1024 + i])

    primed.reset()
    var post = List[Float32]()
    assert_equal(primed.decode_frame(silence, post), 1024)
    for s in post:
        assert_true(s == 0.0)

    var rate48 = wrap_adts(silence, 3, 1, False, False)
    with assert_raises(contains="UnsupportedFormat"):
        _ = dec2.decode_frame(rate48, guarded)
    assert_equal(dec2.sample_rate(), 44100)
    assert_equal(dec2.channels(), 1)
    assert_same_samples(guarded, sentinel)


def test_rejects_invalid_tools_and_adts_mismatches() raises:
    var dec = AacDecoder.from_asc([0x12, 0x08])
    var out = List[Float32]()

    var pred_b = bits_to_bytes([(0, 7), (160, 8), (0, 10), (1, 1)])
    var gain_b = bits_to_bytes([(0, 7), (160, 8), (0, 13), (1, 1)])
    var res_b = bits_to_bytes([(0, 7), (160, 8), (0, 4), (1, 6), (0, 1), (12, 4), (1, 5)])
    var sp_b = bits_to_bytes([(0, 7), (160, 8), (0, 1), (2, 2), (0, 12), (1, 1)])
    with assert_raises(contains="UnsupportedFormat"):
        _ = dec.decode_frame(pred_b, out)
    with assert_raises(contains="UnsupportedFormat"):
        _ = dec.decode_frame(gain_b, out)
    with assert_raises(contains="InvalidData"):
        _ = dec.decode_frame(res_b, out)
    with assert_raises(contains="InvalidData"):
        _ = dec.decode_frame(sp_b, out)
    assert_equal(len(out), 0)

    var silence = make_silence_sce()
    var bad_prof = wrap_adts(silence, 4, 1, False, False)
    bad_prof[2] = bad_prof[2] & 0x3F
    var adts_dec = new_adts_decoder()
    with assert_raises(contains="UnsupportedFormat"):
        _ = adts_dec.decode_frame(bad_prof, out)
    assert_equal(adts_dec.sample_rate(), 0)
    var good = wrap_adts(silence, 4, 1, False, False)
    var trunc = List[UInt8]()
    for i in range(len(good) - 1):
        trunc.append(good[i])
    with assert_raises(contains="UnexpectedEof"):
        _ = adts_dec.decode_frame(trunc, out)


def test_decodes_pns_deterministically_and_six_channel_layout() raises:
    var w = MsbWriter()
    w.write_all([(1, 3), (0, 4), (1, 1), (0, 4), (1, 6), (0, 1), (2, 2)])
    for _ in range(2):
        w.write_all([(160, 8), (13, 4), (1, 5), (256, 9), (0, 3)])
    w.write(7, 3)
    var pns = w.finish()

    var asc_stereo: List[UInt8] = [0x12, 0x10]
    var d1 = AacDecoder.from_asc(asc_stereo)
    var o1 = List[Float32]()
    assert_equal(d1.decode_frame(pns, o1), 1024)
    var any_nonzero = False
    for s in o1:
        assert_true(s == s)
        if s != 0.0:
            any_nonzero = True
    assert_true(any_nonzero)
    var k = 0
    while k + 1 < len(o1):
        close(o1[k], Float64(o1[k + 1]), 1e-7, "pns corr")
        k += 2
    d1.reset()
    var o2 = List[Float32]()
    assert_equal(d1.decode_frame(pns, o2), 1024)
    assert_same_samples(o1, o2)

    var asc_51: List[UInt8] = [0x11, 0xB0]
    var d51 = AacDecoder.from_asc(asc_51)
    assert_equal(d51.channels(), 6)
    var w51 = MsbWriter()
    w51.write_all([(0, 3), (0, 4)])
    write_zero_ics(w51)
    for tag in range(2):
        w51.write_all([(1, 3), (tag, 4), (0, 1)])
        write_zero_ics(w51)
        write_zero_ics(w51)
    w51.write_all([(3, 3), (0, 4)])
    write_zero_ics(w51)
    w51.write(7, 3)
    var frame_51 = w51.finish()
    var out_51 = List[Float32]()
    assert_equal(d51.decode_frame(frame_51, out_51), 1024)
    assert_equal(len(out_51), 6 * SAMPLES_PER_FRAME)

    # Reject swapped center/LFE, altered instance tag, and swapped CPE tags on subsequent frames.
    var swap_lfe = build_elems([(3, 0), (1, 0), (1, 1), (0, 0)])
    var bad_tag = build_elems([(0, 1), (1, 0), (1, 1), (3, 0)])
    var swap_cpe = build_elems([(0, 0), (1, 1), (1, 0), (3, 0)])
    with assert_raises(contains="InvalidData"):
        _ = d51.decode_frame(swap_lfe, out_51)
    with assert_raises(contains="InvalidData"):
        _ = d51.decode_frame(bad_tag, out_51)
    with assert_raises(contains="InvalidData"):
        _ = d51.decode_frame(swap_cpe, out_51)
    assert_equal(len(out_51), 6 * SAMPLES_PER_FRAME)

    # Reject two SCEs for stereo and LFE for mono.
    var d_st = AacDecoder.from_asc(asc_stereo)
    var two_sce = build_elems([(0, 0), (0, 1)])
    with assert_raises(contains="InvalidData"):
        _ = d_st.decode_frame(two_sce, out_51)
    var d_mo = AacDecoder.from_asc([0x12, 0x08])
    var one_lfe = build_elems([(3, 0)])
    with assert_raises(contains="InvalidData"):
        _ = d_mo.decode_frame(one_lfe, out_51)


def test_roundtrips_all_12_huffman_codebooks_and_verifies_dsp_math() raises:
    var cb = build_codebooks()
    for tree in range(NUM_CODEBOOKS):
        var table = packed_table(tree)
        for sym in range(len(table)):
            var entry = table[sym]
            var bytes = bits_to_bytes([(entry & 0x000F_FFFF, entry >> 20)])
            var br = AacBitReader(bytes^)
            assert_equal(decode_symbol(cb, tree, br), sym)

    for variant in range(2):
        var n = 1024 if variant == 0 else 128
        var alpha = 4.0 if variant == 0 else 6.0
        var sine = build_sine_half(n)
        var kbd = build_kbd_half(n, alpha)
        for i in range(n):
            var sp = Float64(sine[i]) * Float64(sine[i]) + Float64(sine[n - 1 - i]) * Float64(sine[n - 1 - i])
            var kp = Float64(kbd[i]) * Float64(kbd[i]) + Float64(kbd[n - 1 - i]) * Float64(kbd[n - 1 - i])
            close64(sp, 1.0, 1e-6, "sine pb")
            close64(kp, 1.0, 1e-6, "kbd pb")

    var sc = sin_cos_f64(PI_F64 / 6.0)
    close64(sc[0], 0.5, 1e-14, "sin(pi/6)")
    close64(sc[1], sqrt_f64(3.0) * 0.5, 1e-14, "cos(pi/6)")
    close64(cbrt_f64(-27.0), -3.0, 1e-14, "cbrt(-27)")
    close(pow43_f32(8), 16.0, 1e-6, "pow43(8)")
    close(pow43_f32(8191), 165113.5, 1e-1, "pow43(8191)")
    close(exp2_quarter_f32(-8), 0.25, 1e-7, "exp2(-2)")
    close(exp2_quarter_f32(4), 2.0, 1e-7, "exp2(1)")
    assert_equal(sqrt_f64(-1.0), 0.0)
    var tiny = bitcast[DType.float64](UInt64(1))
    assert_true(sqrt_f64(tiny) > 0.0)
    assert_true(cbrt_f64(tiny) > 0.0)
    close64(cbrt_f64(1.7976931348623157e308) / 1e102, 5.643803094122362, 1e-13, "cbrt max")
    close64(cbrt_f64(-1.7976931348623157e308) / 1e102, -5.643803094122362, 1e-13, "cbrt -max")
    assert_equal(exp2_quarter_f32(-600), 0.0)
    for k in range(-599, -595):
        assert_equal(bitcast[DType.uint32](exp2_quarter_f32(k)), UInt32(1))
    assert_true(isinf(exp2_quarter_f32(512)))

    var imdct = Imdct.build(256)
    var spec = List[Float32]()
    for _ in range(128):
        spec.append(0.0)
    spec[5] = 1.5
    var out = List[Float32]()
    for _ in range(256):
        out.append(0.0)
    var scale = 2.0 / 256.0
    imdct.transform(spec, out, scale)
    for i in range(256):
        var angle = (TAU_F64 / 256.0) * (Float64(i) + 64.5) * 5.5
        var expected = 1.5 * sin_cos_f64(angle)[1] * scale
        close(out[i], expected, 1e-6, "imdct 256")
    with assert_raises(contains="InvalidData"):
        _ = Imdct.build(12)


def test_rejects_out_of_range_or_special_band_pulses_and_reports_scratch_bytes() raises:
    var mono = scratch_bytes(1)
    assert_true(mono > 80000)
    assert_true(scratch_bytes(2) > mono)
    assert_true(scratch_bytes(255) >= scratch_bytes(MAX_CHANNELS))

    var cases = List[List[UInt8]]()
    cases.append(make_pulse([], 0, [0]))  # max_sfb == 0
    cases.append(make_pulse([(1, 1)], 1, [0]))  # start_sfb == max_sfb
    cases.append(make_pulse([(1, 1)], 0, [4]))  # pos == bands[1] (4 at 44.1 kHz)
    cases.append(make_pulse([(1, 1)], 0, [2, 2]))  # cumulative pos == bands[1]
    cases.append(make_pulse([(13, 1)], 0, [0]))  # NOISE_HCB
    cases.append(make_pulse([(1, 1), (13, 1)], 0, [4]))  # crosses into NOISE_HCB band
    cases.append(make_pulse([(14, 1)], 0, [0]))  # INTENSITY_HCB2
    cases.append(make_pulse([(15, 1)], 0, [0]))  # INTENSITY_HCB
    var dec = AacDecoder.from_asc([0x12, 0x08])
    var out = List[Float32]()
    for pkt in cases:
        with assert_raises(contains="InvalidData"):
            _ = dec.decode_frame(pkt, out)
        assert_equal(len(out), 0)


def test_cached_and_dynamic_imdct_and_cloned_decoders_match_and_stay_isolated() raises:
    for n in [16, 64, 256, 2048]:
        var plan = Imdct.build(n)
        var spec = List[Float32]()
        for _ in range(n // 2):
            spec.append(0.0)
        spec[3] = 1.25
        var out = List[Float32]()
        for _ in range(n):
            out.append(0.0)
        var scale = 2.0 / Float64(n)
        plan.transform(spec, out, scale)
        for i in range(n):
            var angle = (TAU_F64 / Float64(n)) * (Float64(i) + 0.5 + Float64(n) * 0.25) * 3.5
            var expected = 1.25 * sin_cos_f64(angle)[1] * scale
            close(out[i], expected, 1e-6, "imdct size parity")
        var cloned = plan.copy()
        var out_clone = List[Float32]()
        for _ in range(n):
            out_clone.append(0.0)
        cloned.transform(spec, out_clone, scale)
        assert_same_samples(out, out_clone)
    for bad in [0, 8, 12, 48, 16384]:
        with assert_raises(contains="InvalidData"):
            _ = Imdct.build(bad)

    var cb_a = build_codebooks()
    var cb_b = cb_a.copy()
    var br_a = AacBitReader([0, 0, 0, 0])
    var br_b = AacBitReader([0, 0, 0, 0])
    assert_equal(decode_symbol(cb_a, 0, br_a), decode_symbol(cb_b, 0, br_b))

    var tns_raw: List[UInt8] = [0x01, 0x90, 0x02, 0x04, 0x20, 0x32, 0xF1, 0x16, 0xBA, 0x9C]
    var win_start: List[UInt8] = [0x01, 0x68, 0x60, 0x84, 0x21, 0x0E]
    var win_short: List[UInt8] = [0x01, 0x68, 0x83, 0xFC, 0x48, 0x40, 0x07]
    var win_stop: List[UInt8] = [0x01, 0x68, 0xC0, 0x07]
    var frames = List[List[UInt8]]()
    frames.append(tns_raw.copy())
    frames.append(win_start.copy())
    frames.append(win_short.copy())
    frames.append(win_stop.copy())
    var asc_mono: List[UInt8] = [0x12, 0x08]
    var dec_a = AacDecoder.from_asc(asc_mono)
    var dec_b = AacDecoder.from_asc(asc_mono)
    var dec_c = dec_a.copy()
    var out_a = List[Float32]()
    var out_b = List[Float32]()
    var out_c = List[Float32]()
    for pkt in frames:
        assert_equal(dec_a.decode_frame(pkt, out_a), 1024)
        assert_equal(dec_b.decode_frame(pkt, out_b), 1024)
        assert_equal(dec_c.decode_frame(pkt, out_c), 1024)
    assert_same_samples(out_a, out_b)
    assert_same_samples(out_a, out_c)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
