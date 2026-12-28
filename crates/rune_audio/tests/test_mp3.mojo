# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/mp3.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP3 decoder tests: probe, ID3 and metadata frames, synthetic frames, gapless, limits and errors.

Deviations from upstream `tests/mp3.rs`:
- Rust `Result<_, Mp3Error>` assertions become `assert_raises(contains=<Mp3Error variant name>)`.
- `Mp3Limits` is `DecodeLimits` (the same `max_frames` / `max_bytes` budget with default channel and
  rate limits).
- `Mp3Decoder::new()` is `new_mp3_decoder()`; the decoder's `decode_all_into` is a method.
- The Mp3Error enum is not ported as a type; the Error message carries the variant name.
"""

from std.math import isfinite
from std.memory import bitcast
from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true

from rune_audio.error import DEFAULT_MAX_BYTES, DEFAULT_MAX_CHANNELS, DEFAULT_MAX_FRAMES, DEFAULT_MAX_SAMPLE_RATE, DecodeLimits
from rune_audio.lib import decode, decode_trimmed
from rune_audio.mp3.header import LAYER3_DECODER_DELAY, default_gapless
from rune_audio.mp3.mod import Mp3Decoder, decode_mp3_into, new_mp3_decoder, probe_mp3
from rune_audio.mp3.types import ChannelKind, MpegVersion


def tiny_m1_lame() -> List[UInt8]:
    """Embedded libmp3lame fixture (600 bytes), as in upstream tests/mp3.rs."""
    return [
        255, 251, 64, 192, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 73, 110, 102, 111, 0,
        0, 0, 15, 0, 0, 0, 4, 0, 0, 2, 88, 0, 122, 122, 122, 122, 122, 122, 122, 122, 122, 122,
        122, 122, 122, 122, 122, 122, 122, 122, 122, 122, 122, 122, 122, 122, 166, 166, 166, 166,
        166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166, 166,
        166, 166, 166, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 211,
        211, 211, 211, 211, 211, 211, 211, 211, 211, 211, 255, 255, 255, 255, 255, 255, 255, 255,
        255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 0, 0,
        0, 0, 76, 97, 118, 99, 54, 51, 46, 49, 46, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 36, 5, 106,
        0, 0, 0, 0, 0, 0, 2, 88, 3, 128, 61, 106, 0, 0, 0, 0, 0, 255, 251, 16, 196, 0, 0, 4, 116,
        19, 85, 84, 144, 128, 48, 166, 9, 175, 55, 26, 32, 2, 0, 1, 173, 57, 64, 0, 1, 89, 58, 61,
        80, 80, 8, 6, 9, 1, 240, 124, 31, 7, 202, 2, 0, 128, 97, 16, 124, 31, 212, 8, 59, 19, 135,
        248, 131, 112, 4, 147, 246, 192, 96, 56, 28, 14, 0, 0, 0, 0, 0, 40, 137, 42, 153, 20, 100,
        8, 233, 2, 72, 22, 163, 247, 133, 1, 240, 19, 27, 240, 34, 148, 47, 168, 26, 18, 252, 36,
        13, 42, 10, 0, 24, 48, 0, 255, 251, 18, 196, 2, 131, 197, 88, 29, 32, 29, 224, 0, 40, 155,
        3, 227, 65, 175, 104, 76, 204, 9, 0, 188, 64, 4, 134, 0, 224, 120, 103, 238, 246, 166, 99,
        3, 150, 97, 196, 17, 38, 12, 0, 126, 96, 66, 6, 6, 5, 32, 76, 96, 94, 3, 197, 154, 180,
        149, 135, 152, 32, 134, 100, 249, 196, 180, 97, 126, 40, 166, 171, 212, 162, 106, 126, 40,
        166, 24, 64, 204, 115, 222, 153, 244, 166, 104, 241, 155, 142, 98, 66, 184, 148, 224, 155,
        190, 154, 48, 39, 0, 243, 0, 16, 1, 255, 251, 16, 196, 3, 128, 5, 100, 33, 28, 21, 224, 0,
        40, 151, 7, 43, 3, 48, 80, 0, 48, 6, 6, 67, 10, 128, 208, 49, 60, 38, 3, 63, 74, 68, 52,
        233, 2, 144, 104, 23, 144, 128, 3, 21, 34, 0, 113, 144, 63, 3, 0, 138, 107, 195, 247, 196,
        92, 33, 227, 75, 45, 52, 203, 250, 153, 158, 137, 47, 195, 197, 174, 253, 236, 233, 173,
        96, 138, 134, 226, 224, 53, 62, 92, 78, 185, 220, 249, 150, 125, 199, 8, 127, 115, 219, 0,
        0, 0, 14, 36, 162, 108, 0, 37, 255, 251, 18, 196, 4, 131, 195, 160, 1, 27, 188, 49, 128,
        32, 0, 0, 52, 128, 0, 0, 4, 5, 78, 136, 143, 113, 21, 235, 203, 30, 163, 172, 234, 58, 195,
        95, 167, 233, 254, 119, 149, 76, 65, 77, 69, 51, 46, 49, 48, 48, 85, 85, 85, 85, 85, 85,
        85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85,
        85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85, 85,
        85, 85, 85,
    ]

def tiny_m2_js() -> List[UInt8]:
    """Embedded libmp3lame fixture (470 bytes), as in upstream tests/mp3.rs."""
    return [
        255, 243, 48, 100, 0, 4, 24, 53, 94, 124, 161, 132, 1, 3, 160, 2, 197, 161, 67, 8, 1, 32,
        27, 150, 208, 238, 238, 238, 250, 59, 187, 187, 191, 252, 64, 128, 0, 2, 3, 48, 124, 187,
        240, 65, 216, 62, 254, 114, 143, 63, 202, 59, 64, 127, 208, 0, 128, 120, 121, 254, 6, 30,
        30, 31, 255, 208, 240, 245, 149, 149, 67, 223, 67, 248, 166, 48, 196, 184, 255, 243, 50,
        68, 9, 3, 172, 43, 84, 0, 204, 136, 0, 6, 216, 122, 180, 1, 135, 192, 0, 23, 194, 14, 11,
        104, 52, 243, 148, 77, 84, 226, 73, 98, 20, 4, 7, 131, 71, 181, 130, 167, 29, 227, 97, 223,
        26, 130, 223, 143, 7, 41, 46, 100, 162, 45, 195, 242, 160, 36, 30, 106, 212, 212, 220, 74,
        18, 240, 105, 0, 140, 254, 8, 219, 100, 249, 82, 205, 48, 255, 243, 48, 68, 10, 3, 208, 37,
        70, 160, 205, 128, 0, 7, 168, 142, 96, 1, 128, 232, 0, 121, 70, 118, 106, 39, 234, 22, 97,
        117, 231, 68, 40, 138, 99, 87, 174, 121, 174, 15, 176, 224, 112, 88, 111, 153, 176, 103,
        16, 60, 56, 40, 153, 181, 153, 152, 202, 32, 152, 54, 37, 26, 169, 105, 25, 26, 13, 111,
        95, 247, 191, 237, 170, 253, 253, 222, 110, 208, 255, 243, 50, 68, 5, 3, 132, 51, 92, 0,
        204, 8, 0, 6, 192, 142, 180, 1, 129, 152, 0, 227, 112, 84, 151, 135, 36, 168, 240, 40, 21,
        230, 133, 123, 241, 100, 56, 231, 120, 99, 232, 41, 254, 228, 124, 30, 129, 224, 71, 129,
        18, 133, 16, 178, 2, 217, 28, 99, 144, 2, 36, 48, 191, 39, 221, 220, 185, 15, 171, 254,
        228, 85, 155, 230, 128, 175, 0, 161, 63, 255, 243, 48, 100, 7, 3, 180, 79, 92, 0, 195, 156,
        0, 6, 144, 126, 164, 1, 141, 80, 0, 136, 192, 184, 93, 248, 140, 37, 21, 252, 120, 225,
        211, 221, 33, 33, 47, 202, 184, 52, 223, 202, 172, 96, 237, 28, 190, 63, 6, 215, 128, 234,
        19, 175, 21, 130, 168, 12, 254, 42, 139, 36, 188, 168, 105, 188, 168, 211, 191, 36, 76, 65,
        77, 69, 51, 46, 49, 48, 255, 243, 48, 100, 8, 0, 0, 1, 164, 0, 224, 0, 0, 0, 0, 3, 72, 1,
        192, 0, 0, 48, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170,
        170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170,
        170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170, 170,
        170, 170, 170, 170, 170,
    ]


def msb_bits_put(mut bits: List[UInt8], val: Int, count: Int):
    for i in range(count - 1, -1, -1):
        var bit = 0
        if i < 32:
            bit = (val >> i) & 1
        bits.append(UInt8(bit))


struct MsbWriter(Copyable, Movable):
    var bits: List[UInt8]

    def __init__(out self):
        self.bits = List[UInt8]()

    def push(mut self, val: Int, count: Int):
        msb_bits_put(self.bits, val, count)

    def push_pairs[N: Int](mut self, pairs: Array[Int, N]):
        for k in range(0, N - 1, 2):
            self.push(pairs[k], pairs[k + 1])

    def write_into(self, mut dst: List[UInt8], off: Int):
        for i in range(len(self.bits)):
            if self.bits[i] != 0:
                var at = off + (i >> 3)
                dst[at] = dst[at] | UInt8(1 << (7 - (i & 7)))


def zeros_u8(n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for _ in range(n):
        out.append(0)
    return out^


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def be_put(mut f: List[UInt8], off: Int, val: Int, nbytes: Int):
    for k in range(nbytes):
        f[off + k] = UInt8((val >> (8 * (nbytes - 1 - k))) & 0xFF)


def make_frame(hdr: Array[Int, 4], length: Int) -> List[UInt8]:
    var f = zeros_u8(length)
    for k in range(4):
        f[k] = UInt8(hdr[k])
    return f^


def repeat_frame(frame: List[UInt8], count: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(count):
        for b in frame:
            out.append(b)
    return out^


def peak(samples: List[Float32]) -> Float32:
    var m: Float32 = 0.0
    for s in samples:
        var a = s if s >= 0.0 else -s
        if a > m:
            m = a
    return m


def ch_peak(samples: List[Float32], ch: Int) -> Float32:
    var m: Float32 = 0.0
    var i = ch
    while i < len(samples):
        var a = samples[i] if samples[i] >= 0.0 else -samples[i]
        if a > m:
            m = a
        i += 2
    return m


def crc16_ibm(bytes: List[UInt8], end: Int) -> Int:
    var crc = 0
    for i in range(end):
        crc = crc ^ Int(bytes[i])
        for _ in range(8):
            if (crc & 1) != 0:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc = crc >> 1
    return crc


def make_synchsafe(size: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8((size >> 21) & 0x7F))
    out.append(UInt8((size >> 14) & 0x7F))
    out.append(UInt8((size >> 7) & 0x7F))
    out.append(UInt8(size & 0x7F))
    return out^


def wrap_id3v2(major: Int, payload: List[UInt8], footer: Bool, body: List[UInt8]) -> List[UInt8]:
    var out = bytes_of("ID3")
    out.append(UInt8(major))
    out.append(0)
    out.append(UInt8(0x10 if footer else 0x00))
    for b in make_synchsafe(len(payload)):
        out.append(b)
    for b in payload:
        out.append(b)
    if footer:
        for b in bytes_of("3DI"):
            out.append(b)
        out.append(UInt8(major))
        out.append(0)
        out.append(0x10)
        for b in make_synchsafe(len(payload)):
            out.append(b)
    for b in body:
        out.append(b)
    return out^


def make_silent_m1_mono(has_crc: Bool, padded: Bool, main_data_begin: Int) -> List[UInt8]:
    var length = 418 if padded else 417
    var frame = zeros_u8(length)
    frame[0] = 0xFF
    frame[1] = 0xFA if has_crc else 0xFB
    frame[2] = 0x92 if padded else 0x90
    frame[3] = 0xC0
    var si_off = 6 if has_crc else 4
    if has_crc:
        frame[4] = 0x12
        frame[5] = 0x34
    var w = MsbWriter()
    w.push(main_data_begin, 9)
    w.push(0, 5)
    w.push(0, 4)
    w.write_into(frame, si_off)
    return frame^


def make_silent_m2_mono() -> List[UInt8]:
    return make_frame([0xFF, 0xF3, 0x80, 0xC0], 208)


def make_silent_m25_mono() -> List[UInt8]:
    return make_frame([0xFF, 0xE3, 0x18, 0xC0], 72)


def make_m1_gr0(p23: Int, bv: Int, ts0: Int, payload: Int, payload_bits: Int) -> List[UInt8]:
    var frame = make_frame([0xFF, 0xFB, 0x90, 0xC0], 417)
    var w = MsbWriter()
    w.push(0, 18)
    w.push_pairs([p23, 12, bv, 9, 190, 8, 0, 5, ts0, 5, 0, 10, 7, 4, 0, 6])
    w.push(0, 59)
    w.push(payload, payload_bits)
    w.write_into(frame, 4)
    return frame^


def make_tone_m1_mono_frame() -> List[UInt8]:
    # Table 1: (1, 0) is code 0b01 (2 bits) plus sign bit 0.
    return make_m1_gr0(3, 1, 1, 0b010, 3)


def make_mixed_m1_frame() -> List[UInt8]:
    var frame = make_frame([0xFF, 0xFB, 0x90, 0xC0], 417)
    var w = MsbWriter()
    w.push(0, 18)
    var gr = [59, 12, 20, 9, 190, 8, 5, 4, 1, 1, 2, 2, 1, 1, 1, 5, 1, 5, 1, 3, 2, 3, 0, 4, 1, 1, 0, 1]
    w.push_pairs(gr)
    w.push_pairs(gr)
    for _ in range(2):
        for i in range(35):
            w.push(1 if (i == 7 or i == 8) else 0, 1)
        for pair in range(20):
            if pair == 15 or pair == 18:
                w.push(0b010, 3)
            else:
                w.push(1, 1)
    w.write_into(frame, 4)
    return frame^


def make_m2_intensity_frame(scale_bit: Int, pos: Int) -> List[UInt8]:
    var frame = make_frame([0xFF, 0xF3, 0x80, 0x50], 208)
    var w = MsbWriter()
    var ch0 = [0, 10, 3, 12, 1, 9, 185, 8, 0, 10, 1, 5, 0, 10, 7, 4, 0, 5]
    var sfc = (108 << 1) | scale_bit
    var ch1 = [21, 12, 0, 9, 185, 8, sfc, 9, 0, 16, 7, 4, 0, 5]
    w.push_pairs(ch0)
    w.push_pairs(ch1)
    w.push(0b010, 3)
    for _ in range(7):
        w.push(pos, 3)
    w.write_into(frame, 4)
    return frame^


def make_xing_lame_frame(
    tag: String, frames: Int, delay: Int, padding: Int, encoder: String, valid_crc: Bool
) -> List[UInt8]:
    var frame = make_frame([0xFF, 0xFB, 0x90, 0x00], 417)
    var off = 4 + 32
    var t = bytes_of(tag)
    for k in range(4):
        frame[off + k] = t[k]
    be_put(frame, off + 4, 1, 4)
    be_put(frame, off + 8, frames, 4)
    var lame = off + 12
    var enc = bytes_of(encoder)
    for k in range(9):
        frame[lame + k] = enc[k]
    var trim = ((delay & 0x0FFF) << 12) | (padding & 0x0FFF)
    frame[lame + 21] = UInt8((trim >> 16) & 0xFF)
    frame[lame + 22] = UInt8((trim >> 8) & 0xFF)
    frame[lame + 23] = UInt8(trim & 0xFF)
    var crc = crc16_ibm(frame, lame + 34)
    var stored = crc if valid_crc else (crc ^ 0xFFFF)
    be_put(frame, lame + 34, stored, 2)
    return frame^


def make_vbri_frame_hdr(hdr: Array[Int, 4], frames: Int, has_crc: Bool, c0: Int, c1: Int) -> List[UInt8]:
    var frame = make_frame(hdr, 417)
    if has_crc:
        frame[4] = UInt8(c0)
        frame[5] = UInt8(c1)
    var v = bytes_of("VBRI")
    for k in range(4):
        frame[36 + k] = v[k]
    be_put(frame, 40, 1, 2)
    be_put(frame, 50, frames, 4)
    return frame^


def make_m25_mixed(
    hdr: Array[Int, 4], length: Int, p23: Int, bv: Int, sfc: Int, ts0: Int, sfs: Int
) -> Tuple[List[UInt8], MsbWriter]:
    var w = MsbWriter()
    var si = [0, 9, p23, 12, bv, 9, 190, 8, sfc, 9, 1, 1, 2, 2, 1, 1, ts0, 5, 1, 5, 0, 9, sfs, 1, 0, 1]
    w.push_pairs(si)
    return (make_frame(hdr, length), w^)


def all_zero(buf: List[Float32]) -> Bool:
    for s in buf:
        if bitcast[DType.uint32](s) != 0:
            return False
    return True


def same_samples(a: List[Float32], b: List[Float32]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if bitcast[DType.uint32](a[i]) != bitcast[DType.uint32](b[i]):
            return False
    return True


def sentinel_unchanged(buf: List[Float32], sentinel: List[Float32]) -> Bool:
    return same_samples(buf, sentinel)


def limits_of(max_frames: Int, max_bytes: Int) -> DecodeLimits:
    return DecodeLimits(max_frames, DEFAULT_MAX_CHANNELS, DEFAULT_MAX_SAMPLE_RATE, max_bytes)


def test_public_constants_and_gapless_defaults() raises:
    assert_equal(LAYER3_DECODER_DELAY, 529)
    var d = DecodeLimits.default()
    assert_true(d.max_frames == DEFAULT_MAX_FRAMES and d.max_bytes == DEFAULT_MAX_BYTES)
    var g = default_gapless()
    assert_true(g.encoder_delay == 0 and g.encoder_padding == 0 and not g.has_total)
    assert_true(g.decoder_delay == 529 and g.effective_delay() == 529 and g.effective_padding() == 0)
    assert_false(g.trimmed_frames())


def test_id3v2_and_id3v1_skipping_and_sync_rescan() raises:
    var frame = make_silent_m1_mono(False, True, 0)
    var payload_v22 = zeros_u8(7)
    var payload_v23 = List[UInt8]()
    for b in [0xFF, 0xFB, 0x90, 0x00, 0x11]:
        payload_v23.append(UInt8(b))
    var payload_v24 = List[UInt8]()
    for _ in range(19):
        payload_v24.append(0xAA)

    var v22 = wrap_id3v2(2, payload_v22, False, frame)
    var v23 = wrap_id3v2(3, payload_v23, False, v22)
    var v24 = wrap_id3v2(4, payload_v24, True, v23)
    for b in bytes_of("TAG"):
        v24.append(b)
    for _ in range(125):
        v24.append(0x20)

    var info = probe_mp3(v24)
    assert_true(info.version == MpegVersion.Mpeg1 and info.sample_rate == 44100 and info.channels == 1)
    assert_equal(info.bitrate, 128000)
    assert_true(info.channel_mode.kind == ChannelKind.Mono)

    # Leading garbage containing a false Layer II sync and a partial 0xFF 0xE0 is skipped.
    var junk = List[UInt8]()
    for b in [0x00, 0xFF, 0xE0, 0xFF, 0xFD, 0x90, 0x00, 0x42]:
        junk.append(UInt8(b))
    for b in frame:
        junk.append(b)
    for b in frame:
        junk.append(b)
    var out = List[Float32]()
    var dec_info = decode_mp3_into(junk, DecodeLimits.default(), out)
    assert_true(dec_info.has_total and dec_info.total_frames == 2304)
    assert_equal(len(out), 2304)

    # Invalid synchsafe byte or truncated ID3v2 is rejected.
    var bad_sync: List[UInt8] = [73, 68, 51, 3, 0, 0, 0, 0, 0x80, 0]
    with assert_raises(contains="InvalidHeader"):
        _ = probe_mp3(bad_sync)
    var trunc_id3: List[UInt8] = [73, 68, 51, 4, 0, 0, 0, 0, 1, 0]
    with assert_raises(contains="UnexpectedEof"):
        _ = probe_mp3(trunc_id3)
    var short_id3: List[UInt8] = [73, 68, 51, 3, 0]
    with assert_raises(contains="UnexpectedEof"):
        _ = probe_mp3(short_id3)
    var bad_ver: List[UInt8] = [73, 68, 51, 5, 0, 0, 0, 0, 0, 0]
    with assert_raises(contains="InvalidHeader"):
        _ = probe_mp3(bad_ver)


def test_header_modes_and_rejection_cases() raises:
    var short_cases = List[List[UInt8]]()
    short_cases.append(List[UInt8]())
    short_cases.append([0xFF, 0xFB])
    short_cases.append([0xFF, 0xFB, 0x90, 0xC0, 0, 0])
    for b in short_cases:
        with assert_raises(contains="UnexpectedEof"):
            _ = probe_mp3(b)

    var bad_hdrs = List[Tuple[Array[Int, 4], String]]()
    bad_hdrs.append(([0xFF, 0xFF, 0x90, 0xC0], "UnsupportedFormat"))
    bad_hdrs.append(([0xFF, 0xFD, 0x90, 0xC0], "UnsupportedFormat"))
    bad_hdrs.append(([0xFF, 0xFB, 0x00, 0xC0], "UnsupportedFormat"))
    bad_hdrs.append(([0xFF, 0xEB, 0x90, 0xC0], "InvalidHeader"))
    bad_hdrs.append(([0xFF, 0xF9, 0x90, 0xC0], "InvalidHeader"))
    bad_hdrs.append(([0xFF, 0xFB, 0xF0, 0xC0], "InvalidHeader"))
    bad_hdrs.append(([0xFF, 0xFB, 0x9C, 0xC0], "InvalidHeader"))
    bad_hdrs.append(([0x00, 0x00, 0x00, 0x00], "InvalidHeader"))
    for item in bad_hdrs:
        with assert_raises(contains=item[1]):
            _ = probe_mp3(make_frame(item[0], 4))

    var si = probe_mp3(make_frame([0xFF, 0xFB, 0x94, 0x00], 384))
    assert_true(si.sample_rate == 48000 and si.channels == 2 and si.channel_mode.kind == ChannelKind.Stereo)
    var dual = probe_mp3(make_frame([0xFF, 0xFB, 0x90, 0x80], 417))
    assert_true(dual.channel_mode.kind == ChannelKind.DualChannel)
    var js = probe_mp3(make_frame([0xFF, 0xFB, 0x90, 0x70], 417))
    assert_true(js.channel_mode.kind == ChannelKind.JointStereo and js.channel_mode.mid_side and js.channel_mode.intensity)
    var m2 = probe_mp3(make_silent_m2_mono())
    assert_true(m2.version == MpegVersion.Mpeg2 and m2.sample_rate == 22050)
    var m25 = probe_mp3(make_silent_m25_mono())
    assert_true(m25.version == MpegVersion.Mpeg2p5 and m25.sample_rate == 8000)


def test_xing_info_lame_and_vbri_metadata_frames_are_skipped() raises:
    var xing = make_xing_lame_frame("Xing", 10, 576, 1200, "LAME3.100", True)
    var audio = make_frame([0xFF, 0xFB, 0x90, 0x00], 417)
    var stream = xing.copy()
    for b in audio:
        stream.append(b)
    var g = probe_mp3(stream).gapless
    assert_true(g.encoder_delay == 576 and g.encoder_padding == 1200 and g.decoder_delay == 529)
    assert_true(g.has_total and g.total_frames == 11520)
    assert_true(g.effective_delay() == 1105 and g.effective_padding() == 671)
    assert_equal(g.trimmed_frames().value(), 9744)

    var out = List[Float32]()
    var dec_info = decode_mp3_into(stream, DecodeLimits.default(), out)
    assert_true(dec_info.has_total and dec_info.total_frames == 1152)
    assert_equal(len(out), 2304)

    var bg = probe_mp3(make_xing_lame_frame("Info", 4, 576, 900, "LAME3.100", False)).gapless
    assert_true(bg.has_total and bg.total_frames == 4608 and bg.encoder_delay == 0 and bg.encoder_padding == 0)

    # VBRI metadata frame reports frame count and is skipped from PCM output.
    var vbri = make_vbri_frame_hdr([0xFF, 0xFB, 0x90, 0x00], 8, False, 0, 0)
    var vbri_stream = vbri.copy()
    for b in audio:
        vbri_stream.append(b)
    var vg = probe_mp3(vbri_stream).gapless
    assert_true(vg.has_total and vg.total_frames == 9216 and vg.encoder_delay == 0)
    var dec = new_mp3_decoder()
    var v_out = List[Float32]()
    assert_equal(dec.decode_frame(vbri, v_out), 0)
    assert_true(len(v_out) == 0)
    assert_equal(dec.decode_frame(audio, v_out), 1152)
    assert_equal(len(v_out), 2304)


def test_real_libmp3lame_mpeg1_and_mpeg2_parity() raises:
    var m1 = tiny_m1_lame()
    var i1 = probe_mp3(m1)
    var g1 = i1.gapless
    assert_true(i1.version == MpegVersion.Mpeg1 and i1.sample_rate == 44100 and i1.channels == 1 and i1.bitrate == 32000)
    assert_true(g1.encoder_delay == 576 and g1.encoder_padding == 1386)
    assert_true(g1.has_total and g1.total_frames == 4608)
    assert_equal(g1.trimmed_frames().value(), 2646)

    var out1 = List[Float32]()
    var d1 = decode_mp3_into(m1, DecodeLimits.default(), out1)
    assert_true(d1.has_total and d1.total_frames == 4608)
    assert_equal(len(out1), 4608)
    var lo = g1.effective_delay()
    var hi = len(out1) - g1.effective_padding()
    var t1 = List[Float32]()
    for i in range(lo, hi):
        t1.append(out1[i])
    assert_equal(len(t1), 2646)

    var unified_raw = decode(m1)
    assert_true(same_samples(unified_raw.samples, out1))
    var trimmed = decode_trimmed(m1)
    assert_true(trimmed[1] == 1105 and trimmed[2] == 857)
    assert_true(same_samples(trimmed[0].samples, t1))

    var checks = [(100, 0.00492265), (500, -0.00170068), (1200, -0.0202776), (2000, -0.0334363)]
    for c in checks:
        var got = t1[c[0]]
        var diff = got - Float32(c[1])
        if diff < 0.0:
            diff = -diff
        assert_true(diff < 1e-4)

    var out2 = List[Float32]()
    var dec = new_mp3_decoder()
    var d2 = dec.decode_all_into(tiny_m2_js(), out2)
    assert_true(d2.version == MpegVersion.Mpeg2 and d2.sample_rate == 22050 and d2.channels == 2 and d2.bitrate == 24000)
    assert_true(d2.has_total and d2.total_frames == 3456)
    assert_equal(len(out2), 6912)
    var checks2 = [(1500, 0.00086495), (1501, 0.00110001), (3000, -0.0818716), (3001, -0.118134), (4000, -0.0914803), (4001, -0.116597)]
    for c in checks2:
        var got2 = out2[c[0]]
        var diff2 = got2 - Float32(c[1])
        if diff2 < 0.0:
            diff2 = -diff2
        assert_true(diff2 < 1e-4)


def test_synthetic_frames_reservoir_underflow_crc_mixed_and_intensity() raises:
    # CRC-protected silent frame emits exact zeros.
    var crc_frame = make_silent_m1_mono(True, False, 0)
    var out = List[Float32]()
    _ = decode_mp3_into(crc_frame, DecodeLimits.default(), out)
    assert_equal(len(out), 1152)
    assert_true(all_zero(out))

    # Reservoir underflow on a fresh decoder emits silence instead of failing.
    var underflow = make_silent_m1_mono(False, False, 128)
    var dec = new_mp3_decoder()
    out = List[Float32]()
    assert_equal(dec.decode_frame(underflow, out), 1152)
    assert_true(all_zero(out))

    # Reset allows switching to MPEG-2 without triggering a stream mismatch.
    var m2 = make_silent_m2_mono()
    with assert_raises(contains="InvalidHeader"):
        _ = dec.decode_frame(m2, out)
    dec.reset()
    out = List[Float32]()
    assert_equal(dec.decode_frame(m2, out), 576)
    assert_true(all_zero(out))

    # Synthetic MPEG-1 tone and mixed-block frames yield finite non-zero PCM.
    var lim = DecodeLimits.default()
    var tone_stream = repeat_frame(make_tone_m1_mono_frame(), 3)
    out = List[Float32]()
    _ = decode_mp3_into(tone_stream, lim, out)
    var all_finite = True
    for s in out:
        if not isfinite(s):
            all_finite = False
    assert_true(all_finite and peak(out) > 1e-3)

    var mixed_stream = repeat_frame(make_mixed_m1_frame(), 3)
    out = List[Float32]()
    _ = decode_mp3_into(mixed_stream, lim, out)
    all_finite = True
    for s in out:
        if not isfinite(s):
            all_finite = False
    assert_true(all_finite and peak(out) > 1e-3)

    # Synthetic MPEG-2 intensity stereo frames (pos=7 with slen=3 is valid in MPEG-2).
    var is_stream = repeat_frame(make_m2_intensity_frame(0, 7), 2)
    out = List[Float32]()
    _ = decode_mp3_into(is_stream, DecodeLimits.default(), out)
    all_finite = True
    for s in out:
        if not isfinite(s):
            all_finite = False
    assert_true(all_finite)
    assert_true(ch_peak(out, 0) > 1e-3 and ch_peak(out, 1) > ch_peak(out, 0))


def test_limits_and_atomic_error_handling() raises:
    var frame = make_silent_m1_mono(False, False, 0)
    var sentinel: List[Float32] = [0.25, -0.5, 0.75]
    var out = sentinel.copy()

    var cases = [(512, DEFAULT_MAX_BYTES, "FramesExceeded"), (DEFAULT_MAX_FRAMES, 1024, "MemoryLimitExceeded")]
    for c in cases:
        var lim = limits_of(c[0], c[1])
        with assert_raises(contains=c[2]):
            _ = decode_mp3_into(frame, lim, out)
        assert_true(sentinel_unchanged(out, sentinel))

    # Decoder state and output stay untouched on invalid big_values > 288 and truncated frame.
    var dec = new_mp3_decoder()
    var bad = make_m1_gr0(0, 400, 0, 0, 0)
    with assert_raises(contains="InvalidData"):
        _ = dec.decode_frame(bad, out)
    assert_true(sentinel_unchanged(out, sentinel))
    var short_frame = List[UInt8]()
    for k in range(100):
        short_frame.append(frame[k])
    with assert_raises(contains="UnexpectedEof"):
        _ = dec.decode_frame(short_frame, out)
    assert_true(sentinel_unchanged(out, sentinel))


def make_crc_m1_with_xing() -> List[UInt8]:
    var m1 = make_frame([0xFF, 0xFA, 0x90, 0xC0], 417)
    m1[4] = 0x12
    m1[5] = 0x34
    var xing = bytes_of("Xing")
    for k in range(4):
        m1[21 + k] = xing[k]
    be_put(m1, 25, 1, 4)
    be_put(m1, 29, 7, 4)
    var lame = bytes_of("LAME3.100")
    for k in range(9):
        m1[33 + k] = lame[k]
    var trim = (576 << 12) | 800
    m1[54] = UInt8((trim >> 16) & 0xFF)
    m1[55] = UInt8((trim >> 8) & 0xFF)
    m1[56] = UInt8(trim & 0xFF)
    var crc = crc16_ibm(m1, 67)
    be_put(m1, 67, crc, 2)
    return m1^


def test_crc_metadata_offsets_and_vbri() raises:
    # Xing/Info sits at 4 + side_info_len (21 M1 mono, 13 M2 mono) with non-zero CRC at [4..6].
    var m1 = make_crc_m1_with_xing()
    var p1 = probe_mp3(m1)
    assert_true(p1.gapless.has_total and p1.gapless.total_frames == 8064)
    assert_true(p1.gapless.encoder_delay == 576 and p1.gapless.encoder_padding == 800)
    var dec = new_mp3_decoder()
    var out = List[Float32]()
    assert_equal(dec.decode_frame(m1, out), 0)

    # Non-zero byte in side-info region rejects the Xing tag.
    m1[6] = 1
    assert_false(probe_mp3(m1).gapless.has_total)

    var m2 = make_frame([0xFF, 0xF2, 0x90, 0xC0], 261)
    m2[4] = 0xAB
    m2[5] = 0xCD
    var info_tag = bytes_of("Info")
    for k in range(4):
        m2[13 + k] = info_tag[k]
    be_put(m2, 17, 1, 4)
    be_put(m2, 21, 7, 4)
    var m2p = probe_mp3(m2)
    assert_true(m2p.gapless.has_total and m2p.gapless.total_frames == 4032)

    # CRC-protected VBRI at offset 36 across MPEG-1 stereo and MPEG-2.5 mono.
    var vb_hdrs: List[Array[Int, 4]] = [[0xFF, 0xFA, 0x90, 0x00], [0xFF, 0xE2, 0x80, 0xC0]]
    var vb_expect = [5760, 2880]
    for k in range(2):
        var vbri = make_vbri_frame_hdr(vb_hdrs[k], 5, True, 0x55, 0xAA)
        var vp = probe_mp3(vbri)
        assert_true(vp.gapless.has_total and vp.gapless.total_frames == vb_expect[k])
        dec.reset()
        out = List[Float32]()
        assert_equal(dec.decode_frame(vbri, out), 0)


def run_8k(idx: Int, sf_long: Int, sf_short: Int, limits: DecodeLimits) raises -> Float32:
    var bv = idx // 2 + 2
    var built = make_m25_mixed([0xFF, 0xE3, 0x48, 0xC0], 288, 66 + bv + 2, bv, 202, 1, 1)
    var f = built[0].copy()
    var w = built[1].copy()
    for i in range(33):
        var v = 2 if (i == sf_long or (i >= 6 and i - 6 == sf_short)) else 0
        w.push(v, 2)
    for p in range(bv):
        if p == idx // 2:
            w.push(0b010, 3)
        else:
            w.push(1, 1)
    w.write_into(f, 4)
    var stream = repeat_frame(f, 2)
    var buf = List[Float32]()
    _ = decode_mp3_into(stream, limits, buf)
    return peak(buf)


def run_mis(win0_nz: Bool, limits: DecodeLimits) raises -> Float32:
    var f = make_frame([0xFF, 0xFB, 0x90, 0x50], 417)
    var w = MsbWriter()
    w.push(0, 20)
    var c0: Array[Int, 20] = [3, 12, 1, 9, 190, 8, 0, 4, 1, 1, 2, 2, 1, 1, 1, 5, 0, 5, 0, 12]
    var p1 = 3 if win0_nz else 0
    var b1 = 19 if win0_nz else 0
    var t1 = 1 if win0_nz else 0
    var c1: Array[Int, 20] = [p1, 12, b1, 9, 190, 8, 0, 4, 1, 1, 2, 2, 1, 1, 0, 5, t1, 5, 0, 12]
    for _ in range(2):
        w.push_pairs(c0)
        w.push_pairs(c1)
    for _ in range(2):
        w.push(0b010, 3)
        if win0_nz:
            w.push(0b010, 3)
    w.write_into(f, 4)
    var stream = repeat_frame(f, 2)
    var buf = List[Float32]()
    _ = decode_mp3_into(stream, limits, buf)
    return ch_peak(buf, 0)


def test_mpeg25_mixed_region_8khz_switch_and_partial_mixed_is() raises:
    var limits = DecodeLimits.default()
    var out: List[Float32]
    # MPEG-2.5 mixed region1_start: 36 at 11.025 kHz, 72 at 8 kHz (ts=[0, 1]).
    var mixed_hdrs: List[Array[Int, 4]] = [[0xFF, 0xE3, 0x40, 0xC0], [0xFF, 0xE3, 0x48, 0xC0]]
    var mixed_len = [208, 288]
    var mixed_bv = [19, 37]
    for k in range(2):
        var built = make_m25_mixed(mixed_hdrs[k], mixed_len[k], 3, mixed_bv[k], 0, 0, 0)
        var f = built[0].copy()
        var w = built[1].copy()
        w.push(0b010, 3)
        w.write_into(f, 4)
        var stream = repeat_frame(f, 2)
        out = List[Float32]()
        _ = decode_mp3_into(stream, limits, out)
        assert_true(peak(out) > 1e-2)

    # 8 kHz mixed scaling: sample 40 uses long band 3; sample 72 uses short band 0 (4x drop for sf=2).
    var r40a = run_8k(40, -1, -1, limits)
    var r40b = run_8k(40, 3, -1, limits)
    var r72a = run_8k(72, -1, -1, limits)
    var r72b = run_8k(72, -1, 0, limits)
    var q1 = r40a / r40b - 4.0
    var q2 = r72a / r72b - 4.0
    if q1 < 0.0:
        q1 = -q1
    if q2 < 0.0:
        q2 = -q2
    assert_true(q1 < 1e-3 and q2 < 1e-3)

    # Mixed IS: long bands only use IS when all 3 short windows are zero in ch1.
    var quiet = run_mis(False, limits)
    var loud = run_mis(True, limits)
    assert_true(quiet < 1e-6 and loud > 1e-2)


def test_strict_big_values_and_reserved_tables() raises:
    var sentinel: List[Float32] = [0.5, -0.25]
    var out = sentinel.copy()
    var limits = DecodeLimits.default()
    # (p23, bv, ts0, payload, payload bits): missing sign bit, zero bits, reserved tables 4 and 14.
    var bad_cases = [(2, 1, 1, 0b01, 2), (0, 1, 1, 0, 0), (3, 1, 4, 0, 3), (3, 1, 14, 0, 3)]
    for c in bad_cases:
        var frame = make_m1_gr0(c[0], c[1], c[2], c[3], c[4])
        with assert_raises(contains="InvalidData"):
            _ = decode_mp3_into(frame, limits, out)
        assert_true(sentinel_unchanged(out, sentinel))
    # Incomplete count1 stuffing bit stays permissive and decodes cleanly.
    var stuff = make_m1_gr0(1, 0, 0, 0, 1)
    _ = decode_mp3_into(stuff, limits, out)
    assert_equal(len(out), 1152)


def build_stereo_reservoir_frame(mdb: Int, p23_00: Int, gr0_bv1: Int, gr1_bv1: Int, sfc: Int, sf: Int) -> List[UInt8]:
    var f = make_frame([0xFF, 0xFB, 0x90, 0x00], 417)
    var w = MsbWriter()
    w.push_pairs([mdb, 9, 0, 3, 0, 4, 0b1111, 4])
    var p23_01 = (21 if sfc == 5 else 0) + (3 if gr0_bv1 != 0 else 0)
    var p23_11 = 3 if gr1_bv1 != 0 else 0
    w.push_pairs([p23_00, 12, 0, 32, 0, 15])
    w.push_pairs([p23_01, 12, gr0_bv1, 9, 190, 8, sfc, 4, 0, 1, 1, 5, 0, 10, 7, 4, 0, 6])
    w.push_pairs([0, 32, 0, 27])
    w.push_pairs([p23_11, 12, gr1_bv1, 9, 190, 8, sfc, 4, 0, 1, 1, 5, 0, 10, 7, 4, 0, 6])
    var skip_pad = p23_00 - mdb * 8
    if skip_pad < 0:
        skip_pad = 0
    if skip_pad > 0:
        w.push(0, skip_pad)
    if sfc == 5:
        for _ in range(21):
            w.push(sf, 1)
    if gr0_bv1 != 0:
        w.push(0b010, 3)
    if gr1_bv1 != 0:
        w.push(0b010, 3)
    w.write_into(f, 4)
    return f^


def test_stereo_reservoir_underflow_only_silences_missing_channel_and_preserves_scfsi() raises:
    var limits = DecodeLimits.default()
    var exact_out = List[Float32]()
    var partial_out = List[Float32]()
    _ = decode_mp3_into(build_stereo_reservoir_frame(2, 16, 1, 0, 0, 0), limits, exact_out)
    _ = decode_mp3_into(build_stereo_reservoir_frame(1, 12, 1, 0, 0, 0), limits, partial_out)
    assert_equal(len(exact_out), 1152 * 2)
    assert_true(same_samples(exact_out, partial_out))
    assert_true(ch_peak(exact_out, 0) == 0.0)
    assert_true(ch_peak(exact_out, 1) > 1e-4)

    var sf0_out = List[Float32]()
    var sf1_out = List[Float32]()
    _ = decode_mp3_into(build_stereo_reservoir_frame(2, 16, 0, 1, 5, 0), limits, sf0_out)
    _ = decode_mp3_into(build_stereo_reservoir_frame(2, 16, 0, 1, 5, 1), limits, sf1_out)
    assert_true(ch_peak(sf0_out, 0) == 0.0)
    assert_true(ch_peak(sf1_out, 0) == 0.0)
    var p0 = ch_peak(sf0_out, 1)
    var p1 = ch_peak(sf1_out, 1)
    assert_true(p0 > 1e-4 and p1 > 1e-4)
    var ratio = p0 / p1 - 1.4142135623730951
    if ratio < 0.0:
        ratio = -ratio
    assert_true(ratio < 1e-3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
