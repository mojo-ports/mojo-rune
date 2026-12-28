# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/ics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Individual channel stream (ICS) parsing, TNS, PNS and joint stereo (ISO/IEC 14496-3 4.6).

Flat layouts: per-window-group scalefactor band arrays use index `g * MAX_SFBS + sfb`; coefficient
arrays are `FRAME_SAMPLES` long, with short window `w` at `w * 128`.
"""

from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.codebooks import (
    Codebooks,
    INTENSITY_HCB,
    INTENSITY_HCB2,
    NOISE_HCB,
    RESERVED_HCB,
    SCF_TREE_IDX,
    SubbandInfo,
    ZERO_HCB,
    decode_symbol,
    dequant,
    swb_long,
    swb_short,
)
from rune_audio.aac.imdct import (
    FRAME_SAMPLES,
    WIN_EIGHT_SHORT,
    FRAC_PI_2_F64,
    sin_cos_f64,
    sqrt_f64,
)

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

    def decode(
        mut self,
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
        self.decode_section_data(br)
        self.decode_scale_factors(br, cb, global_gain)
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
        self.decode_spectrum(br, cb, lcg, bands, has_pulse, pulse, coeffs)

    def decode_section_data(mut self, mut br: AacBitReader) raises:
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

    def decode_scale_factors(mut self, mut br: AacBitReader, cb: Codebooks, global_gain: Int) raises:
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

    def decode_spectrum(
        mut self,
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
