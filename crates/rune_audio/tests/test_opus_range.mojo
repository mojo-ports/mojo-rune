# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/tests/opus_range.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Opus TOC, packet framing and range decoder tests (7 upstream tests).

The range encoder below is a test-only port of the inline RFC 6716 encoder in the upstream test.
Wrapping u32 arithmetic is carried in `Int` and masked to 32 bits.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_audio.opus.mod import SAMPLE_RATE_HZ
from rune_audio.opus.range import (
    BITRES,
    EC_CODE_BITS,
    EC_CODE_BOT,
    EC_CODE_EXTRA,
    EC_CODE_SHIFT,
    EC_CODE_TOP,
    EC_MAX_RAW_BITS,
    EC_SYM_BITS,
    EC_SYM_MAX,
    EC_UINT_BITS,
    EC_WINDOW_SIZE,
    LAPLACE_LOG_MINP,
    LAPLACE_MINP,
    LAPLACE_NMIN,
    RangeDecoder,
)
from rune_audio.opus.toc import (
    MAX_FRAME_BYTES,
    MAX_FRAMES_PER_PACKET,
    MAX_PACKET_SAMPLES_48K,
    OpusFrames,
    BW_FULLBAND,
    BW_MEDIUMBAND,
    BW_NARROWBAND,
    BW_SUPERWIDEBAND,
    BW_WIDEBAND,
    FS_MS2_5,
    FS_MS5,
    FS_MS10,
    FS_MS20,
    FS_MS40,
    FS_MS60,
    MODE_CELT,
    MODE_HYBRID,
    MODE_SILK,
    PACK_ARBITRARY,
    PACK_SINGLE,
    PACK_TWO_EQUAL,
    PACK_TWO_VARIABLE,
    bandwidth_audio_hz,
    bandwidth_effective_rate_hz,
    frame_size_duration_us,
    frame_size_samples_at,
    frame_size_samples_48k,
    opus_packet_parse,
    toc_parse,
)


comptime MASK32: Int = 0xFFFF_FFFF
comptime TOP_I: Int = 0x8000_0000
comptime BOT_I: Int = 0x0080_0000


def ilog(x: Int) -> Int:
    """Bit length of a non-negative value (`u32::BITS - leading_zeros`)."""
    var n = 0
    var v = x
    while v > 0:
        n += 1
        v >>= 1
    return n


def u8s(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def rep(v: Int, n: Int) -> List[Int]:
    var out = List[Int]()
    for _ in range(n):
        out.append(v)
    return out^


def cat(a: List[Int], b: List[Int]) -> List[Int]:
    var out = a.copy()
    for v in b:
        out.append(v)
    return out^


def frames_str(data: List[UInt8], p: OpusFrames) -> String:
    """Frames joined by '|', bytes within a frame joined by ','."""
    var s = String()
    for i in range(p.frame_count()):
        if i > 0:
            s += "|"
        var off = p.frame_offs[i]
        for j in range(p.frame_lens[i]):
            if j > 0:
                s += ","
            s += String(Int(data[off + j]))
    return s


def parse_frames(vals: List[Int]) raises -> String:
    var data = u8s(vals)
    var p = opus_packet_parse(data)
    return frames_str(data, p)


def parse_ok(vals: List[Int]) raises -> OpusFrames:
    return opus_packet_parse(u8s(vals))


def parse_err(vals: List[Int]) -> String:
    """Error message from `opus_packet_parse`, or "ok" when parsing succeeds."""
    try:
        _ = opus_packet_parse(u8s(vals))
    except e:
        return String(e)
    return "ok"


struct XorShift32(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        var x = self.s
        x ^= (x << 13) & MASK32
        x ^= x >> 17
        x ^= (x << 5) & MASK32
        self.s = x
        return x


struct RangeEncoder(Movable):
    """Test-only RFC 6716 section 4.1 range encoder (upstream `entenc.c` port)."""

    var buf: List[UInt8]
    var end_offs: Int
    var end_window: Int
    var nend_bits: Int
    var nbits_total: Int
    var offs: Int
    var rng: Int
    var val: Int
    var rem: Int
    var ext: Int
    var error: Bool

    def __init__(out self, size: Int):
        self.buf = List[UInt8]()
        for _ in range(size):
            self.buf.append(UInt8(0))
        self.end_offs = 0
        self.end_window = 0
        self.nend_bits = 0
        self.nbits_total = EC_CODE_BITS + 1
        self.offs = 0
        self.rng = TOP_I
        self.val = 0
        self.rem = -1
        self.ext = 0
        self.error = False

    def write_byte(mut self, value: Int) -> Bool:
        if self.offs + self.end_offs >= len(self.buf):
            return True
        self.buf[self.offs] = UInt8(value & 0xFF)
        self.offs += 1
        return False

    def write_byte_at_end(mut self, value: Int) -> Bool:
        if self.offs + self.end_offs >= len(self.buf):
            return True
        self.end_offs += 1
        self.buf[len(self.buf) - self.end_offs] = UInt8(value & 0xFF)
        return False

    def carry_out(mut self, c: Int):
        if c != 255:
            var carry = c >> 8
            if self.rem >= 0:
                if self.write_byte(self.rem + carry):
                    self.error = True
            if self.ext > 0:
                var sym = (255 + carry) & 255
                while self.ext > 0:
                    if self.write_byte(sym):
                        self.error = True
                    self.ext -= 1
            self.rem = c & 255
        else:
            self.ext += 1

    def normalize(mut self):
        while self.rng <= BOT_I:
            self.carry_out(self.val >> 23)
            self.val = (self.val << 8) & (TOP_I - 1)
            self.rng = (self.rng << 8) & MASK32
            self.nbits_total += 8

    def encode(mut self, fl: Int, fh: Int, ft: Int):
        var r = self.rng // ft
        if fl > 0:
            self.val = (self.val + self.rng - r * (ft - fl)) & MASK32
            self.rng = r * (fh - fl)
        else:
            self.rng -= r * (ft - fh)
        self.normalize()

    def encode_bin(mut self, fl: Int, fh: Int, bits: Int):
        self.encode(fl, fh, 1 << bits)

    def bit_logp(mut self, bit: Int, logp: Int):
        var r = self.rng
        var l = self.val
        var s = r >> logp
        r -= s
        if bit != 0:
            l = (l + r) & MASK32
            self.rng = s
        else:
            self.rng = r
        self.val = l
        self.normalize()

    def icdf(mut self, sym: Int, icdf: List[UInt8], ftb: Int):
        var r = self.rng >> ftb
        var cur = Int(icdf[sym])
        if sym > 0:
            var prev = Int(icdf[sym - 1])
            self.val = (self.val + self.rng - r * prev) & MASK32
            self.rng = r * (prev - cur)
        else:
            self.rng -= r * cur
        self.normalize()

    def bits(mut self, fl: Int, nbits: Int):
        if nbits == 0:
            return
        if nbits > EC_MAX_RAW_BITS:
            self.bits(fl & ((1 << EC_MAX_RAW_BITS) - 1), EC_MAX_RAW_BITS)
            self.bits(fl >> EC_MAX_RAW_BITS, nbits - EC_MAX_RAW_BITS)
            return
        var window = self.end_window
        var used = self.nend_bits
        if used + nbits > EC_WINDOW_SIZE:
            while True:
                if self.write_byte_at_end(window & 255):
                    self.error = True
                window >>= 8
                used -= 8
                if used < 8:
                    break
        window = (window | (fl << used)) & MASK32
        used += nbits
        self.end_window = window
        self.nend_bits = used
        self.nbits_total += nbits

    def uint(mut self, fl: Int, ft: Int):
        if ft <= 1:
            return
        var ft_m1 = ft - 1
        var ftb = ilog(ft_m1)
        if ftb > EC_UINT_BITS:
            var raw_bits = ftb - EC_UINT_BITS
            var top = (ft_m1 >> raw_bits) + 1
            var s = fl >> raw_bits
            self.encode(s, s + 1, top)
            self.bits(fl & ((1 << raw_bits) - 1), raw_bits)
        else:
            self.encode(fl, fl + 1, ft)

    def laplace(mut self, value: Int, fs_in: Int, decay: Int) -> Int:
        var fs = fs_in
        var fl = 0
        var out = value
        if value != 0:
            var neg = value < 0
            var abs_val = -value if neg else value
            fl = fs
            var ft = 32768 - LAPLACE_MINP * (2 * LAPLACE_NMIN) - fs
            fs = (ft * (16384 - decay)) >> 15
            var i = 1
            while fs > 0 and i < abs_val:
                fs *= 2
                fl += fs + 2 * LAPLACE_MINP
                fs = (fs * decay) >> 15
                i += 1
            if fs == 0:
                var s = -1 if neg else 0
                var ndi_max = ((32768 - fl) - s) >> 1
                var di = min(abs_val - i, ndi_max - 1)
                fl += 2 * di + (0 if neg else 1)
                fs = min(LAPLACE_MINP, 32768 - fl)
                var mag = i + di
                out = -mag if neg else mag
            else:
                fs += LAPLACE_MINP
                if not neg:
                    fl += fs
        self.encode(fl, fl + fs, 32768)
        return out

    def tell(self) -> Int:
        return self.nbits_total - ilog(self.rng)

    def tell_frac(self) -> Int:
        var nbits = self.nbits_total << BITRES
        var l = ilog(self.rng)
        var r = self.rng >> (l - 16)
        for _ in range(BITRES):
            r = (r * r) >> 15
            var bit = r >> 16
            l = (l << 1) | bit
            r >>= bit
        return nbits - l

    def done(var self) raises -> List[UInt8]:
        var l = EC_CODE_BITS - ilog(self.rng)
        var msk = (TOP_I - 1) >> l
        var end = ((self.val + msk) & ~msk) & MASK32
        if (end | msk) >= self.val + self.rng:
            l += 1
            msk >>= 1
            end = ((self.val + msk) & ~msk) & MASK32
        var rem_l = l
        while rem_l > 0:
            self.carry_out(end >> EC_CODE_SHIFT)
            end = (end << EC_SYM_BITS) & (TOP_I - 1)
            rem_l -= EC_SYM_BITS
        if self.rem >= 0 or self.ext > 0:
            self.carry_out(0)
        var window = self.end_window
        var used = self.nend_bits
        while used >= EC_SYM_BITS:
            if self.write_byte_at_end(window & 255):
                self.error = True
            window >>= EC_SYM_BITS
            used -= EC_SYM_BITS
        if self.error:
            raise Error("range encoder buffer overflow")
        var storage = len(self.buf)
        for i in range(self.offs, storage - self.end_offs):
            self.buf[i] = 0
        if used > 0:
            var ret = -rem_l
            if not (self.end_offs < storage and (self.offs + self.end_offs < storage or ret >= used)):
                raise Error("range encoder shared-byte overflow")
            var j = storage - self.end_offs - 1
            self.buf[j] = self.buf[j] | UInt8(window & 255)
        return self.buf.copy()


def test_toc_all_32_configs_and_metadata() raises:
    assert_equal(SAMPLE_RATE_HZ, 48000)
    assert_equal(MAX_FRAMES_PER_PACKET, 48)
    assert_equal(MAX_PACKET_SAMPLES_48K, 5760)
    assert_equal(MAX_FRAME_BYTES, 1275)

    # (mode, bandwidth, frame size) for config 0..31, as in the upstream table.
    var modes: List[Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 1, 1, 1,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    ]
    var bws: List[Int] = [
        0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 4, 4,
        0, 0, 0, 0, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4,
    ]
    var fss: List[Int] = [
        FS_MS10, FS_MS20, FS_MS40, FS_MS60, FS_MS10, FS_MS20, FS_MS40, FS_MS60,
        FS_MS10, FS_MS20, FS_MS40, FS_MS60,
        FS_MS10, FS_MS20, FS_MS10, FS_MS20,
        FS_MS2_5, FS_MS5, FS_MS10, FS_MS20, FS_MS2_5, FS_MS5, FS_MS10, FS_MS20,
        FS_MS2_5, FS_MS5, FS_MS10, FS_MS20, FS_MS2_5, FS_MS5, FS_MS10, FS_MS20,
    ]

    for byte in range(256):
        var toc = toc_parse(byte)
        var cfg = byte >> 3
        assert_equal(toc.config, cfg)
        assert_equal(toc.mode, modes[cfg])
        assert_equal(toc.bandwidth, bws[cfg])
        assert_equal(toc.frame_size, fss[cfg])
        assert_equal(toc.stereo, (byte & 0x04) != 0)
        assert_equal(toc.channels(), 2 if toc.stereo else 1)
        assert_equal(toc.packing, byte & 0x03)
        assert_equal(toc.to_byte(), byte)

    assert_equal(bandwidth_audio_hz(BW_NARROWBAND), 4000)
    assert_equal(bandwidth_audio_hz(BW_MEDIUMBAND), 6000)
    assert_equal(bandwidth_audio_hz(BW_WIDEBAND), 8000)
    assert_equal(bandwidth_audio_hz(BW_SUPERWIDEBAND), 12000)
    assert_equal(bandwidth_audio_hz(BW_FULLBAND), 20000)
    assert_equal(bandwidth_effective_rate_hz(BW_NARROWBAND), 8000)
    assert_equal(bandwidth_effective_rate_hz(BW_MEDIUMBAND), 12000)
    assert_equal(bandwidth_effective_rate_hz(BW_WIDEBAND), 16000)
    assert_equal(bandwidth_effective_rate_hz(BW_SUPERWIDEBAND), 24000)
    assert_equal(bandwidth_effective_rate_hz(BW_FULLBAND), 48000)

    assert_equal(frame_size_samples_48k(FS_MS2_5), 120)
    assert_equal(frame_size_samples_48k(FS_MS5), 240)
    assert_equal(frame_size_samples_48k(FS_MS10), 480)
    assert_equal(frame_size_samples_48k(FS_MS20), 960)
    assert_equal(frame_size_samples_48k(FS_MS40), 1920)
    assert_equal(frame_size_samples_48k(FS_MS60), 2880)
    assert_equal(frame_size_duration_us(FS_MS2_5), 2500)
    assert_equal(frame_size_duration_us(FS_MS5), 5000)
    assert_equal(frame_size_duration_us(FS_MS10), 10000)
    assert_equal(frame_size_duration_us(FS_MS20), 20000)
    assert_equal(frame_size_duration_us(FS_MS40), 40000)
    assert_equal(frame_size_duration_us(FS_MS60), 60000)
    assert_equal(frame_size_samples_at(FS_MS2_5, 8000), 20)
    assert_equal(frame_size_samples_at(FS_MS20, 16000), 320)
    assert_equal(frame_size_samples_at(FS_MS60, 48000), 2880)


def test_packet_codes_0_1_2_and_length_boundaries() raises:
    # Code 0: empty DTX frame, normal frame, and exact 1,275-byte frame.
    var toc0 = (31 << 3) | 0x04
    var dtx = parse_ok([toc0])
    assert_equal(dtx.toc.to_byte(), toc0)
    assert_equal(dtx.frame_count(), 1)
    assert_equal(parse_frames([toc0]), "")
    assert_equal(dtx.total_samples_48k(), 960)
    assert_true(not dtx.is_vbr)
    assert_true(not dtx.has_padding)
    assert_equal(dtx.pad_len, 0)

    assert_equal(parse_frames([toc0, 1, 2, 3]), "1,2,3")

    var max0 = cat([toc0], rep(0xAB, MAX_FRAME_BYTES))
    assert_equal(parse_ok(max0).frame_lens[0], 1275)
    max0.append(0)
    assert_equal(parse_err(max0), "FrameTooLarge")

    # Code 1: two equal frames (including DTX pair and odd-length rejection).
    var toc1 = (1 << 3) | 1
    assert_equal(parse_frames([toc1]), "|")
    var p1 = parse_ok([toc1, 10, 20, 30, 40])
    assert_equal(p1.frame_count(), 2)
    assert_equal(p1.total_samples_48k(), 1920)
    assert_true(not p1.is_vbr)
    assert_equal(parse_frames([toc1, 10, 20, 30, 40]), "10,20|30,40")
    assert_equal(parse_err([toc1, 1, 2, 3]), "InvalidFrameLength")
    var max1 = cat([toc1], rep(0, 2 * (MAX_FRAME_BYTES + 1)))
    assert_equal(parse_err(max1), "FrameTooLarge")

    # Code 2: 1-byte and 2-byte frame length encodings across boundaries.
    var toc2 = (14 << 3) | 2
    assert_equal(parse_err([toc2]), "TruncatedPacket")
    var p2_zero = parse_ok([toc2, 0, 9, 8])
    assert_true(p2_zero.is_vbr)
    assert_equal(parse_frames([toc2, 0, 9, 8]), "|9,8")

    for ln in [251, 252, 255, 256, 1275]:
        var raw: List[Int] = [toc2]
        if ln < 252:
            raw.append(ln)
        else:
            var b0 = 252 + ((ln - 252) % 4)
            var b1 = (ln - b0) // 4
            raw.append(b0)
            raw.append(b1)
        raw = cat(raw, rep(0x11, ln))
        raw.append(0x22)
        raw.append(0x33)
        var parsed = parse_ok(raw)
        assert_equal(parsed.frame_lens[0], ln)
        assert_equal(parsed.frame_lens[1], 2)
        assert_equal(Int(u8s(raw)[parsed.frame_offs[1]]), 0x22)
    assert_equal(parse_err([toc2, 252]), "TruncatedPacket")
    assert_equal(parse_err([toc2, 4, 1, 2, 3]), "TruncatedPacket")
    var over2 = cat([toc2, 0], rep(0, MAX_FRAME_BYTES + 1))
    assert_equal(parse_err(over2), "FrameTooLarge")


def test_packet_code_3_cbr_vbr_padding_and_limits() raises:
    # 2.5 ms CELT (config 16): allows 48 frames (120 ms), rejects 0 and 49..=63.
    var toc3_2_5 = (16 << 3) | 3
    assert_equal(parse_err([toc3_2_5]), "TruncatedPacket")
    assert_equal(parse_err([toc3_2_5, 0]), "InvalidFrameCount")
    for bad in range(49, 64):
        assert_equal(parse_err([toc3_2_5, bad]), "InvalidFrameCount")

    # 48 CBR frames of 2 bytes each.
    var cbr48 = cat([toc3_2_5, 48], rep(0x5A, 96))
    var p48 = parse_ok(cbr48)
    assert_equal(p48.frame_count(), 48)
    assert_equal(p48.total_samples_48k(), 5760)
    assert_true(not p48.is_vbr)
    assert_true(not p48.has_padding)
    for i in range(48):
        assert_equal(p48.frame_lens[i], 2)
    cbr48.append(0)
    assert_equal(parse_err(cbr48), "InvalidFrameLength")

    # Exact 120 ms limit per frame size (and +1 rejection).
    var cfgs: List[Int] = [16, 17, 18, 19, 2, 3]
    var max_counts: List[Int] = [48, 24, 12, 6, 3, 2]
    for k in range(len(cfgs)):
        var toc = (cfgs[k] << 3) | 3
        var ok = parse_ok([toc, max_counts[k]])
        assert_equal(ok.total_samples_48k(), 5760)
        if max_counts[k] < 48:
            assert_equal(parse_err([toc, max_counts[k] + 1]), "PacketTooLong")

    # Padding indicator edge cases (RFC 6716 section 3.2.5).
    var toc3_20 = (31 << 3) | 3
    var pad0 = parse_ok([toc3_20, 0x40 | 1, 0, 7, 8])
    assert_true(pad0.has_padding)
    assert_equal(pad0.pad_len, 0)
    assert_equal(parse_frames([toc3_20, 0x40 | 1, 0, 7, 8]), "7,8")

    # 255, 0 => 2 indicator bytes + 254 trailing padding bytes (non-zero bytes allowed & preserved).
    var pad254 = cat([toc3_20, 0x40 | 1, 255, 0, 0xAA, 0xBB], rep(0xCC, 254))
    var parsed_pad = parse_ok(pad254)
    assert_equal(parse_frames(pad254), "170,187")
    assert_equal(parsed_pad.pad_len, 254)

    # Truncated right before the terminating 0 byte (255 bytes after header, need 256).
    var pad_short = cat([toc3_20, 0x40 | 1, 255], rep(0, 254))
    assert_equal(parse_err(pad_short), "TruncatedPacket")
    assert_equal(parse_err([toc3_20, 0x40 | 1]), "TruncatedPacket")
    assert_equal(parse_err([toc3_20, 0x40 | 1, 255]), "TruncatedPacket")

    # Multi-continuation padding [255, 255, 1] => 509 trailing padding bytes + VBR frames.
    var vbr_pad = cat([toc3_20, 0xC0 | 3, 255, 255, 1, 252, 0, 0], rep(0x01, 252))
    vbr_pad.append(0x02)
    vbr_pad.append(0x03)
    vbr_pad.append(0x04)
    vbr_pad = cat(vbr_pad, rep(0, 509))
    var parsed_vp = parse_ok(vbr_pad)
    assert_true(parsed_vp.is_vbr)
    assert_true(parsed_vp.has_padding)
    assert_equal(parsed_vp.pad_len, 509)
    assert_equal(parsed_vp.frame_lens[0], 252)
    assert_equal(parsed_vp.frame_lens[1], 0)
    assert_equal(parse_frames(vbr_pad).split("|")[2], "2,3,4")

    # VBR with 1 frame (no length bytes) and oversized/truncated VBR/CBR frames.
    assert_equal(parse_frames([toc3_20, 0x80 | 1, 9]), "9")
    assert_equal(parse_err([toc3_20, 0x80 | 2, 5, 1, 2]), "TruncatedPacket")
    var over_vbr = cat([toc3_20, 0x80 | 1], rep(0, MAX_FRAME_BYTES + 1))
    assert_equal(parse_err(over_vbr), "FrameTooLarge")
    var over_cbr = cat([toc3_20, 1], rep(0, MAX_FRAME_BYTES + 1))
    assert_equal(parse_err(over_cbr), "FrameTooLarge")

    # Empty packet and the error variants' messages.
    assert_equal(parse_err([]), "EmptyPacket")
    var names: List[String] = [
        "EmptyPacket",
        "TruncatedPacket",
        "InvalidFrameCount",
        "InvalidFrameLength",
        "FrameTooLarge",
        "PacketTooLong",
    ]
    for name in names:
        assert_equal(String(Error(name)), name)


def test_range_constants_and_initial_states() raises:
    assert_equal(EC_SYM_BITS, 8)
    assert_equal(Int(EC_SYM_MAX), 255)
    assert_equal(EC_CODE_BITS, 32)
    assert_equal(EC_CODE_SHIFT, 23)
    assert_equal(Int(EC_CODE_TOP), 1 << 31)
    assert_equal(Int(EC_CODE_BOT), 1 << 23)
    assert_equal(EC_CODE_EXTRA, 7)
    assert_equal(EC_UINT_BITS, 8)
    assert_equal(EC_WINDOW_SIZE, 32)
    assert_equal(EC_MAX_RAW_BITS, 25)
    assert_equal(BITRES, 3)
    assert_equal(LAPLACE_LOG_MINP, 0)
    assert_equal(LAPLACE_MINP, 1)
    assert_equal(LAPLACE_NMIN, 16)

    var empty = RangeDecoder(List[UInt8]())
    assert_equal(empty.storage(), 0)
    assert_equal(Int(empty.range_value()), 1 << 31)
    assert_equal(Int(empty.val_value()), (1 << 31) - 1)
    assert_true(not empty.has_error())
    assert_equal(empty.tell(), 1)
    assert_equal(empty.tell_frac(), 8)
    var cloned = empty.copy()
    assert_equal(cloned.storage(), 0)

    # Virtual trailing zeros on empty and 1-byte truncated inputs.
    assert_equal(empty.dec_bit_logp(1), 0)
    assert_equal(empty.dec_bit_logp(1), 0)
    assert_equal(Int(empty.dec_bits(16)), 0)
    assert_equal(Int(empty.dec_uint(100)), 0)
    assert_equal(Int(empty.dec_uint(1)), 0)
    assert_equal(Int(empty.dec_uint(0)), 0)
    assert_equal(Int(empty.dec_bits(0)), 0)
    assert_equal(empty.tell(), 26)

    var short = RangeDecoder(u8s([0x80]))
    assert_equal(Int(short.val_value()), 0x3FFF_FFFF)
    assert_equal(short.dec_bit_logp(1), 1)
    assert_equal(short.dec_bit_logp(1), 0)
    assert_equal(Int(short.dec_bits(8)), 0x80)
    assert_equal(Int(short.dec_bits(8)), 0)

    var ones = RangeDecoder(u8s([0xFF, 0xFF, 0xFF, 0xFE]))
    assert_equal(ones.storage(), 4)
    assert_equal(Int(ones.range_value()), 1 << 31)
    assert_equal(Int(ones.val_value()), 0)
    assert_equal(ones.tell(), 1)
    assert_equal(ones.tell_frac(), 8)

    # Known reference vector: bit_logp(1, 1), bit_logp(0, 2), bit_logp(1, 4), bits(0b10110, 5).
    var dec = RangeDecoder(u8s([220, 0, 0, 22]))
    assert_equal(dec.dec_bit_logp(1), 1)
    assert_equal(dec.dec_bit_logp(2), 0)
    assert_equal(dec.dec_bit_logp(4), 1)
    assert_equal(Int(dec.dec_bits(5)), 0b10110)
    assert_equal(dec.tell(), 12)
    assert_equal(dec.tell_frac(), 92)

    # Out-of-range dec_uint tail sets error flag and clamps to ft - 1.
    var bad_u = RangeDecoder(u8s([255, 0, 0, 1]))
    assert_equal(Int(bad_u.dec_uint(257)), 256)
    assert_true(bad_u.has_error())

    # Direct decode_bin + update exercise.
    var enc = RangeEncoder(8)
    enc.encode_bin(3, 5, 4)
    var bytes = enc^.done()
    var dbin = RangeDecoder(bytes^)
    var sym = Int(dbin.decode_bin(4))
    assert_true(sym >= 3 and sym < 5)
    dbin.update(3, 5, 16)


def test_range_mixed_round_trip_and_tell_frac_parity() raises:
    # Op kinds: 0 bit_logp, 1 icdf, 2 uint, 3 bits, 4 laplace, 5 raw encode.
    # Tables: (ftb, icdf values) indexed by the icdf op.
    var table_ftb: List[Int] = [8, 8, 8, 8, 8, 4, 7, 1]
    var tables = List[List[Int]]()
    tables.append([0])
    tables.append([128, 0])
    tables.append([255, 0])
    tables.append([1, 0])
    tables.append([200, 150, 90, 30, 5, 0])
    tables.append([11, 6, 2, 0])
    tables.append([96, 64, 32, 16, 8, 4, 2, 1, 0])
    tables.append([1, 0])
    var special_fts: List[Int] = [
        1, 2, 3, 255, 256, 257, 513, 65535, 65536, 1 << 20, 0xFFFF_FFFE, 0xFFFF_FFFF,
    ]

    var prng = XorShift32(0x1234_5678)
    var enc = RangeEncoder(32768)
    var kinds = List[Int]()
    var a = List[Int]()
    var b = List[Int]()
    var c = List[Int]()
    var exp_tell = List[Int]()
    var exp_tell_frac = List[Int]()
    for _ in range(5000):
        var kind = prng.next() % 6
        if kind == 0:
            var logp = (prng.next() % 15) + 1
            var bit = prng.next() & 1
            enc.bit_logp(bit, logp)
            kinds.append(0)
            a.append(logp)
            b.append(bit)
            c.append(0)
        elif kind == 1:
            var idx = prng.next() % len(tables)
            var sym = prng.next() % len(tables[idx])
            enc.icdf(sym, u8s(tables[idx]), table_ftb[idx])
            kinds.append(1)
            a.append(idx)
            b.append(sym)
            c.append(0)
        elif kind == 2:
            var ft: Int
            if (prng.next() & 1) != 0:
                ft = special_fts[prng.next() % len(special_fts)]
            else:
                ft = (prng.next() % 1_000_000) + 1
            var val = prng.next() % ft
            enc.uint(val, ft)
            kinds.append(2)
            a.append(ft)
            b.append(val)
            c.append(0)
        elif kind == 3:
            var n = prng.next() % 33
            var mask = (1 << n) - 1
            var val = prng.next() & mask
            enc.bits(val, n)
            kinds.append(3)
            a.append(n)
            b.append(val)
            c.append(0)
        elif kind == 4:
            var fs0 = (prng.next() % (32768 - 33)) + 1
            var decay = prng.next() % 11457
            var raw = (prng.next() % 401) - 200
            var expected = enc.laplace(raw, fs0, decay)
            kinds.append(4)
            a.append(fs0)
            b.append(decay)
            c.append(expected)
        else:
            var ft = (prng.next() % 5000) + 2
            var fl = prng.next() % ft
            var fh = fl + 1 + (prng.next() % (ft - fl))
            enc.encode(fl, fh, ft)
            kinds.append(5)
            a.append(fl)
            b.append(fh)
            c.append(ft)
        exp_tell.append(enc.tell())
        exp_tell_frac.append(enc.tell_frac())

    var bytes = enc^.done()
    var dec = RangeDecoder(bytes^)
    for i in range(len(kinds)):
        var kind = kinds[i]
        if kind == 0:
            assert_equal(dec.dec_bit_logp(a[i]), b[i])
        elif kind == 1:
            var idx = a[i]
            assert_equal(dec.dec_icdf(u8s(tables[idx]), table_ftb[idx]), b[i])
        elif kind == 2:
            assert_equal(Int(dec.dec_uint(UInt32(a[i]))), b[i])
        elif kind == 3:
            assert_equal(Int(dec.dec_bits(a[i])), b[i])
        elif kind == 4:
            assert_equal(dec.dec_laplace(a[i], b[i]), c[i])
        else:
            var s = Int(dec.decode(UInt32(c[i])))
            assert_true(s >= a[i] and s < b[i])
            dec.update(UInt32(a[i]), UInt32(b[i]), UInt32(c[i]))
        assert_equal(dec.tell(), exp_tell[i])
        assert_equal(dec.tell_frac(), exp_tell_frac[i])
    assert_true(not dec.has_error())


def test_range_laplace_grid_and_tight_shared_byte_packing() raises:
    var vals: List[Int] = [-20000, -500, -17, -16, -2, -1, 0, 1, 2, 16, 17, 500, 20000]
    var fs_list: List[Int] = [1, 16, 1024, 16384, 32700, 32735, 32736]
    var decay_list: List[Int] = [0, 1, 100, 4096, 8192, 11456]
    for fs0 in fs_list:
        for decay in decay_list:
            var enc = RangeEncoder(4096)
            var expected = List[Int]()
            for v in vals:
                expected.append(enc.laplace(v, fs0, decay))
            var bytes = enc^.done()
            var dec = RangeDecoder(bytes^)
            for exp in expected:
                assert_equal(dec.dec_laplace(fs0, decay), exp)

    # Tightly packed buffers where range-coded and raw trailing bits share the final byte.
    var prng = XorShift32(0xDEAD_BEEF)
    for _ in range(200):
        var measure = RangeEncoder(64)
        var nb = (prng.next() % 5) + 1
        var seq = List[Int]()
        for _ in range(nb):
            var bit = prng.next() & 1
            measure.bit_logp(bit, 1)
            seq.append(bit)
        var nr = (prng.next() % 13) + 1
        var rv = prng.next() & ((1 << nr) - 1)
        measure.bits(rv, nr)
        var need_bytes = (measure.tell() + 7) // 8

        var tight = RangeEncoder(need_bytes)
        for bit in seq:
            tight.bit_logp(bit, 1)
        tight.bits(rv, nr)
        var bytes = tight^.done()
        var dec = RangeDecoder(bytes^)
        for bit in seq:
            assert_equal(dec.dec_bit_logp(1), bit)
        assert_equal(Int(dec.dec_bits(nr)), rv)

    # Long carry-propagation run (all-1 bits with logp=1 followed by a 0 bit).
    var carry_enc = RangeEncoder(64)
    for _ in range(120):
        carry_enc.bit_logp(1, 1)
    carry_enc.bit_logp(0, 1)
    carry_enc.bits(0x01AB_CD05, 25)
    carry_enc.bits(0xA55A_3C91, 32)
    var carry_bytes = carry_enc^.done()
    var carry_dec = RangeDecoder(carry_bytes^)
    for _ in range(120):
        assert_equal(carry_dec.dec_bit_logp(1), 1)
    assert_equal(carry_dec.dec_bit_logp(1), 0)
    assert_equal(Int(carry_dec.dec_bits(25)), 0x01AB_CD05)
    assert_equal(Int(carry_dec.dec_bits(32)), 0xA55A_3C91)


def test_range_decoder_guards_invalid_frequencies_shifts_and_degenerate_icdfs() raises:
    var d = RangeDecoder(u8s(rep(0xFF, 8)))
    assert_equal(Int(d.decode(0)), 0)
    assert_true(d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    d = RangeDecoder(u8s(rep(0xFF, 8)))
    var sym = Int(d.decode(0xFFFF_FFFF))
    assert_true(sym < 0xFFFF_FFFF)
    assert_true(d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    d = RangeDecoder(u8s(rep(0xFF, 8)))
    assert_equal(Int(d.decode_bin(0)), 0)
    assert_true(not d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    var huge_bits: List[Int] = [32, 0xFFFF_FFFF]
    for bits in huge_bits:
        d = RangeDecoder(u8s(rep(0xFF, 8)))
        assert_equal(Int(d.decode_bin(bits)), 0)
        assert_true(d.has_error())

    d = RangeDecoder(u8s(rep(0xFF, 8)))
    _ = d.dec_bit_logp(1)
    assert_equal(Int(d.range_value()), 1 << 30)
    assert_true(not d.has_error())
    var sym31 = Int(d.decode_bin(31))
    assert_true(sym31 < (1 << 31))
    assert_true(d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    var logps: List[Int] = [0, 32, 0xFFFF_FFFF]
    for logp in logps:
        d = RangeDecoder(u8s(rep(0xFF, 8)))
        assert_equal(d.dec_bit_logp(logp), 0)
        assert_true(d.has_error())
        assert_true(Int(d.range_value()) >= 1)

    d = RangeDecoder(u8s(rep(0xFF, 8)))
    assert_equal(d.dec_icdf(List[UInt8](), 8), 0)
    assert_true(d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    d = RangeDecoder(u8s(rep(0xFF, 8)))
    assert_equal(d.dec_icdf(u8s([0]), 32), 0)
    assert_true(d.has_error())
    assert_true(Int(d.range_value()) >= 1)

    var bad_tables: List[List[Int]] = [[100, 100], [10, 20]]
    for bad in bad_tables:
        d = RangeDecoder(u8s(rep(0xFF, 8)))
        _ = d.dec_icdf(u8s(bad), 8)
        assert_true(d.has_error())
        assert_true(Int(d.range_value()) >= 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
