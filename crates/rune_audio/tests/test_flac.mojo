# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/flac.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FLAC checksum, header and error-path tests. Bit-exact stream goldens are in golden/flac_golden.mojo."""

from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from rune_audio.error import DecodeLimits
from rune_audio.flac.bits import crc8, crc16
from rune_audio.flac.mod import decode_flac, decode_flac_into, decode_flac_with_limits, probe_flac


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


struct BitWriter(Copyable, Movable):
    """MSB-first bit writer for building FLAC streams (upstream audio.rs test helper)."""

    var buf: List[UInt8]
    var current: UInt8
    var used: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.current = 0
        self.used = 0

    def write_bits(mut self, value: UInt64, bits: Int):
        for k in range(bits - 1, -1, -1):
            var bit = UInt8((value >> UInt64(k)) & 1)
            self.current = (self.current << 1) | bit
            self.used += 1
            if self.used == 8:
                self.buf.append(self.current)
                self.current = 0
                self.used = 0

    def write_signed(mut self, value: Int, bits: Int):
        self.write_bits(UInt64(value & ((1 << bits) - 1)), bits)

    def write_unary_zeros(mut self, zeros: Int):
        for _ in range(zeros):
            self.write_bits(0, 1)
        self.write_bits(1, 1)

    def write_utf8(mut self, value: Int):
        if value < 0x80:
            self.buf.append(UInt8(value))
        elif value < 0x800:
            self.buf.append(UInt8(0xC0 | (value >> 6)))
            self.buf.append(UInt8(0x80 | (value & 0x3F)))
        else:
            self.buf.append(UInt8(0xE0 | (value >> 12)))
            self.buf.append(UInt8(0x80 | ((value >> 6) & 0x3F)))
            self.buf.append(UInt8(0x80 | (value & 0x3F)))

    def align_zero(mut self):
        if self.used > 0:
            var pad = 8 - self.used
            self.buf.append(self.current << UInt8(pad))
            self.current = 0
            self.used = 0

    def align_ones(mut self):
        if self.used > 0:
            var pad = 8 - self.used
            self.buf.append((self.current << UInt8(pad)) | UInt8((1 << pad) - 1))
            self.current = 0
            self.used = 0


def streaminfo_payload(sample_rate: Int, channels: Int, bps: Int, total_samples: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(0)
    out.append(16)  # min block size 16
    out.append(0x10)
    out.append(0x00)  # max block size 4096
    for _ in range(6):
        out.append(0)  # min and max frame size
    var packed = (UInt64(sample_rate) & 0xF_FFFF) << 44
    packed |= (UInt64(channels - 1) & 0x07) << 41
    packed |= (UInt64(bps - 1) & 0x1F) << 36
    packed |= UInt64(total_samples) & 0x0F_FFFF_FFFF
    for i in range(8):
        out.append(UInt8((packed >> UInt64(56 - 8 * i)) & 0xFF))
    for _ in range(16):
        out.append(0)  # MD5
    return out^


def begin_flac(mut bw: BitWriter, sample_rate: Int, channels: Int, bps: Int, total_samples: Int):
    # "fLaC" marker plus a single last-flagged STREAMINFO block.
    for b in [0x66, 0x4C, 0x61, 0x43, 0x80, 0x00, 0x00, 0x22]:
        bw.buf.append(UInt8(b))
    for b in streaminfo_payload(sample_rate, channels, bps, total_samples):
        bw.buf.append(b)


def begin_flac_frame(mut bw: BitWriter, variable: Bool, block_size: Int, chan_code: Int, coded_number: Int) -> Int:
    """Writes the frame header and its CRC-8; returns the frame start offset for end_flac_frame."""
    var frame_start = len(bw.buf)
    bw.buf.append(0xFF)
    bw.buf.append(UInt8(0xF9) if variable else UInt8(0xF8))
    bw.write_bits(0x60, 8)  # block_code 6 (8-bit size - 1), rate_code 0
    bw.write_bits(UInt64(chan_code << 4), 8)  # channel code, bps_code 0
    bw.write_utf8(coded_number)
    bw.write_bits(UInt64(block_size - 1), 8)
    var hcrc = crc8(bw.buf, frame_start, len(bw.buf))
    bw.write_bits(UInt64(hcrc), 8)
    return frame_start


def end_flac_frame(mut bw: BitWriter, frame_start: Int, non_zero_pad: Bool):
    if non_zero_pad:
        bw.align_ones()
    else:
        bw.align_zero()
    var fcrc = crc16(bw.buf, frame_start, len(bw.buf))
    bw.write_bits(UInt64(fcrc), 16)


def write_subframe_header(mut bw: BitWriter, kind: Int, wasted_bits: Int):
    var has_wasted = 1 if wasted_bits > 0 else 0
    bw.write_bits(UInt64((kind << 1) | has_wasted), 8)
    if wasted_bits > 0:
        bw.write_unary_zeros(wasted_bits - 1)


def write_mono_frame(mut bw: BitWriter, variable: Bool, block_size: Int, coded_number: Int, sample: Int):
    """Mono, 16-bit CONSTANT subframe holding `sample` in every position."""
    var fs = begin_flac_frame(bw, variable, block_size, 0, coded_number)
    write_subframe_header(bw, 0, 0)
    bw.write_signed(sample, 16)
    end_flac_frame(bw, fs, False)


def test_hardening_flac_limits_and_headers() raises:
    # Scratch accounting: 4 frames x 2 channels = 32 B output + 64 B scratch = 96 B.
    var bw = BitWriter()
    begin_flac(bw, 48_000, 2, 16, 4)
    var fs = begin_flac_frame(bw, False, 4, 1, 0)
    write_subframe_header(bw, 0, 0)
    bw.write_signed(0, 16)
    write_subframe_header(bw, 0, 0)
    bw.write_signed(0, 16)
    end_flac_frame(bw, fs, False)
    var small = DecodeLimits.default()
    small.max_bytes = 64
    with assert_raises(contains="MemoryLimitExceeded { needed: Some(96), max: 64 }"):
        _ = decode_flac_with_limits(bw.buf, small)
    var enough = DecodeLimits.default()
    enough.max_bytes = 96
    _ = decode_flac_with_limits(bw.buf, enough)

    # Wasted-bit unary exceeding bps - 2 fails immediately with InvalidData.
    var bw_waste = BitWriter()
    begin_flac(bw_waste, 48_000, 1, 8, 1)
    var fs_waste = begin_flac_frame(bw_waste, False, 1, 0, 0)
    bw_waste.write_bits(0x01, 8)  # CONSTANT + has_wasted
    bw_waste.write_unary_zeros(7)  # k = 8 >= bps (8)
    bw_waste.write_bits(0, 8)
    end_flac_frame(bw_waste, fs_waste, False)
    with assert_raises(contains="InvalidData"):
        _ = decode_flac(bw_waste.buf)

    # STREAMINFO rate up to 1_048_575 Hz is inherited via rate_code = 0.
    var bw_rate = BitWriter()
    begin_flac(bw_rate, 1_048_575, 1, 16, 1)
    write_mono_frame(bw_rate, False, 1, 0, 16_384)
    with assert_raises(contains="SampleRateExceeded { sample_rate: 1048575"):
        _ = decode_flac(bw_rate.buf)
    var hi_limits = DecodeLimits.default()
    hi_limits.max_sample_rate = 1_048_575
    var rate_dec = decode_flac_with_limits(bw_rate.buf, hi_limits)
    assert_equal(len(rate_dec.samples), 1)
    assert_equal(rate_dec.samples[0], Float32(0.5))

    # Monotonic coded numbers, 2-byte UTF-8, and min_block_size (final frame may be shorter).
    var bw_var = BitWriter()
    begin_flac(bw_var, 48_000, 1, 16, 132)
    write_mono_frame(bw_var, True, 128, 0, 0)
    write_mono_frame(bw_var, True, 4, 128, 16_384)
    var var_dec = decode_flac(bw_var.buf)
    assert_equal(var_dec.frame_count(), 132)
    assert_equal(var_dec.samples[128], Float32(0.5))

    # Non-final frame shorter than min_block_size (16) -> InvalidHeader.
    var bw_short = BitWriter()
    begin_flac(bw_short, 48_000, 1, 16, 8)
    write_mono_frame(bw_short, False, 4, 0, 0)
    write_mono_frame(bw_short, False, 4, 1, 0)
    with assert_raises(contains="InvalidHeader"):
        _ = decode_flac(bw_short.buf)

    # Skipped frame number -> InvalidHeader.
    var bw_skip = BitWriter()
    begin_flac(bw_skip, 48_000, 1, 16, 32)
    write_mono_frame(bw_skip, False, 16, 0, 0)
    write_mono_frame(bw_skip, False, 16, 2, 0)
    with assert_raises(contains="InvalidHeader"):
        _ = decode_flac(bw_skip.buf)

    # Overlong UTF-8 frame number (0xC0 0x80) -> InvalidHeader.
    var bw_utf = BitWriter()
    begin_flac(bw_utf, 48_000, 1, 16, 1)
    var hstart = len(bw_utf.buf)
    var hdr: List[UInt8] = [0xFF, 0xF8, 0x60, 0x00, 0xC0, 0x80, 0x00]
    for b in hdr:
        bw_utf.buf.append(b)
    var hc = crc8(bw_utf.buf, hstart, len(bw_utf.buf))
    bw_utf.write_bits(UInt64(hc), 8)
    with assert_raises(contains="InvalidHeader"):
        _ = decode_flac(bw_utf.buf)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
