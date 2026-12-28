# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
Opus TOC byte parse (part 153.12, opus/toc.mojo), packet framing (opus_packet_parse) and the
range decoder (opus/range.mojo).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/opus/rust/Cargo.toml > <scratch>/opus_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/opus/opus_range_golden.mojo > <scratch>/opus_mojo.txt
  diff <scratch>/opus_rust.txt <scratch>/opus_mojo.txt

Rust `Err(OpusError::X)` prints as `err X`; Mojo raises `Error("X")` and prints `err X`.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.toc import opus_packet_parse, toc_parse


def make_data() -> List[UInt8]:
    """96 bytes, `data[i] = i * 91 + 7` (mod 256), as in the Rust driver."""
    var data = List[UInt8](capacity=96)
    for i in range(96):
        data.append(UInt8((i * 91 + 7) & 0xFF))
    return data^


def bytes_of(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(vals))
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def ramp(n: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=n)
    for i in range(n):
        out.append(UInt8(i & 0xFF))
    return out^


def packets() -> List[List[UInt8]]:
    var out = List[List[UInt8]]()
    out.append(bytes_of([0x00, 1, 2, 3]))
    out.append(bytes_of([0x01, 1, 2, 3, 4]))
    out.append(bytes_of([0x01, 1, 2, 3]))
    out.append(bytes_of([0x02, 2, 9, 9, 8, 8, 8]))
    out.append(bytes_of([0x02, 5, 1, 2]))
    out.append(bytes_of([0x03]))
    out.append(bytes_of([0x03, 0x00, 1, 2]))
    out.append(bytes_of([0x03, 0x02, 1, 2, 3, 4]))
    out.append(bytes_of([0x03, 0x42, 0x02, 10, 11, 12, 13, 14, 15, 0xAA, 0xBB]))
    out.append(bytes_of([0x03, 0x41, 0xFF, 3, 1, 2, 3, 4, 5, 9, 9, 9]))
    out.append(bytes_of([0x03, 0x43, 0x00, 1, 2, 3, 4, 5, 6]))
    out.append(bytes_of([0x03, 0x42, 0x02, 0, 0, 0, 0]))
    out.append(bytes_of([0xF8, 0x07, 1, 2, 3, 4, 5, 6, 7]))
    out.append(bytes_of([0x00]))
    out.append(List[UInt8]())
    var big = List[UInt8](capacity=1277)
    big.append(UInt8(0x00))
    big.extend(ramp(1276))
    out.append(big^)
    var p252 = bytes_of([0x02, 252, 0])
    p252.extend(ramp(300))
    out.append(p252^)
    out.append(bytes_of([0x83, 0x03, 1, 2, 3, 4, 5, 6]))
    out.append(bytes_of([0x03, 0xC2, 0x02, 1, 2, 3, 4]))
    return out^


def toc_lines(mut out: String):
    for b in range(256):
        var t = toc_parse(b)
        out += (
            "toc b=" + String(b)
            + " config=" + String(t.config)
            + " mode=" + String(t.mode)
            + " bw=" + String(t.bandwidth)
            + " fs=" + String(t.frame_size)
            + " ch=" + String(t.channels())
            + " pack=" + String(t.packing)
            + " to_byte=" + String(t.to_byte())
            + "\n"
        )


def packet_lines(mut out: String):
    var pkts = packets()
    for i in range(len(pkts)):
        try:
            var p = opus_packet_parse(pkts[i])
            var frames = String()
            for j in range(p.frame_count()):
                if j > 0:
                    frames += ","
                frames += String(p.frame_offs[j]) + ":" + String(p.frame_lens[j])
            var padlen = p.pad_len
            var padoff = p.pad_off if padlen > 0 else 0
            out += (
                "pkt " + String(i)
                + " ok config=" + String(p.toc.config)
                + " vbr=" + String(1 if p.is_vbr else 0)
                + " pad=" + String(1 if p.has_padding else 0)
                + " padlen=" + String(padlen)
                + " padoff=" + String(padoff)
                + " n=" + String(p.frame_count())
                + " samples=" + String(p.total_samples_48k())
                + " frames=" + frames
                + "\n"
            )
        except e:
            out += "pkt " + String(i) + " err " + String(e) + "\n"


def state(dec: RangeDecoder) -> String:
    var err = 1 if dec.has_error() else 0
    return (
        "range=" + String(dec.range_value())
        + " val=" + String(dec.val_value())
        + " tell=" + String(dec.tell())
        + " tell_frac=" + String(dec.tell_frac())
        + " err=" + String(err)
    )


def range_lines(mut out: String) raises:
    var dec = RangeDecoder(make_data())
    out += "init storage=" + String(dec.storage()) + " " + state(dec) + "\n"
    for k in range(160):
        var line: String
        var m = k % 7
        if m == 0:
            var ft = 2 + (k * 37) % 1000
            var s = dec.decode(UInt32(ft))
            dec.update(s, s + 1, UInt32(ft))
            line = "k=" + String(k) + " decode ft=" + String(ft) + " s=" + String(s)
        elif m == 1:
            var bits = 1 + k % 15
            var s = dec.decode_bin(bits)
            dec.update(s, s + 1, UInt32(1) << UInt32(bits))
            line = "k=" + String(k) + " decode_bin bits=" + String(bits) + " s=" + String(s)
        elif m == 2:
            var logp = 1 + k % 12
            var r = dec.dec_bit_logp(logp)
            line = "k=" + String(k) + " bit_logp logp=" + String(logp) + " r=" + String(r)
        elif m == 3:
            var icdf = bytes_of([200, 120, 60, 20, 0])
            var r = dec.dec_icdf(icdf, 8)
            line = "k=" + String(k) + " icdf r=" + String(r)
        elif m == 4:
            var ft = 2 + (k * 7919) % 100000
            var r = dec.dec_uint(UInt32(ft))
            line = "k=" + String(k) + " uint ft=" + String(ft) + " r=" + String(r)
        elif m == 5:
            var bits = 1 + (k * 3) % 30
            var r = dec.dec_bits(bits)
            line = "k=" + String(k) + " bits n=" + String(bits) + " r=" + String(r)
        else:
            var fs = 4000 + k * 57
            var decay = 8000 + k * 31
            var r = dec.dec_laplace(fs, decay)
            line = "k=" + String(k) + " laplace fs=" + String(fs) + " decay=" + String(decay) + " r=" + String(r)
        out += line + " " + state(dec) + "\n"
    var data = make_data()
    var short = List[UInt8](capacity=3)
    for i in range(3):
        short.append(data[i])
    var tail = RangeDecoder(short^)
    out += "tail storage=" + String(tail.storage()) + " " + state(tail) + "\n"
    var a = tail.dec_bits(20)
    out += "tail bits20 r=" + String(a) + " " + state(tail) + "\n"
    var b = tail.dec_uint(1000)
    out += "tail uint1000 r=" + String(b) + " " + state(tail) + "\n"
    var c = tail.decode(0)
    out += "tail decode0 r=" + String(c) + " " + state(tail) + "\n"
    var d = tail.dec_bit_logp(0)
    out += "tail logp0 r=" + String(d) + " " + state(tail) + "\n"
    var empty = List[UInt8]()
    var e = tail.dec_icdf(empty, 8)
    out += "tail icdf_empty r=" + String(e) + " " + state(tail) + "\n"


def main() raises:
    var out = String()
    toc_lines(out)
    packet_lines(out)
    range_lines(out)
    print(out, end="")
