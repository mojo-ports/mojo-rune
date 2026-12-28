# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden program for each WAV fixture.

Usage (from .):
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/wav_golden.mojo <fixture dir>
The fixture dir holds `list.txt` (one name per line) and `<name>.bin` files written by the Rust
generator in the scratchpad (step153/rust).
"""

from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast

from rune_audio.error import DecodeLimits
from rune_audio.wav import WavInfo, WavEncoding, decode_wav_into, probe_wav
from rune_audio.probe import AudioFormat


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def b(v: Bool) -> String:
    return "true" if v else "false"


def enc_name(e: WavEncoding) -> String:
    if e == WavEncoding.Pcm:
        return "Pcm"
    if e == WavEncoding.IeeeFloat:
        return "IeeeFloat"
    if e == WavEncoding.Alaw:
        return "Alaw"
    return "Mulaw"


def info_debug(i: WavInfo) -> String:
    return (
        "WavInfo { encoding: " + enc_name(i.encoding)
        + ", channels: " + String(i.channels)
        + ", sample_rate: " + String(i.sample_rate)
        + ", bits_per_sample: " + String(i.bits_per_sample)
        + ", valid_bits_per_sample: " + String(i.valid_bits_per_sample)
        + ", block_align: " + String(i.block_align)
        + ", channel_mask: " + String(i.channel_mask)
        + ", is_rf64: " + b(i.is_rf64)
        + ", total_frames: " + String(i.total_frames) + " }"
    )


def main() raises:
    var args = argv()
    var dir = String(args[1])
    var names = Path(dir + "/list.txt").read_text().split("\n")
    var out = String()
    for nm in names:
        var name = String(nm)
        if name.byte_length() == 0:
            continue
        var bytes = Path(dir + "/" + name + ".bin").read_bytes()
        out += "== " + name + " len=" + String(len(bytes)) + "\n"
        try:
            var pi = probe_wav(bytes)
            out += "probe ok " + info_debug(pi) + "\n"
        except e:
            out += "probe err " + String(e) + "\n"
        var samples = List[Float32]()
        try:
            var info = decode_wav_into(bytes, DecodeLimits.default(), samples)
            var ch = info.channels
            out += (
                "ok ch=" + String(ch) + " sr=" + String(info.sample_rate)
                + " frames=" + String(len(samples) // ch) + " n=" + String(len(samples))
                + " fmt=Some(" + String(info.bits_per_sample) + ")\n"
            )
            for s in samples:
                out += hex8(bitcast[DType.uint32](s)) + "\n"
        except e:
            out += "err " + String(e) + "\n"
    print(out, end="")
