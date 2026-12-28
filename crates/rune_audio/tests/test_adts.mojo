# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/adts.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ADTS header parse and probe tests."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.aac.adts import AdtsHeader
from rune_audio.probe import AudioFormat, probe


def adts_header(sr_idx: Int, ch: Int, frame_len: Int) -> List[UInt8]:
    """Protection-absent, AAC-LC, `frame_len` bytes, 7-byte header."""
    var out = List[UInt8]()
    out.append(0xFF)
    out.append(0xF1)
    out.append(UInt8(0x40 | (sr_idx << 2) | ((ch >> 2) & 1)))
    out.append(UInt8(((ch & 3) << 6) | ((frame_len >> 11) & 3)))
    out.append(UInt8((frame_len >> 3) & 0xFF))
    out.append(UInt8(((frame_len & 7) << 5) | 0x1F))
    out.append(0xFC)
    for _ in range(frame_len - 7):
        out.append(0)
    return out^


def test_parse_fields() raises:
    var b = adts_header(3, 2, 100)
    var h = AdtsHeader.parse(b)
    assert_equal(h.sample_rate, 48000)
    assert_equal(h.channel_config, 2)
    assert_equal(h.frame_len, 100)
    assert_equal(h.header_len, 7)
    assert_equal(h.object_type, 2)
    assert_equal(h.raw_data_blocks, 1)
    assert_equal(h.payload_len(), 93)


def test_probe_is_aac() raises:
    assert_true(probe(adts_header(4, 1, 40)) == AudioFormat.Aac)


def test_probe_rejects_reserved_rate() raises:
    var b = adts_header(13, 1, 40)
    assert_true(probe(b) == AudioFormat.Unknown)


def test_probe_rejects_short_frame_len() raises:
    var b = adts_header(4, 1, 40)
    b[3] = UInt8(Int(b[3]) & 0xFC)
    b[4] = 0
    b[5] = UInt8(Int(b[5]) & 0x1F)
    assert_true(probe(b) == AudioFormat.Unknown)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
