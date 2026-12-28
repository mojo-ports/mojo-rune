# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aiff/tests.rs (selected cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AIFF decoder tests. Bit-exact comparisons go through `Float32.to_bits()`."""

from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.aiff import AiffEncoding, decode_aiff, parse_extended_f80, probe_aiff


def push_u16_be(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_u32_be(mut out: List[UInt8], v: Int):
    push_u16_be(out, (v >> 16) & 0xFFFF)
    push_u16_be(out, v & 0xFFFF)


def push_id(mut out: List[UInt8], s: StaticString):
    for c in s.as_bytes():
        out.append(c)


def f80_bytes(exp: Int, mant: Int) -> List[UInt8]:
    """80-bit extended with sign 0, given biased exponent and 64-bit mantissa."""
    var out = List[UInt8]()
    push_u16_be(out, exp)
    for i in range(8):
        out.append(UInt8((mant >> (8 * (7 - i))) & 0xFF))
    return out^


def rate_bytes(rate: Int) -> List[UInt8]:
    """Exact 80-bit encoding of a small positive integer rate."""
    var msb = 0
    var r = rate
    while r > 1:
        r = r >> 1
        msb += 1
    var mant = rate << (63 - msb)
    return f80_bytes(16383 + msb, mant)


def comm(ch: Int, frames: Int, bits: Int, rate: Int) -> List[UInt8]:
    var p = List[UInt8]()
    push_id(p, "COMM")
    push_u32_be(p, 18)
    push_u16_be(p, ch)
    push_u32_be(p, frames)
    push_u16_be(p, bits)
    p.extend(rate_bytes(rate))
    return p^


def ssnd(data: List[UInt8]) -> List[UInt8]:
    var p = List[UInt8]()
    push_id(p, "SSND")
    push_u32_be(p, len(data) + 8)
    push_u32_be(p, 0)
    push_u32_be(p, 0)
    p.extend(data.copy())
    return p^


def form(chunks: List[List[UInt8]]) -> List[UInt8]:
    var body = List[UInt8]()
    push_id(body, "AIFF")
    for c in chunks:
        body.extend(c.copy())
    var out = List[UInt8]()
    push_id(out, "FORM")
    push_u32_be(out, len(body))
    out.extend(body^)
    return out^


def bits_of(v: Float32) -> UInt32:
    return bitcast[DType.uint32](v)


def test_extended_rates_round_half_to_even() raises:
    assert_equal(parse_extended_f80(rate_bytes(44100), 0), 44100)
    assert_equal(parse_extended_f80(rate_bytes(96000), 0), 96000)
    # 3.5 rounds to 4 and 2.5 rounds to 2 (ties to even).
    assert_equal(parse_extended_f80(f80_bytes(16384, 0xE000_0000_0000_0000), 0), 4)
    assert_equal(parse_extended_f80(f80_bytes(16384, 0xA000_0000_0000_0000), 0), 2)


def test_extended_rejects_invalid_values() raises:
    var neg = rate_bytes(8000)
    neg[0] = UInt8(neg[0] | 0x80)
    var caught = String()
    try:
        _ = parse_extended_f80(neg, 0)
    except e:
        caught = String(e)
    assert_equal(caught, "InvalidHeader")
    # Below 1.0 (exponent 16382).
    caught = String()
    try:
        _ = parse_extended_f80(f80_bytes(16382, 0x8000_0000_0000_0000), 0)
    except e:
        caught = String(e)
    assert_equal(caught, "InvalidHeader")


def test_big_endian_pcm16_and_float32() raises:
    var pcm = List[UInt8]()
    push_id(pcm, "FORM")
    var data = List[UInt8]()
    push_u16_be(data, 0x8000)  # -32768 as signed big-endian
    push_u16_be(data, 0x4000)  # 16384
    var chunks = List[List[UInt8]]()
    chunks.append(comm(2, 1, 16, 44100))
    chunks.append(ssnd(data))
    var f = form(chunks)
    var d = decode_aiff(f)
    assert_equal(d.frame_count(), 1)
    assert_equal(bits_of(d.samples[0]), bits_of(Float32(-1.0)))
    assert_equal(bits_of(d.samples[1]), bits_of(Float32(0.5)))
    assert_true(probe_aiff(f).encoding == AiffEncoding.PcmBe)


def test_ssnd_offset_and_trailing_bytes_ignored() raises:
    # SSND offset 2 skips two bytes; the extra bytes after the declared frames are not decoded.
    var p = List[UInt8]()
    push_id(p, "SSND")
    push_u32_be(p, 8 + 6)
    push_u32_be(p, 2)
    push_u32_be(p, 0)
    p.extend([UInt8(0xAA), UInt8(0xBB), UInt8(0x40), UInt8(0x00), UInt8(0x12), UInt8(0x34)])
    var chunks = List[List[UInt8]]()
    chunks.append(comm(1, 1, 16, 8000))
    chunks.append(p^)
    var d = decode_aiff(form(chunks))
    assert_equal(len(d.samples), 1)
    assert_equal(bits_of(d.samples[0]), bits_of(Float32(0.5)))


def test_missing_sound_with_frames_is_an_error() raises:
    var chunks = List[List[UInt8]]()
    chunks.append(comm(1, 3, 16, 8000))
    var caught = String()
    try:
        _ = decode_aiff(form(chunks))
    except e:
        caught = String(e)
    assert_equal(caught, "MissingData")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
