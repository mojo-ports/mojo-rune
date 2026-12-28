# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/audio.rs (WAV cases),
# crates/rune-audio/src/pcm_fast_tests.rs (WAV boundary cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WAV decoder tests. Bit-exact sample comparisons go through `Float32.to_bits()`."""

from std.math import abs
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.wav import WavEncoding, decode_wav, decode_wav_into, decode_wav_with_limits, probe_wav


def push_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))


def push_u32(mut out: List[UInt8], v: Int):
    push_u16(out, v & 0xFFFF)
    push_u16(out, (v >> 16) & 0xFFFF)


def push_id(mut out: List[UInt8], s: StaticString):
    for c in s.as_bytes():
        out.append(c)


def chunk(id: StaticString, payload: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    push_id(out, id)
    push_u32(out, len(payload))
    out.extend(payload.copy())
    if len(payload) % 2 == 1:
        out.append(0)
    return out^


def fmt_payload(tag: Int, ch: Int, rate: Int, bits: Int, align: Int) -> List[UInt8]:
    var p = List[UInt8]()
    push_u16(p, tag)
    push_u16(p, ch)
    push_u32(p, rate)
    push_u32(p, rate * align)
    push_u16(p, align)
    push_u16(p, bits)
    return p^


def riff(chunks: List[List[UInt8]]) -> List[UInt8]:
    var body = List[UInt8]()
    push_id(body, "WAVE")
    for c in chunks:
        body.extend(c.copy())
    var out = List[UInt8]()
    push_id(out, "RIFF")
    push_u32(out, len(body))
    out.extend(body^)
    return out^


def wav_pcm(tag: Int, ch: Int, bits: Int, data: List[UInt8]) -> List[UInt8]:
    var fmts = List[List[UInt8]]()
    fmts.append(chunk("fmt ", fmt_payload(tag, ch, 48000, bits, ch * (bits // 8))))
    fmts.append(chunk("data", data))
    return riff(fmts)


def bytes_of_i16(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        push_u16(out, v & 0xFFFF)
    return out^


def bytes_of_f32(vals: List[Float32]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        push_u32(out, Int(bitcast[DType.uint32](v)))
    return out^


def assert_bits(actual: List[Float32], expected: List[Float32]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(bitcast[DType.uint32](actual[i]), bitcast[DType.uint32](expected[i]))


def assert_close(actual: List[Float32], expected: List[Float32], tol: Float32) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_true(abs(actual[i] - expected[i]) <= tol)


def err_text(bytes: List[UInt8]) -> String:
    try:
        _ = decode_wav(bytes)
        return "ok"
    except e:
        return String(e)


def test_pcm8_and_pcm16_with_junk_before_data() raises:
    var w8 = wav_pcm(1, 1, 8, [UInt8(0), UInt8(128), UInt8(192)])
    assert_bits(decode_wav(w8).samples, [-1.0, 0.0, 0.5])

    var data16 = bytes_of_i16([-32768, 0, 16384, -16384])
    var parts = List[List[UInt8]]()
    parts.append(chunk("fmt ", fmt_payload(1, 2, 48000, 16, 4)))
    parts.append(chunk("JUNK", [UInt8(1), UInt8(2), UInt8(3)]))
    parts.append(chunk("data", data16))
    var w16 = riff(parts)
    var probed = probe_wav(w16)
    assert_true(probed.encoding == WavEncoding.Pcm)
    assert_equal(probed.total_frames, 2)
    assert_true(not probed.is_rf64)
    var dec = decode_wav(w16)
    assert_equal(dec.frame_count(), 2)
    assert_bits(dec.samples, [-1.0, 0.0, 0.5, -0.5])


def test_pcm24_and_pcm32() raises:
    var w24 = wav_pcm(1, 1, 24, [UInt8(0), UInt8(0), UInt8(0x80), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0x40)])
    assert_bits(decode_wav(w24).samples, [-1.0, 0.0, 0.5])

    var d32 = List[UInt8]()
    push_u32(d32, 0x80000000)
    push_u32(d32, 0)
    push_u32(d32, 1 << 30)
    assert_bits(decode_wav(wav_pcm(1, 1, 32, d32)).samples, [-1.0, 0.0, 0.5])

    # i24 maximum (0x7FFFFF) and i32 maximum are exact multiples of the scale.
    var max24 = wav_pcm(1, 1, 24, [UInt8(0xFF), UInt8(0xFF), UInt8(0x7F)])
    assert_bits(decode_wav(max24).samples, [8388607.0 * (1.0 / 8388608.0)])


def test_float32_sanitizes_and_clamps_data_before_fmt() raises:
    var vals: List[Float32] = [0.25, Float32(0.0) / Float32(0.0), Float32(1.0) / Float32(0.0), -Float32(1.0) / Float32(0.0), 2.5, -2.5, -0.75]
    var parts = List[List[UInt8]]()
    parts.append(chunk("data", bytes_of_f32(vals)))
    parts.append(chunk("fmt ", fmt_payload(3, 1, 48000, 32, 4)))
    assert_bits(decode_wav(riff(parts)).samples, [0.25, 0.0, 0.0, 0.0, 1.0, -1.0, -0.75])


def test_float64_and_extensible_float() raises:
    var d64 = List[UInt8]()
    for v in [0.5, -0.25]:
        var bits = bitcast[DType.uint64](Float64(v))
        for i in range(8):
            d64.append(UInt8((Int(bits) >> (8 * i)) & 0xFF))
    var nan64 = bitcast[DType.uint64](Float64(0.0) / Float64(0.0))
    for i in range(8):
        d64.append(UInt8((Int(nan64) >> (8 * i)) & 0xFF))
    var parts = List[List[UInt8]]()
    parts.append(chunk("fmt ", fmt_payload(3, 1, 96000, 64, 8)))
    parts.append(chunk("data", d64))
    assert_bits(decode_wav(riff(parts)).samples, [0.5, -0.25, 0.0])

    # WAVE_FORMAT_EXTENSIBLE with the IEEE float subtype and channel mask 4.
    var ext = fmt_payload(0xFFFE, 1, 48000, 32, 4)
    push_u16(ext, 22)
    push_u16(ext, 32)
    push_u32(ext, 4)
    var sub: List[UInt8] = [3, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71]
    ext.extend(sub^)
    var ep = List[List[UInt8]]()
    ep.append(chunk("fmt ", ext))
    ep.append(chunk("data", bytes_of_f32([0.75])))
    var ewav = riff(ep)
    assert_equal(probe_wav(ewav).channel_mask, 4)
    assert_bits(decode_wav(ewav).samples, [0.75])


def test_g711_alaw_and_mulaw() raises:
    var alaw = wav_pcm(6, 1, 8, [UInt8(0xD5), UInt8(0x55), UInt8(0xAA), UInt8(0x2A)])
    assert_close(decode_wav(alaw).samples, [8.0 / 32768.0, -8.0 / 32768.0, 32256.0 / 32768.0, -32256.0 / 32768.0], 1e-7)
    var mulaw = wav_pcm(7, 1, 8, [UInt8(0xFF), UInt8(0x7F), UInt8(0x80), UInt8(0x00), UInt8(0xFE)])
    assert_close(decode_wav(mulaw).samples, [0.0, 0.0, 32124.0 / 32768.0, -32124.0 / 32768.0, 8.0 / 32768.0], 1e-7)


def test_rf64_sentinel_sizes_decode() raises:
    # RF64 header (sentinel riff size), ds64 with data size 4 bytes (2 frames of mono 16-bit).
    var ds = List[UInt8]()
    push_u32(ds, 0x2000)
    push_u32(ds, 0)  # riff size high
    push_u32(ds, 4)  # data size low
    push_u32(ds, 0)  # data size high
    push_u32(ds, 2)  # sample count low
    push_u32(ds, 0)  # sample count high
    push_u32(ds, 0)  # table length
    var rf = List[UInt8]()
    push_id(rf, "RF64")
    push_u32(rf, 0xFFFFFFFF)
    push_id(rf, "WAVE")
    rf.extend(chunk("ds64", ds))
    rf.extend(chunk("fmt ", fmt_payload(1, 1, 48000, 16, 2)))
    push_id(rf, "data")
    push_u32(rf, 0xFFFFFFFF)
    rf.extend(bytes_of_i16([16384, -8192]))
    var info = probe_wav(rf)
    assert_true(info.is_rf64)
    assert_equal(info.total_frames, 2)
    assert_bits(decode_wav(rf).samples, [0.5, -0.25])


def test_padded_block_align_skips_pad_bytes() raises:
    # 2 channels, 16-bit samples, block_align 6: the last two bytes of each frame are padding.
    var data = List[UInt8]()
    data.extend([UInt8(0), UInt8(0x40), UInt8(0), UInt8(0xC0), UInt8(0xDE), UInt8(0xAD)])
    var parts = List[List[UInt8]]()
    parts.append(chunk("fmt ", fmt_payload(1, 2, 48000, 16, 6)))
    parts.append(chunk("data", data))
    assert_bits(decode_wav(riff(parts)).samples, [0.5, -0.5])


def test_decode_into_reuses_and_keeps_buffer_on_error() raises:
    var w16 = wav_pcm(1, 1, 16, bytes_of_i16([-32768, 32767, 0, -1, 1]))
    var out = List[Float32]()
    out.append(9.0)
    _ = decode_wav_into(w16, DecodeLimits.default(), out)
    assert_equal(len(out), 5)

    var keep: List[Float32] = [0.25, -0.25]
    var truncated = List[UInt8]()
    for i in range(len(w16) - 1):
        truncated.append(w16[i])
    var failed = False
    try:
        _ = decode_wav_into(truncated, DecodeLimits.default(), keep)
    except e:
        failed = True
        assert_equal(String(e), "UnexpectedEof")
    assert_true(failed)
    assert_bits(keep, [0.25, -0.25])


def test_error_texts() raises:
    assert_equal(err_text([UInt8(0x52), UInt8(0x49), UInt8(0x46)]), "UnexpectedEof")
    var bad = wav_pcm(1, 1, 8, [UInt8(0)])
    bad[8] = UInt8(0x41)
    assert_equal(err_text(bad), "InvalidSignature")
    assert_equal(err_text(wav_pcm(0x55, 1, 16, [UInt8(0), UInt8(0)])), "UnsupportedFormat")
    assert_equal(err_text(wav_pcm(1, 1, 12, [UInt8(0), UInt8(0)])), "UnsupportedFormat")
    assert_equal(err_text(wav_pcm(1, 0, 16, [UInt8(0), UInt8(0)])), "InvalidHeader")
    assert_equal(
        err_text(wav_pcm(1, 1, 16, bytes_of_i16([1]))),
        "ok",
    )
    var hi = riff([chunk("fmt ", fmt_payload(1, 1, 1000000, 16, 2)), chunk("data", bytes_of_i16([1]))])
    assert_equal(err_text(hi), "SampleRateExceeded { sample_rate: 1000000, max: 768000 }")
    var no_data = riff([chunk("fmt ", fmt_payload(1, 1, 8000, 16, 2))])
    assert_equal(err_text(no_data), "MissingData")


def test_limits_reject_large_stream() raises:
    var w = wav_pcm(1, 2, 16, bytes_of_i16([1, 2, 3, 4]))
    var tight = DecodeLimits.default()
    tight.max_bytes = 4
    var msg = String()
    try:
        _ = decode_wav_with_limits(w, tight)
    except e:
        msg = String(e)
    assert_equal(msg, "MemoryLimitExceeded { needed: Some(16), max: 4 }")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
