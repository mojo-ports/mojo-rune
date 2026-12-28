# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints `== <stem>` and `probe <Format>` for each path in argv, matching the Rust `probe` lines.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_audio/golden/probe_paths_golden.mojo <files...>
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
    var out = String()
    var args = argv()
    for i in range(1, len(args)):
        var path = String(args[i])
        var parts = path.split("/")
        var base = String(parts[len(parts) - 1])
        var stem = String(base.split(".")[0])
        var bytes = Path(path).read_bytes()
        out += "== " + String(stem) + "\n"
        out += "probe " + fmt_name(probe(bytes)) + "\n"
    print(out, end="")
