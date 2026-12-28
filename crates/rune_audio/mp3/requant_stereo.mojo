# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/requant_stereo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scalefactor decoding, pure x^(4/3) and quarter-power-of-two requantization, and joint stereo
(mid-side and MPEG-1 / MPEG-2 / MPEG-2.5 intensity stereo).

Buffers are `List[Float32]` of 576 samples per granule channel. Errors are `Error(<Mp3Error name>)`.
"""

from std.memory import bitcast

from rune_audio.mp3.bits import BitReader
from rune_audio.mp3.header import FrameHeader
from rune_audio.mp3.types import (
    BlockKind,
    ChannelKind,
    FrameData,
    Granule,
    GranuleChannel,
    sfb_long,
    short_or_mixed_bands,
    sfb_mixed_switch,
)

comptime INV_IS_POS_MPEG1: Int = 7
comptime INV_IS_POS_MPEG2: Int = 31
comptime CBRT_BIAS: UInt64 = 0x2AA0_0000_0000_0000
comptime FRAC_1_SQRT_2_F64: Float64 = 0.7071067811865476
comptime FRAC_1_SQRT_2_F32: Float32 = 0.7071067811865476
comptime SQRT_2_F64: Float64 = 1.4142135623730951


def slen_mpeg1(idx: Int) -> Tuple[Int, Int]:
    var t1 = [0, 0, 0, 0, 3, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4]
    var t2 = [0, 1, 2, 3, 0, 1, 2, 3, 1, 2, 3, 1, 2, 3, 2, 3]
    return (t1[idx], t2[idx])


def nsfb_mpeg2(part: Int, kind: Int) -> List[Int]:
    """`NSFB_MPEG2[part][kind]` (four band counts, zero-padded)."""
    var t = List[List[List[Int]]]()
    t.append([[7, 7, 7, 0], [12, 12, 12, 0], [6, 15, 12, 0]])
    t.append([[6, 6, 6, 3], [12, 9, 9, 6], [6, 12, 9, 6]])
    t.append([[8, 8, 5, 0], [15, 12, 9, 0], [6, 18, 9, 0]])
    t.append([[6, 5, 5, 5], [9, 9, 9, 9], [6, 9, 9, 9]])
    t.append([[6, 5, 7, 3], [9, 9, 12, 6], [6, 9, 12, 6]])
    t.append([[11, 10, 0, 0], [18, 18, 0, 0], [15, 18, 0, 0]])
    return t[part][kind].copy()


def pretab(i: Int) -> Int:
    var t = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 3, 2, 0]
    return t[i]


def pos2_quarter_frac(rem: Int) -> Float64:
    if rem == 0:
        return 1.0
    if rem == 1:
        return 1.189207115002721
    if rem == 2:
        return SQRT_2_F64
    return 1.681792830507429


def is_ratio_mpeg1(pos: Int) -> Tuple[Float32, Float32]:
    if pos == 0:
        return (Float32(0.0), Float32(1.0))
    if pos == 1:
        return (Float32(0.21132487), Float32(0.7886751))
    if pos == 2:
        return (Float32(0.36602542), Float32(0.6339746))
    if pos == 3:
        return (Float32(0.5), Float32(0.5))
    if pos == 4:
        return (Float32(0.6339746), Float32(0.36602542))
    if pos == 5:
        return (Float32(0.7886751), Float32(0.21132487))
    return (Float32(1.0), Float32(0.0))


def _rb(mut bs: BitReader, n: Int) raises -> Int:
    """`read_bits` with the scalefactor error mapping (any read failure is `InvalidData`)."""
    try:
        return bs.read_bits(n)
    except:
        raise Error("InvalidData")


def read_scalefactors_mpeg1(
    mut bs: BitReader, gr: Int, ch: Int, mut frame: FrameData
) raises -> Int:
    var sc = frame.granules[gr].channels[ch].scalefac_compress
    var s1 = slen_mpeg1(sc)[0]
    var s2 = slen_mpeg1(sc)[1]
    var bits_read = 0
    var bt = frame.granules[gr].channels[ch].block_type
    if bt == BlockKind.Short or bt == BlockKind.ShortMixed:
        var first_len = 17 if bt == BlockKind.ShortMixed else 18
        if s1 > 0:
            for i in range(first_len):
                frame.granules[gr].channels[ch].scalefacs[i] = _rb(bs, s1)
            bits_read += s1 * first_len
        if s2 > 0:
            for i in range(first_len, first_len + 18):
                frame.granules[gr].channels[ch].scalefacs[i] = _rb(bs, s2)
            bits_read += s2 * 18
        return bits_read

    for idx in range(4):
        var start = 0 if idx == 0 else (6 if idx == 1 else (11 if idx == 2 else 16))
        var end = 6 if idx == 0 else (11 if idx == 1 else (16 if idx == 2 else 21))
        var slen = s1 if idx < 2 else s2
        if gr > 0 and frame.scfsi[ch * 4 + idx]:
            for i in range(start, end):
                frame.granules[1].channels[ch].scalefacs[i] = frame.granules[0].channels[ch].scalefacs[i]
        elif slen > 0:
            for i in range(start, end):
                frame.granules[gr].channels[ch].scalefacs[i] = _rb(bs, slen)
            bits_read += slen * (end - start)
    return bits_read


def read_scalefactors_mpeg2(
    mut bs: BitReader, is_intensity_right: Bool, mut ch: GranuleChannel
) raises -> Int:
    var bk = 0
    if ch.block_type == BlockKind.ShortMixed:
        bk = 2
    elif ch.block_type == BlockKind.Short:
        bk = 1
    if is_intensity_right:
        var sfc = ch.scalefac_compress >> 1
        var prm = _mpeg2_intensity_params(sfc, bk)
        return _read_mpeg2_bands(bs, ch, prm[0], prm[1])
    var sfc2 = ch.scalefac_compress
    ch.preflag = sfc2 >= 500
    var prm2 = _mpeg2_params(sfc2, bk)
    return _read_mpeg2_bands(bs, ch, prm2[0], prm2[1])


def _mpeg2_intensity_params(sfc: Int, bk: Int) -> Tuple[List[Int], List[Int]]:
    if sfc <= 179:
        return ([sfc // 36, (sfc % 36) // 6, sfc % 6, 0], nsfb_mpeg2(0, bk))
    if sfc <= 243:
        var x = sfc - 180
        return ([(x % 64) >> 4, (x % 16) >> 2, x % 4, 0], nsfb_mpeg2(1, bk))
    var x2 = sfc - 244
    return ([x2 // 3, x2 % 3, 0, 0], nsfb_mpeg2(2, bk))


def _mpeg2_params(sfc: Int, bk: Int) -> Tuple[List[Int], List[Int]]:
    if sfc <= 399:
        return ([(sfc >> 4) // 5, (sfc >> 4) % 5, (sfc % 16) >> 2, sfc % 4], nsfb_mpeg2(3, bk))
    if sfc <= 499:
        var x = sfc - 400
        return ([(x >> 2) // 5, (x >> 2) % 5, x % 4, 0], nsfb_mpeg2(4, bk))
    var x2 = sfc - 500
    return ([x2 // 3, x2 % 3, 0, 0], nsfb_mpeg2(5, bk))


def _read_mpeg2_bands(
    mut bs: BitReader, mut ch: GranuleChannel, slens: List[Int], nsfb: List[Int]
) raises -> Int:
    var bits_read = 0
    var start = 0
    for k in range(4):
        var slen = slens[k]
        var count = nsfb[k]
        if slen > 0:
            for i in range(start, start + count):
                ch.scalefacs[i] = _rb(bs, slen)
            bits_read += slen * count
        start += count
    return bits_read


def pow43(x: Int) -> Float32:
    """x^(4/3) via an IEEE-754 cube-root seed and four Halley iterations in f64."""
    if x <= 1:
        return Float32(x)
    var xf = Float64(x)
    var seed_bits = bitcast[DType.uint64](xf) // 3 + CBRT_BIAS
    var y = bitcast[DType.float64](seed_bits)
    for _ in range(4):
        var y3 = y * y * y
        y = y * (y3 + 2.0 * xf) / (2.0 * y3 + xf)
    return Float32(xf * y)


def pow2_quarter(quarter: Int) -> Float64:
    if quarter < -4088:
        return 0.0
    if quarter > 4092:
        return bitcast[DType.float64](UInt64(0x7FF0_0000_0000_0000))
    var whole = quarter // 4
    var rem = quarter - whole * 4
    var exp_bits = UInt64(whole + 1023) << 52
    return bitcast[DType.float64](exp_bits) * pos2_quarter_frac(rem)


def is_ratios_mpeg2(scale_bit: Int, pos: Int) -> Tuple[Float32, Float32]:
    var step = -2 if (scale_bit & 1) != 0 else -1
    if (pos & 1) != 0:
        return (Float32(pow2_quarter(step * ((pos + 1) >> 1))), Float32(1.0))
    return (Float32(1.0), Float32(pow2_quarter(step * (pos >> 1))))


def requantize_long(
    channel: GranuleChannel, bands: List[Int], nb: Int, mut buf: List[Float32]
):
    var a = channel.global_gain - 210
    var shift = 2 if channel.scalefac_scale else 1
    var n_bands = nb - 1 if nb > 0 else 0
    for i in range(n_bands):
        var start = bands[i]
        if start >= channel.rzero:
            break
        var end = bands[i + 1]
        if channel.rzero < end:
            end = channel.rzero
        var pre = pretab(i) if (channel.preflag and i < 22) else 0
        var b = (channel.scalefacs[i] + pre) << shift
        var gain = Float32(pow2_quarter(a - b))
        for s in range(start, end):
            buf[s] = buf[s] * gain


def requantize_short(
    channel: GranuleChannel, bands: List[Int], nb: Int, sf_offset: Int, mut buf: List[Float32]
):
    var base = channel.global_gain - 210
    var a = List[Int]()
    a.append(base - 8 * channel.subblock_gain[0])
    a.append(base - 8 * channel.subblock_gain[1])
    a.append(base - 8 * channel.subblock_gain[2])
    var shift = 2 if channel.scalefac_scale else 1
    var n_bands = nb - 1 if nb > 0 else 0
    for i in range(n_bands):
        var start = bands[i]
        if start >= channel.rzero:
            break
        var end = bands[i + 1]
        if channel.rzero < end:
            end = channel.rzero
        var b = channel.scalefacs[sf_offset + i] << shift
        var gain = Float32(pow2_quarter(a[i % 3] - b))
        for s in range(start, end):
            buf[s] = buf[s] * gain


def requantize(header: FrameHeader, channel: GranuleChannel, mut buf: List[Float32]):
    if channel.block_type == BlockKind.Short:
        var bl = short_or_mixed_bands(header.sample_rate_idx, False)
        requantize_short(channel, bl[0], bl[1], 0, buf)
    elif channel.block_type == BlockKind.ShortMixed:
        var bl = short_or_mixed_bands(header.sample_rate_idx, True)
        var sw = sfb_mixed_switch(header.sample_rate_idx)
        var long_b = List[Int]()
        for i in range(sw + 1):
            long_b.append(bl[0][i])
        requantize_long(channel, long_b, sw + 1, buf)
        var short_b = List[Int]()
        for i in range(sw, bl[1]):
            short_b.append(bl[0][i])
        requantize_short(channel, short_b, bl[1] - sw, sw, buf)
    else:
        var lb = List[Int]()
        for i in range(23):
            lb.append(sfb_long(header.sample_rate_idx, i))
        requantize_long(channel, lb, 23, buf)


def apply_mid_side(mut mid: List[Float32], mut side: List[Float32], start: Int, end: Int):
    for i in range(start, end):
        var m = mid[i]
        var s = side[i]
        var left = (m + s) * FRAC_1_SQRT_2_F32
        var right = (m - s) * FRAC_1_SQRT_2_F32
        mid[i] = left
        side[i] = right


def is_zero_range(b: List[Float32], start: Int, end: Int) -> Bool:
    for i in range(start, end):
        if b[i] != 0.0:
            return False
    return True


def apply_intensity_band(
    is_mpeg1: Bool,
    scale_bit: Int,
    is_pos: Int,
    mid_side: Bool,
    mut ch0: List[Float32],
    mut ch1: List[Float32],
    start: Int,
    end: Int,
):
    var inv = INV_IS_POS_MPEG1 if is_mpeg1 else INV_IS_POS_MPEG2
    if is_pos < inv:
        var kr_kl = is_ratio_mpeg1(is_pos) if is_mpeg1 else is_ratios_mpeg2(scale_bit, is_pos)
        var kl = kr_kl[0]
        var kr = kr_kl[1]
        for i in range(start, end):
            var v = ch0[i]
            ch0[i] = v * kl
            ch1[i] = v * kr
    elif mid_side:
        apply_mid_side(ch0, ch1, start, end)


def intensity_long(
    header: FrameHeader,
    granule: Granule,
    mid_side: Bool,
    max_bound: Int,
    mut ch0: List[Float32],
    mut ch1: List[Float32],
) -> Int:
    var c1 = granule.channels[1].copy()
    var is_mpeg1 = header.is_mpeg1()
    var scale_bit = c1.scalefac_compress
    var bound = max_bound
    var bi = 21
    while bi >= 0:
        var start = sfb_long(header.sample_rate_idx, bi)
        var end = sfb_long(header.sample_rate_idx, bi + 1)
        if start >= c1.rzero or is_zero_range(ch1, start, end):
            var sf_idx = 20 if bi == 21 else bi
            apply_intensity_band(is_mpeg1, scale_bit, c1.scalefacs[sf_idx], mid_side, ch0, ch1, start, end)
            bound = start
        else:
            break
        bi -= 1
    return bound


def intensity_short(
    header: FrameHeader,
    granule: Granule,
    is_mixed: Bool,
    mid_side: Bool,
    max_bound: Int,
    mut ch0: List[Float32],
    mut ch1: List[Float32],
) -> Int:
    var bl = short_or_mixed_bands(header.sample_rate_idx, is_mixed)
    var bands = bl[0].copy()
    var ln = bl[1]
    var sw = sfb_mixed_switch(header.sample_rate_idx) if is_mixed else 0
    var n_bands = ln - 1
    var n_short = n_bands - sw
    var c1 = granule.channels[1].copy()
    var is_mpeg1 = header.is_mpeg1()
    var scale_bit = c1.scalefac_compress
    var is_pos = List[Int]()
    for _ in range(39):
        is_pos.append(0)
    for i in range(n_bands - 3):
        is_pos[i] = c1.scalefacs[i]
    is_pos[n_bands - 3] = c1.scalefacs[n_bands - 6]
    is_pos[n_bands - 2] = c1.scalefacs[n_bands - 5]
    is_pos[n_bands - 1] = c1.scalefacs[n_bands - 4]
    var win_zero = List[Bool]()
    win_zero.append(True)
    win_zero.append(True)
    win_zero.append(True)
    var bound = max_bound
    var k = n_short
    while k >= 3:
        k -= 3
        for w in range(2, -1, -1):
            var bi = sw + k + w
            var start = bands[bi]
            var end = bands[bi + 1]
            win_zero[w] = win_zero[w] and is_zero_range(ch1, start, end)
            if win_zero[w]:
                apply_intensity_band(is_mpeg1, scale_bit, is_pos[bi], mid_side, ch0, ch1, start, end)
            elif mid_side:
                apply_mid_side(ch0, ch1, start, end)
        bound = bands[sw + k]
        if not win_zero[0] and not win_zero[1] and not win_zero[2]:
            break
    if is_mixed and win_zero[0] and win_zero[1] and win_zero[2]:
        for bi in range(sw - 1, -1, -1):
            var start = bands[bi]
            var end = bands[bi + 1]
            if is_zero_range(ch1, start, end):
                apply_intensity_band(is_mpeg1, scale_bit, is_pos[bi], mid_side, ch0, ch1, start, end)
                bound = start
            else:
                break
    return bound


def process_stereo(
    header: FrameHeader,
    mut granule: Granule,
    mut ch0: List[Float32],
    mut ch1: List[Float32],
) raises:
    var cm = header.channel_mode
    if cm.kind != ChannelKind.JointStereo:
        return
    var mid_side = cm.mid_side
    var intensity = cm.intensity
    if not mid_side and not intensity:
        return
    if granule.channels[0].block_type != granule.channels[1].block_type:
        raise Error("InvalidData")
    var end = granule.channels[0].rzero
    if granule.channels[1].rzero > end:
        end = granule.channels[1].rzero
    var is_bound = end
    if intensity:
        var bt = granule.channels[1].block_type
        if bt == BlockKind.Short:
            is_bound = intensity_short(header, granule, False, mid_side, end, ch0, ch1)
        elif bt == BlockKind.ShortMixed:
            is_bound = intensity_short(header, granule, True, mid_side, end, ch0, ch1)
        else:
            is_bound = intensity_long(header, granule, mid_side, end, ch0, ch1)
    if mid_side and is_bound > 0:
        var ms_end = is_bound if is_bound < 576 else 576
        apply_mid_side(ch0, ch1, 0, ms_end)
    granule.channels[0].rzero = end
    granule.channels[1].rzero = end
