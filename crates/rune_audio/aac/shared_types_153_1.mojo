# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/codebooks.rs and ics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared AAC-LC types for the codebooks/ics import cycle (step 153.1).

Holds the types and functions that aac/codebooks.mojo and aac/ics.mojo both need: codebook selectors,
SubbandInfo and its scalefactor-band tables, Codebooks (fields, dequantization, symbol decoding), Lcg,
IcsInfo, TnsFilter, Tns, IcsFrame (fields), bands_for, tns_read, apply_joint_stereo and skip_fill_element.
The owning parts import from here and do not define these again.
"""

from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.imdct import FRAC_PI_2_F64, WIN_EIGHT_SHORT, pow43_f32, sin_cos_f64

comptime NUM_CODEBOOKS: Int = 12
comptime SCF_TREE_IDX: Int = 11
comptime POW43_LEN: Int = 8192
comptime ZERO_HCB: Int = 0
comptime RESERVED_HCB: Int = 12
comptime NOISE_HCB: Int = 13
comptime INTENSITY_HCB2: Int = 14
comptime INTENSITY_HCB: Int = 15

@fieldwise_init
struct SubbandInfo(Copyable, ImplicitlyCopyable):
    var min_rate: Int
    var long_tier: Int  # index into long band tables (see `swb_long`)
    var short_tier: Int  # index into short band tables (see `swb_short`)
    var tns_max_long: Int
    var tns_max_short: Int



def _tiers() -> List[SubbandInfo]:
    # (min_rate, long_tier, short_tier, tns_max_long, tns_max_short); tiers name the SWB tables.
    var t = List[SubbandInfo]()
    t.append(SubbandInfo(92017, 96, 64, 31, 9))
    t.append(SubbandInfo(75132, 96, 64, 31, 9))
    t.append(SubbandInfo(55426, 64, 64, 34, 10))
    t.append(SubbandInfo(46009, 48, 48, 40, 14))
    t.append(SubbandInfo(37566, 48, 48, 42, 14))
    t.append(SubbandInfo(27713, 32, 48, 51, 14))
    t.append(SubbandInfo(23004, 24, 24, 46, 14))
    t.append(SubbandInfo(18783, 24, 24, 46, 14))
    t.append(SubbandInfo(13856, 16, 16, 42, 14))
    t.append(SubbandInfo(11502, 16, 16, 42, 14))
    t.append(SubbandInfo(9391, 16, 16, 42, 14))
    t.append(SubbandInfo(0, 8, 8, 39, 14))
    return t^


def subband_info(sample_rate: Int) -> SubbandInfo:
    var tiers = _tiers()
    for tier in tiers:
        if sample_rate >= tier.min_rate:
            return tier.copy()
    return tiers[len(tiers) - 1].copy()


def swb_long(tier: Int) -> List[Int]:
    """Long scalefactor band boundaries for a tier name (96, 64, 48, 32, 24, 16, 8)."""
    if tier == 96:
        return swb_96k_long()
    if tier == 64:
        return swb_64k_long()
    if tier == 48:
        return swb_48k_long()
    if tier == 32:
        return swb_32k_long()
    if tier == 24:
        return swb_24k_long()
    if tier == 16:
        return swb_16k_long()
    return swb_8k_long()


def swb_short(tier: Int) -> List[Int]:
    """Short scalefactor band boundaries for a tier name (64, 48, 24, 16, 8)."""
    if tier == 64:
        return swb_64k_short()
    if tier == 48:
        return swb_48k_short()
    if tier == 24:
        return swb_24k_short()
    if tier == 16:
        return swb_16k_short()
    return swb_8k_short()


comptime MAX_WINDOWS: Int = 8
comptime MAX_SFBS: Int = 64
comptime TNS_MAX_FILTERS: Int = 3
comptime TNS_MAX_ORDER_LONG: Int = 12
comptime TNS_MAX_ORDER_SHORT: Int = 7
comptime PNS_SEED: Int = 0x1F2E_3D4C

struct Lcg(Copyable):
    var state: Int  # u32 value

    def __init__(out self):
        self.state = PNS_SEED

    def next_i32(mut self) -> Int:
        """Advances the u32 LCG and returns the value reinterpreted as i32."""
        self.state = (self.state * 1664525 + 1013904223) % 4294967296
        if self.state >= 2147483648:
            return self.state - 4294967296
        return self.state


def bands_for(info: IcsInfo, sb: SubbandInfo) -> List[Int]:
    if info.long_win:
        return swb_long(sb.long_tier)
    return swb_short(sb.short_tier)

struct IcsInfo(Copyable):
    var window_sequence: Int
    var window_shape: Int  # 0 sine, 1 kbd
    var scale_factor_grouping: List[Bool]  # MAX_WINDOWS - 1
    var group_start: List[Int]  # MAX_WINDOWS
    var window_groups: Int
    var num_windows: Int
    var max_sfb: Int
    var long_win: Bool

    def __init__(out self):
        self.window_sequence = 0
        self.window_shape = 0
        self.scale_factor_grouping = List[Bool]()
        for _ in range(MAX_WINDOWS - 1):
            self.scale_factor_grouping.append(False)
        self.group_start = List[Int]()
        for _ in range(MAX_WINDOWS):
            self.group_start.append(0)
        self.window_groups = 1
        self.num_windows = 1
        self.max_sfb = 0
        self.long_win = True

    def decode(mut self, mut br: AacBitReader, sb: SubbandInfo) raises:
        if br.read_bit() != 0:
            raise Error("InvalidData")
        self.window_sequence = br.read_bits(2)
        self.window_shape = 1 if br.read_bit() != 0 else 0
        for i in range(MAX_WINDOWS - 1):
            self.scale_factor_grouping[i] = False
        for i in range(MAX_WINDOWS):
            self.group_start[i] = 0
        self.window_groups = 1
        if self.window_sequence == WIN_EIGHT_SHORT:
            self.long_win = False
            self.num_windows = MAX_WINDOWS
            self.max_sfb = br.read_bits(4)
            if self.max_sfb >= len(swb_short(sb.short_tier)):
                raise Error("InvalidData")
            for i in range(MAX_WINDOWS - 1):
                var grouped = br.read_bit() != 0
                self.scale_factor_grouping[i] = grouped
                if not grouped:
                    self.group_start[self.window_groups] = i + 1
                    self.window_groups += 1
        else:
            self.long_win = True
            self.num_windows = 1
            self.max_sfb = br.read_bits(6)
            if self.max_sfb >= len(swb_long(sb.long_tier)):
                raise Error("InvalidData")
            if br.read_bit() != 0:
                raise Error("UnsupportedFormat")

    def group_bounds(self, group: Int) -> Tuple[Int, Int]:
        var start = self.group_start[group]
        var end: Int
        if group + 1 >= self.window_groups:
            end = self.num_windows
        else:
            end = self.group_start[group + 1]
        return (start, end)

@fieldwise_init
struct Codebooks(Copyable):
    var nodes: List[Int]  # 2 entries per node
    var roots: List[Int]  # NUM_CODEBOOKS
    var pow43: List[Float32]  # POW43_LEN
    var normal_scf: List[Float32]  # 256
    var intensity_scf: List[Float32]  # 256

def decode_symbol(cb: Codebooks, tree_idx: Int, mut br: AacBitReader) raises -> Int:
    var root = cb.roots[tree_idx]
    var rel = 0
    while True:
        var bit = 1 if br.read_bit() else 0
        var nxt = cb.nodes[(root + rel) * 2 + bit]
        if nxt < 0:
            return -nxt - 1
        rel = nxt


def dequant(cb: Codebooks, q: Int) -> Float32:
    """`sign(q) * |q|^(4/3)`."""
    if q == 0:
        return 0.0
    var mag = q if q >= 0 else -q
    var val: Float32
    if mag < len(cb.pow43):
        val = cb.pow43[mag]
    else:
        val = pow43_f32(mag)
    return -val if q < 0 else val

struct TnsFilter(Copyable):
    var length: Int
    var order: Int
    var direction: Bool
    var lpc: List[Float32]  # TNS_MAX_ORDER_LONG

    def __init__(out self):
        self.length = 0
        self.order = 0
        self.direction = False
        self.lpc = List[Float32]()
        for _ in range(TNS_MAX_ORDER_LONG):
            self.lpc.append(0.0)

    def read(mut self, mut br: AacBitReader, long_win: Bool, coef_res: Bool, max_order: Int) raises:
        self.length = br.read_bits(6 if long_win else 4)
        var order = br.read_bits(5 if long_win else 3)
        if order > max_order:
            raise Error("InvalidData")
        self.order = order
        if order == 0:
            return
        self.direction = br.read_bit() != 0
        var compress = br.read_bit()
        var bits = (4 if coef_res else 3) - compress
        var sign_mask = 1 << (bits - 1)
        var fac_base: Float64 = 8.0 if coef_res else 4.0
        var iqfac = (fac_base - 0.5) / FRAC_PI_2_F64
        var iqfac_m = (fac_base + 0.5) / FRAC_PI_2_F64
        var refl = List[Float64]()
        for _ in range(TNS_MAX_ORDER_LONG):
            refl.append(0.0)
        for slot in range(order):
            var raw = br.read_bits(bits)
            var signed = raw
            if (raw & sign_mask) != 0:
                signed = raw - (1 << bits)
            var c = Float64(signed)
            var angle: Float64
            if c >= 0.0:
                angle = c / iqfac
            else:
                angle = c / iqfac_m
            refl[slot] = sin_cos_f64(angle)[0]
        var a = List[Float64]()
        var b = List[Float64]()
        for _ in range(TNS_MAX_ORDER_LONG):
            a.append(0.0)
            b.append(0.0)
        for m in range(1, order + 1):
            for i in range(1, m):
                b[i - 1] = a[i - 1] + refl[m - 1] * a[m - i - 1]
            for i in range(m - 1):
                a[i] = b[i]
            a[m - 1] = refl[m - 1]
        for i in range(order):
            self.lpc[i] = Float32(a[i])


struct Tns(Copyable):
    var n_filt: List[Int]  # MAX_WINDOWS
    var filters: List[TnsFilter]  # MAX_WINDOWS * TNS_MAX_FILTERS

    def __init__(out self):
        self.n_filt = List[Int]()
        self.filters = List[TnsFilter]()
        for _ in range(MAX_WINDOWS):
            self.n_filt.append(0)
        for _ in range(MAX_WINDOWS * TNS_MAX_FILTERS):
            self.filters.append(TnsFilter())


def tns_read(mut br: AacBitReader, info: IcsInfo, mut tns: Tns) raises -> Bool:
    """Reads the TNS block. Returns False when TNS is absent (`tns` is then untouched)."""
    if br.read_bit() == 0:
        return False
    var max_order = TNS_MAX_ORDER_LONG if info.long_win else TNS_MAX_ORDER_SHORT
    for w in range(info.num_windows):
        var count = br.read_bits(2 if info.long_win else 1)
        tns.n_filt[w] = count
        var coef_res = False
        if count != 0:
            coef_res = br.read_bit() != 0
        for f in range(count):
            tns.filters[w * TNS_MAX_FILTERS + f].read(br, info.long_win, coef_res, max_order)
    return True


struct IcsFrame(Copyable):
    var info: IcsInfo
    var sfb_cb: List[Int]  # MAX_WINDOWS * MAX_SFBS
    var scales: List[Float32]  # MAX_WINDOWS * MAX_SFBS
    var has_tns: Bool
    var tns: Tns

    def __init__(out self):
        self.info = IcsInfo()
        self.sfb_cb = List[Int]()
        self.scales = List[Float32]()
        for _ in range(MAX_WINDOWS * MAX_SFBS):
            self.sfb_cb.append(0)
            self.scales.append(0.0)
        self.has_tns = False
        self.tns = Tns()
def apply_joint_stereo(
    ics0: IcsFrame,
    ics1: IcsFrame,
    sb: SubbandInfo,
    ms_mask_present: Int,
    ms_used: List[Bool],
    mut coeffs0: List[Float32],
    mut coeffs1: List[Float32],
):
    var bands = bands_for(ics0.info, sb)
    var g = 0
    for w in range(ics0.info.num_windows):
        if w > 0 and not ics0.info.scale_factor_grouping[w - 1]:
            g += 1
        var base = w * 128
        for sfb in range(ics0.info.max_sfb):
            var start = base + bands[sfb]
            var end = base + bands[sfb + 1]
            var idx = g * MAX_SFBS + sfb
            var cb0 = ics0.sfb_cb[idx]
            var cb1 = ics1.sfb_cb[idx]
            var ms_active = ms_mask_present == 2 or (ms_mask_present == 1 and ms_used[idx])
            if cb1 == INTENSITY_HCB or cb1 == INTENSITY_HCB2:
                var dir: Float32 = 1.0 if cb1 == INTENSITY_HCB else -1.0
                var sign = -dir if ms_active else dir
                var scale = sign * ics1.scales[idx]
                for i in range(start, end):
                    coeffs1[i] = scale * coeffs0[i]
            elif cb0 == NOISE_HCB and cb1 == NOISE_HCB and ms_active:
                var s0 = Float64(ics0.scales[idx])
                if s0 > 0.0:
                    var ratio = Float64(ics1.scales[idx]) / s0
                    for i in range(start, end):
                        coeffs1[i] = Float32(Float64(coeffs0[i]) * ratio)
            elif cb0 == NOISE_HCB or cb1 == NOISE_HCB:
                pass
            elif ms_active:
                for i in range(start, end):
                    var m = coeffs0[i]
                    var s = coeffs1[i]
                    var diff = m - s
                    coeffs0[i] = m + s
                    coeffs1[i] = diff


def skip_fill_element(mut br: AacBitReader) raises:
    var count = br.read_bits(4)
    if count == 15:
        count = count + br.read_bits(8) - 1
    if count > 0:
        var ext_type = br.read_bits(4)
        if ext_type == 0xD or ext_type == 0xE:
            raise Error("UnsupportedFormat")
        br.skip_bits(count * 8 - 4)
def swb_96k_long() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 36,
        40, 44, 48, 52, 56, 64, 72, 80, 88, 96,
        108, 120, 132, 144, 156, 172, 188, 212, 240, 276,
        320, 384, 448, 512, 576, 640, 704, 768, 832, 896,
        960, 1024,
    ]

def swb_64k_long() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 36,
        40, 44, 48, 52, 56, 64, 72, 80, 88, 100,
        112, 124, 140, 156, 172, 192, 216, 240, 268, 304,
        344, 384, 424, 464, 504, 544, 584, 624, 664, 704,
        744, 784, 824, 864, 904, 944, 984, 1024,
    ]

def swb_64k_short() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 32, 40, 48,
        64, 92, 128,
    ]

def swb_48k_long() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 36,
        40, 48, 56, 64, 72, 80, 88, 96, 108, 120,
        132, 144, 160, 176, 196, 216, 240, 264, 292, 320,
        352, 384, 416, 448, 480, 512, 544, 576, 608, 640,
        672, 704, 736, 768, 800, 832, 864, 896, 928, 1024,
    ]

def swb_48k_short() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 28, 36, 44, 56,
        68, 80, 96, 112, 128,
    ]

def swb_32k_long() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 36,
        40, 48, 56, 64, 72, 80, 88, 96, 108, 120,
        132, 144, 160, 176, 196, 216, 240, 264, 292, 320,
        352, 384, 416, 448, 480, 512, 544, 576, 608, 640,
        672, 704, 736, 768, 800, 832, 864, 896, 928, 960,
        992, 1024,
    ]

def swb_24k_long() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 36,
        40, 44, 52, 60, 68, 76, 84, 92, 100, 108,
        116, 124, 136, 148, 160, 172, 188, 204, 220, 240,
        260, 284, 308, 336, 364, 396, 432, 468, 508, 552,
        600, 652, 704, 768, 832, 896, 960, 1024,
    ]

def swb_24k_short() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 36, 44,
        52, 64, 76, 92, 108, 128,
    ]

def swb_16k_long() -> List[Int]:
    return [
        0, 8, 16, 24, 32, 40, 48, 56, 64, 72,
        80, 88, 100, 112, 124, 136, 148, 160, 172, 184,
        196, 212, 228, 244, 260, 280, 300, 320, 344, 368,
        396, 424, 456, 492, 532, 572, 616, 664, 716, 772,
        832, 896, 960, 1024,
    ]

def swb_16k_short() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 32, 40,
        48, 60, 72, 88, 108, 128,
    ]

def swb_8k_long() -> List[Int]:
    return [
        0, 12, 24, 36, 48, 60, 72, 84, 96, 108,
        120, 132, 144, 156, 172, 188, 204, 220, 236, 252,
        268, 288, 308, 328, 348, 372, 396, 420, 448, 476,
        508, 544, 580, 620, 664, 712, 764, 820, 880, 944,
        1024,
    ]

def swb_8k_short() -> List[Int]:
    return [
        0, 4, 8, 12, 16, 20, 24, 28, 36, 44,
        52, 60, 72, 88, 108, 128,
    ]
