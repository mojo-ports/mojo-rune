# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/flac.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FLAC checksum, header and error-path tests. Bit-exact stream goldens are in golden/flac_golden.mojo."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.flac.bits import crc8, crc16
from rune_audio.flac.mod import decode_flac_into, probe_flac


def ascii(s: StaticString) -> List[UInt8]:
    var out = List[UInt8]()
    for c in s.as_bytes():
        out.append(c)
    return out^


def error_text(e: Error) -> String:
    return String(e)


def test_crc8_check_value() raises:
    var v = ascii("123456789")
    assert_equal(crc8(v, 0, len(v)), 0xF4)


def test_crc16_check_value() raises:
    var v = ascii("123456789")
    assert_equal(crc16(v, 0, len(v)), 0xFEE8)


def test_bad_signature() raises:
    var caught = String("")
    var out = List[Float32]()
    try:
        _ = decode_flac_into(ascii("fLac\x00\x00\x00\x22"), DecodeLimits.default(), out)
    except e:
        caught = error_text(e)
    assert_equal(caught, "InvalidSignature")


def test_short_input_is_eof() raises:
    var caught = String("")
    var out = List[Float32]()
    try:
        _ = decode_flac_into(ascii("fLaC"), DecodeLimits.default(), out)
    except e:
        caught = error_text(e)
    assert_equal(caught, "UnexpectedEof")


def test_missing_streaminfo_is_invalid_header() raises:
    # Single PADDING block (type 1), last flag set, length 0: first block must be STREAMINFO.
    var bytes = ascii("fLaC")
    bytes.append(0x81)
    bytes.append(0)
    bytes.append(0)
    bytes.append(0)
    var caught = String("")
    try:
        _ = probe_flac(bytes)
    except e:
        caught = error_text(e)
    assert_equal(caught, "InvalidHeader")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
