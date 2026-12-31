# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/ics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Individual channel stream (ICS) parsing, TNS, PNS and joint stereo (ISO/IEC 14496-3 4.6).

Flat layouts: per-window-group scalefactor band arrays use index `g * MAX_SFBS + sfb`; coefficient
arrays are `FRAME_SAMPLES` long, with short window `w` at `w * 128`.
"""

from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.shared_types_153_1 import (
    Codebooks,
    INTENSITY_HCB,
    INTENSITY_HCB2,
    IcsFrame,
    IcsInfo,
    Lcg,
    MAX_SFBS,
    MAX_WINDOWS,
    NOISE_HCB,
    RESERVED_HCB,
    SCF_TREE_IDX,
    SubbandInfo,
    TNS_MAX_FILTERS,
    TNS_MAX_ORDER_LONG,
    TNS_MAX_ORDER_SHORT,
    Tns,
    TnsFilter,
    ZERO_HCB,
    apply_joint_stereo,
    bands_for,
    decode_symbol,
    dequant,
    skip_fill_element,
    tns_read,
)
from rune_audio.aac.imdct import FRAME_SAMPLES, sqrt_f64


struct Pulse(Copyable):
    var count: Int
    var start_sfb: Int
    var offset: List[Int]  # 4
    var amp: List[Int]  # 4

    def __init__(out self):
        self.count = 0
        self.start_sfb = 0
        self.offset = List[Int]()
        self.amp = List[Int]()
        for _ in range(4):
            self.offset.append(0)
            self.amp.append(0)


def pulse_read(mut br: AacBitReader, bands: List[Int], max_sfb: Int, sfb_cb: List[Int]) raises -> Pulse:
    var p = Pulse()
    p.count = br.read_bits(2) + 1
    p.start_sfb = br.read_bits(6)
    if max_sfb >= len(bands) or max_sfb > len(sfb_cb) or p.start_sfb >= max_sfb:
        raise Error("InvalidData")
    var limit = bands[max_sfb]
    if limit > FRAME_SAMPLES:
        limit = FRAME_SAMPLES
    var pos = bands[p.start_sfb]
    var sfb = p.start_sfb
    for i in range(p.count):
        p.offset[i] = br.read_bits(5)
        p.amp[i] = br.read_bits(4)
        pos += p.offset[i]
        if pos >= limit:
            raise Error("InvalidData")
        while sfb + 1 < max_sfb and pos >= bands[sfb + 1]:
            sfb += 1
        var cbv = sfb_cb[sfb]
        if cbv == NOISE_HCB or cbv == INTENSITY_HCB or cbv == INTENSITY_HCB2:
            raise Error("InvalidData")
    return p^



def tns_apply(tns: Tns, info: IcsInfo, sb: SubbandInfo, mut coeffs: List[Float32]):
    var bands = bands_for(info, sb)
    var max_cap = sb.tns_max_long if info.long_win else sb.tns_max_short
    var tns_max_bands = max_cap if max_cap < info.max_sfb else info.max_sfb
    for w in range(info.num_windows):
        var bottom = len(bands) - 1
        var count = tns.n_filt[w]
        for f in range(count):
            var filt = tns.filters[w * TNS_MAX_FILTERS + f].copy()
            var top = bottom
            bottom = top - filt.length if top >= filt.length else 0
            var order = filt.order
            if order == 0:
                continue
            var bi = bottom if bottom < tns_max_bands else tns_max_bands
            var ti = top if top < tns_max_bands else tns_max_bands
            var start = w * 128 + bands[bi]
            var end = w * 128 + bands[ti]
            if start >= end:
                continue
            if not filt.direction:
                for i in range(start, end):
                    var limit = order if order < i - start else i - start
                    for j in range(limit):
                        coeffs[i] -= coeffs[i - j - 1] * filt.lpc[j]
            else:
                var i = end - 1
                while i >= start:
                    var limit = order if order < end - 1 - i else end - 1 - i
                    for j in range(limit):
                        coeffs[i] -= coeffs[i + j + 1] * filt.lpc[j]
                    i -= 1



def ics_frame_decode(
    mut self: IcsFrame,
    mut br: AacBitReader,
    cb: Codebooks,
    mut lcg: Lcg,
    sb: SubbandInfo,
    common_window: Bool,
    mut coeffs: List[Float32],
) raises:
    var global_gain = br.read_bits(8)
    if not common_window:
        self.info.decode(br, sb)
    ics_decode_section_data(self, br)
    ics_decode_scale_factors(self, br, cb, global_gain)
    var bands = bands_for(self.info, sb)
    var has_pulse = False
    var pulse = Pulse()
    if br.read_bit() != 0:
        if not self.info.long_win:
            raise Error("InvalidData")
        has_pulse = True
        pulse = pulse_read(br, bands, self.info.max_sfb, self.sfb_cb)
    self.has_tns = tns_read(br, self.info, self.tns)
    if br.read_bit() != 0:
        raise Error("UnsupportedFormat")
    ics_decode_spectrum(self, br, cb, lcg, bands, has_pulse, pulse, coeffs)

def ics_decode_section_data(mut self: IcsFrame, mut br: AacBitReader) raises:
    var sect_bits = 5 if self.info.long_win else 3
    var sect_esc = (1 << sect_bits) - 1
    for g in range(self.info.window_groups):
        var k = 0
        while k < self.info.max_sfb:
            var hcb = br.read_bits(4)
            if hcb == RESERVED_HCB:
                raise Error("InvalidData")
            var ln = 0
            while True:
                var inc = br.read_bits(sect_bits)
                ln += inc
                if k + ln > self.info.max_sfb:
                    raise Error("InvalidData")
                if inc < sect_esc:
                    break
            if ln == 0:
                raise Error("InvalidData")
            for i in range(k, k + ln):
                self.sfb_cb[g * MAX_SFBS + i] = hcb
            k += ln

def ics_decode_scale_factors(mut self: IcsFrame, mut br: AacBitReader, cb: Codebooks, global_gain: Int) raises:
    var noise_pcm_flag = True
    var scf_intensity = 155
    var scf_noise = global_gain + 10
    var scf_normal = global_gain
    for g in range(self.info.window_groups):
        for sfb in range(self.info.max_sfb):
            var idx = g * MAX_SFBS + sfb
            var hcb = self.sfb_cb[idx]
            if hcb == ZERO_HCB:
                self.scales[idx] = 0.0
            elif hcb == INTENSITY_HCB or hcb == INTENSITY_HCB2:
                scf_intensity += decode_symbol(cb, SCF_TREE_IDX, br) - 60
                if scf_intensity < 0 or scf_intensity >= 256:
                    raise Error("InvalidData")
                self.scales[idx] = cb.intensity_scf[scf_intensity]
            elif hcb == NOISE_HCB:
                if noise_pcm_flag:
                    noise_pcm_flag = False
                    scf_noise += br.read_bits(9) - 256
                else:
                    scf_noise += decode_symbol(cb, SCF_TREE_IDX, br) - 60
                if scf_noise < 0 or scf_noise >= 256:
                    raise Error("InvalidData")
                self.scales[idx] = cb.normal_scf[scf_noise]
            else:
                scf_normal += decode_symbol(cb, SCF_TREE_IDX, br) - 60
                if scf_normal < 0 or scf_normal >= 256:
                    raise Error("InvalidData")
                self.scales[idx] = cb.normal_scf[scf_normal]

def ics_decode_spectrum(
    mut self: IcsFrame,
    mut br: AacBitReader,
    cb: Codebooks,
    mut lcg: Lcg,
    bands: List[Int],
    has_pulse: Bool,
    pulse: Pulse,
    mut coeffs: List[Float32],
) raises:
    for i in range(FRAME_SAMPLES):
        coeffs[i] = 0.0
    var quant = List[Int]()
    for _ in range(FRAME_SAMPLES):
        quant.append(0)
    var use_quant = has_pulse
    for g in range(self.info.window_groups):
        var bounds = self.info.group_bounds(g)
        for sfb in range(self.info.max_sfb):
            var idx = g * MAX_SFBS + sfb
            var hcb = self.sfb_cb[idx]
            if hcb == ZERO_HCB or hcb == INTENSITY_HCB or hcb == INTENSITY_HCB2:
                continue
            var start = bands[sfb]
            var n = bands[sfb + 1] - start
            var scale = self.scales[idx]
            for w in range(bounds[0], bounds[1]):
                var off = w * 128 + start
                if hcb == NOISE_HCB:
                    decode_noise(lcg, scale, coeffs, off, n)
                elif use_quant:
                    decode_band_quant(br, cb, hcb, quant, off, n)
                else:
                    decode_band_f32(br, cb, hcb, scale, coeffs, off, n)
    if has_pulse:
        var k = bands[pulse.start_sfb]
        for i in range(pulse.count):
            k += pulse.offset[i]
            var amp = pulse.amp[i]
            var nv: Int
            if quant[k] > 0:
                nv = quant[k] + amp
            else:
                nv = quant[k] - amp
            if nv > 32767 or nv < -32768:
                raise Error("InvalidData")
            quant[k] = nv
        for sfb in range(self.info.max_sfb):
            var hcb = self.sfb_cb[sfb]
            if hcb == ZERO_HCB or hcb == NOISE_HCB or hcb == INTENSITY_HCB or hcb == INTENSITY_HCB2:
                continue
            var scale = self.scales[sfb]
            for i in range(bands[sfb], bands[sfb + 1]):
                var q = quant[i]
                if q != 0:
                    coeffs[i] = dequant(cb, q) * scale



def decode_band_quant(
    mut br: AacBitReader, cb: Codebooks, hcb: Int, mut dst: List[Int], off: Int, n: Int
) raises:
    var tree = hcb - 1
    if hcb <= 4:
        var signed = hcb <= 2
        for c in range(n // 4):
            var cw = decode_symbol(cb, tree, br)
            var raw = List[Int]()
            raw.append(cw // 27)
            raw.append((cw // 9) % 3)
            raw.append((cw // 3) % 3)
            raw.append(cw % 3)
            for j in range(4):
                var v = raw[j] - 1 if signed else raw[j]
                if not signed and v != 0 and br.read_bit() != 0:
                    v = -v
                dst[off + c * 4 + j] = v
    else:
        for c in range(n // 2):
            var pr = decode_pair(br, cb, hcb, tree)
            dst[off + c * 2] = pr[0]
            dst[off + c * 2 + 1] = pr[1]


def decode_band_f32(
    mut br: AacBitReader, cb: Codebooks, hcb: Int, scale: Float32, mut dst: List[Float32], off: Int, n: Int
) raises:
    var tree = hcb - 1
    if hcb <= 4:
        var signed = hcb <= 2
        for c in range(n // 4):
            var cw = decode_symbol(cb, tree, br)
            var raw = List[Int]()
            raw.append(cw // 27)
            raw.append((cw // 9) % 3)
            raw.append((cw // 3) % 3)
            raw.append(cw % 3)
            for j in range(4):
                var v = raw[j] - 1 if signed else raw[j]
                if not signed and v != 0 and br.read_bit() != 0:
                    v = -v
                if v != 0:
                    dst[off + c * 4 + j] = dequant(cb, v) * scale
    else:
        for c in range(n // 2):
            var pr = decode_pair(br, cb, hcb, tree)
            var a = pr[0]
            var b = pr[1]
            if a != 0:
                dst[off + c * 2] = dequant(cb, a) * scale
            if b != 0:
                dst[off + c * 2 + 1] = dequant(cb, b) * scale


def decode_pair(mut br: AacBitReader, cb: Codebooks, hcb: Int, tree: Int) raises -> Tuple[Int, Int]:
    var cw = decode_symbol(cb, tree, br)
    var modulus: Int
    if hcb == 5 or hcb == 6:
        modulus = 9
    elif hcb == 7 or hcb == 8:
        modulus = 8
    elif hcb == 9 or hcb == 10:
        modulus = 13
    else:
        modulus = 17
    var a = cw // modulus
    var b = cw % modulus
    if hcb <= 6:
        return (a - 4, b - 4)
    var neg_a = False
    if a != 0:
        neg_a = br.read_bit() != 0
    var neg_b = False
    if b != 0:
        neg_b = br.read_bit() != 0
    if hcb == 11:
        if a == 16:
            a = read_escape(br)
        if b == 16:
            b = read_escape(br)
    if neg_a:
        a = -a
    if neg_b:
        b = -b
    return (a, b)


def read_escape(mut br: AacBitReader) raises -> Int:
    var n = 0
    while br.read_bit() != 0:
        n += 1
        if n >= 9:
            raise Error("InvalidData")
    var bits = n + 4
    var val = (1 << bits) | br.read_bits(bits)
    if val > 32767:
        raise Error("InvalidData")
    return val


def decode_noise(mut lcg: Lcg, scale: Float32, mut dst: List[Float32], off: Int, n: Int):
    var energy = 0.0
    for i in range(n):
        var sample = Float32(lcg.next_i32() >> 16)
        dst[off + i] = sample
        var s64 = Float64(sample)
        energy += s64 * s64
    if energy > 0.0:
        var gain = Float32(Float64(scale) / sqrt_f64(energy))
        for i in range(n):
            dst[off + i] = dst[off + i] * gain

