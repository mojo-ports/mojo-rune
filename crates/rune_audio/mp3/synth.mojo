# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/synth.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Short-block reordering, alias reduction, hybrid IMDCT (36-point and 12-point) with overlap-add,
frequency inversion, and the 32-band polyphase synthesis filterbank.

Operation order follows synth.rs exactly (f32 and f64 steps, no fused multiply-add). The constant
tables at the end are generated from synth.rs literals by a script; `Mp3Tables` bakes the windows
once per decoder (the Rust crate bakes them at compile time, with the same arithmetic).
"""

from rune_audio.mp3.header import FrameHeader
from rune_audio.mp3.types import BlockKind, GranuleChannel, sfb_mixed_switch, short_or_mixed_bands

comptime FRAC_1_SQRT_2_F32: Float32 = 0.7071067811865476
comptime FRAC_1_SQRT_2_F64: Float64 = 0.7071067811865476
comptime DCT9_S3_2: Float64 = 0.8660254037844386
comptime DCT9_C2: Float64 = 0.766044443118978
comptime DCT9_C2_MINUS_C4: Float64 = 0.5923962654520476
comptime DCT9_C1_PLUS_C2: Float64 = 1.7057370639048863
comptime DCT9_C1_18: Float64 = 0.984807753012208
comptime DCT9_C5_18: Float64 = 0.6427876096865394
comptime DCT9_C7_18: Float64 = 0.3420201433256688




@fieldwise_init
struct Mp3Tables(Copyable):
    """Constant and baked tables used by the synthesis (see synth.rs statics)."""

    var cos72: List[Float32]
    var sin_odd72: List[Float64]
    var sec36: List[Float64]
    var dct32_sec: List[Float64]
    var dct16_sec: List[Float64]
    var dct8_sec: List[Float64]
    var dct4_sec: List[Float64]
    var aa_cs: List[Float32]
    var aa_ca: List[Float32]
    var window_d: List[Float32]
    var win_long: List[Float64]
    var win_start: List[Float64]
    var win_stop: List[Float64]
    var win_short: List[Float32]


def cos_pi_72(tabs: Mp3Tables, m: Int) -> Float32:
    """`cos(pi * m / 72)` from the 37-entry table, with symmetry (`m.rem_euclid(144)`)."""
    var k = m % 144
    if k < 0:
        k += 144
    if k > 72:
        k = 144 - k
    if k > 36:
        return -tabs.cos72[72 - k]
    return tabs.cos72[k]


def _build_window_d() -> List[Float32]:
    var half = window_half_q16_table()
    var out = List[Float32]()
    for i in range(512):
        var idx = i if i <= 256 else 512 - i
        var sign = Float32(-1.0) if ((i >> 6) & 1) != 0 else Float32(1.0)
        out.append(Float32(half[idx]) * sign * (Float32(1.0) / Float32(65536.0)))
    return out^


def _bake(mut w: List[Float64], sin_odd: List[Float64]):
    for n in range(9):
        var sec_hi = 0.5 / sin_odd[n]
        var sec_lo = 0.5 / sin_odd[17 - n]
        w[8 - n] = w[8 - n] * sec_hi
        w[9 + n] = w[9 + n] * sec_hi
        w[26 - n] = w[26 - n] * sec_lo
        w[27 + n] = w[27 + n] * sec_lo


def _zeros64(n: Int) -> List[Float64]:
    var out = List[Float64]()
    for _ in range(n):
        out.append(0.0)
    return out^


def build_tables() -> Mp3Tables:
    var sin_odd = sin_odd_72_table()
    var win_long = _zeros64(36)
    for i in range(18):
        win_long[i] = sin_odd[i]
        win_long[35 - i] = sin_odd[i]
    var win_start = _zeros64(36)
    for i in range(18):
        win_start[i] = sin_odd[i]
    for i in range(18, 24):
        win_start[i] = 1.0
    for j in range(6):
        win_start[24 + j] = sin_odd[16 - 3 * j]
    var win_stop = _zeros64(36)
    for j in range(6):
        win_stop[6 + j] = sin_odd[3 * j + 1]
    for i in range(12, 18):
        win_stop[i] = 1.0
    for i in range(18, 36):
        win_stop[i] = sin_odd[35 - i]
    var cos72 = cos72_table()
    var tabs_partial_cos = cos72.copy()
    var win_short = List[Float32]()
    for i in range(12):
        win_short.append(_cos_from(tabs_partial_cos, 36 - 3 * (2 * i + 1)))
    var sec36 = sec36_table()
    _bake(win_long, sin_odd)
    _bake(win_start, sin_odd)
    _bake(win_stop, sin_odd)
    return Mp3Tables(
        cos72^,
        sin_odd^,
        sec36^,
        dct32_sec_table(),
        dct16_sec_table(),
        dct8_sec_table(),
        dct4_sec_table(),
        aa_cs_table(),
        aa_ca_table(),
        _build_window_d(),
        win_long^,
        win_start^,
        win_stop^,
        win_short^,
    )


def _cos_from(cos72: List[Float32], m: Int) -> Float32:
    var k = m % 144
    if k < 0:
        k += 144
    if k > 72:
        k = 144 - k
    if k > 36:
        return -cos72[72 - k]
    return cos72[k]


@fieldwise_init
struct PolyphaseState(Copyable):
    var v: List[Float32]  # 16 * 64
    var front: Int


def new_polyphase_state() -> PolyphaseState:
    var v = List[Float32]()
    for _ in range(16 * 64):
        v.append(0.0)
    return PolyphaseState(v^, 0)


def reorder(header: FrameHeader, mut ch: GranuleChannel, mut buf: List[Float32]):
    var is_mixed = ch.block_type == BlockKind.ShortMixed
    if ch.block_type != BlockKind.Short and not is_mixed:
        return
    var bl = short_or_mixed_bands(header.sample_rate_idx, is_mixed)
    var all_bands = bl[0].copy()
    var ln = bl[1]
    var sw = sfb_mixed_switch(header.sample_rate_idx) if is_mixed else 0
    var bands = List[Int]()
    for i in range(sw, ln):
        bands.append(all_bands[i])
    var tmp = List[Float32]()
    for _ in range(576):
        tmp.append(0.0)
    var start = bands[0]
    var dst = start
    var k = 0
    while k + 3 < len(bands):
        var s0 = bands[k]
        var s1 = bands[k + 1]
        var s2 = bands[k + 2]
        if s0 >= ch.rzero:
            break
        var width = s1 - s0
        for j in range(width):
            tmp[dst] = buf[s0 + j]
            tmp[dst + 1] = buf[s1 + j]
            tmp[dst + 2] = buf[s2 + j]
            dst += 3
        k += 3
    for i in range(start, dst):
        buf[i] = tmp[i]
    if dst > ch.rzero:
        ch.rzero = dst


def antialias(tabs: Mp3Tables, mut ch: GranuleChannel, mut samples: List[Float32]):
    var sb_limit: Int
    if ch.block_type == BlockKind.Short:
        return
    elif ch.block_type == BlockKind.ShortMixed:
        sb_limit = 2
    else:
        sb_limit = 32
    var sb_rzero = ch.rzero // 18
    var lim = sb_limit
    if sb_rzero + 2 < lim:
        lim = sb_rzero + 2
    if lim > 32:
        lim = 32
    var aa_end = 18 * lim
    if aa_end > ch.rzero:
        ch.rzero = aa_end
    var sb = 18
    while sb < aa_end:
        for i in range(8):
            var li = sb - 1 - i
            var ui = sb + i
            var lo = samples[li]
            var hi = samples[ui]
            samples[li] = lo * tabs.aa_cs[i] - hi * tabs.aa_ca[i]
            samples[ui] = hi * tabs.aa_cs[i] + lo * tabs.aa_ca[i]
        sb += 18


def dct3_9(a: List[Float64]) -> List[Float64]:
    var t_e = a[0] + 0.5 * a[6]
    var pe1 = a[0] - a[6] + 0.5 * (a[2] - a[4] - a[8])
    var m0 = a[2] + a[4]
    var m1 = a[2] + a[8]
    var t1 = DCT9_C2 * (m0 + m1)
    var r0 = t1 - DCT9_C2_MINUS_C4 * m1
    var r2 = t1 - DCT9_C1_PLUS_C2 * m0
    var pe0 = t_e + r0
    var pe2 = t_e + r2
    var pe3 = t_e - (r0 + r2)
    var s3 = DCT9_S3_2 * a[3]
    var po1 = DCT9_S3_2 * (a[1] - a[5] - a[7])
    var n0 = a[1] + a[5]
    var n1 = a[1] + a[7]
    var u1 = DCT9_C5_18 * (a[5] - a[7])
    var q0 = u1 + DCT9_C1_18 * n1
    var q3 = u1 + DCT9_C7_18 * n0
    var q2 = q0 - q3
    var po0 = q0 + s3
    var po2 = q2 - s3
    var po3 = q3 - s3
    var out = List[Float64]()
    out.append(pe0 + po0)
    out.append(pe1 + po1)
    out.append(pe2 + po2)
    out.append(pe3 + po3)
    out.append(a[0] - a[2] + a[4] - a[6] + a[8])
    out.append(pe3 - po3)
    out.append(pe2 - po2)
    out.append(pe1 - po1)
    out.append(pe0 - po0)
    return out^


def imdct36_window(
    tabs: Mp3Tables,
    mut sub: List[Float32],
    base: Int,
    win_sec: List[Float64],
    mut overlap: List[Float32],
    ov: Int,
):
    var u = List[Float64]()
    for _ in range(18):
        u.append(0.0)
    var prev = Float64(sub[base])
    u[0] = prev
    for k in range(1, 18):
        var cur = Float64(sub[base + k])
        u[k] = prev + cur
        prev = cur
    var e = dct3_9([u[0], u[2], u[4], u[6], u[8], u[10], u[12], u[14], u[16]])
    var w = dct3_9([
        u[1],
        u[1] + u[3],
        u[3] + u[5],
        u[5] + u[7],
        u[7] + u[9],
        u[9] + u[11],
        u[11] + u[13],
        u[13] + u[15],
        u[15] + u[17],
    ])
    for n in range(9):
        var en = e[n]
        var on = w[n] * tabs.sec36[n]
        var zm = en - on
        var zn = 0.0 - (en + on)
        var lo = 8 - n
        var hi = 9 + n
        sub[base + lo] = Float32(Float64(overlap[ov + lo]) + zm * win_sec[lo])
        sub[base + hi] = Float32(Float64(overlap[ov + hi]) - zm * win_sec[hi])
        overlap[ov + lo] = Float32(zn * win_sec[26 - n])
        overlap[ov + hi] = Float32(zn * win_sec[27 + n])


def imdct12_window(
    tabs: Mp3Tables, mut sub: List[Float32], base: Int, mut overlap: List[Float32], ov: Int
):
    var tmp = List[Float32]()
    for _ in range(36):
        tmp.append(0.0)
    for w in range(3):
        var y = List[Float32]()
        for _ in range(12):
            y.append(0.0)
        for i in range(6):
            var p = i + 3
            var f = 3 * (2 * p + 7)
            var sum = Float32(0.0)
            for k in range(6):
                sum = sum + sub[base + 3 * k + w] * cos_pi_72(tabs, f * (2 * k + 1))
            y[p] = sum
        for j in range(3):
            y[2 - j] = -y[3 + j]
            y[9 + j] = y[8 - j]
        for i in range(12):
            tmp[6 + 6 * w + i] = tmp[6 + 6 * w + i] + y[i] * tabs.win_short[i]
    for i in range(18):
        sub[base + i] = tmp[i] + overlap[ov + i]
        overlap[ov + i] = tmp[i + 18]


def hybrid_synthesis(
    tabs: Mp3Tables,
    ch: GranuleChannel,
    mut overlap: List[Float32],
    mut samples: List[Float32],
):
    var sb_limit = (ch.rzero + 17) // 18
    if sb_limit > 32:
        sb_limit = 32
    var sb_split: Int
    if ch.block_type == BlockKind.Short:
        sb_split = 0
    elif ch.block_type == BlockKind.ShortMixed:
        sb_split = 2
    else:
        sb_split = 32
    var long_win = tabs.win_long.copy()
    if ch.block_type == BlockKind.Start:
        long_win = tabs.win_start.copy()
    elif ch.block_type == BlockKind.End:
        long_win = tabs.win_stop.copy()
    for sb in range(32):
        var base = sb * 18
        if sb >= sb_limit:
            for i in range(18):
                samples[base + i] = overlap[base + i]
                overlap[base + i] = 0.0
        elif sb < sb_split:
            imdct36_window(tabs, samples, base, long_win, overlap, base)
        else:
            imdct12_window(tabs, samples, base, overlap, base)
    for sb in range(1, 32, 2):
        var base = sb * 18
        for i in range(1, 18, 2):
            samples[base + i] = -samples[base + i]


def dct_split(x: List[Float64], sec: List[Float64]) -> Tuple[List[Float64], List[Float64]]:
    var n = len(x)
    var h = len(sec)
    var even = List[Float64]()
    var odd = List[Float64]()
    for k in range(h):
        var a = x[k]
        var b = x[n - 1 - k]
        even.append(a + b)
        odd.append((a - b) * sec[k])
    return (even^, odd^)


def dct_merge(e: List[Float64], o: List[Float64]) -> List[Float64]:
    var h = len(e)
    var out = List[Float64]()
    for _ in range(2 * h):
        out.append(0.0)
    for m in range(h):
        out[2 * m] = e[m]
        if m + 1 < h:
            out[2 * m + 1] = o[m] + o[m + 1]
        else:
            out[2 * m + 1] = o[m]
    return out^


def dct2(x: List[Float64]) -> List[Float64]:
    var out = List[Float64]()
    out.append(x[0] + x[1])
    out.append((x[0] - x[1]) * FRAC_1_SQRT_2_F64)
    return out^


def dct4(tabs: Mp3Tables, x: List[Float64]) -> List[Float64]:
    var s = dct_split(x, tabs.dct4_sec)
    return dct_merge(dct2(s[0]), dct2(s[1]))


def dct8(tabs: Mp3Tables, x: List[Float64]) -> List[Float64]:
    var s = dct_split(x, tabs.dct8_sec)
    return dct_merge(dct4(tabs, s[0]), dct4(tabs, s[1]))


def dct16(tabs: Mp3Tables, x: List[Float64]) -> List[Float64]:
    var s = dct_split(x, tabs.dct16_sec)
    return dct_merge(dct8(tabs, s[0]), dct8(tabs, s[1]))


def dct32(tabs: Mp3Tables, s: List[Float64]) -> List[Float32]:
    var sp = dct_split(s, tabs.dct32_sec)
    var d = dct_merge(dct16(tabs, sp[0]), dct16(tabs, sp[1]))
    var out = List[Float32]()
    for i in range(32):
        out.append(Float32(d[i]))
    return out^


def polyphase_synthesis(
    tabs: Mp3Tables,
    mut state: PolyphaseState,
    subbands: List[Float32],
    mut pcm: List[Float32],
):
    for b in range(18):
        var s = List[Float64]()
        for k in range(32):
            s.append(Float64(subbands[k * 18 + b]))
        var d = dct32(tabs, s)
        var front = state.front
        var vb = front * 64
        for i in range(1, 16):
            state.v[vb + i] = d[16 + i]
            state.v[vb + 32 - i] = -d[16 + i]
            state.v[vb + 48 - i] = -d[i]
            state.v[vb + 48 + i] = -d[i]
        state.v[vb + 0] = d[16]
        state.v[vb + 16] = 0.0
        state.v[vb + 32] = -d[16]
        state.v[vb + 48] = -d[0]
        for i in range(32):
            pcm[b * 32 + i] = 0.0
        for j in range(8):
            var r0 = ((front + 2 * j) & 15) * 64
            var r1 = ((front + 2 * j + 1) & 15) * 64
            var wk = j * 64
            for i in range(32):
                var a = state.v[r0 + i] * tabs.window_d[wk + i]
                var c = state.v[r1 + 32 + i] * tabs.window_d[wk + 32 + i]
                pcm[b * 32 + i] = pcm[b * 32 + i] + (a + c)
        state.front = (front + 15) & 15


# ---- generated constant tables (from synth.rs literals) ----
def cos72_table() -> List[Float32]:
    return [
            1.0, 0.99904823, 0.9961947, 0.9914449, 0.9848077, 0.976296, 0.9659258, 0.95371693,
            0.9396926, 0.9238795, 0.9063078, 0.8870108, 0.8660254, 0.8433914, 0.81915206, 0.7933533,
            0.76604444, 0.7372773, Float32(0.7071067811865476), 0.6755902, 0.64278764, 0.6087614, 0.57357645, 0.53729963,
            0.5, 0.4617486, 0.42261827, 0.38268343, 0.34202015, 0.3007058, 0.25881904, 0.21643962,
            0.17364818, 0.13052619, 0.087155744, 0.043619387, 0.0,
        ]

def dct32_sec_table() -> List[Float64]:
    return [
            0.5006029982351963, 0.5054709598975436, 0.5154473099226246, 0.5310425910897841, 0.5531038960344445, 0.5829349682061339, 0.6225041230356648, 0.6748083414550057,
            0.7445362710022986, 0.8393496454155268, 0.9725682378619608, 1.1694399334328847, 1.4841646163141662, 2.057781009953411, 3.407608418468719, 10.190008123548033,
        ]

def dct16_sec_table() -> List[Float64]:
    return [
            0.5024192861881557, 0.5224986149396889, 0.5669440348163577, 0.6468217833599901, 0.7881546234512502, 1.060677685990347, 1.7224470982383342, 5.101148618689155,
        ]

def dct8_sec_table() -> List[Float64]:
    return [
            0.5097955791041592, 0.6013448869350453, 0.8999762231364156, 2.5629154477415055,
        ]

def dct4_sec_table() -> List[Float64]:
    return [
            0.541196100146197, 1.3065629648763764,
        ]

def sin_odd_72_table() -> List[Float64]:
    return [
            0.043619387365336, 0.13052619222005157, 0.21643961393810288, 0.3007057995042731, 0.3826834323650898, 0.46174861323503386, 0.5372996083468239, 0.6087614290087205,
            0.6755902076156602, 0.737277336810124, 0.7933533402912352, 0.8433914458128856, 0.8870108331782217, 0.9238795325112867, 0.9537169507482269, 0.9762960071199334,
            0.9914448613738104, 0.9990482215818578,
        ]

def sec36_table() -> List[Float64]:
    return [
            0.5019099187716737, 0.5176380902050415, 0.5516889594812459, 0.610387294380728, 0.7071067811865476, 0.8717233978105489, 1.1831007915762493, 1.931851652578135,
            5.73685662283493,
        ]

def aa_cs_table() -> List[Float32]:
    return [
            0.8574929, 0.881742, 0.94962865, 0.9833146, 0.9955178, 0.9991606, 0.9998992, 0.99999315,
        ]

def aa_ca_table() -> List[Float32]:
    return [
            -0.51449573, -0.47173196, -0.31337744, -0.1819132, -0.09457419, -0.040965583, -0.014198569, -0.0036999746,
        ]

def window_half_q16_table() -> List[Int]:
    return [
            0, -1, -1, -1, -1, -1, -1, -2,
            -2, -2, -2, -3, -3, -4, -4, -5,
            -5, -6, -7, -7, -8, -9, -10, -11,
            -13, -14, -16, -17, -19, -21, -24, -26,
            -29, -31, -35, -38, -41, -45, -49, -53,
            -58, -63, -68, -73, -79, -85, -91, -97,
            -104, -111, -117, -125, -132, -139, -147, -154,
            -161, -169, -176, -183, -190, -196, -202, -208,
            -213, -218, -222, -225, -227, -228, -228, -227,
            -224, -221, -215, -208, -200, -189, -177, -163,
            -146, -127, -106, -83, -57, -29, 2, 36,
            72, 111, 153, 197, 244, 294, 347, 401,
            459, 519, 581, 645, 711, 779, 848, 919,
            991, 1064, 1137, 1210, 1283, 1356, 1428, 1498,
            1567, 1634, 1698, 1759, 1817, 1870, 1919, 1962,
            2001, 2032, 2057, 2075, 2085, 2087, 2080, 2063,
            2037, 2000, 1952, 1893, 1822, 1739, 1644, 1535,
            1414, 1280, 1131, 970, 794, 605, 402, 185,
            -45, -288, -545, -814, -1095, -1388, -1692, -2006,
            -2330, -2663, -3004, -3351, -3705, -4063, -4425, -4788,
            -5153, -5517, -5879, -6237, -6589, -6935, -7271, -7597,
            -7910, -8209, -8491, -8755, -8998, -9219, -9416, -9585,
            -9727, -9838, -9916, -9959, -9966, -9935, -9863, -9750,
            -9592, -9389, -9139, -8840, -8492, -8092, -7640, -7134,
            -6574, -5959, -5288, -4561, -3776, -2935, -2037, -1082,
            -70, 998, 2122, 3300, 4533, 5818, 7154, 8540,
            9975, 11455, 12980, 14548, 16155, 17799, 19478, 21189,
            22929, 24694, 26482, 28289, 30112, 31947, 33791, 35640,
            37489, 39336, 41176, 43006, 44821, 46617, 48390, 50137,
            51853, 53534, 55178, 56778, 58333, 59838, 61289, 62684,
            64019, 65290, 66494, 67629, 68692, 69679, 70590, 71420,
            72169, 72835, 73415, 73908, 74313, 74630, 74856, 74992,
            75038,
        ]
