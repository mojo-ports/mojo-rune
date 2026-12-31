# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/audio.rs (hardening cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-format hardening tests for the Opus identification header and Ogg stream probing.

Covers the Opus mapping and the Ogg BOS-serial selection cases of upstream
`hardening_regressions_cover_bounds_rf64_order_flac_headers_and_opus_mapping`. The WAV (RF64, f64
clamping), FLAC frame and limit cases of that test are owned by test_wav.mojo and test_flac.mojo and
are not ported here.
"""

from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.ogg.ident import OggCodec, parse_opus_head, probe_ogg
from rune_audio.ogg.mod import OggPacketReader, parse_page_at
from rune_audio.probe import AudioFormat, probe
from rune_audio.wav import decode_wav, decode_wav_with_limits


def ascii(s: StaticString) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def push_le(mut out: List[UInt8], value: Int, nbytes: Int):
    var v = value
    for _ in range(nbytes):
        out.append(UInt8(v & 0xFF))
        v >>= 8


def push_be(mut out: List[UInt8], value: Int, nbytes: Int):
    for i in range(nbytes):
        out.append(UInt8((value >> (8 * (nbytes - 1 - i))) & 0xFF))


def ogg_crc32_ref(data: List[UInt8]) -> UInt32:
    """Bit-serial reference for the Ogg CRC-32 (polynomial 0x04C11DB7, no reflection)."""
    var crc = UInt32(0)
    for b in data:
        crc ^= UInt32(b) << 24
        for _ in range(8):
            if (crc & 0x8000_0000) != 0:
                crc = (crc << 1) ^ 0x04C1_1DB7
            else:
                crc = crc << 1
    return crc


def make_streaminfo_payload(sample_rate: Int, channels: Int, bps: Int, total_samples: Int) -> List[UInt8]:
    var out = List[UInt8]()
    push_be(out, 16, 2)
    push_be(out, 4096, 2)
    for _ in range(6):
        out.append(0)
    var packed = (UInt64(sample_rate) & 0xF_FFFF) << 44
    packed |= (UInt64(channels - 1) & 0x07) << 41
    packed |= (UInt64(bps - 1) & 0x1F) << 36
    packed |= UInt64(total_samples) & 0x0F_FFFF_FFFF
    for i in range(8):
        out.append(UInt8(Int((packed >> UInt64(56 - 8 * i)) & 0xFF)))
    while len(out) < 34:
        out.append(0)
    return out^


def build_ogg_page(
    header_type: Int,
    granule: UInt64,
    serial: Int,
    seqno: Int,
    segments: List[Int],
    body: List[UInt8],
) raises -> List[UInt8]:
    var total = 0
    for s in segments:
        total += s
    assert_equal(total, len(body))
    var page = List[UInt8]()
    for b in ascii("OggS"):
        page.append(b)
    page.append(0)
    page.append(UInt8(header_type))
    for i in range(8):
        page.append(UInt8(Int((granule >> UInt64(8 * i)) & 0xFF)))
    push_le(page, serial, 4)
    push_le(page, seqno, 4)
    for _ in range(4):
        page.append(0)
    page.append(UInt8(len(segments)))
    for s in segments:
        page.append(UInt8(s))
    for b in body:
        page.append(b)
    var crc = ogg_crc32_ref(page)
    for i in range(4):
        page[22 + i] = UInt8(Int((crc >> UInt32(8 * i)) & 0xFF))
    return page^


def make_opus(ch: Int, fam: Int, extra: List[Int]) -> List[UInt8]:
    """OpusHead packet: version 1, channel count, pre-skip 0, 48 kHz rate, gain 0, mapping family,
    then the caller's mapping table bytes."""
    var h = ascii("OpusHead")
    h.append(1)
    h.append(UInt8(ch))
    h.append(0)
    h.append(0)
    h.append(0x80)
    h.append(0xBB)
    h.append(0)
    h.append(0)
    h.append(0)
    h.append(0)
    h.append(UInt8(fam))
    for e in extra:
        h.append(UInt8(e))
    return h^


def test_opus_head_channel_mapping_family_validation() raises:
    with assert_raises(contains="InvalidHeader"):
        _ = parse_opus_head(make_opus(3, 0, List[Int]()))
    with assert_raises(contains="InvalidHeader"):
        _ = parse_opus_head(make_opus(6, 1, [4, 2, 0, 4, 1, 2, 3]))
    with assert_raises(contains="InvalidHeader"):
        _ = parse_opus_head(make_opus(2, 1, [0, 0, 0, 0]))
    with assert_raises(contains="InvalidHeader"):
        _ = parse_opus_head(make_opus(2, 1, [1, 2, 0, 0]))
    with assert_raises(contains="InvalidHeader"):
        _ = parse_opus_head(make_opus(2, 1, [1, 0, 0, 1]))
    _ = parse_opus_head(make_opus(6, 1, [4, 2, 0, 4, 1, 2, 3, 5]))
    _ = parse_opus_head(make_opus(2, 255, [1, 0, 0, 255]))


def test_probe_ogg_selects_first_bos_serial() raises:
    # A FLAC-in-Ogg BOS page (serial 10) followed by an Opus BOS page (serial 20); the FLAC stream
    # ends first. The probe must report serial 10 and the FLAC codec.
    var oflac = ascii("\x7fFLAC\x01\x00\x00\x01fLaC")
    oflac.append(0)
    oflac.append(0)
    oflac.append(0)
    oflac.append(0x22)
    var si = make_streaminfo_payload(44_100, 1, 16, 16)
    for b in si:
        oflac.append(b)
    while len(oflac) < 260:
        oflac.append(0)
    var opus_s = make_opus(2, 0, List[Int]())
    var first = List[UInt8]()
    for i in range(255):
        first.append(oflac[i])
    var rest = List[UInt8]()
    for i in range(255, len(oflac)):
        rest.append(oflac[i])
    var mux = List[UInt8]()
    var p1 = build_ogg_page(0x02, 0xFFFF_FFFF_FFFF_FFFF, 10, 0, [255], first)
    var p2 = build_ogg_page(0x06, 0, 20, 0, [len(opus_s)], opus_s)
    var p3 = build_ogg_page(0x05, 0, 10, 1, [len(rest)], rest)
    for b in p1:
        mux.append(b)
    for b in p2:
        mux.append(b)
    for b in p3:
        mux.append(b)
    var probed = probe_ogg(mux)
    assert_equal(probed.serial, 10)
    assert_true(probed.codec == OggCodec.Flac)


def u8s(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def test_probe_detects_supported_and_unknown_magic() raises:
    # Byte lists (not string literals) so the 0xFF and 0xF1-style bytes are exact.
    assert_true(probe(u8s([0x52, 0x49, 0x46, 0x46, 0x04, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45])) == AudioFormat.Wav)
    assert_true(probe(u8s([0x52, 0x46, 0x36, 0x34, 0xFF, 0xFF, 0xFF, 0xFF, 0x57, 0x41, 0x56, 0x45])) == AudioFormat.Wav)
    assert_true(probe(u8s([0x52, 0x49, 0x46, 0x46, 0x04, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])) == AudioFormat.Unknown)
    assert_true(probe(u8s([0x66, 0x4C, 0x61, 0x43, 0x80, 0x00, 0x00, 0x22])) == AudioFormat.Flac)
    assert_true(probe(u8s([0x4F, 0x67, 0x67, 0x53, 0x00, 0x02])) == AudioFormat.Ogg)
    assert_true(probe(u8s([0x49, 0x44, 0x33, 0x03, 0x00])) == AudioFormat.Mp3)
    assert_true(probe(u8s([0xFF, 0xFB, 0x90, 0x00])) == AudioFormat.Mp3)
    assert_true(probe(u8s([0xFF, 0xF3, 0x40, 0x00])) == AudioFormat.Mp3)
    assert_true(probe(u8s([0xFF, 0xF1, 0x50, 0x00])) == AudioFormat.Unknown)
    assert_true(probe(u8s([0xFF, 0xFB, 0xF0, 0x00])) == AudioFormat.Unknown)
    assert_true(probe(u8s([0x00, 0x00, 0x00, 0x1C, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20])) == AudioFormat.Mp4)
    assert_true(probe(u8s([0x00, 0x00, 0x00, 0x04, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])) == AudioFormat.Unknown)
    assert_true(probe(List[UInt8]()) == AudioFormat.Unknown)
    assert_true(probe(u8s([0x52, 0x49, 0x46, 0x46])) == AudioFormat.Unknown)


def wav_bytes(samples: List[Int], ch: Int, rate: Int, bits: Int) -> List[UInt8]:
    """Minimal PCM WAV: RIFF header, 16-byte fmt chunk, data chunk with the given samples (16-bit LE)."""
    var fmt = List[UInt8]()
    push_le(fmt, 1, 2)
    push_le(fmt, ch, 2)
    push_le(fmt, rate, 4)
    push_le(fmt, rate * ch * bits // 8, 4)
    push_le(fmt, ch * bits // 8, 2)
    push_le(fmt, bits, 2)
    var data = List[UInt8]()
    for s in samples:
        push_le(data, s, bits // 8)
    var body = ascii("WAVE")
    for b in ascii("fmt "):
        body.append(b)
    push_le(body, len(fmt), 4)
    for b in fmt:
        body.append(b)
    for b in ascii("data"):
        body.append(b)
    push_le(body, len(data), 4)
    for b in data:
        body.append(b)
    var out = ascii("RIFF")
    push_le(out, len(body), 4)
    for b in body:
        out.append(b)
    return out^


def test_wav_truncation_and_limits_fail_cleanly() raises:
    var wav = wav_bytes([0, 0, 0, 0], 2, 48_000, 16)  # 2 stereo frames
    # Every strict prefix must fail.
    for cut in range(len(wav)):
        var prefix = List[UInt8]()
        for i in range(cut):
            prefix.append(wav[i])
        var failed = False
        try:
            _ = decode_wav(prefix)
        except:
            failed = True
        assert_true(failed)
    with assert_raises(contains="InvalidSignature"):
        _ = decode_wav(ascii("NOPE12345678"))
    # RIFF/WAVE with a fmt chunk and no data chunk.
    var fmt_only = ascii("RIFF")
    push_le(fmt_only, 4 + 8 + 16, 4)
    for b in ascii("WAVEfmt "):
        fmt_only.append(b)
    push_le(fmt_only, 16, 4)
    for b in [1, 0, 1, 0, 0x80, 0xBB, 0, 0, 0x00, 0x77, 1, 0, 2, 0, 16, 0]:
        fmt_only.append(UInt8(b))
    with assert_raises(contains="MissingData"):
        _ = decode_wav(fmt_only)

    var frames_lim = DecodeLimits.default()
    frames_lim.max_frames = 1
    with assert_raises(contains="FramesExceeded { frames: 2, max: 1 }"):
        _ = decode_wav_with_limits(wav, frames_lim)
    var ch_lim = DecodeLimits.default()
    ch_lim.max_channels = 1
    with assert_raises(contains="ChannelsExceeded { channels: 2, max: 1 }"):
        _ = decode_wav_with_limits(wav, ch_lim)
    var rate_lim = DecodeLimits.default()
    rate_lim.max_sample_rate = 44_100
    with assert_raises(contains="SampleRateExceeded { sample_rate: 48000, max: 44100 }"):
        _ = decode_wav_with_limits(wav, rate_lim)
    var bytes_lim = DecodeLimits.default()
    bytes_lim.max_bytes = 8
    with assert_raises(contains="MemoryLimitExceeded { needed: Some(16), max: 8 }"):
        _ = decode_wav_with_limits(wav, bytes_lim)


def test_ogg_truncation_and_negative_cases_fail_cleanly() raises:
    var payload = List[UInt8]()
    for _ in range(255):
        payload.append(7)
    var unfinished = build_ogg_page(0x02, 0xFFFF_FFFF_FFFF_FFFF, 1, 0, [255], payload)
    var head = List[UInt8]()
    for i in range(26):
        head.append(unfinished[i])
    with assert_raises(contains="UnexpectedEof"):
        _ = parse_page_at(head, 0)
    var almost = List[UInt8]()
    for i in range(len(unfinished) - 1):
        almost.append(unfinished[i])
    with assert_raises(contains="UnexpectedEof"):
        _ = parse_page_at(almost, 0)
    var r = OggPacketReader(unfinished.copy(), DecodeLimits.default())
    with assert_raises(contains="UnexpectedEof"):
        _ = r.next_packet()
    assert_true(not r.next_packet())

    var bad_bos_cont = build_ogg_page(0x03, 0, 1, 0, [1], [0])
    var r2 = OggPacketReader(bad_bos_cont^, DecodeLimits.default())
    with assert_raises(contains="InvalidHeader"):
        _ = r2.next_packet()

    var small = DecodeLimits.default()
    small.max_bytes = 100
    var r3 = OggPacketReader(unfinished^, small)
    with assert_raises(contains="MemoryLimitExceeded { needed: Some(255), max: 100 }"):
        _ = r3.next_packet()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
