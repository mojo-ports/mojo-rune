# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAC-LC decoder core: raw data block parsing, synthesis and the ADTS decoder state.

ADTS and raw (MP4 `AudioSpecificConfig`, `from_asc`) decoding are ported; `parse_asc` accepts AAC-LC
with the SBR/PS-absent checks of upstream. SBR and PS are rejected as in upstream.
Errors are raised as `Error(<Rust Debug text of AacError>)`.

Deviations from upstream `aac/mod.rs`:
- `new_adts` builds a `DecoderCore(0, 0)` placeholder instead of Rust's `AdtsUnconfigured` enum state.
- `DecoderCore.codebooks`, `.sb` and `.dsp` are single-entry `List`s, not bare struct fields. With
  bare fields, two `DecoderCore` values in one process crashed with "Attempt to free invalid
  pointer" in the Mojo 1.3 runtime (reproduced in a standalone file). Access is `self.x[0]`.
  Same results; the golden run is bit-exact.
- Upstream unit tests (tests/aac.rs) are ported in tests/test_aac.mojo. Rust `AacError` variants are
  raised as `Error("<variant>")` and checked with `assert_raises(contains=...)`.
- `Imdct.build(n)` is the validated constructor (Rust `Imdct::build`); `Imdct(n)` stays unchecked for
  the fixed block sizes used by `Dsp`.
- The Rust `Codebooks` and `AdtsFrameIter` types are free functions / a Mojo iterator struct
  (`next_frame`), not Rust trait iterators.
"""

from rune_audio.aac.adts import AdtsHeader
from rune_audio.aac.bits import AacBitReader
from rune_audio.aac.codebooks import Codebooks, SubbandInfo, build_codebooks, subband_info, sample_rates_table
from rune_audio.aac.ics import (
    IcsFrame,
    Lcg,
    apply_joint_stereo,
    ics_frame_decode,
    skip_fill_element,
    tns_apply,
)
from rune_audio.aac.imdct import FRAME_SAMPLES, Dsp

comptime MAX_CHANNELS: Int = 6
comptime SAMPLES_PER_FRAME: Int = FRAME_SAMPLES
comptime ID_SCE: Int = 0
comptime ID_CPE: Int = 1
comptime ID_CCE: Int = 2
comptime ID_LFE: Int = 3
comptime ID_DSE: Int = 4
comptime ID_PCE: Int = 5
comptime ID_FIL: Int = 6
comptime ID_END: Int = 7
comptime AOT_AAC_LC: Int = 2
comptime MAX_ELEMENTS: Int = 4

comptime MODE_ADTS_UNCONFIGURED: Int = 1
comptime MODE_ADTS: Int = 2
comptime MODE_RAW: Int = 3
comptime AOT_SBR: Int = 5
comptime SYNC_EXT_SBR: Int = 0x2B7
comptime SYNC_EXT_PS: Int = 0x548


def expected_elements(channels: Int) -> List[Int]:
    var out = List[Int]()
    if channels == 1:
        out.append(ID_SCE)
    elif channels == 2:
        out.append(ID_CPE)
    elif channels == 3:
        out.append(ID_SCE)
        out.append(ID_CPE)
    elif channels == 4:
        out.append(ID_SCE)
        out.append(ID_CPE)
        out.append(ID_SCE)
    elif channels == 5:
        out.append(ID_SCE)
        out.append(ID_CPE)
        out.append(ID_CPE)
    elif channels == 6:
        out.append(ID_SCE)
        out.append(ID_CPE)
        out.append(ID_CPE)
        out.append(ID_LFE)
    return out^


struct DecoderCore(Copyable):
    var channels: Int
    var sample_rate: Int
    var sb: List[SubbandInfo]  # single-entry lists: bare nested-struct fields corrupt the heap (Mojo 1.3)
    var codebooks: List[Codebooks]  # one entry: a bare Codebooks field corrupts the heap (Mojo 1.3)
    var dsp: List[Dsp]
    var delay: List[Float32]  # channels * FRAME_SAMPLES (overlap state)
    var prev_shape: List[Int]  # per channel window shape
    var ics: List[IcsFrame]
    var scratch_coeffs: List[Float32]  # channels * FRAME_SAMPLES
    var lcg: Lcg
    var layout_set: Bool
    var layout_seen: List[Int]  # MAX_ELEMENTS * (id, tag)

    def __init__(out self, channels: Int, sample_rate: Int) raises:
        self.channels = channels
        self.sample_rate = sample_rate
        self.sb = List[SubbandInfo]()
        self.sb.append(subband_info(sample_rate))
        self.codebooks = List[Codebooks]()
        self.codebooks.append(build_codebooks())
        self.dsp = List[Dsp]()
        self.dsp.append(Dsp())
        self.delay = List[Float32]()
        self.prev_shape = List[Int]()
        self.ics = List[IcsFrame]()
        self.scratch_coeffs = List[Float32]()
        for _ in range(channels):
            for _ in range(FRAME_SAMPLES):
                self.delay.append(0.0)
                self.scratch_coeffs.append(0.0)
            self.prev_shape.append(0)
            self.ics.append(IcsFrame())
        self.lcg = Lcg()
        self.layout_set = False
        self.layout_seen = List[Int]()
        for _ in range(MAX_ELEMENTS * 2):
            self.layout_seen.append(0)

    def reset(mut self):
        """`DecoderCore::reset`: clears overlap delay, window-shape history, PRNG and element layout."""
        for i in range(len(self.delay)):
            self.delay[i] = 0.0
        for c in range(len(self.prev_shape)):
            self.prev_shape[c] = 0
        self.lcg = Lcg()
        self.layout_set = False
        for i in range(len(self.layout_seen)):
            self.layout_seen[i] = 0

    def decode_raw_blocks(
        mut self, payload: List[UInt8], rdb: Int, has_crc: Bool, mut out: List[Float32]
    ) raises -> Int:
        var total_frames = rdb * FRAME_SAMPLES
        var br = AacBitReader(payload.copy())
        var lcg = self.lcg.copy()
        var layout_set = self.layout_set
        var layout_seen = self.layout_seen.copy()
        if rdb == 1:
            self.parse_raw_block(br, lcg, layout_set, layout_seen)
            synth_and_interleave(self.dsp[0], self.sb[0], self.ics, self.scratch_coeffs, self.delay, self.prev_shape, out)
            self.lcg = lcg^
            self.layout_set = layout_set
            self.layout_seen = layout_seen^
            return total_frames
        var tmp_delay = self.delay.copy()
        var tmp_prev = self.prev_shape.copy()
        var tmp_out = List[Float32]()
        for _ in range(rdb):
            self.parse_raw_block(br, lcg, layout_set, layout_seen)
            br.byte_align()
            if has_crc:
                br.skip_bits(16)
            synth_and_interleave(self.dsp[0], self.sb[0], self.ics, self.scratch_coeffs, tmp_delay, tmp_prev, tmp_out)
        for v in tmp_out:
            out.append(v)
        self.delay = tmp_delay^
        self.prev_shape = tmp_prev^
        self.lcg = lcg^
        self.layout_set = layout_set
        self.layout_seen = layout_seen^
        return total_frames

    def parse_raw_block(
        mut self,
        mut br: AacBitReader,
        mut lcg: Lcg,
        mut layout_set: Bool,
        mut layout_seen: List[Int],
    ) raises:
        var channels = self.channels
        var expected = expected_elements(channels)
        var cur_ch = 0
        var cur_el = 0
        var seen = List[Int]()
        for _ in range(MAX_ELEMENTS * 2):
            seen.append(0)
        var terminated = False
        while br.bits_left() >= 3:
            var id = br.read_bits(3)
            if id == ID_SCE or id == ID_LFE:
                var tag = br.read_bits(4)
                if cur_ch + 1 > channels or cur_el >= len(expected) or expected[cur_el] != id:
                    raise Error("InvalidData")
                var ics = self.ics[cur_ch].copy()
                var coeffs = List[Float32]()
                for _ in range(FRAME_SAMPLES):
                    coeffs.append(0.0)
                ics_frame_decode(ics, br, self.codebooks[0], lcg, self.sb[0], False, coeffs)
                self.ics[cur_ch] = ics^
                for i in range(FRAME_SAMPLES):
                    self.scratch_coeffs[cur_ch * FRAME_SAMPLES + i] = coeffs[i]
                seen[cur_el * 2] = id
                seen[cur_el * 2 + 1] = tag
                cur_el += 1
                cur_ch += 1
            elif id == ID_CPE:
                var tag = br.read_bits(4)
                if cur_ch + 2 > channels or cur_el >= len(expected) or expected[cur_el] != id:
                    raise Error("InvalidData")
                var common_window = br.read_bit() != 0
                var ms_mask_present = 0
                var ms_used = List[Bool]()
                for _ in range(8 * 64):
                    ms_used.append(False)
                var ics0 = self.ics[cur_ch].copy()
                var ics1 = self.ics[cur_ch + 1].copy()
                if common_window:
                    ics0.info.decode(br, self.sb[0])
                    ms_mask_present = br.read_bits(2)
                    if ms_mask_present == 0 or ms_mask_present == 2:
                        var used = ms_mask_present == 2
                        for g in range(ics0.info.window_groups):
                            for sfb in range(ics0.info.max_sfb):
                                ms_used[g * 64 + sfb] = used
                    elif ms_mask_present == 1:
                        for g in range(ics0.info.window_groups):
                            for sfb in range(ics0.info.max_sfb):
                                ms_used[g * 64 + sfb] = br.read_bit() != 0
                    else:
                        raise Error("InvalidData")
                    ics1.info = ics0.info.copy()
                var coeffs0 = List[Float32]()
                var coeffs1 = List[Float32]()
                for _ in range(FRAME_SAMPLES):
                    coeffs0.append(0.0)
                    coeffs1.append(0.0)
                ics_frame_decode(ics0, br, self.codebooks[0], lcg, self.sb[0], common_window, coeffs0)
                ics_frame_decode(ics1, br, self.codebooks[0], lcg, self.sb[0], common_window, coeffs1)
                if common_window:
                    apply_joint_stereo(ics0, ics1, self.sb[0], ms_mask_present, ms_used, coeffs0, coeffs1)
                self.ics[cur_ch] = ics0^
                self.ics[cur_ch + 1] = ics1^
                for i in range(FRAME_SAMPLES):
                    self.scratch_coeffs[cur_ch * FRAME_SAMPLES + i] = coeffs0[i]
                    self.scratch_coeffs[(cur_ch + 1) * FRAME_SAMPLES + i] = coeffs1[i]
                seen[cur_el * 2] = id
                seen[cur_el * 2 + 1] = tag
                cur_el += 1
                cur_ch += 2
            elif id == ID_CCE or id == ID_PCE:
                raise Error("UnsupportedFormat")
            elif id == ID_DSE:
                br.skip_bits(4)
                var align = br.read_bit() != 0
                var count = br.read_bits(8)
                if count == 255:
                    count += br.read_bits(8)
                if align:
                    br.byte_align()
                br.skip_bits(count * 8)
            elif id == ID_FIL:
                skip_fill_element(br)
            elif id == ID_END:
                terminated = True
                break
            else:
                raise Error("InvalidData")
        if not terminated:
            raise Error("UnexpectedEof")
        if cur_ch != channels or cur_el != len(expected):
            raise Error("InvalidData")
        if not layout_set:
            layout_set = True
            layout_seen = seen.copy()
        else:
            for i in range(MAX_ELEMENTS * 2):
                if layout_seen[i] != seen[i]:
                    raise Error("InvalidData")


def synth_and_interleave(
    mut dsp: Dsp,
    sb: SubbandInfo,
    ics: List[IcsFrame],
    scratch_coeffs: List[Float32],
    mut delay: List[Float32],
    mut prev_shape: List[Int],
    mut out: List[Float32],
) raises:
    var channels = len(ics)
    var pcm_all = List[Float32]()
    for _ in range(channels * FRAME_SAMPLES):
        pcm_all.append(0.0)
    for c in range(channels):
        var coeffs = List[Float32]()
        for i in range(FRAME_SAMPLES):
            coeffs.append(scratch_coeffs[c * FRAME_SAMPLES + i])
        if ics[c].has_tns:
            tns_apply(ics[c].tns, ics[c].info, sb, coeffs)
        var dl = List[Float32]()
        for i in range(FRAME_SAMPLES):
            dl.append(delay[c * FRAME_SAMPLES + i])
        var pcm = dsp.synth(coeffs, dl, ics[c].info.window_sequence, ics[c].info.window_shape, prev_shape[c])
        for i in range(FRAME_SAMPLES):
            delay[c * FRAME_SAMPLES + i] = dl[i]
            pcm_all[c * FRAME_SAMPLES + i] = pcm[i]
        prev_shape[c] = ics[c].info.window_shape
    for i in range(FRAME_SAMPLES):
        for c in range(channels):
            out.append(pcm_all[c * FRAME_SAMPLES + i])


@fieldwise_init
struct AdtsPacket(Copyable):
    var sample_rate: Int
    var channels: Int
    var payload: List[UInt8]
    var header: AdtsHeader


def parse_adts_packet(packet: List[UInt8]) raises -> AdtsPacket:
    """Parses the ADTS frame at the start of `packet` into its config, payload and header."""
    var header = AdtsHeader.parse(packet)
    if header.object_type != AOT_AAC_LC:
        raise Error("UnsupportedFormat")
    var channels = header.channels()
    if channels < 0:
        raise Error("UnsupportedFormat")
    if channels > MAX_CHANNELS:
        raise Error("UnsupportedFormat")
    if len(packet) < header.frame_len:
        raise Error("UnexpectedEof")
    var payload = List[UInt8]()
    for i in range(header.header_len, header.frame_len):
        payload.append(packet[i])
    return AdtsPacket(header.sample_rate, channels, payload^, header^)


@fieldwise_init
struct AudioSpecificConfig(Copyable, ImplicitlyCopyable):
    """Parsed MPEG-4 `AudioSpecificConfig` for AAC-LC (`AudioSpecificConfig::parse`)."""

    var object_type: Int
    var sample_rate: Int
    var channels: Int
    var frame_length: Int
    var sbr_present: Bool


def read_object_type(mut br: AacBitReader) raises -> Int:
    var base = br.read_bits(5)
    if base == 31:
        return 32 + br.read_bits(6)
    return base


def parse_asc(asc: List[UInt8]) raises -> AudioSpecificConfig:
    """Parses an `AudioSpecificConfig` (ISO/IEC 14496-3 Table 1.15); accepts AAC-LC only."""
    var br = AacBitReader(asc.copy())
    var object_type = read_object_type(br)
    if object_type == 0:
        raise Error("InvalidHeader")
    if object_type != AOT_AAC_LC:
        raise Error("UnsupportedFormat")

    var sr_idx = br.read_bits(4)
    var sample_rate: Int
    if sr_idx <= 12:
        sample_rate = sample_rates_table()[sr_idx]
    elif sr_idx == 13 or sr_idx == 14:
        raise Error("InvalidHeader")
    else:
        var explicit = br.read_bits(24)
        if explicit == 0:
            raise Error("InvalidHeader")
        sample_rate = explicit

    var ch_cfg = br.read_bits(4)
    var channels: Int
    if ch_cfg == 0 or ch_cfg == 7:
        raise Error("UnsupportedFormat")
    elif ch_cfg >= 1 and ch_cfg <= 6:
        channels = ch_cfg
    else:
        raise Error("InvalidHeader")

    # GASpecificConfig (ISO/IEC 14496-3 Table 4.1) for AAC-LC.
    var short_frame_960 = br.read_bit() != 0
    if short_frame_960:
        raise Error("UnsupportedFormat")
    if br.read_bit() != 0:
        br.skip_bits(14)
    if br.read_bit() != 0:
        if br.read_bit() != 0:
            raise Error("UnsupportedFormat")

    # Trailing 0x2b7 SBR and 0x548 PS sync extensions: SBR-absent signalling is accepted.
    if br.bits_left() >= 12:
        var sync_ext = br.read_bits(11)
        if sync_ext == SYNC_EXT_SBR and br.bits_left() >= 5:
            var ext_aot = read_object_type(br)
            if ext_aot != AOT_SBR:
                raise Error("UnsupportedFormat")
            if br.read_bit() != 0:
                raise Error("UnsupportedFormat")
            if br.bits_left() >= 12 and br.read_bits(11) == SYNC_EXT_PS:
                if br.read_bit() != 0:
                    raise Error("UnsupportedFormat")
        elif sync_ext == SYNC_EXT_PS:
            if br.read_bit() != 0:
                raise Error("UnsupportedFormat")

    return AudioSpecificConfig(AOT_AAC_LC, sample_rate, channels, 1024, False)


def new_adts_decoder() raises -> AacDecoder:
    """`AacDecoder::new_adts`: an unconfigured ADTS decoder (the first frame sets the core)."""
    var core = DecoderCore(0, 0)
    return AacDecoder(MODE_ADTS_UNCONFIGURED, core)


struct AacDecoder(Copyable):
    """ADTS-mode AAC decoder. `new_adts` starts unconfigured; the first frame sets the core."""

    var mode: Int
    var core: DecoderCore

    def __init__(out self, mode: Int, core: DecoderCore):
        self.mode = mode
        self.core = core.copy()


    @staticmethod
    def from_asc(asc: List[UInt8]) raises -> AacDecoder:
        """`AacDecoder::from_asc`: a raw AAC-LC decoder configured from an `AudioSpecificConfig`."""
        var cfg = parse_asc(asc)
        var core = DecoderCore(cfg.channels, cfg.sample_rate)
        return AacDecoder(MODE_RAW, core)

    def reset(mut self):
        """Clears overlap-add state and element layout, keeping sample rate and channels (`AacDecoder::reset`)."""
        if self.mode != MODE_ADTS_UNCONFIGURED:
            self.core.reset()

    def sample_rate(self) -> Int:
        if self.mode == MODE_ADTS_UNCONFIGURED:
            return 0
        return self.core.sample_rate

    def channels(self) -> Int:
        if self.mode == MODE_ADTS_UNCONFIGURED:
            return 0
        return self.core.channels

    def decode_frame(mut self, packet: List[UInt8], mut out: List[Float32]) raises -> Int:
        if self.mode == MODE_RAW:
            return self.core.decode_raw_blocks(packet.copy(), 1, False, out)
        var pkt = parse_adts_packet(packet)
        var header = pkt.header.copy()
        if self.mode == MODE_ADTS_UNCONFIGURED:
            var core = DecoderCore(pkt.channels, pkt.sample_rate)
            var frames = core.decode_raw_blocks(pkt.payload.copy(), header.raw_data_blocks, header.has_crc, out)
            self.core = core.copy()
            self.mode = MODE_ADTS
            return frames
        if pkt.sample_rate != self.core.sample_rate or pkt.channels != self.core.channels:
            raise Error("UnsupportedFormat")
        return self.core.decode_raw_blocks(pkt.payload.copy(), header.raw_data_blocks, header.has_crc, out)


def scratch_bytes(channels: Int) -> Int:
    """`AacDecoder::scratch_bytes`: fixed tables plus per-channel scratch (Rust size_of values)."""
    # Codebooks::heap_bytes() = 38168, Dsp::heap_bytes() = 46208; per channel: ChannelOverlap 32
    # + 4096 (delay) + IcsFrame 3864 + 8192 (coeffs and pcm).
    return 84376 + channels * 16184


def multi_block_temp_bytes(channels: Int, raw_data_blocks: Int) -> Int:
    """`AacDecoder::multi_block_temp_bytes`; 0 for a single raw data block."""
    if raw_data_blocks <= 1:
        return 0
    var overlaps = channels * (32 + FRAME_SAMPLES * 4)
    var pcm = raw_data_blocks * FRAME_SAMPLES * channels * 4
    return overlaps + pcm
