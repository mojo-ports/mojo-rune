# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8/mod_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported VP8 unit tests (5). Run: `pixi run mojo run --Werror -I webp webp/test_webp_vp8_unit.mojo`.
Deviation: Mojo has a single `DecodedPlanes.write_rgb` instead of the slice and Vec YUV->RGB variants."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.tests.test_webp_util import *
from rune_webp.webp_error import DecodeLimits
from rune_webp.webp_vp8 import (
    B_PRED,
    DC_PRED,
    BoolDecoder,
    DecodedPlanes,
    LoopFilterHeader,
    SegmentHeader,
    compute_mb_lf_level,
    decode_rgba8_alloc,
)
from rune_webp.webp_vp8_tables import coeff_update_probs, default_coeff_probs


struct Ops(Copyable):
    var probs: List[Int]
    var bits: List[Bool]

    def __init__(out self):
        self.probs = List[Int]()
        self.bits = List[Bool]()

    def push(mut self, prob: Int, bit: Bool):
        self.probs.append(prob)
        self.bits.append(bit)

    def push_lit(mut self, val: Int, n: Int):
        for i in range(n - 1, -1, -1):
            self.push(128, ((val >> i) & 1) != 0)

    def push_signed(mut self, val: Int, n: Int):
        self.push_lit(val if val >= 0 else -val, n)
        self.push(128, val < 0)


def propagate_carry(mut buf: List[UInt8]):
    var i = len(buf) - 1
    while i >= 0:
        if buf[i] == 255:
            buf[i] = 0
        else:
            buf[i] += 1
            break
        i -= 1


def encode_bool_stream(ops: Ops) -> List[UInt8]:
    var out = List[UInt8]()
    var rng = UInt32(255)
    var bottom = UInt32(0)
    var bit_count = 24
    for k in range(len(ops.probs)):
        var split = UInt32(1) + (((rng - 1) * UInt32(ops.probs[k])) >> 8)
        if ops.bits[k]:
            bottom = bottom + split
            rng -= split
        else:
            rng = split
        while rng < 128:
            rng <<= 1
            if (bottom & 0x80000000) != 0:
                propagate_carry(out)
            bottom <<= 1
            bit_count -= 1
            if bit_count == 0:
                out.append(UInt8(bottom >> 24))
                bottom &= 0x00FFFFFF
                bit_count = 8
    var c = bit_count
    var v = bottom
    if (v & (UInt32(1) << UInt32(32 - c))) != 0:
        propagate_carry(out)
    v <<= UInt32(c & 7)
    c >>= 3
    while c > 0:
        v <<= 8
        c -= 1
    for _ in range(4):
        out.append(UInt8(v >> 24))
        v <<= 8
    return out^


def test_segment_header_defaults_to_absolute_mode() raises:
    var seg = SegmentHeader()
    assert_true(not seg.enabled)
    assert_true(seg.abs_mode)
    assert_true(seg.quant == [0, 0, 0, 0])
    assert_true(seg.lf == [0, 0, 0, 0])
    assert_true(seg.tree_probs == [255, 255, 255])


def test_loop_filter_level_zero_disables_and_clamps_deltas() raises:
    var seg = SegmentHeader()
    seg.enabled = True
    seg.update_map = False
    seg.abs_mode = True
    seg.lf = [63, 10, -20, 0]
    var lf = LoopFilterHeader()
    lf.simple = False
    lf.level = 0
    lf.delta_enabled = True
    lf.ref_deltas = [63, 0, 0, 0]
    lf.mode_deltas = [63, 0, 0, 0]
    assert_equal(compute_mb_lf_level(lf, seg, 0, B_PRED), 0)
    assert_equal(compute_mb_lf_level(lf, seg, 1, DC_PRED), 0)

    lf.level = 1
    seg.lf[1] = 10
    lf.ref_deltas[0] = 5
    lf.mode_deltas[0] = 7
    assert_equal(compute_mb_lf_level(lf, seg, 1, DC_PRED), 15)
    assert_equal(compute_mb_lf_level(lf, seg, 1, B_PRED), 22)

    lf.level = 50
    seg.abs_mode = False
    seg.lf[0] = 20
    lf.ref_deltas[0] = -10
    lf.mode_deltas[0] = 0
    assert_equal(compute_mb_lf_level(lf, seg, 0, DC_PRED), 53)

    lf.ref_deltas[0] = 20
    assert_equal(compute_mb_lf_level(lf, seg, 0, B_PRED), 63)
    lf.level = 5
    seg.enabled = False
    lf.ref_deltas[0] = -30
    assert_equal(compute_mb_lf_level(lf, seg, 0, DC_PRED), 0)


def cp(plane: Int, band: Int, ctx: Int, k: Int) -> Int:
    return ((plane * 8 + band) * 3 + ctx) * 11 + k


def test_minimal_vp8_keyframe_default_seg_uses_abs_q0_and_zero_lf() raises:
    var ops = Ops()
    ops.push(128, False)
    ops.push(128, False)
    ops.push(128, True)
    ops.push(128, False)
    ops.push(128, False)
    ops.push(128, False)
    ops.push_lit(0, 6)
    ops.push_lit(0, 3)
    ops.push(128, True)
    ops.push(128, True)
    ops.push(128, True)
    ops.push_lit(63, 6)
    ops.push(128, False)
    for _ in range(7):
        ops.push(128, False)
    ops.push_lit(0, 2)
    ops.push_lit(120, 7)
    for _ in range(5):
        ops.push(128, False)
    ops.push(128, False)
    var upd = coeff_update_probs()
    for p in upd:
        ops.push(p, False)
    ops.push(128, False)
    ops.push(145, True)
    ops.push(156, False)
    ops.push(163, False)
    ops.push(142, False)

    var dp = default_coeff_probs()
    var tops = Ops()
    tops.push(dp[cp(1, 0, 0, 0)], True)
    tops.push(dp[cp(1, 0, 0, 1)], True)
    tops.push(dp[cp(1, 0, 0, 2)], True)
    tops.push(dp[cp(1, 0, 0, 3)], True)
    tops.push(dp[cp(1, 0, 0, 6)], False)
    tops.push(dp[cp(1, 0, 0, 7)], True)
    tops.push(165, True)
    tops.push(145, True)
    tops.push(128, False)
    tops.push(dp[cp(1, 1, 2, 0)], False)
    for _ in range(16):
        tops.push(dp[cp(0, 1, 0, 0)], False)
    for _ in range(8):
        tops.push(dp[cp(2, 0, 0, 0)], False)

    var part0 = encode_bool_stream(ops)
    var part1 = encode_bool_stream(tops)
    var vp8 = List[UInt8]()
    var tag = (len(part0) << 5) | (1 << 4)
    extend(vp8, u8s([tag & 255, (tag >> 8) & 255, (tag >> 16) & 255, 0x9D, 0x01, 0x2A, 16, 0, 16, 0]))
    extend(vp8, part0)
    extend(vp8, part1)
    var rgba = decode_rgba8_alloc(vp8, DecodeLimits.default())
    var expected = ((129 - 16) * 19077 + 8192) >> 14
    assert_true(rgba == repeat_px([expected, expected, expected, 255], 256))


struct RefBool(Copyable):
    var data: List[UInt8]
    var pos: Int
    var value: Int
    var rng: Int
    var count: Int
    var overread: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.copy()
        var b1 = 0
        self.pos = 1
        self.overread = 1
        if len(data) >= 2:
            b1 = Int(data[1])
            self.pos = 2
            self.overread = 0
        self.value = (Int(data[0]) << 8) | b1
        self.rng = 255
        self.count = 0

    def read_bit(mut self, prob: Int) -> Int:
        """0/1 for the bit, -1 for UnexpectedEof."""
        var split = 1 + (((self.rng - 1) * prob) >> 8)
        var big_split = split << 8
        var bit = 0
        if self.value >= big_split:
            self.rng -= split
            self.value -= big_split
            bit = 1
        else:
            self.rng = split
        var shift = 0
        var r8 = self.rng
        while r8 < 128:
            r8 <<= 1
            shift += 1
        self.rng <<= shift
        var nxt = self.count + shift
        if nxt >= 8:
            var rem = nxt - 8
            var byte = 0
            if self.pos < len(self.data):
                byte = Int(self.data[self.pos])
                self.pos += 1
            else:
                self.overread += 1
                if self.overread > 4:
                    return -1
            self.value = (self.value << shift) | (byte << rem)
            self.count = rem
        else:
            self.value <<= shift
            self.count = nxt
        return bit


def got_bit(mut bd: BoolDecoder, prob: Int) -> Int:
    try:
        return 1 if bd.read_bit(prob) else 0
    except:
        return -1


def test_bool_decoder_eof_edge_probs_and_reference_parity() raises:
    var failed = False
    try:
        _ = BoolDecoder.new(List[UInt8]())
    except e:
        failed = True
        assert_equal(String(e), "UnexpectedEof")
    assert_true(failed)
    var cases: List[List[Int]] = [[1, 32], [2, 40], [7, 80], [8, 88], [9, 96]]
    for c in cases:
        var buf = List[UInt8](length=c[0], fill=0)
        var bd = BoolDecoder.new(buf^)
        for _ in range(c[1]):
            assert_true(not bd.read_flag())
        failed = False
        try:
            _ = bd.read_flag()
        except e:
            failed = True
            assert_equal(String(e), "UnexpectedEof")
        assert_true(failed)

    var edge_probs: List[Int] = [0, 1, 128, 254, 255]
    var seed: UInt64 = 0x9E3779B97F4A7C15
    for cs in range(200):
        var length = (cs % 32) + 1
        var buf = List[UInt8]()
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        buf.append(UInt8(Int((seed >> 24) & 255) % 255))
        for _ in range(1, length):
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            buf.append(UInt8((seed >> 24) & 255))
        var got = BoolDecoder.new(buf.copy())
        var rref = RefBool(buf)
        for step in range(length * 10 + 64):
            var prob: Int
            if cs % 3 == 0:
                prob = edge_probs[step % 5]
            elif cs % 3 == 1:
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                prob = edge_probs[Int((seed >> 24) & 255) % 5]
            else:
                seed ^= seed << 13
                seed ^= seed >> 7
                seed ^= seed << 17
                prob = Int((seed >> 24) & 255)
            var g = got_bit(got, prob)
            var r = rref.read_bit(prob)
            assert_equal(g, r)
            if g < 0:
                break

    for length in range(1, 18):
        var buf = List[UInt8](length=length, fill=0xFF)
        var bd = BoolDecoder.new(buf^)
        var hit_eof = False
        for _ in range(length * 10 + 64):
            if got_bit(bd, 127) < 0:
                hit_eof = True
                break
        assert_true(hit_eof)

    var ops = Ops()
    for _ in range(4):
        ops.push_lit(0, 0)
        ops.push_lit(1, 1)
        ops.push_lit(0x5A, 7)
        ops.push_lit(0xFF, 8)
        ops.push_lit(0xBEEF, 16)
        ops.push_signed(0, 1)
        ops.push_signed(-1, 1)
        ops.push_signed(7, 4)
        ops.push_signed(-8, 4)
        ops.push_signed(127, 7)
        ops.push_signed(-127, 7)
    var encoded = encode_bool_stream(ops)
    for _ in range(2):
        if len(encoded) > 1 and encoded[len(encoded) - 1] == 0:
            _ = encoded.pop()
    var bd = BoolDecoder.new(encoded^)
    for _ in range(4):
        assert_equal(bd.read_literal(0), 0)
        assert_equal(bd.read_literal(1), 1)
        assert_equal(bd.read_literal(7), 0x5A)
        assert_equal(bd.read_literal(8), 0xFF)
        assert_equal(bd.read_literal(16), 0xBEEF)
        assert_equal(bd.read_signed(1), 0)
        assert_equal(bd.read_signed(1), -1)
        assert_equal(bd.read_signed(4), 7)
        assert_equal(bd.read_signed(4), -8)
        assert_equal(bd.read_signed(7), 127)
        assert_equal(bd.read_signed(7), -127)


def clamp255(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def scalar_rgb(
    n: Int, w: Int, h: Int, yp: List[UInt8], up: List[UInt8], vp: List[UInt8], ys: Int, uvs: Int
) -> List[UInt8]:
    var out = List[UInt8]()
    for y in range(h):
        var yr = (y + 1) * ys + 1
        var uvr = ((y >> 1) + 1) * uvs + 1
        for x in range(w):
            var luma = (Int(yp[yr + x]) - 16) * 19077
            var u = Int(up[uvr + (x >> 1)]) - 128
            var v = Int(vp[uvr + (x >> 1)]) - 128
            out.append(UInt8(clamp255((luma + 26149 * v + 8192) >> 14)))
            out.append(UInt8(clamp255((luma - 6419 * u - 13320 * v + 8192) >> 14)))
            out.append(UInt8(clamp255((luma + 33050 * u + 8192) >> 14)))
            if n == 4:
                out.append(255)
    return out^


def planes_of(w: Int, h: Int, yp: List[UInt8], up: List[UInt8], vp: List[UInt8], ys: Int, uvs: Int) -> DecodedPlanes:
    var p = DecodedPlanes()
    p.width = w
    p.height = h
    p.y_plane = yp.copy()
    p.u_plane = up.copy()
    p.v_plane = vp.copy()
    p.y_stride = ys
    p.uv_stride = uvs
    return p^


def next_byte(mut seed: UInt64) -> UInt8:
    seed = seed * 6364136223846793005 + 1
    return UInt8((seed >> 33) & 255)


def check_dims(n: Int, w: Int, h: Int, mut seed: UInt64) raises:
    var ys = w + 5
    var uvs = (w + 1) // 2 + 3
    var yp = List[UInt8]()
    for _ in range((h + 2) * ys):
        yp.append(next_byte(seed))
    var up = List[UInt8]()
    for _ in range(((h + 1) // 2 + 2) * uvs):
        up.append(next_byte(seed))
    var vp = List[UInt8]()
    for _ in range(((h + 1) // 2 + 2) * uvs):
        vp.append(next_byte(seed))
    var exp = scalar_rgb(n, w, h, yp, up, vp, ys, uvs)
    var dst = List[UInt8](length=w * h * n, fill=0xAA)
    planes_of(w, h, yp, up, vp, ys, uvs).write_rgb(n, False, dst)
    assert_true(dst == exp)


def test_yuv420_to_rgb_matches_scalar_across_parities_extremes_and_wide_rows() raises:
    var seed: UInt64 = 0x123456789ABCDEF0
    var dims: List[List[Int]] = [
        [0, 0], [1, 1], [1, 2], [2, 1], [2, 2], [3, 3], [4, 4], [17, 19],
        [1023, 3], [1024, 3], [1025, 3], [1365, 3], [1367, 3],
    ]
    for d in dims:
        check_dims(3, d[0], d[1], seed)
        check_dims(4, d[0], d[1], seed)
    var vals: List[Int] = [0, 16, 128, 235, 240, 255]
    for yv in vals:
        for uv in vals:
            for vv in vals:
                var yp = List[UInt8](length=16, fill=UInt8(yv))
                var up = List[UInt8](length=9, fill=UInt8(uv))
                var vp = List[UInt8](length=9, fill=UInt8(vv))
                var exp3 = scalar_rgb(3, 3, 3, yp, up, vp, 4, 3)
                var got3 = List[UInt8](length=27, fill=0x55)
                planes_of(3, 3, yp, up, vp, 4, 3).write_rgb(3, False, got3)
                assert_true(got3 == exp3)
                var exp4 = scalar_rgb(4, 3, 3, yp, up, vp, 4, 3)
                var got4 = List[UInt8](length=36, fill=0x55)
                planes_of(3, 3, yp, up, vp, 4, 3).write_rgb(4, False, got4)
                assert_true(got4 == exp4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
