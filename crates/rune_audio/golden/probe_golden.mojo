# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints `<fixture> <Format>` for every WAV and AIFF fixture, matching `golden_probe.txt`.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_audio/golden/probe_golden.mojo <fixture dir>
"""

from std.sys import argv
from std.pathlib import Path

from rune_audio.probe import AudioFormat, probe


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
    var dir = String(argv()[1])
    var out = String()
    for lst in ["/list.txt", "/list_aiff.txt"]:
        var names = Path(dir + lst).read_text().split("\n")
        for nm in names:
            var name = String(nm)
            if name.byte_length() == 0:
                continue
            var bytes = Path(dir + "/" + name + ".bin").read_bytes()
            out += name + " " + fmt_name(probe(bytes)) + "\n"
    print(out, end="")
