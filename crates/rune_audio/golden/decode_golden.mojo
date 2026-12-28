# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust step153 driver (`g153b`) for each file: `probe`, `info`
(probe_info), then `decode` with every sample as f32 bits in hex.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_audio/golden/decode_golden.mojo <files...>
"""

from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo
from rune_audio.probe import AudioFormat, probe
from rune_audio.lib import probe_info, decode_into


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def fmt_name(f: AudioFormat) -> String:
    if f == AudioFormat.Wav:
        return "Wav"
    if f == AudioFormat.Aiff:
        return "Aiff"
    if f == AudioFormat.Flac:
        return "Flac"
    if f == AudioFormat.Ogg:
        return "Ogg"
    if f == AudioFormat.Ebml:
        return "Ebml"
    if f == AudioFormat.Mp3:
        return "Mp3"
    if f == AudioFormat.Mp4:
        return "Mp4"
    if f == AudioFormat.Aac:
        return "Aac"
    return "Unknown"


def main() raises:
    var out = String()
    var args = argv()
    for i in range(1, len(args)):
        var path = String(args[i])
        var parts = path.split("/")
        var base = String(parts[len(parts) - 1])
        var stem = String(base.split(".")[0])
        var bytes = Path(path).read_bytes()
        out += "== " + stem + "\n"
        out += "probe " + fmt_name(probe(bytes)) + "\n"
        try:
            var info = probe_info(bytes)
            out += "info " + fmt_name(info.format)
            out += " sr=" + String(info.sample_rate) + " ch=" + String(info.channels)
            out += " bits=" + String(info.bits_per_sample) + " frames=" + String(info.total_frames) + "\n"
        except e:
            out += "info err " + String(e) + "\n"
        var samples = List[Float32]()
        try:
            var di = decode_into(bytes, DecodeLimits.default(), samples)
            var n_frames = len(samples) // di.channels
            out += "decode ok sr=" + String(di.sample_rate) + " ch=" + String(di.channels)
            out += " frames=" + String(n_frames) + " n=" + String(len(samples))
            out += " total=" + String(di.total_frames) + "\n"
            for s in samples:
                out += hex8(bitcast[DType.uint32](s)) + "\n"
        except e:
            out += "decode err " + String(e) + "\n"
    print(out, end="")
