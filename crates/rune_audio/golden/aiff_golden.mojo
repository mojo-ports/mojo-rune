# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden program for AIFF fixtures and 80-bit rate inputs.

Usage (from .):
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/aiff_golden.mojo <fixture dir>
Reads `list_aiff.txt` + `<name>.bin` and `f80_inputs.txt` written by the Rust generator.
"""

from std.sys import argv
from std.pathlib import Path
from std.memory import bitcast

from rune_audio.error import DecodeLimits
from rune_audio.aiff import AiffInfo, AiffEncoding, decode_aiff_into, probe_aiff, parse_extended_f80


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def hexval(c: UInt8) -> Int:
    if c >= 97:
        return Int(c) - 97 + 10
    return Int(c) - 48


def enc_name(e: AiffEncoding) -> String:
    if e == AiffEncoding.PcmBe:
        return "PcmBe"
    if e == AiffEncoding.PcmLe:
        return "PcmLe"
    return "IeeeFloatBe"


def info_debug(i: AiffInfo) -> String:
    var comp = "["
    for k in range(4):
        if k > 0:
            comp += ", "
        comp += String(Int(i.compression[k]))
    comp += "]"
    return (
        "AiffInfo { encoding: " + enc_name(i.encoding)
        + ", channels: " + String(i.channels)
        + ", sample_rate: " + String(i.sample_rate)
        + ", bits_per_sample: " + String(i.bits_per_sample)
        + ", is_aifc: " + ("true" if i.is_aifc else "false")
        + ", compression: " + comp
        + ", total_frames: " + String(i.total_frames) + " }"
    )


def main() raises:
    var args = argv()
    var dir = String(args[1])
    var names = Path(dir + "/list_aiff.txt").read_text().split("\n")
    var out = String()
    for nm in names:
        var name = String(nm)
        if name.byte_length() == 0:
            continue
        var bytes = Path(dir + "/" + name + ".bin").read_bytes()
        out += "== " + name + " len=" + String(len(bytes)) + "\n"
        try:
            var pi = probe_aiff(bytes)
            out += "probe ok " + info_debug(pi) + "\n"
        except e:
            out += "probe err " + String(e) + "\n"
        var samples = List[Float32]()
        try:
            var info = decode_aiff_into(bytes, DecodeLimits.default(), samples)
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

    # 80-bit extended rate parser.
    var f80 = Path(dir + "/f80_inputs.txt").read_text().split("\n")
    var f80_out = String()
    for ln in f80:
        var line = String(ln)
        if line.byte_length() == 0:
            continue
        var raw = line.as_bytes()
        var b = List[UInt8]()
        for k in range(10):
            b.append(UInt8(hexval(raw[2 * k]) * 16 + hexval(raw[2 * k + 1])))
        f80_out += line + " "
        try:
            f80_out += "ok " + String(parse_extended_f80(b, 0)) + "\n"
        except e:
            f80_out += "err " + String(e) + "\n"
    print(f80_out, end="")
