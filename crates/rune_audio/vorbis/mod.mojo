# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis I decoder: identification, comment and setup headers, audio packet decoding and overlap-add.

Errors are raised as `Error(<Rust Debug text of VorbisError>)`.

Deviations from upstream `vorbis/mod.rs`:
- The `ByteBudget`/`max_bytes` memory accounting and the per-packet projected-scratch check are not
  modelled; the container's own overhead check still runs.
- Structures are flattened: mappings hold `coupling_mag`/`coupling_ang` lists and `mux` (8 slots);
  `floor_y` is `channels * 65` values.
- Output is appended to a caller `List[Float32]` (no `try_reserve_exact`).
"""

from rune_audio.vorbis.bits import BitReader, advance_checked, ilog, read_u32_le
from rune_audio.vorbis.codebook import Codebook, parse_codebook
from rune_audio.vorbis.floor import Floor1, parse_floor1, MAX_FLOOR1_VALUES
from rune_audio.vorbis.mdct import (
    Imdct,
    apply_window,
    build_window_slope,
    imdct_new,
    imdct_transform,
    overlap_add_and_save,
)
from rune_audio.vorbis.residue import Residue, inverse_couple, parse_residue, residue_decode

comptime VORBIS_MAX_CHANNELS: Int = 8
comptime VORBIS_MAX_CODEBOOKS: Int = 256
comptime IDENT_HEADER_LEN: Int = 30
comptime MIN_BLOCKSIZE_EXP: Int = 6
comptime MAX_BLOCKSIZE_EXP: Int = 13
comptime MAX_TOTAL_CODEBOOK_ENTRIES: Int = 1048576
comptime MAX_TOTAL_MULTIPLICANDS: Int = 2097152


@fieldwise_init
struct Mapping(Copyable):
    var submaps: Int
    var coupling_mag: List[Int]
    var coupling_ang: List[Int]
    var mux: List[Int]
    var submap_floors: List[Int]
    var submap_residues: List[Int]


@fieldwise_init
struct VMode(Copyable):
    var blockflag: Bool
    var mapping: Int


def parse_ident(ident: List[UInt8]) raises -> Tuple[Int, Int, Int, Int]:
    """Returns (channels, sample_rate, blocksize_0, blocksize_1)."""
    if len(ident) != IDENT_HEADER_LEN:
        raise Error("InvalidHeader")
    if not (ident[0] == 1 and ident[1] == 118 and ident[2] == 111 and ident[3] == 114 and ident[4] == 98 and ident[5] == 105 and ident[6] == 115):
        raise Error("InvalidSignature")
    var version = (
        Int(ident[7]) | (Int(ident[8]) << 8) | (Int(ident[9]) << 16) | (Int(ident[10]) << 24)
    )
    if version != 0:
        raise Error("Unsupported")
    var channels = Int(ident[11])
    if channels == 0:
        raise Error("InvalidHeader")
    if channels > VORBIS_MAX_CHANNELS:
        raise Error("LimitExceeded")
    var sample_rate = (
        Int(ident[12]) | (Int(ident[13]) << 8) | (Int(ident[14]) << 16) | (Int(ident[15]) << 24)
    )
    var bs0_exp = Int(ident[28]) & 0x0F
    var bs1_exp = Int(ident[28]) >> 4
    if (
        sample_rate == 0
        or bs0_exp < MIN_BLOCKSIZE_EXP
        or bs0_exp > MAX_BLOCKSIZE_EXP
        or bs1_exp < MIN_BLOCKSIZE_EXP
        or bs1_exp > MAX_BLOCKSIZE_EXP
        or bs0_exp > bs1_exp
        or (Int(ident[29]) & 1) == 0
    ):
        raise Error("InvalidHeader")
    return (channels, sample_rate, 1 << bs0_exp, 1 << bs1_exp)


def parse_comment(comment: List[UInt8]) raises:
    if len(comment) < 7:
        raise Error("UnexpectedEof")
    if not (comment[0] == 3 and comment[1] == 118 and comment[2] == 111 and comment[3] == 114 and comment[4] == 98 and comment[5] == 105 and comment[6] == 115):
        raise Error("InvalidSignature")
    var pos = 7
    var vendor_len = read_u32_le(comment, pos)
    pos = advance_checked(pos, vendor_len, len(comment))
    var user_count = read_u32_le(comment, pos)
    if user_count > (len(comment) - pos) // 4:
        raise Error("UnexpectedEof")
    for _ in range(user_count):
        var ln = read_u32_le(comment, pos)
        pos = advance_checked(pos, ln, len(comment))
    if pos >= len(comment):
        raise Error("UnexpectedEof")
    var framing = Int(comment[pos])
    if (framing & 1) == 0:
        raise Error("InvalidHeader")


def parse_mapping(
    mut reader: BitReader, channels: Int, floor_count: Int, residue_count: Int
) raises -> Mapping:
    if reader.read_bits(16) != 0:
        raise Error("Unsupported")
    var submaps = 1
    if reader.read_bit():
        submaps = reader.read_bits(4) + 1
    var ch = channels
    var ch_bits = ilog(channels - 1)
    var cmag = List[Int]()
    var cang = List[Int]()
    if reader.read_bit():
        var steps = reader.read_bits(8) + 1
        for _ in range(steps):
            var mag = reader.read_bits(ch_bits)
            var ang = reader.read_bits(ch_bits)
            if mag == ang or mag >= ch or ang >= ch:
                raise Error("InvalidHeader")
            cmag.append(mag)
            cang.append(ang)
    if reader.read_bits(2) != 0:
        raise Error("InvalidHeader")
    var mux = List[Int]()
    for _ in range(VORBIS_MAX_CHANNELS):
        mux.append(0)
    if submaps > 1:
        for c in range(ch):
            var m = reader.read_bits(4)
            if m >= submaps:
                raise Error("InvalidHeader")
            mux[c] = m
    var submap_floors = List[Int]()
    var submap_residues = List[Int]()
    for _ in range(16):
        submap_floors.append(0)
        submap_residues.append(0)
    for s in range(submaps):
        var _time = reader.read_bits(8)
        var fl = reader.read_bits(8)
        var rs = reader.read_bits(8)
        if fl >= floor_count or rs >= residue_count:
            raise Error("InvalidHeader")
        submap_floors[s] = fl
        submap_residues[s] = rs
    return Mapping(submaps, cmag^, cang^, mux^, submap_floors^, submap_residues^)


@fieldwise_init
struct Setup(Copyable):
    var codebooks: List[Codebook]
    var floors: List[Floor1]
    var residues: List[Residue]
    var mappings: List[Mapping]
    var modes_block: List[Bool]
    var modes_mapping: List[Int]


def parse_setup(setup: List[UInt8], channels: Int) raises -> Setup:
    if len(setup) < 7:
        raise Error("UnexpectedEof")
    if not (setup[0] == 5 and setup[1] == 118 and setup[2] == 111 and setup[3] == 114 and setup[4] == 98 and setup[5] == 105 and setup[6] == 115):
        raise Error("InvalidSignature")
    var reader = BitReader(setup.copy(), 7)
    var cb_count = reader.read_bits(8) + 1
    if cb_count > VORBIS_MAX_CODEBOOKS:
        raise Error("LimitExceeded")
    var rem_entries = MAX_TOTAL_CODEBOOK_ENTRIES
    var rem_mults = MAX_TOTAL_MULTIPLICANDS
    var codebooks = List[Codebook]()
    for _ in range(cb_count):
        var cb = parse_codebook(reader, rem_entries, rem_mults)
        codebooks.append(cb^)

    var time_count = reader.read_bits(6) + 1
    for _ in range(time_count):
        if reader.read_bits(16) != 0:
            raise Error("Unsupported")

    var floor_count = reader.read_bits(6) + 1
    var floors = List[Floor1]()
    for _ in range(floor_count):
        if reader.read_bits(16) != 1:
            raise Error("Unsupported")
        floors.append(parse_floor1(reader, len(codebooks)))

    var res_count = reader.read_bits(6) + 1
    var residues = List[Residue]()
    for _ in range(res_count):
        residues.append(parse_residue(reader, codebooks))

    var map_count = reader.read_bits(6) + 1
    var mappings = List[Mapping]()
    for _ in range(map_count):
        mappings.append(parse_mapping(reader, channels, len(floors), len(residues)))

    var mode_count = reader.read_bits(6) + 1
    var modes_block = List[Bool]()
    var modes_mapping = List[Int]()
    for _ in range(mode_count):
        var blockflag = reader.read_bit()
        var a = reader.read_bits(16)
        if a != 0:
            raise Error("Unsupported")
        var b = reader.read_bits(16)
        if b != 0:
            raise Error("Unsupported")
        var mapping = reader.read_bits(8)
        if mapping >= len(mappings):
            raise Error("InvalidHeader")
        modes_block.append(blockflag)
        modes_mapping.append(mapping)
    if not reader.read_bit():
        raise Error("InvalidHeader")
    return Setup(codebooks^, floors^, residues^, mappings^, modes_block^, modes_mapping^)


@fieldwise_init
struct VorbisDecoder(Copyable):
    var channels: Int
    var sample_rate: Int
    var blocksize_0: Int
    var blocksize_1: Int
    var codebooks: List[Codebook]
    var floors: List[Floor1]
    var residues: List[Residue]
    var mappings: List[Mapping]
    var modes_block: List[Bool]
    var modes_mapping: List[Int]
    var imdct_short: Imdct
    var imdct_long: Imdct
    var has_long: Bool
    var window_short: List[Float32]
    var window_long: List[Float32]
    var overlap_primed: Bool
    var overlap_n: Int
    var prev_right: List[Float32]
    var spectrum: List[Float32]
    var time: List[Float32]
    var floor_y: List[Int]
    var scratch_class: List[Int]
    var scratch_inter: List[Float32]

    def sample_rate_hz(self) -> Int:
        return self.sample_rate

    def channel_count(self) -> Int:
        return self.channels

    def reset(mut self):
        self.overlap_primed = False
        for i in range(len(self.prev_right)):
            self.prev_right[i] = 0.0

    def synthesize_time(mut self, long: Bool, prev_flag: Bool, next_flag: Bool, n: Int):
        var ch = self.channels
        var bs0 = self.blocksize_0
        var bs1 = self.blocksize_1
        var n2 = n // 2
        var max_half = bs1 // 2
        for c in range(ch):
            var s_off = c * max_half
            var t_off = c * bs1
            if long and self.has_long:
                imdct_transform(self.imdct_long, self.spectrum, s_off, self.time, t_off)
            else:
                imdct_transform(self.imdct_short, self.spectrum, s_off, self.time, t_off)
            apply_window(
                self.time,
                t_off,
                n,
                long,
                prev_flag,
                next_flag,
                bs0,
                self.window_short,
                self.window_long,
                self.has_long,
            )
        _ = n2

    def decode_packet(mut self, packet: List[UInt8], mut out: List[Float32]) raises -> Int:
        """Decodes one audio packet, appends interleaved PCM to `out`, returns the frames appended.
        Every failure is reported as `InvalidPacket`, as upstream does."""
        try:
            return self._decode_packet_inner(packet, out)
        except:
            raise Error("InvalidPacket")

    def _decode_packet_inner(mut self, packet: List[UInt8], mut out: List[Float32]) raises -> Int:
        var reader = BitReader(packet.copy(), 0)
        if reader.read_bit_or_eof() != 0:
            raise Error("InvalidPacket")
        var mode_bits = ilog(len(self.modes_block) - 1)
        var mode_idx = reader.read_bits(mode_bits)
        if mode_idx >= len(self.modes_block):
            raise Error("InvalidPacket")
        var blockflag = self.modes_block[mode_idx]
        var mapping_idx = self.modes_mapping[mode_idx]
        var prev_flag = False
        var next_flag = False
        if blockflag:
            prev_flag = reader.read_bit()
            next_flag = reader.read_bit()
        var ch = self.channels
        var bs0 = self.blocksize_0
        var bs1 = self.blocksize_1
        var n = bs1 if blockflag else bs0
        var n2 = n // 2
        var max_half = bs1 // 2

        var floor_nonzero = List[Bool]()
        var no_residue = List[Bool]()
        for _ in range(VORBIS_MAX_CHANNELS):
            floor_nonzero.append(False)
            no_residue.append(True)
        var mapping = self.mappings[mapping_idx].copy()
        for c in range(ch):
            var fl_idx = mapping.submap_floors[mapping.mux[c]]
            var y = self.floor_y_slice(c)
            var active = self.floors[fl_idx].decode_packet(reader, self.codebooks, y)
            self.store_floor_y(c, y)
            floor_nonzero[c] = active
            no_residue[c] = not active
            for i in range(n2):
                self.spectrum[c * max_half + i] = 0.0

        for k in range(len(mapping.coupling_mag)):
            var m = mapping.coupling_mag[k]
            var a = mapping.coupling_ang[k]
            if not no_residue[m] or not no_residue[a]:
                no_residue[m] = False
                no_residue[a] = False

        for s in range(mapping.submaps):
            var sub_chs = List[Int]()
            var dnd = List[Bool]()
            for c in range(ch):
                if mapping.mux[c] == s:
                    sub_chs.append(c)
                    dnd.append(no_residue[c])
            var res_idx = mapping.submap_residues[s]
            residue_decode(
                self.residues[res_idx],
                reader,
                self.codebooks,
                sub_chs,
                dnd,
                n2,
                max_half,
                self.spectrum,
                self.scratch_class,
                self.scratch_inter,
            )

        var mags = mapping.coupling_mag.copy()
        var angs = mapping.coupling_ang.copy()
        inverse_couple(mags, angs, n2, max_half, self.spectrum)

        for c in range(ch):
            var row = c * max_half
            if floor_nonzero[c]:
                var fl_idx2 = mapping.submap_floors[mapping.mux[c]]
                var y = self.floor_y_copy(c)
                self.floors[fl_idx2].synthesize_and_mul(y, self.spectrum, row, n2)
            else:
                for i in range(n2):
                    self.spectrum[row + i] = 0.0

        var out_frames = 0
        if self.overlap_primed:
            out_frames = (self.overlap_n + n) // 4
        self.synthesize_time(blockflag, prev_flag, next_flag, n)
        overlap_add_and_save(
            self.prev_right,
            self.overlap_primed,
            self.overlap_n,
            self.time,
            n,
            ch,
            max_half,
            bs1,
            out,
        )
        self.overlap_primed = True
        self.overlap_n = n
        return out_frames

    def floor_y_slice(self, c: Int) -> List[Int]:
        """Copy of the per-channel `y` buffer for in-place decode (written back by the caller)."""
        var y = List[Int]()
        for i in range(MAX_FLOOR1_VALUES):
            y.append(self.floor_y[c * MAX_FLOOR1_VALUES + i])
        return y^

    def floor_y_copy(self, c: Int) -> List[Int]:
        return self.floor_y_slice(c)

    def store_floor_y(mut self, c: Int, y: List[Int]):
        for i in range(MAX_FLOOR1_VALUES):
            self.floor_y[c * MAX_FLOOR1_VALUES + i] = y[i]


def vorbis_from_headers(ident: List[UInt8], comment: List[UInt8], setup: List[UInt8]) raises -> VorbisDecoder:
    """`VorbisDecoder::from_headers` for the three Vorbis header packets."""
    var hdr = parse_ident(ident)
    var channels = hdr[0]
    var sample_rate = hdr[1]
    var bs0 = hdr[2]
    var bs1 = hdr[3]
    parse_comment(comment)
    var parsed = parse_setup(setup, channels)
    var max_half = bs1 // 2
    var imdct_short: Imdct
    try:
        imdct_short = imdct_new(bs0)
    except:
        raise Error("InvalidHeader")
    var window_short = build_window_slope(bs0 // 2)
    var imdct_long: Imdct
    var window_long = List[Float32]()
    var has_long = bs1 != bs0
    if has_long:
        try:
            imdct_long = imdct_new(bs1)
        except:
            raise Error("InvalidHeader")
        window_long = build_window_slope(max_half)
    else:
        imdct_long = imdct_short.copy()
    var half_slots = channels * max_half
    var time_slots = channels * bs1
    var prev_right = List[Float32]()
    var spectrum = List[Float32]()
    var time = List[Float32]()
    for _ in range(half_slots):
        prev_right.append(0.0)
        spectrum.append(0.0)
    for _ in range(time_slots):
        time.append(0.0)
    var floor_y = List[Int]()
    for _ in range(channels * MAX_FLOOR1_VALUES):
        floor_y.append(0)
    return VorbisDecoder(
        channels,
        sample_rate,
        bs0,
        bs1,
        parsed.codebooks.copy(),
        parsed.floors.copy(),
        parsed.residues.copy(),
        parsed.mappings.copy(),
        parsed.modes_block.copy(),
        parsed.modes_mapping.copy(),
        imdct_short^,
        imdct_long^,
        has_long,
        window_short^,
        window_long^,
        False,
        0,
        prev_right^,
        spectrum^,
        time^,
        floor_y^,
        List[Int](),
        List[Float32](),
    )
