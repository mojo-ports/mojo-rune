# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8/{mod,bool_dec,tree,pred,loop_filter,transform}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""VP8 (lossy, key frames only) decoder, bit-exact to the Rust port.

Deviations: arrays are flat `List[Int]`/`List[UInt8]`; the BoolDecoder owns a copy of its partition bytes;
`i16` coefficient storage is emulated by sign-wrapping on store; the const-generic `N`/`KEEP_ALPHA` YUV
converters are runtime parameters. Memory-limit checks mirror the Rust ones (same totals).
"""

from std.bit import count_leading_zeros

from rune_webp.webp_error import DecodeLimits
from rune_webp.webp_vp8_tables import (
    ac_qlookup,
    coeff_update_probs,
    dc_qlookup,
    default_coeff_probs,
    kf_bmode_probs,
)

comptime DC_PRED: Int = 0
comptime V_PRED: Int = 1
comptime H_PRED: Int = 2
comptime TM_PRED: Int = 3
comptime B_PRED: Int = 4

comptime B_DC_PRED: Int = 0
comptime B_TM_PRED: Int = 1
comptime B_VE_PRED: Int = 2
comptime B_HE_PRED: Int = 3
comptime B_LD_PRED: Int = 4
comptime B_RD_PRED: Int = 5
comptime B_VR_PRED: Int = 6
comptime B_VL_PRED: Int = 7
comptime B_HD_PRED: Int = 8
comptime B_HU_PRED: Int = 9

comptime MAX_PARTITIONS: Int = 8
comptime MAX_OVERREAD_BYTES: Int = 4
comptime C1: Int = 20091
comptime C2: Int = 35468
comptime YUV_BIAS: Int = 8192 - 16 * 19077


# ---------------------------------------------------------------- bool decoder


struct BoolDecoder(Copyable):
    var data: List[UInt8]
    var pos: Int
    var value: UInt64
    var range: Int
    var count: Int
    var overread: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.value = 0
        self.range = 255
        self.count = -8
        self.overread = 0

    @staticmethod
    def new(var data: List[UInt8]) raises -> BoolDecoder:
        if len(data) == 0:
            raise Error("UnexpectedEof")
        var d = BoolDecoder(data^)
        if len(d.data) >= 8:
            d.value = d.load_be(0)
            d.pos = 8
            d.count = 56
            return d^
        d.refill_slow()
        return d^

    @always_inline
    def load_be(self, p: Int) -> UInt64:
        var w: UInt64 = 0
        for i in range(8):
            w = (w << 8) | UInt64(self.data[p + i])
        return w

    @always_inline
    def refill(mut self) raises:
        if len(self.data) - self.pos >= 8:
            var valid_bits = self.count + 8
            var word = self.load_be(self.pos) & ~UInt64(0xFF)
            self.value |= word >> UInt64(valid_bits)
            self.pos += 7
            self.count += 56
        else:
            self.refill_slow()

    def refill_slow(mut self) raises:
        while self.count <= 48:
            if self.pos >= len(self.data):
                break
            var byte = self.data[self.pos]
            self.pos += 1
            var shift = 48 - self.count
            self.value |= UInt64(byte) << UInt64(shift)
            self.count += 8
        while self.count <= 0:
            self.overread += 1
            if self.overread > MAX_OVERREAD_BYTES:
                raise Error("UnexpectedEof")
            self.count += 8

    @always_inline
    def read_bit(mut self, prob: Int) raises -> Bool:
        var split = 1 + (((self.range - 1) * prob) >> 8)
        var big_split = UInt64(split) << 56
        var bit = False
        if self.value >= big_split:
            self.range -= split
            self.value -= big_split
            bit = True
        else:
            self.range = split
        var shift = Int(count_leading_zeros(UInt8(self.range)))
        self.range <<= shift
        self.value <<= UInt64(shift)
        self.count -= shift
        if self.count <= 0:
            self.refill()
        return bit

    @always_inline
    def read_flag(mut self) raises -> Bool:
        return self.read_bit(128)

    def read_literal(mut self, n: Int) raises -> Int:
        var val = 0
        for _ in range(n):
            val = (val << 1) | (1 if self.read_flag() else 0)
        return val

    def read_signed(mut self, n: Int) raises -> Int:
        var mag = self.read_literal(n)
        if self.read_flag():
            return -mag
        return mag

    def read_tree(mut self, tree: List[Int], probs: List[Int], probs_off: Int) raises -> Int:
        var i = 0
        while True:
            var bit = 1 if self.read_bit(probs[probs_off + (i >> 1)]) else 0
            var nxt = tree[i + bit]
            if nxt <= 0:
                return -nxt
            i = nxt


# ---------------------------------------------------------------- constants


def mb_segment_tree() -> List[Int]:
    return [2, 4, 0, -1, -2, -3]


def kf_ymode_tree() -> List[Int]:
    return [-B_PRED, 2, 4, 6, -DC_PRED, -V_PRED, -H_PRED, -TM_PRED]


def kf_ymode_probs() -> List[Int]:
    return [145, 156, 163, 128]


def uv_mode_tree() -> List[Int]:
    return [-DC_PRED, 2, -V_PRED, 4, -H_PRED, -TM_PRED]


def kf_uv_mode_probs() -> List[Int]:
    return [142, 114, 183]


def bmode_tree() -> List[Int]:
    return [
        -B_DC_PRED, 2,
        -B_TM_PRED, 4,
        -B_VE_PRED, 6,
        8, 12,
        -B_HE_PRED, 10,
        -B_RD_PRED, -B_VR_PRED,
        -B_LD_PRED, 14,
        -B_VL_PRED, 16,
        -B_HD_PRED, -B_HU_PRED,
    ]


def ymode_to_bmode(y_mode: Int) -> Int:
    if y_mode == V_PRED:
        return B_VE_PRED
    if y_mode == H_PRED:
        return B_HE_PRED
    if y_mode == TM_PRED:
        return B_TM_PRED
    return B_DC_PRED


def zigzag() -> List[Int]:
    return [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15]


def coeff_bands() -> List[Int]:
    return [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7]


def cat_base() -> List[Int]:
    return [5, 7, 11, 19, 35, 67]


def cat_probs_flat() -> List[Int]:
    """CAT_PROBS concatenated; starts are cat_probs_start()."""
    return [
        159,
        165, 145,
        173, 148, 140,
        176, 155, 140, 135,
        180, 157, 141, 134, 130,
        254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129,
    ]


def cat_probs_start() -> List[Int]:
    return [0, 1, 3, 6, 10, 15, 26]


struct Vp8Tables(Copyable):
    var segment_tree: List[Int]
    var ymode_tree: List[Int]
    var ymode_probs: List[Int]
    var uv_tree: List[Int]
    var uv_probs: List[Int]
    var bmode_tree: List[Int]
    var bmode_probs: List[Int]
    var update_probs: List[Int]
    var zigzag: List[Int]
    var bands: List[Int]
    var cat_base: List[Int]
    var cat_probs: List[Int]
    var cat_start: List[Int]

    def __init__(out self) raises:
        self.segment_tree = mb_segment_tree()
        self.ymode_tree = kf_ymode_tree()
        self.ymode_probs = kf_ymode_probs()
        self.uv_tree = uv_mode_tree()
        self.uv_probs = kf_uv_mode_probs()
        self.bmode_tree = bmode_tree()
        self.bmode_probs = kf_bmode_probs()
        self.update_probs = coeff_update_probs()
        self.zigzag = zigzag()
        self.bands = coeff_bands()
        self.cat_base = cat_base()
        self.cat_probs = cat_probs_flat()
        self.cat_start = cat_probs_start()


comptime PLANE_STRIDE: Int = 8 * 3 * 11


def decode_coeffs(
    mut td: BoolDecoder,
    t: Vp8Tables,
    probs: List[Int],
    plane: Int,
    first: Int,
    init_ctx: Int,
    dc_q: Int,
    ac_q: Int,
    mut coeffs: List[Int],
) raises -> Int:
    """Returns bit0 = any_nz, bit1 = has_ac."""
    var base = plane * PLANE_STRIDE
    var i = first
    var p = base + (t.bands[i] * 3 + init_ctx) * 11
    var any_nz = False
    var has_ac = False

    if not td.read_bit(probs[p]):
        return 0

    while True:
        while not td.read_bit(probs[p + 1]):
            i += 1
            if i == 16:
                return (1 if any_nz else 0) | (2 if has_ac else 0)
            p = base + (t.bands[i] * 3 + 0) * 11

        var mag: Int
        var next_ctx: Int
        if not td.read_bit(probs[p + 2]):
            mag = 1
            next_ctx = 1
        elif not td.read_bit(probs[p + 3]):
            next_ctx = 2
            if not td.read_bit(probs[p + 4]):
                mag = 2
            elif not td.read_bit(probs[p + 5]):
                mag = 3
            else:
                mag = 4
        else:
            var cat: Int
            if not td.read_bit(probs[p + 6]):
                cat = 1 if td.read_bit(probs[p + 7]) else 0
            elif not td.read_bit(probs[p + 8]):
                cat = 2 + (1 if td.read_bit(probs[p + 9]) else 0)
            else:
                cat = 4 + (1 if td.read_bit(probs[p + 10]) else 0)
            var extra = 0
            for k in range(t.cat_start[cat], t.cat_start[cat + 1]):
                extra = (extra << 1) | (1 if td.read_bit(t.cat_probs[k]) else 0)
            mag = t.cat_base[cat] + extra
            next_ctx = 2

        var val = mag
        if td.read_flag():
            val = -mag
        var quant = dc_q if i == 0 else ac_q
        var prod = (val * quant) & 0xFFFF
        if prod >= 32768:
            prod -= 65536
        coeffs[t.zigzag[i]] = prod
        any_nz = True
        if i > 0:
            has_ac = True
        i += 1
        if i == 16:
            break
        p = base + (t.bands[i] * 3 + next_ctx) * 11
        if not td.read_bit(probs[p]):
            break
    return (1 if any_nz else 0) | (2 if has_ac else 0)


# ---------------------------------------------------------------- prediction


@always_inline
def clamp255(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def predict_square(
    mut plane: List[UInt8],
    offset: Int,
    stride: Int,
    n: Int,
    mode: Int,
    has_above: Bool,
    has_left: Bool,
):
    if mode == DC_PRED:
        var dc = 128
        if has_above and has_left:
            var sum = n
            var above = offset - stride
            for c in range(n):
                sum += Int(plane[above + c])
            for r in range(n):
                sum += Int(plane[offset + r * stride - 1])
            dc = sum >> (5 if n == 16 else 4)
        elif has_above:
            var sum = n // 2
            var above = offset - stride
            for c in range(n):
                sum += Int(plane[above + c])
            dc = sum >> (4 if n == 16 else 3)
        elif has_left:
            var sum = n // 2
            for r in range(n):
                sum += Int(plane[offset + r * stride - 1])
            dc = sum >> (4 if n == 16 else 3)
        for r in range(n):
            var row = offset + r * stride
            for c in range(n):
                plane[row + c] = UInt8(dc)
    elif mode == V_PRED:
        var above = offset - stride
        for r in range(n):
            var row = offset + r * stride
            for c in range(n):
                plane[row + c] = plane[above + c]
    elif mode == H_PRED:
        for r in range(n):
            var row = offset + r * stride
            var left = plane[row - 1]
            for c in range(n):
                plane[row + c] = left
    elif mode == TM_PRED:
        var above = offset - stride
        var tl = Int(plane[above - 1])
        for r in range(n):
            var row = offset + r * stride
            var left = Int(plane[row - 1])
            for c in range(n):
                plane[row + c] = UInt8(clamp255(left + Int(plane[above + c]) - tl))


@always_inline
def avg2(x: Int, y: Int) -> Int:
    return (x + y + 1) >> 1


@always_inline
def avg3(x: Int, y: Int, z: Int) -> Int:
    return (x + 2 * y + z + 2) >> 2


def predict_4x4(
    mut plane: List[UInt8],
    offset: Int,
    stride: Int,
    mode: Int,
    ar0: Int,
    ar1: Int,
    ar2: Int,
    ar3: Int,
):
    var ab = offset - stride
    var p = Int(plane[ab - 1])
    var a: List[Int] = [
        Int(plane[ab]),
        Int(plane[ab + 1]),
        Int(plane[ab + 2]),
        Int(plane[ab + 3]),
        ar0,
        ar1,
        ar2,
        ar3,
    ]
    var l: List[Int] = [
        Int(plane[offset - 1]),
        Int(plane[offset + stride - 1]),
        Int(plane[offset + 2 * stride - 1]),
        Int(plane[offset + 3 * stride - 1]),
    ]
    var b = List[Int](length=16, fill=128)
    if mode == B_DC_PRED:
        var sum = a[0] + a[1] + a[2] + a[3] + l[0] + l[1] + l[2] + l[3] + 4
        for i in range(16):
            b[i] = sum >> 3
    elif mode == B_TM_PRED:
        for r in range(4):
            for c in range(4):
                b[r * 4 + c] = clamp255(l[r] + a[c] - p)
    elif mode == B_VE_PRED:
        var row: List[Int] = [
            avg3(p, a[0], a[1]),
            avg3(a[0], a[1], a[2]),
            avg3(a[1], a[2], a[3]),
            avg3(a[2], a[3], a[4]),
        ]
        for r in range(4):
            for c in range(4):
                b[r * 4 + c] = row[c]
    elif mode == B_HE_PRED:
        var col: List[Int] = [
            avg3(p, l[0], l[1]),
            avg3(l[0], l[1], l[2]),
            avg3(l[1], l[2], l[3]),
            avg3(l[2], l[3], l[3]),
        ]
        for r in range(4):
            for c in range(4):
                b[r * 4 + c] = col[r]
    elif mode == B_LD_PRED:
        var d: List[Int] = [
            avg3(a[0], a[1], a[2]),
            avg3(a[1], a[2], a[3]),
            avg3(a[2], a[3], a[4]),
            avg3(a[3], a[4], a[5]),
            avg3(a[4], a[5], a[6]),
            avg3(a[5], a[6], a[7]),
            avg3(a[6], a[7], a[7]),
        ]
        for r in range(4):
            for c in range(4):
                b[r * 4 + c] = d[r + c]
    elif mode == B_RD_PRED:
        var e: List[Int] = [l[3], l[2], l[1], l[0], p, a[0], a[1], a[2], a[3]]
        var d: List[Int] = [
            avg3(e[0], e[1], e[2]),
            avg3(e[1], e[2], e[3]),
            avg3(e[2], e[3], e[4]),
            avg3(e[3], e[4], e[5]),
            avg3(e[4], e[5], e[6]),
            avg3(e[5], e[6], e[7]),
            avg3(e[6], e[7], e[8]),
        ]
        for r in range(4):
            for c in range(4):
                b[r * 4 + c] = d[3 - r + c]
    elif mode == B_VR_PRED:
        var v0 = avg2(p, a[0])
        var v1 = avg2(a[0], a[1])
        var v2 = avg2(a[1], a[2])
        var v3 = avg2(a[2], a[3])
        var w0 = avg3(l[0], p, a[0])
        var w1 = avg3(p, a[0], a[1])
        var w2 = avg3(a[0], a[1], a[2])
        var w3 = avg3(a[1], a[2], a[3])
        b = [
            v0, v1, v2, v3,
            w0, w1, w2, w3,
            avg3(l[1], l[0], p), v0, v1, v2,
            avg3(l[2], l[1], l[0]), w0, w1, w2,
        ]
    elif mode == B_VL_PRED:
        var v0 = avg2(a[0], a[1])
        var v1 = avg2(a[1], a[2])
        var v2 = avg2(a[2], a[3])
        var v3 = avg2(a[3], a[4])
        var w0 = avg3(a[0], a[1], a[2])
        var w1 = avg3(a[1], a[2], a[3])
        var w2 = avg3(a[2], a[3], a[4])
        var w3 = avg3(a[3], a[4], a[5])
        b = [
            v0, v1, v2, v3,
            w0, w1, w2, w3,
            v1, v2, v3, avg3(a[4], a[5], a[6]),
            w1, w2, w3, avg3(a[5], a[6], a[7]),
        ]
    elif mode == B_HD_PRED:
        var h0 = avg2(l[0], p)
        var h1 = avg2(l[1], l[0])
        var h2 = avg2(l[2], l[1])
        var h3 = avg2(l[3], l[2])
        var g0 = avg3(l[0], p, a[0])
        var g1 = avg3(l[1], l[0], p)
        var g2 = avg3(l[2], l[1], l[0])
        var g3 = avg3(l[3], l[2], l[1])
        b = [
            h0, g0, avg3(p, a[0], a[1]), avg3(a[0], a[1], a[2]),
            h1, g1, h0, g0,
            h2, g2, h1, g1,
            h3, g3, h2, g2,
        ]
    elif mode == B_HU_PRED:
        var h0 = avg2(l[0], l[1])
        var h1 = avg2(l[1], l[2])
        var h2 = avg2(l[2], l[3])
        var g0 = avg3(l[0], l[1], l[2])
        var g1 = avg3(l[1], l[2], l[3])
        var g2 = avg3(l[2], l[3], l[3])
        b = [
            h0, g0, h1, g1,
            h1, g1, h2, g2,
            h2, g2, l[3], l[3],
            l[3], l[3], l[3], l[3],
        ]
    for r in range(4):
        var dst = offset + r * stride
        for c in range(4):
            plane[dst + c] = UInt8(b[r * 4 + c])


# ---------------------------------------------------------------- loop filter


struct LoopFilterHeader(Copyable):
    var simple: Bool
    var level: Int
    var sharpness: Int
    var delta_enabled: Bool
    var ref_deltas: List[Int]
    var mode_deltas: List[Int]

    def __init__(out self):
        self.simple = False
        self.level = 0
        self.sharpness = 0
        self.delta_enabled = False
        self.ref_deltas = List[Int](length=4, fill=0)
        self.mode_deltas = List[Int](length=4, fill=0)


@always_inline
def pack_mb_lf(level: Int, filter_inner: Bool) -> UInt8:
    return UInt8((level & 0x3F) | ((1 if filter_inner else 0) << 6))


@always_inline
def clamp_i8(v: Int) -> Int:
    if v < -128:
        return -128
    if v > 127:
        return 127
    return v


@always_inline
def s2u(v: Int) -> UInt8:
    return UInt8(clamp_i8(v) + 128)


@always_inline
def u2s(v: UInt8) -> Int:
    return Int(v) - 128


@always_inline
def abs_i(v: Int) -> Int:
    if v < 0:
        return -v
    return v


@always_inline
def common_adjust(use_outer_taps: Bool, p1: UInt8, mut p0: UInt8, mut q0: UInt8, q1: UInt8) -> Int:
    var sp1 = u2s(p1)
    var sp0 = u2s(p0)
    var sq0 = u2s(q0)
    var sq1 = u2s(q1)
    var outer = 0
    if use_outer_taps:
        outer = clamp_i8(sp1 - sq1)
    var a = clamp_i8(outer + 3 * (sq0 - sp0))
    var b = clamp_i8(a + 3) >> 3
    var a2 = clamp_i8(a + 4) >> 3
    q0 = s2u(sq0 - a2)
    p0 = s2u(sp0 + b)
    return a2


@always_inline
def filter_yes(
    il: Int, el: Int, p3: Int, p2: Int, p1: Int, p0: Int, q0: Int, q1: Int, q2: Int, q3: Int
) -> Bool:
    return (
        abs_i(p0 - q0) * 2 + abs_i(p1 - q1) // 2 <= el
        and abs_i(p3 - p2) <= il
        and abs_i(p2 - p1) <= il
        and abs_i(p1 - p0) <= il
        and abs_i(q3 - q2) <= il
        and abs_i(q2 - q1) <= il
        and abs_i(q1 - q0) <= il
    )


def filter_mb_segment(
    mut plane: List[UInt8], base: Int, step: Int, il: Int, el: Int, hev_t: Int
):
    var i_p3 = base - 4 * step
    var i_p2 = base - 3 * step
    var i_p1 = base - 2 * step
    var i_p0 = base - step
    var i_q0 = base
    var i_q1 = base + step
    var i_q2 = base + 2 * step
    var i_q3 = base + 3 * step
    var p3 = u2s(plane[i_p3])
    var p2 = u2s(plane[i_p2])
    var p1 = u2s(plane[i_p1])
    var p0 = u2s(plane[i_p0])
    var q0 = u2s(plane[i_q0])
    var q1 = u2s(plane[i_q1])
    var q2 = u2s(plane[i_q2])
    var q3 = u2s(plane[i_q3])
    if not filter_yes(il, el, p3, p2, p1, p0, q0, q1, q2, q3):
        return
    if abs_i(p1 - p0) > hev_t or abs_i(q1 - q0) > hev_t:
        var up0 = plane[i_p0]
        var uq0 = plane[i_q0]
        _ = common_adjust(True, plane[i_p1], up0, uq0, plane[i_q1])
        plane[i_p0] = up0
        plane[i_q0] = uq0
    else:
        var w = clamp_i8(clamp_i8(p1 - q1) + 3 * (q0 - p0))
        var a0 = clamp_i8((27 * w + 63) >> 7)
        var a1 = clamp_i8((18 * w + 63) >> 7)
        var a2 = clamp_i8((9 * w + 63) >> 7)
        plane[i_q0] = s2u(q0 - a0)
        plane[i_p0] = s2u(p0 + a0)
        plane[i_q1] = s2u(q1 - a1)
        plane[i_p1] = s2u(p1 + a1)
        plane[i_q2] = s2u(q2 - a2)
        plane[i_p2] = s2u(p2 + a2)


def filter_sb_segment(
    mut plane: List[UInt8], base: Int, step: Int, il: Int, el: Int, hev_t: Int
):
    var i_p3 = base - 4 * step
    var i_p2 = base - 3 * step
    var i_p1 = base - 2 * step
    var i_p0 = base - step
    var i_q0 = base
    var i_q1 = base + step
    var i_q2 = base + 2 * step
    var i_q3 = base + 3 * step
    var p3 = u2s(plane[i_p3])
    var p2 = u2s(plane[i_p2])
    var p1 = u2s(plane[i_p1])
    var p0 = u2s(plane[i_p0])
    var q0 = u2s(plane[i_q0])
    var q1 = u2s(plane[i_q1])
    var q2 = u2s(plane[i_q2])
    var q3 = u2s(plane[i_q3])
    if not filter_yes(il, el, p3, p2, p1, p0, q0, q1, q2, q3):
        return
    var hv = abs_i(p1 - p0) > hev_t or abs_i(q1 - q0) > hev_t
    var up0 = plane[i_p0]
    var uq0 = plane[i_q0]
    var a = (common_adjust(hv, plane[i_p1], up0, uq0, plane[i_q1]) + 1) >> 1
    plane[i_p0] = up0
    plane[i_q0] = uq0
    if not hv:
        plane[i_q1] = s2u(q1 - a)
        plane[i_p1] = s2u(p1 + a)


def filter_simple_segment(mut plane: List[UInt8], base: Int, step: Int, limit: Int):
    var i_p1 = base - 2 * step
    var i_p0 = base - step
    var i_q0 = base
    var i_q1 = base + step
    var p0 = Int(plane[i_p0])
    var q0 = Int(plane[i_q0])
    var p1 = Int(plane[i_p1])
    var q1 = Int(plane[i_q1])
    if abs_i(p0 - q0) * 2 + abs_i(p1 - q1) // 2 <= limit:
        var up0 = plane[i_p0]
        var uq0 = plane[i_q0]
        _ = common_adjust(True, plane[i_p1], up0, uq0, plane[i_q1])
        plane[i_p0] = up0
        plane[i_q0] = uq0


def apply_loop_filter(
    hdr: LoopFilterHeader,
    mb_lf: List[UInt8],
    mb_w: Int,
    mb_h: Int,
    mut y_plane: List[UInt8],
    y_stride: Int,
    mut u_plane: List[UInt8],
    mut v_plane: List[UInt8],
    uv_stride: Int,
):
    var sharp = hdr.sharpness
    for mb_y in range(mb_h):
        for mb_x in range(mb_w):
            var packed = Int(mb_lf[mb_y * mb_w + mb_x])
            var lvl = packed & 0x3F
            if lvl == 0:
                continue
            var filter_inner = (packed & 0x40) != 0
            var il = lvl
            if sharp > 0:
                il >>= 2 if sharp > 4 else 1
                if il > 9 - sharp:
                    il = 9 - sharp
            if il < 1:
                il = 1
            var mb_lim = (lvl + 2) * 2 + il
            var b_lim = lvl * 2 + il

            var y_off = (mb_y * 16 + 1) * y_stride + (mb_x * 16 + 1)
            if hdr.simple:
                if mb_x > 0:
                    for i in range(16):
                        filter_simple_segment(y_plane, y_off + i * y_stride, 1, mb_lim)
                if filter_inner:
                    for e in range(1, 4):
                        var edge = e * 4
                        for i in range(16):
                            filter_simple_segment(y_plane, y_off + edge + i * y_stride, 1, b_lim)
                if mb_y > 0:
                    for i in range(16):
                        filter_simple_segment(y_plane, y_off + i, y_stride, mb_lim)
                if filter_inner:
                    for e in range(1, 4):
                        var edge = e * 4
                        for i in range(16):
                            filter_simple_segment(y_plane, y_off + edge * y_stride + i, y_stride, b_lim)
                continue

            var hev_t = 0
            if lvl >= 40:
                hev_t = 2
            elif lvl >= 15:
                hev_t = 1
            var uv_off = (mb_y * 8 + 1) * uv_stride + (mb_x * 8 + 1)

            if mb_x > 0:
                for i in range(16):
                    filter_mb_segment(y_plane, y_off + i * y_stride, 1, il, mb_lim, hev_t)
                for i in range(8):
                    filter_mb_segment(u_plane, uv_off + i * uv_stride, 1, il, mb_lim, hev_t)
                    filter_mb_segment(v_plane, uv_off + i * uv_stride, 1, il, mb_lim, hev_t)
            if filter_inner:
                for e in range(1, 4):
                    var edge = e * 4
                    for i in range(16):
                        filter_sb_segment(y_plane, y_off + edge + i * y_stride, 1, il, b_lim, hev_t)
                for i in range(8):
                    filter_sb_segment(u_plane, uv_off + 4 + i * uv_stride, 1, il, b_lim, hev_t)
                    filter_sb_segment(v_plane, uv_off + 4 + i * uv_stride, 1, il, b_lim, hev_t)
            if mb_y > 0:
                for i in range(16):
                    filter_mb_segment(y_plane, y_off + i, y_stride, il, mb_lim, hev_t)
                for i in range(8):
                    filter_mb_segment(u_plane, uv_off + i, uv_stride, il, mb_lim, hev_t)
                    filter_mb_segment(v_plane, uv_off + i, uv_stride, il, mb_lim, hev_t)
            if filter_inner:
                for e in range(1, 4):
                    var edge = e * 4
                    for i in range(16):
                        filter_sb_segment(y_plane, y_off + edge * y_stride + i, y_stride, il, b_lim, hev_t)
                for i in range(8):
                    filter_sb_segment(u_plane, uv_off + 4 * uv_stride + i, uv_stride, il, b_lim, hev_t)
                    filter_sb_segment(v_plane, uv_off + 4 * uv_stride + i, uv_stride, il, b_lim, hev_t)


# ---------------------------------------------------------------- transforms


@fieldwise_init
struct QuantFactors(Copyable, ImplicitlyCopyable):
    var y_dc: Int
    var y_ac: Int
    var y2_dc: Int
    var y2_ac: Int
    var uv_dc: Int
    var uv_ac: Int

    @staticmethod
    def from_indices(
        dcq: List[Int],
        acq: List[Int],
        base_q: Int,
        y_dc_delta: Int,
        y2_dc_delta: Int,
        y2_ac_delta: Int,
        uv_dc_delta: Int,
        uv_ac_delta: Int,
    ) -> QuantFactors:
        var y2_ac = (acq[qclamp(base_q + y2_ac_delta)] * 155) // 100
        if y2_ac < 8:
            y2_ac = 8
        var uv_dc = dcq[qclamp(base_q + uv_dc_delta)]
        if uv_dc > 132:
            uv_dc = 132
        return QuantFactors(
            dcq[qclamp(base_q + y_dc_delta)],
            acq[qclamp(base_q)],
            dcq[qclamp(base_q + y2_dc_delta)] * 2,
            y2_ac,
            uv_dc,
            acq[qclamp(base_q + uv_ac_delta)],
        )


@always_inline
def qclamp(q: Int) -> Int:
    if q < 0:
        return 0
    if q > 127:
        return 127
    return q


def inverse_wht4x4(input: List[Int]) -> List[Int]:
    var tmp = List[Int](length=16, fill=0)
    for i in range(4):
        var i0 = input[i]
        var i4 = input[i + 4]
        var i8 = input[i + 8]
        var i12 = input[i + 12]
        var a1 = i0 + i12
        var b1 = i4 + i8
        var c1 = i4 - i8
        var d1 = i0 - i12
        tmp[i] = a1 + b1
        tmp[i + 4] = c1 + d1
        tmp[i + 8] = a1 - b1
        tmp[i + 12] = d1 - c1
    var out = List[Int](length=16, fill=0)
    for r in range(4):
        var base = r * 4
        var a1 = tmp[base] + tmp[base + 3]
        var b1 = tmp[base + 1] + tmp[base + 2]
        var c1 = tmp[base + 1] - tmp[base + 2]
        var d1 = tmp[base] - tmp[base + 3]
        out[base] = wrap16((a1 + b1 + 3) >> 3)
        out[base + 1] = wrap16((c1 + d1 + 3) >> 3)
        out[base + 2] = wrap16((a1 - b1 + 3) >> 3)
        out[base + 3] = wrap16((d1 - c1 + 3) >> 3)
    return out^


@always_inline
def wrap16(v: Int) -> Int:
    var x = v & 0xFFFF
    if x >= 32768:
        return x - 65536
    return x


def idct4x4_add_dc(dc: Int, mut dst: List[UInt8], offset: Int, stride: Int):
    if dc == 0:
        return
    var delta = (dc + 4) >> 3
    for r in range(4):
        var row = offset + r * stride
        for c in range(4):
            dst[row + c] = UInt8(clamp255(Int(dst[row + c]) + delta))


def idct4x4_add(input: List[Int], mut dst: List[UInt8], offset: Int, stride: Int):
    var tmp = List[Int](length=16, fill=0)
    for i in range(4):
        var i0 = input[i]
        var i4 = input[i + 4]
        var i8 = input[i + 8]
        var i12 = input[i + 12]
        var a1 = i0 + i8
        var b1 = i0 - i8
        var c1 = ((i4 * C2) >> 16) - (i12 + ((i12 * C1) >> 16))
        var d1 = (i4 + ((i4 * C1) >> 16)) + ((i12 * C2) >> 16)
        tmp[i] = a1 + d1
        tmp[i + 4] = b1 + c1
        tmp[i + 8] = b1 - c1
        tmp[i + 12] = a1 - d1
    for r in range(4):
        var base = r * 4
        var t0 = tmp[base]
        var t1 = tmp[base + 1]
        var t2 = tmp[base + 2]
        var t3 = tmp[base + 3]
        var a1 = t0 + t2
        var b1 = t0 - t2
        var c1 = ((t1 * C2) >> 16) - (t3 + ((t3 * C1) >> 16))
        var d1 = (t1 + ((t1 * C1) >> 16)) + ((t3 * C2) >> 16)
        var row = offset + r * stride
        dst[row] = UInt8(clamp255(Int(dst[row]) + ((a1 + d1 + 4) >> 3)))
        dst[row + 1] = UInt8(clamp255(Int(dst[row + 1]) + ((b1 + c1 + 4) >> 3)))
        dst[row + 2] = UInt8(clamp255(Int(dst[row + 2]) + ((b1 - c1 + 4) >> 3)))
        dst[row + 3] = UInt8(clamp255(Int(dst[row + 3]) + ((a1 - d1 + 4) >> 3)))


# ---------------------------------------------------------------- header


@fieldwise_init
struct Vp8Header(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int
    var first_part_size: Int


def parse_header(data: List[UInt8], limits: DecodeLimits) raises -> Vp8Header:
    if len(data) < 10:
        raise Error("UnexpectedEof")
    var tag = Int(data[0]) | (Int(data[1]) << 8) | (Int(data[2]) << 16)
    if (tag & 1) != 0:
        raise Error("UnsupportedFormat")
    var version = (tag >> 1) & 7
    if version > 3:
        raise Error("UnsupportedFormat")
    if ((tag >> 4) & 1) == 0:
        raise Error("UnsupportedFormat")
    var first_part_size = tag >> 5
    if data[3] != 0x9D or data[4] != 0x01 or data[5] != 0x2A:
        raise Error("InvalidHeader")
    var width = (Int(data[6]) | (Int(data[7]) << 8)) & 0x3FFF
    var height = (Int(data[8]) | (Int(data[9]) << 8)) & 0x3FFF
    _ = limits.check_dimensions(width, height)
    var part_end = 10 + first_part_size
    if first_part_size == 0 or part_end > len(data):
        raise Error("UnexpectedEof")
    return Vp8Header(width, height, first_part_size)


struct SegmentHeader(Copyable):
    var enabled: Bool
    var update_map: Bool
    var abs_mode: Bool
    var quant: List[Int]
    var lf: List[Int]
    var tree_probs: List[Int]

    def __init__(out self):
        self.enabled = False
        self.update_map = False
        self.abs_mode = True
        self.quant = List[Int](length=4, fill=0)
        self.lf = List[Int](length=4, fill=0)
        self.tree_probs = List[Int](length=3, fill=255)


def parse_segmentation(mut bd: BoolDecoder) raises -> SegmentHeader:
    var seg = SegmentHeader()
    seg.enabled = bd.read_flag()
    if not seg.enabled:
        return seg^
    seg.update_map = bd.read_flag()
    var update_data = bd.read_flag()
    if update_data:
        seg.abs_mode = bd.read_flag()
        for i in range(4):
            if bd.read_flag():
                seg.quant[i] = bd.read_signed(7)
        for i in range(4):
            if bd.read_flag():
                seg.lf[i] = bd.read_signed(6)
    if seg.update_map:
        for i in range(3):
            seg.tree_probs[i] = bd.read_literal(8) if bd.read_flag() else 255
    return seg^


def parse_loop_filter(mut bd: BoolDecoder) raises -> LoopFilterHeader:
    var lf = LoopFilterHeader()
    lf.simple = bd.read_flag()
    lf.level = bd.read_literal(6)
    lf.sharpness = bd.read_literal(3)
    lf.delta_enabled = bd.read_flag()
    if lf.delta_enabled and bd.read_flag():
        for i in range(4):
            if bd.read_flag():
                lf.ref_deltas[i] = bd.read_signed(6)
        for i in range(4):
            if bd.read_flag():
                lf.mode_deltas[i] = bd.read_signed(6)
    return lf^


def read_opt_delta_q(mut bd: BoolDecoder) raises -> Int:
    if bd.read_flag():
        return bd.read_signed(4)
    return 0


def compute_mb_lf_level(lf: LoopFilterHeader, seg: SegmentHeader, seg_id: Int, y_mode: Int) -> Int:
    if lf.level == 0:
        return 0
    var lvl = lf.level
    if seg.enabled:
        if seg.abs_mode:
            lvl = seg.lf[seg_id]
        else:
            lvl = lvl + seg.lf[seg_id]
    if lvl < 0:
        lvl = 0
    if lvl > 63:
        lvl = 63
    if lf.delta_enabled:
        lvl += lf.ref_deltas[0]
        if y_mode == B_PRED:
            lvl += lf.mode_deltas[0]
        if lvl < 0:
            lvl = 0
        if lvl > 63:
            lvl = 63
    return lvl


# ---------------------------------------------------------------- macroblocks


struct DecodedPlanes(Copyable):
    var width: Int
    var height: Int
    var y_plane: List[UInt8]
    var u_plane: List[UInt8]
    var v_plane: List[UInt8]
    var y_stride: Int
    var uv_stride: Int

    def __init__(out self):
        self.width = 0
        self.height = 0
        self.y_plane = List[UInt8]()
        self.u_plane = List[UInt8]()
        self.v_plane = List[UInt8]()
        self.y_stride = 0
        self.uv_stride = 0

    def write_rgb(self, n: Int, keep_alpha: Bool, mut dst: List[UInt8]):
        """yuv420 -> RGB(A); `n` is 3 or 4; `keep_alpha` leaves byte 3 untouched."""
        var width = self.width
        var height = self.height
        if width == 0 or height == 0:
            return
        for y in range(height):
            var yrow = (y + 1) * self.y_stride + 1
            var uvrow = ((y >> 1) + 1) * self.uv_stride + 1
            for x in range(width):
                var u = Int(self.u_plane[uvrow + (x >> 1)]) - 128
                var v = Int(self.v_plane[uvrow + (x >> 1)]) - 128
                var r_v = YUV_BIAS + 26149 * v
                var g_uv = YUV_BIAS - 6419 * u - 13320 * v
                var b_u = YUV_BIAS + 33050 * u
                var luma = Int(self.y_plane[yrow + x]) * 19077
                var o = (y * width + x) * n
                dst[o] = UInt8(clamp255((luma + r_v) >> 14))
                dst[o + 1] = UInt8(clamp255((luma + g_uv) >> 14))
                dst[o + 2] = UInt8(clamp255((luma + b_u) >> 14))
                if n == 4 and not keep_alpha:
                    dst[o + 3] = 255


def init_borders(mut plane: List[UInt8], stride: Int, rows: Int):
    for i in range(stride):
        plane[i] = 127
    for r in range(1, rows):
        plane[r * stride] = 129


struct NzCtx(Copyable):
    var above_y: List[Int]
    var above_u: List[Int]
    var above_v: List[Int]
    var above_y2: List[Int]
    var left_y: List[Int]
    var left_u: List[Int]
    var left_v: List[Int]
    var left_y2: Int

    def __init__(out self, mb_w: Int):
        self.above_y = List[Int](length=mb_w * 4, fill=0)
        self.above_u = List[Int](length=mb_w * 2, fill=0)
        self.above_v = List[Int](length=mb_w * 2, fill=0)
        self.above_y2 = List[Int](length=mb_w, fill=0)
        self.left_y = List[Int](length=4, fill=0)
        self.left_u = List[Int](length=2, fill=0)
        self.left_v = List[Int](length=2, fill=0)
        self.left_y2 = 0

    def reset_left(mut self):
        for i in range(4):
            self.left_y[i] = 0
        for i in range(2):
            self.left_u[i] = 0
            self.left_v[i] = 0
        self.left_y2 = 0


@always_inline
def subblock_above_right_base(
    y_stride: Int, mb_x: Int, mb_y: Int, sx: Int, sb_off: Int
) -> Int:
    if sx == 3:
        return mb_y * 16 * y_stride + (mb_x + 1) * 16 + 1
    return sb_off - y_stride + 4


def predict_subblock(
    mut y_plane: List[UInt8],
    y_stride: Int,
    mb_x: Int,
    mb_y: Int,
    sx: Int,
    sb_off: Int,
    mode: Int,
):
    var base = subblock_above_right_base(y_stride, mb_x, mb_y, sx, sb_off)
    predict_4x4(
        y_plane,
        sb_off,
        y_stride,
        mode,
        Int(y_plane[base]),
        Int(y_plane[base + 1]),
        Int(y_plane[base + 2]),
        Int(y_plane[base + 3]),
    )


def predict_only_mb(
    mut y_plane: List[UInt8],
    y_stride: Int,
    mut u_plane: List[UInt8],
    mut v_plane: List[UInt8],
    uv_stride: Int,
    mb_x: Int,
    mb_y: Int,
    y_mode: Int,
    b_modes: List[Int],
    uv_mode: Int,
):
    var y_off = (mb_y * 16 + 1) * y_stride + (mb_x * 16 + 1)
    var has_above = mb_y > 0
    var has_left = mb_x > 0
    if y_mode == B_PRED:
        for sy in range(4):
            for sx in range(4):
                var sb_off = y_off + sy * 4 * y_stride + sx * 4
                predict_subblock(y_plane, y_stride, mb_x, mb_y, sx, sb_off, b_modes[sy * 4 + sx])
    else:
        predict_square(y_plane, y_off, y_stride, 16, y_mode, has_above, has_left)
    var uv_off = (mb_y * 8 + 1) * uv_stride + (mb_x * 8 + 1)
    predict_square(u_plane, uv_off, uv_stride, 8, uv_mode, has_above, has_left)
    predict_square(v_plane, uv_off, uv_stride, 8, uv_mode, has_above, has_left)


def decode_chroma_plane(
    mut td: BoolDecoder,
    t: Vp8Tables,
    probs: List[Int],
    q: QuantFactors,
    mut above_nz: List[Int],
    above_off: Int,
    mut left_nz: List[Int],
    mut plane: List[UInt8],
    offset: Int,
    stride: Int,
) raises -> Bool:
    var any_nz = False
    for sy in range(2):
        for sx in range(2):
            var coeffs = List[Int](length=16, fill=0)
            var init_ctx = above_nz[above_off + sx] + left_nz[sy]
            var res = decode_coeffs(td, t, probs, 2, 0, init_ctx, q.uv_dc, q.uv_ac, coeffs)
            var nz = (res & 1) != 0
            var has_ac = (res & 2) != 0
            above_nz[above_off + sx] = 1 if nz else 0
            left_nz[sy] = 1 if nz else 0
            any_nz = any_nz or nz
            var sb_off = offset + sy * 4 * stride + sx * 4
            if has_ac:
                idct4x4_add(coeffs, plane, sb_off, stride)
            elif nz:
                idct4x4_add_dc(coeffs[0], plane, sb_off, stride)
    return any_nz


def decode_and_reconstruct_mb(
    mut td: BoolDecoder,
    t: Vp8Tables,
    probs: List[Int],
    q: QuantFactors,
    y_mode: Int,
    b_modes: List[Int],
    uv_mode: Int,
    mb_x: Int,
    mb_y: Int,
    mut nz: NzCtx,
    mut y_plane: List[UInt8],
    y_stride: Int,
    mut u_plane: List[UInt8],
    mut v_plane: List[UInt8],
    uv_stride: Int,
) raises -> Bool:
    var any_nz = False
    var y_off = (mb_y * 16 + 1) * y_stride + (mb_x * 16 + 1)
    var has_above = mb_y > 0
    var has_left = mb_x > 0

    if y_mode == B_PRED:
        for sy in range(4):
            for sx in range(4):
                var coeffs = List[Int](length=16, fill=0)
                var init_ctx = nz.above_y[mb_x * 4 + sx] + nz.left_y[sy]
                var res = decode_coeffs(td, t, probs, 3, 0, init_ctx, q.y_dc, q.y_ac, coeffs)
                var f_nz = (res & 1) != 0
                var has_ac = (res & 2) != 0
                nz.above_y[mb_x * 4 + sx] = 1 if f_nz else 0
                nz.left_y[sy] = 1 if f_nz else 0
                any_nz = any_nz or f_nz
                var sb_off = y_off + sy * 4 * y_stride + sx * 4
                predict_subblock(y_plane, y_stride, mb_x, mb_y, sx, sb_off, b_modes[sy * 4 + sx])
                if has_ac:
                    idct4x4_add(coeffs, y_plane, sb_off, y_stride)
                elif f_nz:
                    idct4x4_add_dc(coeffs[0], y_plane, sb_off, y_stride)
    else:
        var y2_in = List[Int](length=16, fill=0)
        var y2_ctx = nz.above_y2[mb_x] + nz.left_y2
        var res2 = decode_coeffs(td, t, probs, 1, 0, y2_ctx, q.y2_dc, q.y2_ac, y2_in)
        var y2_nz = (res2 & 1) != 0
        nz.above_y2[mb_x] = 1 if y2_nz else 0
        nz.left_y2 = 1 if y2_nz else 0
        any_nz = any_nz or y2_nz
        var y2_dc = List[Int](length=16, fill=0)
        if y2_nz:
            y2_dc = inverse_wht4x4(y2_in)

        predict_square(y_plane, y_off, y_stride, 16, y_mode, has_above, has_left)
        for sy in range(4):
            for sx in range(4):
                var coeffs = List[Int](length=16, fill=0)
                coeffs[0] = y2_dc[sy * 4 + sx]
                var init_ctx = nz.above_y[mb_x * 4 + sx] + nz.left_y[sy]
                var res = decode_coeffs(td, t, probs, 0, 1, init_ctx, q.y_dc, q.y_ac, coeffs)
                var f_nz = (res & 1) != 0
                var has_ac = (res & 2) != 0
                nz.above_y[mb_x * 4 + sx] = 1 if f_nz else 0
                nz.left_y[sy] = 1 if f_nz else 0
                any_nz = any_nz or f_nz
                var sb_off = y_off + sy * 4 * y_stride + sx * 4
                if has_ac:
                    idct4x4_add(coeffs, y_plane, sb_off, y_stride)
                elif coeffs[0] != 0:
                    idct4x4_add_dc(coeffs[0], y_plane, sb_off, y_stride)

    var uv_off = (mb_y * 8 + 1) * uv_stride + (mb_x * 8 + 1)
    predict_square(u_plane, uv_off, uv_stride, 8, uv_mode, has_above, has_left)
    if decode_chroma_plane(td, t, probs, q, nz.above_u, mb_x * 2, nz.left_u, u_plane, uv_off, uv_stride):
        any_nz = True
    predict_square(v_plane, uv_off, uv_stride, 8, uv_mode, has_above, has_left)
    if decode_chroma_plane(td, t, probs, q, nz.above_v, mb_x * 2, nz.left_v, v_plane, uv_off, uv_stride):
        any_nz = True
    return any_nz


def decode_planes(data: List[UInt8], limits: DecodeLimits) raises -> DecodedPlanes:
    var hdr = parse_header(data, limits)
    var part0_end = 10 + hdr.first_part_size
    var t = Vp8Tables()
    var bd0 = BoolDecoder.new(sub_bytes(data, 10, part0_end))

    var color_space = bd0.read_flag()
    _ = bd0.read_flag()  # clamp_type
    if color_space:
        raise Error("UnsupportedFormat")

    var seg = parse_segmentation(bd0)
    var lf = parse_loop_filter(bd0)

    var log2_parts = bd0.read_literal(2)
    var num_parts = 1 << log2_parts
    var cursor = part0_end + (num_parts - 1) * 3
    if cursor > len(data):
        raise Error("UnexpectedEof")
    var part_start = List[Int](length=MAX_PARTITIONS, fill=0)
    var part_end = List[Int](length=MAX_PARTITIONS, fill=0)
    for i in range(num_parts):
        if i + 1 == num_parts:
            part_start[i] = cursor
            part_end[i] = len(data)
        else:
            var sz_off = part0_end + i * 3
            var sz = Int(data[sz_off]) | (Int(data[sz_off + 1]) << 8) | (Int(data[sz_off + 2]) << 16)
            var nxt = cursor + sz
            if nxt > len(data):
                raise Error("UnexpectedEof")
            part_start[i] = cursor
            part_end[i] = nxt
            cursor = nxt

    var y_ac_qi = bd0.read_literal(7)
    var y_dc_delta = read_opt_delta_q(bd0)
    var y2_dc_delta = read_opt_delta_q(bd0)
    var y2_ac_delta = read_opt_delta_q(bd0)
    var uv_dc_delta = read_opt_delta_q(bd0)
    var uv_ac_delta = read_opt_delta_q(bd0)

    var dcq = dc_qlookup()
    var acq = ac_qlookup()
    var quants = List[QuantFactors]()
    for s in range(4):
        var base_q = y_ac_qi
        if seg.enabled:
            if seg.abs_mode:
                base_q = seg.quant[s]
            else:
                base_q = y_ac_qi + seg.quant[s]
        quants.append(
            QuantFactors.from_indices(
                dcq, acq, base_q, y_dc_delta, y2_dc_delta, y2_ac_delta, uv_dc_delta, uv_ac_delta
            )
        )

    _ = bd0.read_flag()  # refresh_entropy

    var probs = default_coeff_probs()
    for plane in range(4):
        for band in range(8):
            for ctx in range(3):
                for node in range(11):
                    var idx = ((plane * 8 + band) * 3 + ctx) * 11 + node
                    if bd0.read_bit(t.update_probs[idx]):
                        probs[idx] = bd0.read_literal(8)

    var mb_no_skip_coeff = bd0.read_flag()
    var prob_skip_false = 0
    if mb_no_skip_coeff:
        prob_skip_false = bd0.read_literal(8)

    var w = hdr.width
    var h = hdr.height
    var mb_w = (w + 15) // 16
    var mb_h = (h + 15) // 16

    var part_decoders = List[BoolDecoder]()
    var part_valid = List[Bool](length=MAX_PARTITIONS, fill=False)
    for i in range(num_parts):
        var d = List[UInt8]()
        if i < mb_h:
            d = sub_bytes(data, part_start[i], part_end[i])
        if i < mb_h and len(d) == 0:
            if not mb_no_skip_coeff:
                raise Error("UnexpectedEof")
            part_decoders.append(BoolDecoder(List[UInt8]()))
        elif i < mb_h:
            part_decoders.append(BoolDecoder.new(d^))
            part_valid[i] = True
        else:
            part_decoders.append(BoolDecoder(List[UInt8]()))

    var y_stride = mb_w * 16 + 5
    var y_rows = mb_h * 16 + 1
    var uv_stride = mb_w * 8 + 1
    var uv_rows = mb_h * 8 + 1
    var y_len = y_stride * y_rows
    var uv_len = uv_stride * uv_rows
    var mb_count = mb_w * mb_h
    var total_plane_bytes = y_len + uv_len * 2 + mb_count + mb_w * 13
    _ = limits.check_bytes(total_plane_bytes)

    var y_plane = List[UInt8](length=y_len, fill=0)
    var u_plane = List[UInt8](length=uv_len, fill=0)
    var v_plane = List[UInt8](length=uv_len, fill=0)
    init_borders(y_plane, y_stride, y_rows)
    init_borders(u_plane, uv_stride, uv_rows)
    init_borders(v_plane, uv_stride, uv_rows)

    var mb_lf = List[UInt8](length=mb_count, fill=0)
    var above_bmodes = List[Int](length=mb_w * 4, fill=B_DC_PRED)
    var nz = NzCtx(mb_w)

    var part_mask = num_parts - 1
    var any_lf = False

    for mb_y in range(mb_h):
        var top_border_row = mb_y * 16
        if mb_y > 0:
            var right_edge = y_plane[top_border_row * y_stride + mb_w * 16]
            var ext_start = top_border_row * y_stride + mb_w * 16 + 1
            for k in range(4):
                y_plane[ext_start + k] = right_edge

        var left_bmodes = List[Int](length=4, fill=B_DC_PRED)
        nz.reset_left()

        for mb_x in range(mb_w):
            var seg_id = 0
            if seg.enabled and seg.update_map:
                seg_id = bd0.read_tree(t.segment_tree, seg.tree_probs, 0)
            var skip_coeff = False
            if mb_no_skip_coeff:
                skip_coeff = bd0.read_bit(prob_skip_false)
            var y_mode = bd0.read_tree(t.ymode_tree, t.ymode_probs, 0)
            var b_modes = List[Int](length=16, fill=B_DC_PRED)
            if y_mode == B_PRED:
                for sy in range(4):
                    for sx in range(4):
                        var above_m = above_bmodes[mb_x * 4 + sx]
                        var left_m = left_bmodes[sy]
                        var bm = bd0.read_tree(t.bmode_tree, t.bmode_probs, (above_m * 10 + left_m) * 9)
                        b_modes[sy * 4 + sx] = bm
                        above_bmodes[mb_x * 4 + sx] = bm
                        left_bmodes[sy] = bm
            else:
                var mapped = ymode_to_bmode(y_mode)
                for k in range(4):
                    above_bmodes[mb_x * 4 + k] = mapped
                    left_bmodes[k] = mapped
            var uv_mode = bd0.read_tree(t.uv_tree, t.uv_probs, 0)

            var q = quants[seg_id]
            var has_nz = False
            if skip_coeff:
                for k in range(4):
                    nz.above_y[mb_x * 4 + k] = 0
                    nz.left_y[k] = 0
                for k in range(2):
                    nz.above_u[mb_x * 2 + k] = 0
                    nz.left_u[k] = 0
                    nz.above_v[mb_x * 2 + k] = 0
                    nz.left_v[k] = 0
                if y_mode != B_PRED:
                    nz.above_y2[mb_x] = 0
                    nz.left_y2 = 0
                predict_only_mb(
                    y_plane, y_stride, u_plane, v_plane, uv_stride, mb_x, mb_y, y_mode, b_modes, uv_mode
                )
            else:
                var pi = mb_y & part_mask
                if not part_valid[pi]:
                    raise Error("UnexpectedEof")
                has_nz = decode_and_reconstruct_mb(
                    part_decoders[pi],
                    t,
                    probs,
                    q,
                    y_mode,
                    b_modes,
                    uv_mode,
                    mb_x,
                    mb_y,
                    nz,
                    y_plane,
                    y_stride,
                    u_plane,
                    v_plane,
                    uv_stride,
                )

            var lvl = compute_mb_lf_level(lf, seg, seg_id, y_mode)
            if lvl > 0:
                any_lf = True
            mb_lf[mb_y * mb_w + mb_x] = pack_mb_lf(lvl, has_nz or y_mode == B_PRED)

    if any_lf:
        apply_loop_filter(lf, mb_lf, mb_w, mb_h, y_plane, y_stride, u_plane, v_plane, uv_stride)

    var out = DecodedPlanes()
    out.width = w
    out.height = h
    out.y_plane = y_plane^
    out.u_plane = u_plane^
    out.v_plane = v_plane^
    out.y_stride = y_stride
    out.uv_stride = uv_stride
    return out^


def sub_bytes(data: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](length=end - start, fill=0)
    for i in range(end - start):
        out[i] = data[start + i]
    return out^


def decode_rgba8_alloc(data: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var hdr = parse_header(data, limits)
    var n = limits.check_image_bytes(hdr.width, hdr.height, 4)
    var planes = decode_planes(data, limits)
    var dst = List[UInt8](length=n, fill=0)
    planes.write_rgb(4, False, dst)
    return dst^


def decode_rgb8_alloc(data: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var hdr = parse_header(data, limits)
    var n = limits.check_image_bytes(hdr.width, hdr.height, 3)
    var planes = decode_planes(data, limits)
    var dst = List[UInt8](length=n, fill=0)
    planes.write_rgb(3, False, dst)
    return dst^
