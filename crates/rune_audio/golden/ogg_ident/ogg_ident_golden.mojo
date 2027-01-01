# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
Ogg BOS identification parsers (`rune_audio.ogg.ident`), part 153.11.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/ogg_ident/rust/Cargo.toml > <scratch>/ogg_ident_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/ogg_ident/ogg_ident_golden.mojo > <scratch>/ogg_ident_mojo.txt
  diff <scratch>/ogg_ident_rust.txt <scratch>/ogg_ident_mojo.txt

Errors print the Rust `AudioError` Debug name (the Mojo side raises `Error(<name>)`).
"""

from rune_audio.error import DecodeLimits
from rune_audio.ogg.ident import (
    OggCodec,
    identify_packet,
    parse_opus_head,
    parse_vorbis_head,
    probe_ogg_with_limits,
)
from rune_audio.ogg.mod import crc32


struct Lcg(Copyable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def draw(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return self.s


def ascii(s: StaticString) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def codec_name(c: OggCodec) -> String:
    if c == OggCodec.Opus:
        return "Opus"
    if c == OggCodec.Vorbis:
        return "Vorbis"
    if c == OggCodec.Flac:
        return "Flac"
    return "Unknown"


def push_le(mut out: List[UInt8], value: Int, nbytes: Int):
    var v = value
    for _ in range(nbytes):
        out.append(UInt8(v & 0xFF))
        v >>= 8


def push_be(mut out: List[UInt8], value: Int, nbytes: Int):
    for i in range(nbytes):
        out.append(UInt8((value >> (8 * (nbytes - 1 - i))) & 0xFF))


def opus_packet(ch: Int, fam: Int, table: List[Int]) -> List[UInt8]:
    var h = ascii("OpusHead")
    h.append(1)
    h.append(UInt8(ch))
    for b in [0, 0, 0x80, 0xBB, 0, 0, 0, 0]:
        h.append(UInt8(b))
    h.append(UInt8(fam))
    for b in table:
        h.append(UInt8(b))
    return h^


def vorbis_packet(ch: Int, rate: Int, bs: Int) -> List[UInt8]:
    var h = List[UInt8]()
    h.append(1)
    for b in ascii("vorbis"):
        h.append(b)
    push_le(h, 0, 4)
    h.append(UInt8(ch))
    push_le(h, rate, 4)
    push_le(h, 0, 4)
    push_le(h, 128000, 4)
    push_le(h, 0, 4)
    h.append(UInt8(bs))
    h.append(1)
    return h^


def flac_packet(rate: Int, ch: Int, bps: Int) -> List[UInt8]:
    var h = ascii("\x7fFLAC")
    h.append(1)
    h.append(0)
    push_be(h, 1, 2)
    for b in ascii("fLaC"):
        h.append(b)
    h.append(0)
    push_be(h, 34, 3)
    push_be(h, 16, 2)
    push_be(h, 4096, 2)
    for _ in range(6):
        h.append(0)
    var packed = (UInt64(rate) & 0xF_FFFF) << 44
    packed |= (UInt64(ch - 1) & 0x07) << 41
    packed |= (UInt64(bps - 1) & 0x1F) << 36
    packed |= UInt64(48000)
    for i in range(8):
        h.append(UInt8(Int((packed >> UInt64(56 - 8 * i)) & 0xFF)))
    for _ in range(16):
        h.append(0)
    return h^


def page(htype: Int, serial: Int, seq: Int, packet: List[UInt8]) -> List[UInt8]:
    var p = ascii("OggS")
    p.append(0)
    p.append(UInt8(htype))
    for _ in range(8):
        p.append(0)
    push_le(p, serial, 4)
    push_le(p, seq, 4)
    for _ in range(4):
        p.append(0)
    p.append(1)
    p.append(UInt8(len(packet)))
    for b in packet:
        p.append(b)
    var crc = crc32(p)
    for i in range(4):
        p[22 + i] = UInt8(Int((crc >> UInt32(8 * i)) & 0xFF))
    return p^


def stream(packets: List[Tuple[Int, List[UInt8]]]) -> List[UInt8]:
    var out = List[UInt8]()
    var seen = List[Int]()
    for i in range(len(packets)):
        var serial = packets[i][0]
        var bos = 0
        var found = False
        for s in seen:
            if s == serial:
                found = True
        if not found:
            bos = 2
        seen.append(serial)
        var pg = page(bos, serial, i, packets[i][1])
        for b in pg:
            out.append(b)
    return out^


def probe_line(label: String, bytes: List[UInt8]) -> String:
    try:
        var info = probe_ogg_with_limits(bytes, DecodeLimits.default())
        var line = (
            "probe " + label + " ok serial=" + String(info.serial) + " codec="
            + codec_name(info.codec) + " rate=" + String(info.sample_rate) + " ch="
            + String(info.channels) + " bps=" + String(info.bits_per_sample)
        )
        if info.opus:
            var h = info.opus.value().copy()
            line += (
                " opus=" + String(h.version) + "," + String(h.channels) + ","
                + String(h.pre_skip) + "," + String(h.input_sample_rate) + ","
                + String(h.output_gain) + "," + String(h.channel_mapping_family)
            )
        if info.vorbis:
            var v = info.vorbis.value().copy()
            line += (
                " vorbis=" + String(v.channels) + "," + String(v.sample_rate) + ","
                + String(v.bitrate_maximum) + "," + String(v.bitrate_nominal) + ","
                + String(v.bitrate_minimum) + "," + String(v.blocksize_0) + ","
                + String(v.blocksize_1)
            )
        if info.flac:
            var f = info.flac.value().copy()
            line += (
                " flac=" + String(f.min_block_size) + "," + String(f.max_block_size) + ","
                + String(f.sample_rate) + "," + String(f.channels) + ","
                + String(f.bits_per_sample)
            )
        return line + "\n"
    except e:
        return "probe " + label + " err " + String(e) + "\n"


def gen_opus(mut rng: Lcg) -> List[UInt8]:
    var ch = rng.draw() % 10
    var fams = [0, 1, 2, 255]
    var fam = fams[rng.draw() % 4]
    var table = List[Int]()
    if fam != 0:
        var streams = rng.draw() % 4
        var coupled = rng.draw() % 4
        table.append(streams)
        table.append(coupled)
        for _ in range(ch):
            table.append(rng.draw() % 9)
    var p = opus_packet(ch, fam, table)
    if rng.draw() % 3 == 0 and len(p) > 0:
        var i = rng.draw() % len(p)
        p[i] = UInt8(rng.draw() % 256)
    if rng.draw() % 5 == 0 and len(p) > 0:
        var n = rng.draw() % len(p)
        while len(p) > n:
            _ = p.pop()
    if rng.draw() % 7 == 0:
        p[8] = UInt8(rng.draw() % 256)
    return p^


def gen_vorbis(mut rng: Lcg) -> List[UInt8]:
    var ch = rng.draw() % 4
    var rates = [44100, 0, 48000, 8000]
    var rate = rates[rng.draw() % 4]
    var bs = rng.draw() % 16
    var p = vorbis_packet(ch, rate, bs)
    if rng.draw() % 3 == 0:
        var i = rng.draw() % len(p)
        p[i] = UInt8(rng.draw() % 256)
    if rng.draw() % 6 == 0:
        var n = rng.draw() % len(p)
        while len(p) > n:
            _ = p.pop()
    return p^


def main() raises:
    var out = String()
    var rng = Lcg(2024)
    for i in range(60):
        var p = gen_opus(rng)
        var codec = codec_name(identify_packet(p))
        try:
            var h = parse_opus_head(p)
            out += (
                "opus " + String(i) + " " + codec + " ok " + String(h.version) + ","
                + String(h.channels) + "," + String(h.pre_skip) + ","
                + String(h.input_sample_rate) + "," + String(h.output_gain) + ","
                + String(h.channel_mapping_family) + "\n"
            )
        except e:
            out += "opus " + String(i) + " " + codec + " err " + String(e) + "\n"
    for i in range(40):
        var p = gen_vorbis(rng)
        var codec = codec_name(identify_packet(p))
        try:
            var h = parse_vorbis_head(p)
            out += (
                "vorbis " + String(i) + " " + codec + " ok " + String(h.channels) + ","
                + String(h.sample_rate) + "," + String(h.bitrate_maximum) + ","
                + String(h.bitrate_nominal) + "," + String(h.bitrate_minimum) + ","
                + String(h.blocksize_0) + "," + String(h.blocksize_1) + "\n"
            )
        except e:
            out += "vorbis " + String(i) + " " + codec + " err " + String(e) + "\n"

    var empty_table = List[Int]()
    var opus = opus_packet(2, 0, empty_table)
    var opus_fam1 = opus_packet(2, 1, [1, 0, 0, 255])
    var vorbis = vorbis_packet(2, 44100, 0xB8)
    var flac = flac_packet(96000, 2, 24)
    var unknown = ascii("\x00junk")

    out += probe_line("opus_first", stream([(1, opus.copy()), (2, vorbis.copy())]))
    out += probe_line("vorbis_first", stream([(2, vorbis.copy()), (1, opus.copy())]))
    out += probe_line("unknown_then_opus", stream([(3, unknown.copy()), (4, opus_fam1.copy())]))
    out += probe_line("unknown_only", stream([(5, unknown.copy())]))
    out += probe_line("flac_only", stream([(6, flac.copy())]))
    var no_bytes = List[UInt8]()
    out += probe_line("empty", no_bytes)
    out += probe_line("bad_opus_family", stream([(7, opus_packet(2, 1, [5, 0, 9, 9]))]))

    var non_bos = stream([(8, opus.copy())])
    non_bos[5] = 0
    var zeroed = non_bos.copy()
    for i in range(4):
        zeroed[22 + i] = 0
    var crc = crc32(zeroed)
    for i in range(4):
        non_bos[22 + i] = UInt8(Int((crc >> UInt32(8 * i)) & 0xFF))
    out += probe_line("non_bos_first", non_bos)

    var rng2 = Lcg(77)
    for i in range(30):
        var a = gen_opus(rng2)
        var b = gen_vorbis(rng2)
        var bytes = stream([(10 + i, a.copy()), (20 + i, b.copy())])
        out += probe_line("mixed_" + String(i), bytes)
    print(out, end="")
